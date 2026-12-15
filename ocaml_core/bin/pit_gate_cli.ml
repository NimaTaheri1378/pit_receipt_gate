open Pit_receipt_gate

let unwrap_or_fail = function
  | Ok v -> v
  | Error msg -> failwith msg
;;

let () =
  let args = Array.to_list Sys.argv |> List.tl in
  match args with
  | [ "self-check" ] ->
    let dec =
      Pit_clocks.Fixed_decimal.of_scaled_int64 ~mantissa:125000L ~scale_pow10:4
      |> unwrap_or_fail
    in
    let clocks =
      { Pit_clocks.Five_clocks.economic_end = Pit_clocks.Epoch_ms.of_int64 1700000000000L
      ; source_release_at = Some (Pit_clocks.Epoch_ms.of_int64 1702000000000L)
      ; source_acceptance_at = Some (Pit_clocks.Epoch_ms.of_int64 1702000060000L)
      ; vendor_available_at = None
      ; first_observed_at = Pit_clocks.Epoch_ms.of_int64 1702000120000L
      }
    in
    let freeze = Pit_clocks.Epoch_ms.of_int64 1703000000000L in
    let obs =
      match
        Pit_clocks.Admitted_observation.admit_typed
          ~obs_id:"OBS_1"
          ~entity_id:"ENT_01"
          ~field_id:"rev_q"
          ~value:dec
          ~clocks
          ~is_restatement:false
          ~supersedes_obs_id:None
          ~grade:Grade_A_captured_accession
          ~decision_freeze_at:freeze
      with
      | Ok o -> o
      | Error e -> failwith (Pit_clocks.Rejection_reason.to_string e)
    in
    let digest_in = Pit_clocks.Admitted_observation.canonical_digest_input (Packed obs) in
    let rcpt =
      Forecast_receipt.Receipt.create
        ~edition_id:"2026-11"
        ~provenance_class:Public_prospective
        ~generated_at_ms:1703000500000L
        ~leaf_payloads:[ digest_in ]
        ~anchor:None
      |> unwrap_or_fail
    in
    print_endline (Forecast_receipt.Receipt.to_canonical_json rcpt)
  | _ ->
    prerr_endline "Usage: pit-gate-ocaml self-check";
    exit 1
;;
