open! Base
open Pit_receipt_gate

let () =
  let args = Stdlib.Sys.argv |> Array.to_list |> List.tl_exn in
  match args with
  | [ "self-check" ] ->
    let dec = Pit_clocks.Fixed_decimal.of_scaled_int64 ~mantissa:125000L ~scale_pow10:4 |> Result.ok_or_failwith in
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
      |> Result.ok_or_failwith
    in
    let digest_in = Pit_clocks.Admitted_observation.canonical_digest_input (Packed obs) in
    let rcpt =
      Forecast_receipt.Receipt.create
        ~edition_id:"2026-11"
        ~provenance_class:Public_prospective
        ~generated_at_ms:1703000500000L
        ~leaf_payloads:[ digest_in ]
        ~anchor:None
      |> Result.ok_or_failwith
    in
    Stdio.print_endline (Forecast_receipt.Receipt.to_canonical_json rcpt)
  | _ ->
    Stdio.eprintf "Usage: pit-gate-ocaml self-check\n";
    Stdlib.exit 1
;;
