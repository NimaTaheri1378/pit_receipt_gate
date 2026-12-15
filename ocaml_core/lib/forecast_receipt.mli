(** Domain-Separated Binary SHA-256 Merkle Tree, 4-Class Provenance Automaton,
    and RFC-3161 / OpenTimestamps Forecast Receipt Verifier. *)

module Provenance_class : sig
  type t =
    | Retrospective_reconstruction
    | Private_prospective_unanchored
    | Private_prospective_anchored
    | Public_prospective

  val equal : t -> t -> bool
  val to_string : t -> string
  val of_string : string -> (t, string) result

  val validate_transition : from_:t -> to_:t -> (unit, string) result
  (** Forbids backdating or elevating retrospective/private runs into [Public_prospective]. *)
end

module Correction_entry : sig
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

module Merkle_tree : sig
  type step =
    | Left_sibling of string
    | Right_sibling of string

  val compute_root : leaf_payloads:string list -> (string * string list, string) result
  (** Returns [(merkle_root_sha256, leaf_hashes_sha256)]. Domain-separated (`0x00` leaf, `0x01` node)
      per RFC 6962 to prevent second-preimage attacks. *)

  val build_proof : leaf_hashes:string list -> index:int -> (step list, string) result
  val verify_proof : leaf_hash:string -> proof:step list -> expected_root:string -> bool
end

module Timestamp_anchor : sig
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

  val verify_digest_binding
    :  t
    -> expected_merkle_root:string
    -> published_by_ms:int64
    -> (unit, string) result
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

  val create
    :  edition_id:string
    -> provenance_class:Provenance_class.t
    -> generated_at_ms:int64
    -> leaf_payloads:string list
    -> anchor:Timestamp_anchor.t option
    -> (t, string) result

  val append_correction : t -> Correction_entry.t -> t
  val to_canonical_json : t -> string
end
