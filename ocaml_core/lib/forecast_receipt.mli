open! Base

(** Cryptographic Binary Merkle Tree, 4-Class Provenance Automaton, and RFC-3161 /
    OpenTimestamps Forecast Receipt Verifier (§36 & §82.7). *)

module Provenance_class : sig
  type t =
    | Retrospective_reconstruction
    | Private_prospective_unanchored
    | Private_prospective_anchored
    | Public_prospective
  [@@deriving compare, equal, sexp_of]

  val to_string : t -> string
  val of_string : string -> (t, string) Result.t

  val validate_transition : from_:t -> to_:t -> (unit, string) Result.t
  (** Enforces §36.1: forbids backdating/elevating retrospective or private runs
      into [Public_prospective]. *)
end

module Correction_entry : sig
  type kind =
    | Annotated_correction
    | Legal_or_license_tombstone
  [@@deriving compare, equal, sexp_of]

  type t =
    { recorded_at_ms : int64
    ; kind : kind
    ; reason : string
    ; original_leaf_sha256 : string
    }
  [@@deriving compare, equal, sexp_of]
end

module Merkle_tree : sig
  type step =
    | Left_sibling of string
    | Right_sibling of string
  [@@deriving compare, equal, sexp_of]

  val compute_root : leaf_payloads:string list -> (string * string list, string) Result.t
  (** Returns [(merkle_root_sha256, leaf_hashes_sha256)]. Domain-separated (`0x00` leaf, `0x01` node)
      to prevent second-preimage attacks. *)

  val build_proof : leaf_hashes:string list -> index:int -> (step list, string) Result.t
  val verify_proof : leaf_hash:string -> proof:step list -> expected_root:string -> bool
end

module Timestamp_anchor : sig
  type protocol =
    | Rfc3161_tsa
    | Open_timestamps_btc
  [@@deriving compare, equal, sexp_of]

  type t =
    { protocol : protocol
    ; anchored_digest_sha256 : string
    ; authority_id : string
    ; attested_at_ms : int64
    ; proof_token_hex : string
    }
  [@@deriving compare, equal, sexp_of]

  val verify_digest_binding : t -> expected_merkle_root:string -> published_by_ms:int64 -> (unit, string) Result.t
end

module Receipt : sig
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
  [@@deriving compare, equal, sexp_of]

  val create
    :  edition_id:string
    -> provenance_class:Provenance_class.t
    -> generated_at_ms:int64
    -> leaf_payloads:string list
    -> anchor:Timestamp_anchor.t option
    -> (t, string) Result.t

  val append_correction : t -> Correction_entry.t -> t
  val to_canonical_json : t -> string
end
