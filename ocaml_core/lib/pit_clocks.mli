open! Base

(** Generic 5-Clock Point-in-Time Filtration & GADT Evidence-Grade Gate.
    Zero vendor-specific schemas: operates over any tabular event or time-series panel.
    Uses exact int64 UTC epoch milliseconds and Zarith fixed-point decimals so content
    digests are 100% deterministic across architectures. *)

module Epoch_ms : sig
  type t = private int64 [@@deriving compare, equal, sexp_of, hash]

  val of_int64 : int64 -> t
  val to_int64 : t -> int64
  val ( <= ) : t -> t -> bool
  val ( > ) : t -> t -> bool
  val max : t -> t -> t
end

module Fixed_decimal : sig
  type t =
    { mantissa : Z.t
    ; scale_pow10 : int
    }

  val of_scaled_int64 : mantissa:int64 -> scale_pow10:int -> (t, string) Result.t
  val to_canonical_string : t -> string
end

(** Phantom / GADT type tags for PIT Evidence Grades A, B, C, and D. *)
type grade_a
type grade_b
type grade_c
type grade_d

(** Compile-time witness of admissibility: [grade_d] intentionally has NO constructor,
    making backfilled/undated Grade-D observations statically un-admissible! *)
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

module Five_clocks : sig
  type t =
    { economic_end : Epoch_ms.t
    ; source_release_at : Epoch_ms.t option
    ; source_acceptance_at : Epoch_ms.t option
    ; vendor_available_at : Epoch_ms.t option
    ; first_observed_at : Epoch_ms.t
    }
  [@@deriving compare, equal, sexp_of]

  val conservative_usable_at : t -> Epoch_ms.t
end

module Rejection_reason : sig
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

  val to_string : t -> string
end

module Admitted_observation : sig
  type 'grade t = private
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

  val admit_typed
    :  obs_id:string
    -> entity_id:string
    -> field_id:string
    -> value:Fixed_decimal.t
    -> clocks:Five_clocks.t
    -> is_restatement:bool
    -> supersedes_obs_id:string option
    -> grade:'g admissible_grade
    -> decision_freeze_at:Epoch_ms.t
    -> ('g t, Rejection_reason.t) Result.t

  type packed = Packed : 'g t -> packed

  val admit_dynamic
    :  obs_id:string
    -> entity_id:string
    -> field_id:string
    -> value:Fixed_decimal.t
    -> clocks:Five_clocks.t
    -> is_restatement:bool
    -> supersedes_obs_id:string option
    -> raw_grade:raw_grade_tag
    -> decision_freeze_at:Epoch_ms.t
    -> (packed, Rejection_reason.t) Result.t

  val canonical_digest_input : packed -> string
end
