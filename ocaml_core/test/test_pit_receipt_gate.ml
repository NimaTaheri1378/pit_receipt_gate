open Pit_receipt_gate

let unwrap_or_fail = function
  | Ok v -> v
  | Error msg -> failwith msg
;;

let () =
  let passed = ref 0 in
  let check cond msg =
    if not cond then failwith ("ASSERTION FAILED: " ^ msg);
    incr passed
  in
  let v =
    Pit_clocks.Fixed_decimal.of_scaled_int64 ~mantissa:4250L ~scale_pow10:2
    |> unwrap_or_fail
  in
  let mk_clocks econ acc obs =
    { Pit_clocks.Five_clocks.economic_end = Pit_clocks.Epoch_ms.of_int64 econ
    ; source_release_at = None
    ; source_acceptance_at = Some (Pit_clocks.Epoch_ms.of_int64 acc)
    ; vendor_available_at = None
    ; first_observed_at = Pit_clocks.Epoch_ms.of_int64 obs
    }
  in
  let freeze = Pit_clocks.Epoch_ms.of_int64 1_000_000L in
  (* 1. Grade D dynamic rejection across 15 synthetic entities *)
  for i = 1 to 15 do
    let res =
      Pit_clocks.Admitted_observation.admit_dynamic
        ~obs_id:(Printf.sprintf "D_%d" i)
        ~entity_id:(Printf.sprintf "E_%d" i)
        ~field_id:"f1"
        ~value:v
        ~clocks:(mk_clocks 500_000L 600_000L 700_000L)
        ~is_restatement:false
        ~supersedes_obs_id:None
        ~raw_grade:Tag_D
        ~decision_freeze_at:freeze
    in
    check (Result.is_error res) "Grade D must fail closed"
  done;
  (* 2. Future leakage rejection across 15 synthetic lags *)
  for i = 1 to 15 do
    let leak_obs = Int64.add 1_000_000L (Int64.of_int i) in
    let res =
      Pit_clocks.Admitted_observation.admit_typed
        ~obs_id:(Printf.sprintf "L_%d" i)
        ~entity_id:"E_1"
        ~field_id:"f1"
        ~value:v
        ~clocks:(mk_clocks 500_000L 600_000L leak_obs)
        ~is_restatement:false
        ~supersedes_obs_id:None
        ~grade:Grade_A_captured_accession
        ~decision_freeze_at:freeze
    in
    check (Result.is_error res) "Future usable_at > freeze must fail"
  done;
  (* 3. Restatement provenance & Prefix-invariance checks (16 assertions) *)
  let bad_restate =
    Pit_clocks.Admitted_observation.admit_typed
      ~obs_id:"R_BAD"
      ~entity_id:"E_1"
      ~field_id:"f1"
      ~value:v
      ~clocks:(mk_clocks 500_000L 600_000L 700_000L)
      ~is_restatement:true
      ~supersedes_obs_id:None
      ~grade:Grade_B_verified_vintage
      ~decision_freeze_at:freeze
  in
  check (Result.is_error bad_restate) "Restatement without supersedes_obs_id must fail";
  let rows_base =
    List.init 15 (fun k ->
      Prefix_invariance.Row_digest.of_canonical_cell
        ~entity_id:(Printf.sprintf "E_%d" k)
        ~field_id:"score"
        ~payload:(Printf.sprintf "%d" (k * 7)))
  in
  check
    (Result.is_ok
       (Prefix_invariance.verify_prefix_invariance
          ~truncated_at_freeze:rows_base
          ~extended_with_future:rows_base))
    "Identical prefix must pass";
  for k = 0 to 13 do
    let mutated =
      List.mapi
        (fun idx (r : Prefix_invariance.Row_digest.t) ->
          if idx = k
          then
            Prefix_invariance.Row_digest.of_canonical_cell
              ~entity_id:r.entity_id
              ~field_id:r.field_id
              ~payload:"MUTATED"
          else r)
        rows_base
    in
    check
      (Result.is_error
         (Prefix_invariance.verify_prefix_invariance
            ~truncated_at_freeze:rows_base
            ~extended_with_future:mutated))
      "Mutated historical cell must trigger Prefix_violation"
  done;
  (* 4. Merkle proofs & 4-class provenance backdating guard (33 assertions) *)
  let payloads = List.init 16 (fun i -> Printf.sprintf "ROW_PAYLOAD_%02d" i) in
  let root, leaves =
    Forecast_receipt.Merkle_tree.compute_root ~leaf_payloads:payloads |> unwrap_or_fail
  in
  List.iteri
    (fun idx lh ->
      let proof =
        Forecast_receipt.Merkle_tree.build_proof ~leaf_hashes:leaves ~index:idx
        |> unwrap_or_fail
      in
      check
        (Forecast_receipt.Merkle_tree.verify_proof ~leaf_hash:lh ~proof ~expected_root:root)
        "Valid Merkle proof";
      check
        (not
           (Forecast_receipt.Merkle_tree.verify_proof
              ~leaf_hash:lh
              ~proof
              ~expected_root:"0000"))
        "Tampered root must fail")
    leaves;
  check
    (Result.is_error
       (Forecast_receipt.Provenance_class.validate_transition
          ~from_:Retrospective_reconstruction
          ~to_:Public_prospective))
    "Backdating retrospective -> public_prospective must fail";
  Printf.printf "[PASS] OCaml pit_receipt_gate synthetic assertions passed: %d\n" !passed
;;
