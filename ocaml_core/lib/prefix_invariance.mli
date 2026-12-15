open! Base

(** Deterministic Prefix-Invariance Verifier (§12.4).
    Verifies that computing feature/score outputs at [freeze_t] on [t0 .. freeze_t]
    yields byte-identical row digests when future observations [freeze_t + delta]
    are appended to the event log. *)

module Row_digest : sig
  type t =
    { entity_id : string
    ; field_id : string
    ; sha256_hex : string
    }
  [@@deriving compare, equal, sexp_of]

  val of_canonical_cell : entity_id:string -> field_id:string -> payload:string -> t
end

module Prefix_violation : sig
  type t =
    | Mutated_historical_cell of
        { entity_id : string
        ; field_id : string
        ; truncated_sha256 : string
        ; extended_sha256 : string
        }
    | Historical_row_disappeared of { entity_id : string; field_id : string }
    | Spurious_retroactive_row of { entity_id : string; field_id : string }
  [@@deriving compare, equal, sexp_of]

  val to_string : t -> string
end

val verify_prefix_invariance
  :  truncated_at_freeze:Row_digest.t list
  -> extended_with_future:Row_digest.t list
  -> (string, Prefix_violation.t list) Result.t
(** Returns [Ok slice_merkle_digest] when 100% prefix-invariant, or [Error violations]. *)
