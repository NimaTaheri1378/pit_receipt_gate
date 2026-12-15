open! Base

let sha256_hex s = Digestif.SHA256.(digest_string s |> to_hex)

module Row_digest = struct
  type t =
    { entity_id : string
    ; field_id : string
    ; sha256_hex : string
    }
  [@@deriving compare, equal, sexp_of]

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
    | Historical_row_disappeared of { entity_id : string; field_id : string }
    | Spurious_retroactive_row of { entity_id : string; field_id : string }
  [@@deriving compare, equal, sexp_of]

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

module Cell_key = struct
  module T = struct
    type t = string * string [@@deriving compare, equal, sexp_of, hash]
  end

  include T
  include Comparable.Make_plain (T)
end

let verify_prefix_invariance ~truncated_at_freeze ~extended_with_future =
  let to_map rows =
    List.fold rows ~init:Cell_key.Map.empty ~f:(fun acc (r : Row_digest.t) ->
      Map.set acc ~key:(r.entity_id, r.field_id) ~data:r.sha256_hex)
  in
  let m_trunc = to_map truncated_at_freeze in
  let m_ext = to_map extended_with_future in
  let violations = ref [] in
  Map.iter2 m_trunc m_ext ~f:(fun ~key:(entity_id, field_id) ~data ->
    match data with
    | `Left _ ->
      violations := Prefix_violation.Historical_row_disappeared { entity_id; field_id } :: !violations
    | `Right _ ->
      violations := Prefix_violation.Spurious_retroactive_row { entity_id; field_id } :: !violations
    | `Both (h1, h2) ->
      if not (String.equal h1 h2)
      then
        violations
        := Prefix_violation.Mutated_historical_cell
             { entity_id; field_id; truncated_sha256 = h1; extended_sha256 = h2 }
           :: !violations);
  match List.rev !violations with
  | [] ->
    let combined =
      Map.to_alist m_trunc
      |> List.map ~f:(fun ((e, f), h) -> Printf.sprintf "%s:%s:%s" e f h)
      |> String.concat ~sep:"\n"
      |> sha256_hex
    in
    Ok combined
  | errs -> Error errs
;;
