let sha256_hex s = Digestif.SHA256.(to_hex (digest_string s))
let hash_leaf payload = sha256_hex ("\x00" ^ payload)
let hash_pair left right = sha256_hex ("\x01" ^ left ^ ":" ^ right)

module Provenance_class = struct
  type t =
    | Retrospective_reconstruction
    | Private_prospective_unanchored
    | Private_prospective_anchored
    | Public_prospective

  let equal a b =
    match a, b with
    | Retrospective_reconstruction, Retrospective_reconstruction
    | Private_prospective_unanchored, Private_prospective_unanchored
    | Private_prospective_anchored, Private_prospective_anchored
    | Public_prospective, Public_prospective -> true
    | _ -> false
  ;;

  let to_string = function
    | Retrospective_reconstruction -> "retrospective_reconstruction"
    | Private_prospective_unanchored -> "private_prospective_unanchored"
    | Private_prospective_anchored -> "private_prospective_anchored"
    | Public_prospective -> "public_prospective"
  ;;

  let of_string = function
    | "retrospective_reconstruction" -> Ok Retrospective_reconstruction
    | "private_prospective_unanchored" -> Ok Private_prospective_unanchored
    | "private_prospective_anchored" -> Ok Private_prospective_anchored
    | "public_prospective" -> Ok Public_prospective
    | other -> Error (Printf.sprintf "Unknown provenance_class: %s" other)
  ;;

  let validate_transition ~from_ ~to_ =
    match from_, to_ with
    | a, b when equal a b -> Ok ()
    | Private_prospective_unanchored, Private_prospective_anchored -> Ok ()
    | ( ( Retrospective_reconstruction
        | Private_prospective_unanchored
        | Private_prospective_anchored )
      , Public_prospective ) ->
      Error
        "PROVENANCE_VIOLATION: Cannot retroactively promote backtest/private record into public_prospective"
    | _, _ ->
      Error
        (Printf.sprintf
           "PROVENANCE_VIOLATION: Invalid transition %s -> %s"
           (to_string from_)
           (to_string to_))
  ;;
end

module Correction_entry = struct
  type kind =
    | Annotated_correction
    | Legal_or_license_tombstone

  type t =
    { recorded_at_ms : int64
    ; kind : kind
    ; reason : string
    ; original_leaf_sha256 : string
    }
end

module Merkle_tree = struct
  type step =
    | Left_sibling of string
    | Right_sibling of string

  let rec reduce_level level =
    match level with
    | [] -> failwith "unreachable empty level"
    | [ root ] -> root
    | _ ->
      let rec pair_up = function
        | [] -> []
        | [ single ] -> [ hash_pair single single ]
        | a :: b :: rest -> hash_pair a b :: pair_up rest
      in
      reduce_level (pair_up level)
  ;;

  let compute_root ~leaf_payloads =
    match leaf_payloads with
    | [] -> Error "Cannot compute Merkle root of empty leaf list"
    | _ ->
      let leaves = List.map hash_leaf leaf_payloads in
      Ok (reduce_level leaves, leaves)
  ;;

  let build_proof ~leaf_hashes ~index =
    let n = List.length leaf_hashes in
    if index < 0 || index >= n
    then Error "Merkle leaf index out of bounds"
    else (
      let rec loop cur_level cur_idx acc =
        match cur_level with
        | [] | [ _ ] -> List.rev acc
        | _ ->
          let arr = Array.of_list cur_level in
          let len = Array.length arr in
          let step =
            if cur_idx mod 2 = 0
            then (
              let sib = if cur_idx + 1 < len then arr.(cur_idx + 1) else arr.(cur_idx) in
              Right_sibling sib)
            else Left_sibling arr.(cur_idx - 1)
          in
          let next_len = (len + 1) / 2 in
          let next_level =
            List.init next_len (fun j ->
              let l = arr.(2 * j) in
              let r = if (2 * j) + 1 < len then arr.((2 * j) + 1) else l in
              hash_pair l r)
          in
          loop next_level (cur_idx / 2) (step :: acc)
      in
      Ok (loop leaf_hashes index []))
  ;;

  let verify_proof ~leaf_hash ~proof ~expected_root =
    let computed =
      List.fold_left
        (fun cur -> function
          | Left_sibling sib -> hash_pair sib cur
          | Right_sibling sib -> hash_pair cur sib)
        leaf_hash
        proof
    in
    String.equal computed expected_root
  ;;
end

module Timestamp_anchor = struct
  type protocol =
    | Rfc3161_tsa
    | Open_timestamps_btc

  type t =
    { protocol : protocol
    ; anchored_digest_sha256 : string
    ; authority_id : string
    ; attested_at_ms : int64
    ; proof_token_hex : string
    }

  let verify_digest_binding t ~expected_merkle_root ~published_by_ms =
    if not (String.equal t.anchored_digest_sha256 expected_merkle_root)
    then Error "ANCHOR_MISMATCH: Anchored digest does not match edition Merkle root"
    else if Int64.compare t.attested_at_ms published_by_ms > 0
    then Error "ANCHOR_LATE: Timestamp attestation occurred after claimed publication cutoff"
    else if String.length t.proof_token_hex < 16
    then Error "ANCHOR_EMPTY_TOKEN: Proof token hex malformed"
    else Ok ()
  ;;
end

module Receipt = struct
  type t =
    { edition_id : string
    ; provenance_class : Provenance_class.t
    ; generated_at_ms : int64
    ; leaf_count : int
    ; merkle_root_sha256 : string
    ; anchor : Timestamp_anchor.t option
    ; corrections : Correction_entry.t list
    ; receipt_sha256 : string
    }

  let compute_receipt_sha ~edition_id ~prov ~generated_at_ms ~leaf_count ~merkle_root ~n_corr =
    Printf.sprintf
      "v1|%s|%s|%Ld|%d|%s|%d"
      edition_id
      (Provenance_class.to_string prov)
      generated_at_ms
      leaf_count
      merkle_root
      n_corr
    |> sha256_hex
  ;;

  let create ~edition_id ~provenance_class ~generated_at_ms ~leaf_payloads ~anchor =
    Result.bind (Merkle_tree.compute_root ~leaf_payloads) (fun (merkle_root_sha256, leaves) ->
      let anchor_check =
        match provenance_class, anchor with
        | Provenance_class.Private_prospective_anchored, None ->
          Error "Private_prospective_anchored requires a verified Timestamp_anchor"
        | _, Some a ->
          Timestamp_anchor.verify_digest_binding
            a
            ~expected_merkle_root:merkle_root_sha256
            ~published_by_ms:generated_at_ms
        | _, None -> Ok ()
      in
      Result.map
        (fun () ->
          let leaf_count = List.length leaves in
          let receipt_sha256 =
            compute_receipt_sha
              ~edition_id
              ~prov:provenance_class
              ~generated_at_ms
              ~leaf_count
              ~merkle_root:merkle_root_sha256
              ~n_corr:0
          in
          { edition_id
          ; provenance_class
          ; generated_at_ms
          ; leaf_count
          ; merkle_root_sha256
          ; anchor
          ; corrections = []
          ; receipt_sha256
          })
        anchor_check)
  ;;

  let append_correction t corr =
    let corrections = t.corrections @ [ corr ] in
    let receipt_sha256 =
      compute_receipt_sha
        ~edition_id:t.edition_id
        ~prov:t.provenance_class
        ~generated_at_ms:t.generated_at_ms
        ~leaf_count:t.leaf_count
        ~merkle_root:t.merkle_root_sha256
        ~n_corr:(List.length corrections)
    in
    { t with corrections; receipt_sha256 }
  ;;

  let to_canonical_json t =
    Printf.sprintf
      "{\"corrections_count\":%d,\"edition_id\":\"%s\",\"generated_at_ms\":%Ld,\"leaf_count\":%d,\"merkle_root_sha256\":\"%s\",\"provenance_class\":\"%s\",\"receipt_sha256\":\"%s\"}"
      (List.length t.corrections)
      t.edition_id
      t.generated_at_ms
      t.leaf_count
      t.merkle_root_sha256
      (Provenance_class.to_string t.provenance_class)
      t.receipt_sha256
  ;;
end
