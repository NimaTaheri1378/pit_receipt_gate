let sha256_hex s = Digestif.SHA256.(to_hex (digest_string s))

module Row_digest = struct
  type t =
    { entity_id : string
    ; field_id : string
    ; sha256_hex : string
    }

  let of_canonical_cell ~entity_id ~field_id ~payload =
    let raw = Printf.sprintf "%s\x1f%s\x1f%s" entity_id field_id payload in
    { entity_id; field_id; sha256_hex = sha256_hex raw }
  ;;
end

module Prefix_violation = struct
  type t =
    | Mutated_historical_cell of
        { entity_id : string
        ; field_id : string
        ; truncated_sha256 : string
        ; extended_sha256 : string
        }
    | Historical_row_disappeared of
        { entity_id : string
        ; field_id : string
        }
    | Spurious_retroactive_row of
        { entity_id : string
        ; field_id : string
        }

  let to_string = function
    | Mutated_historical_cell { entity_id; field_id; truncated_sha256; extended_sha256 } ->
      Printf.sprintf
        "PREFIX_VIOLATION [Mutated_historical_cell]: (%s, %s) %s != %s"
        entity_id
        field_id
        truncated_sha256
        extended_sha256
    | Historical_row_disappeared { entity_id; field_id } ->
      Printf.sprintf "PREFIX_VIOLATION [Historical_row_disappeared]: (%s, %s)" entity_id field_id
    | Spurious_retroactive_row { entity_id; field_id } ->
      Printf.sprintf "PREFIX_VIOLATION [Spurious_retroactive_row]: (%s, %s)" entity_id field_id
  ;;
end

module Cell_map = Map.Make (struct
    type t = string * string

    let compare (a1, b1) (a2, b2) =
      let c = String.compare a1 a2 in
      if c <> 0 then c else String.compare b1 b2
    ;;
  end)

let verify_prefix_invariance ~truncated_at_freeze ~extended_with_future =
  let to_map rows =
    List.fold_left
      (fun acc (r : Row_digest.t) -> Cell_map.add (r.entity_id, r.field_id) r.sha256_hex acc)
      Cell_map.empty
      rows
  in
  let m_trunc = to_map truncated_at_freeze in
  let m_ext = to_map extended_with_future in
  let merged =
    Cell_map.merge
      (fun (entity_id, field_id) v1 v2 ->
        match v1, v2 with
        | Some _, None ->
          Some (Prefix_violation.Historical_row_disappeared { entity_id; field_id })
        | None, Some _ ->
          Some (Prefix_violation.Spurious_retroactive_row { entity_id; field_id })
        | Some h1, Some h2 ->
          if String.equal h1 h2
          then None
          else
            Some
              (Prefix_violation.Mutated_historical_cell
                 { entity_id; field_id; truncated_sha256 = h1; extended_sha256 = h2 })
        | None, None -> None)
      m_trunc
      m_ext
  in
  let violations = Cell_map.bindings merged |> List.map snd in
  match violations with
  | [] ->
    let combined =
      Cell_map.bindings m_trunc
      |> List.map (fun ((e, f), h) -> Printf.sprintf "%s:%s:%s" e f h)
      |> String.concat "\n"
      |> sha256_hex
    in
    Ok combined
  | errs -> Error errs
;;
