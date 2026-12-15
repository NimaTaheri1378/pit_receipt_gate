open! Base

module Epoch_ms = struct
  type t = int64 [@@deriving compare, equal, sexp_of, hash]

  let of_int64 x = x
  let to_int64 x = x
  let ( <= ) a b = Int64.(a <= b)
  let ( > ) a b = Int64.(a > b)
  let max a b = if Int64.(a >= b) then a else b
end

module Fixed_decimal = struct
  type t =
    { mantissa : Z.t
    ; scale_pow10 : int
    }

  let of_scaled_int64 ~mantissa ~scale_pow10 =
    if scale_pow10 < 0 || scale_pow10 > 18
    then Error "scale_pow10 must lie in [0, 18]"
    else Ok { mantissa = Z.of_int64 mantissa; scale_pow10 }
  ;;

  let to_canonical_string t =
    Printf.sprintf "%sE-%d" (Z.to_string t.mantissa) t.scale_pow10
  ;;
end

type grade_a
type grade_b
type grade_c
type grade_d

type _ admissible_grade =
  | Grade_A_captured_accession : grade_a admissible_grade
  | Grade_B_verified_vintage : grade_b admissible_grade
  | Grade_C_documented_lag_rule : grade_c admissible_grade

type raw_grade_tag =
  | Tag_A
  | Tag_B
  | Tag_C
  | Tag_D
[@@deriving compare, equal, sexp_of]

let grade_code : type g. g admissible_grade -> string = function
  | Grade_A_captured_accession -> "A"
  | Grade_B_verified_vintage -> "B"
  | Grade_C_documented_lag_rule -> "C"
;;

module Five_clocks = struct
  type t =
    { economic_end : Epoch_ms.t
    ; source_release_at : Epoch_ms.t option
    ; source_acceptance_at : Epoch_ms.t option
    ; vendor_available_at : Epoch_ms.t option
    ; first_observed_at : Epoch_ms.t
    }
  [@@deriving compare, equal, sexp_of]

  let conservative_usable_at t =
    let candidates =
      List.filter_opt
        [ t.source_release_at
        ; t.source_acceptance_at
        ; t.vendor_available_at
        ; Some t.first_observed_at
        ]
    in
    List.fold candidates ~init:t.first_observed_at ~f:Epoch_ms.max
  ;;
end

module Rejection_reason = struct
  type t =
    | Unadmissible_grade_d of { entity_id : string; field_id : string }
    | Future_leakage_violation of
        { entity_id : string
        ; field_id : string
        ; usable_at : Epoch_ms.t
        ; decision_freeze_at : Epoch_ms.t
        }
    | Causality_inversion of
        { entity_id : string
        ; field_id : string
        ; economic_end : Epoch_ms.t
        ; usable_at : Epoch_ms.t
        }
    | Missing_revision_provenance of { obs_id : string }
  [@@deriving compare, equal, sexp_of]

  let to_string = function
    | Unadmissible_grade_d { entity_id; field_id } ->
      Printf.sprintf "PIT_REJECT [Unadmissible_grade_d]: entity=%s field=%s" entity_id field_id
    | Future_leakage_violation { entity_id; field_id; usable_at; decision_freeze_at } ->
      Printf.sprintf
        "PIT_REJECT [Future_leakage_violation]: entity=%s field=%s usable_at=%Ld > freeze=%Ld"
        entity_id
        field_id
        (Epoch_ms.to_int64 usable_at)
        (Epoch_ms.to_int64 decision_freeze_at)
    | Causality_inversion { entity_id; field_id; economic_end; usable_at } ->
      Printf.sprintf
        "PIT_REJECT [Causality_inversion]: entity=%s field=%s economic_end=%Ld > usable_at=%Ld"
        entity_id
        field_id
        (Epoch_ms.to_int64 economic_end)
        (Epoch_ms.to_int64 usable_at)
    | Missing_revision_provenance { obs_id } ->
      Printf.sprintf "PIT_REJECT [Missing_revision_provenance]: obs_id=%s" obs_id
  ;;
end

module Admitted_observation = struct
  type 'grade t =
    { obs_id : string
    ; entity_id : string
    ; field_id : string
    ; value : Fixed_decimal.t
    ; clocks : Five_clocks.t
    ; usable_at : Epoch_ms.t
    ; is_restatement : bool
    ; supersedes_obs_id : string option
    ; grade_witness : 'grade admissible_grade
    }

  let admit_typed
    ~obs_id
    ~entity_id
    ~field_id
    ~value
    ~clocks
    ~is_restatement
    ~supersedes_obs_id
    ~grade
    ~decision_freeze_at
    =
    let usable_at = Five_clocks.conservative_usable_at clocks in
    if is_restatement && Option.is_none supersedes_obs_id
    then Error (Rejection_reason.Missing_revision_provenance { obs_id })
    else if Epoch_ms.(clocks.economic_end > usable_at)
    then
      Error
        (Rejection_reason.Causality_inversion
           { entity_id; field_id; economic_end = clocks.economic_end; usable_at })
    else if Epoch_ms.(usable_at > decision_freeze_at)
    then
      Error
        (Rejection_reason.Future_leakage_violation
           { entity_id; field_id; usable_at; decision_freeze_at })
    else
      Ok
        { obs_id
        ; entity_id
        ; field_id
        ; value
        ; clocks
        ; usable_at
        ; is_restatement
        ; supersedes_obs_id
        ; grade_witness = grade
        }
  ;;

  type packed = Packed : 'g t -> packed

  let admit_dynamic
    ~obs_id
    ~entity_id
    ~field_id
    ~value
    ~clocks
    ~is_restatement
    ~supersedes_obs_id
    ~raw_grade
    ~decision_freeze_at
    =
    let open Result.Let_syntax in
    match raw_grade with
    | Tag_D -> Error (Rejection_reason.Unadmissible_grade_d { entity_id; field_id })
    | Tag_A ->
      let%map o =
        admit_typed
          ~obs_id
          ~entity_id
          ~field_id
          ~value
          ~clocks
          ~is_restatement
          ~supersedes_obs_id
          ~grade:Grade_A_captured_accession
          ~decision_freeze_at
      in
      Packed o
    | Tag_B ->
      let%map o =
        admit_typed
          ~obs_id
          ~entity_id
          ~field_id
          ~value
          ~clocks
          ~is_restatement
          ~supersedes_obs_id
          ~grade:Grade_B_verified_vintage
          ~decision_freeze_at
      in
      Packed o
    | Tag_C ->
      let%map o =
        admit_typed
          ~obs_id
          ~entity_id
          ~field_id
          ~value
          ~clocks
          ~is_restatement
          ~supersedes_obs_id
          ~grade:Grade_C_documented_lag_rule
          ~decision_freeze_at
      in
      Packed o
  ;;

  let canonical_digest_input (Packed o) =
    Printf.sprintf
      "%s|%s|%s|%s|%s|%Ld|%Ld|%s"
      o.obs_id
      o.entity_id
      o.field_id
      (grade_code o.grade_witness)
      (Fixed_decimal.to_canonical_string o.value)
      (Epoch_ms.to_int64 o.clocks.economic_end)
      (Epoch_ms.to_int64 o.usable_at)
      (Option.value o.supersedes_obs_id ~default:"NONE")
  ;;
end
