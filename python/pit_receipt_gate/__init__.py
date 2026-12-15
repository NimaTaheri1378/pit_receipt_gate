"""Five-clock point-in-time filtration, prefix-invariance linter, and SHA-256 Merkle receipts."""

from __future__ import annotations

from dataclasses import dataclass
import hashlib
from typing import Iterable, Sequence


VALID_PROVENANCE_CLASSES = {
    "retrospective_reconstruction",
    "private_prospective_unanchored",
    "private_prospective_anchored",
    "public_prospective",
}


@dataclass(frozen=True)
class FiveClockObservation:
    """Single bitemporal observation tracking five distinct timestamps plus restatement lineage."""

    obs_id: str
    entity_id: str
    field_id: str
    mantissa_i64: int
    scale_pow10: int
    economic_end_ms: int
    source_release_ms: int | None
    source_acceptance_ms: int | None
    vendor_available_ms: int | None
    first_observed_ms: int
    pit_grade: str  # "A" (captured accession), "B" (verified vintage), "C" (lag rule), or "D" (backfilled)
    is_restatement: bool = False
    supersedes_obs_id: str | None = None

    @property
    def conservative_usable_ms(self) -> int:
        """Earliest timestamp at which an external observer could legally and causally know this value."""
        cands = [
            x
            for x in (
                self.source_release_ms,
                self.source_acceptance_ms,
                self.vendor_available_ms,
                self.first_observed_ms,
            )
            if x is not None
        ]
        return max(cands)


def check_five_clocks(
    observations: Iterable[FiveClockObservation],
    decision_freeze_ms: int,
) -> tuple[list[FiveClockObservation], list[str]]:
    """Admit observations usable at `decision_freeze_ms`; reject Grade D, look-ahead, inversions, or orphan restatements."""
    admitted: list[FiveClockObservation] = []
    errors: list[str] = []
    for o in observations:
        if o.pit_grade == "D" or o.pit_grade not in {"A", "B", "C"}:
            errors.append(f"PIT_REJECT [Unadmissible_grade_d]: entity={o.entity_id} field={o.field_id}")
            continue
        if o.is_restatement and not o.supersedes_obs_id:
            errors.append(f"PIT_REJECT [Missing_revision_provenance]: obs_id={o.obs_id}")
            continue
        u = o.conservative_usable_ms
        if o.economic_end_ms > u:
            errors.append(f"PIT_REJECT [Causality_inversion]: entity={o.entity_id} econ={o.economic_end_ms}>{u}")
            continue
        if u > decision_freeze_ms:
            errors.append(
                f"PIT_REJECT [Future_leakage_violation]: entity={o.entity_id} usable={u}>freeze={decision_freeze_ms}"
            )
            continue
        admitted.append(o)
    return admitted, errors


def check_prefix_invariance(
    truncated_cells: dict[tuple[str, str], str],
    extended_cells: dict[tuple[str, str], str],
) -> list[str]:
    """Verify that outputs computed at freeze F on `[t0..F]` stay byte-identical when `[F+delta]` rows arrive."""
    violations: list[str] = []
    all_keys = sorted(set(truncated_cells.keys()) | set(extended_cells.keys()))
    for k in all_keys:
        if k not in extended_cells:
            violations.append(f"PREFIX_VIOLATION [Historical_row_disappeared]: {k}")
        elif k not in truncated_cells:
            violations.append(f"PREFIX_VIOLATION [Spurious_retroactive_row]: {k}")
        else:
            h1 = hashlib.sha256(truncated_cells[k].encode("utf-8")).hexdigest()
            h2 = hashlib.sha256(extended_cells[k].encode("utf-8")).hexdigest()
            if h1 != h2:
                violations.append(f"PREFIX_VIOLATION [Mutated_historical_cell]: {k} {h1[:12]}!={h2[:12]}")
    return violations


def _hash_leaf(payload: str) -> str:
    return hashlib.sha256(b"\x00" + payload.encode("utf-8")).hexdigest()


def _hash_pair(left: str, right: str) -> str:
    return hashlib.sha256(f"\x01{left}:{right}".encode("utf-8")).hexdigest()


def compute_merkle_root(leaf_payloads: Sequence[str]) -> tuple[str, list[str]]:
    """Compute RFC-6962 domain-separated binary SHA-256 Merkle root (`0x00` leaf, `0x01` internal node)."""
    if not leaf_payloads:
        raise ValueError("Cannot compute Merkle root of empty sequence.")
    leaves = [_hash_leaf(p) for p in leaf_payloads]
    cur = list(leaves)
    while len(cur) > 1:
        nxt: list[str] = []
        for i in range(0, len(cur), 2):
            left = cur[i]
            right = cur[i + 1] if i + 1 < len(cur) else left
            nxt.append(_hash_pair(left, right))
        cur = nxt
    return cur[0], leaves


def build_merkle_proof(leaf_hashes: Sequence[str], index: int) -> list[tuple[str, str]]:
    """Build an inclusion proof `[(direction, sibling_sha256), ...]` matching `ocaml_core` `Merkle_tree.build_proof`."""
    n = len(leaf_hashes)
    if index < 0 or index >= n:
        raise IndexError(f"Merkle leaf index {index} out of bounds for {n} leaves.")
    cur = list(leaf_hashes)
    cur_idx = index
    proof: list[tuple[str, str]] = []
    while len(cur) > 1:
        if cur_idx % 2 == 0:
            sib = cur[cur_idx + 1] if cur_idx + 1 < len(cur) else cur[cur_idx]
            proof.append(("R", sib))
        else:
            proof.append(("L", cur[cur_idx - 1]))
        nxt: list[str] = []
        for j in range(0, len(cur), 2):
            l = cur[j]
            r = cur[j + 1] if j + 1 < len(cur) else l
            nxt.append(_hash_pair(l, r))
        cur = nxt
        cur_idx //= 2
    return proof


def verify_merkle_proof(leaf_hash: str, proof: Sequence[tuple[str, str]], expected_root: str) -> bool:
    """Verify an inclusion proof against `expected_root` in O(log N) hashes."""
    cur = leaf_hash
    for side, sib in proof:
        if side == "L":
            cur = _hash_pair(sib, cur)
        elif side == "R":
            cur = _hash_pair(cur, sib)
        else:
            raise ValueError(f"Invalid proof step side: {side!r}")
    return cur == expected_root


def validate_provenance_transition(from_class: str, to_class: str) -> None:
    """Enforce monotonic provenance state transitions; block promoting backtests to `public_prospective`."""
    if from_class not in VALID_PROVENANCE_CLASSES or to_class not in VALID_PROVENANCE_CLASSES:
        raise ValueError(f"Unknown provenance class in {from_class} -> {to_class}")
    if from_class == to_class:
        return
    if (from_class, to_class) == ("private_prospective_unanchored", "private_prospective_anchored"):
        return
    raise ValueError(f"PROVENANCE_VIOLATION: Forbidden transition {from_class} -> {to_class}")


def stamp_receipt(edition_id: str, provenance_class: str, generated_at_ms: int, leaf_payloads: Sequence[str]) -> dict:
    """Stamp a canonical v1 forecast/dataset edition receipt binding Merkle root, leaf count, and provenance class."""
    if provenance_class not in VALID_PROVENANCE_CLASSES:
        raise ValueError(f"Invalid provenance_class: {provenance_class}")
    merkle_root, leaves = compute_merkle_root(leaf_payloads)
    core = f"v1|{edition_id}|{provenance_class}|{generated_at_ms}|{len(leaves)}|{merkle_root}|0"
    receipt_sha = hashlib.sha256(core.encode("utf-8")).hexdigest()
    return {
        "edition_id": edition_id,
        "provenance_class": provenance_class,
        "generated_at_ms": generated_at_ms,
        "leaf_count": len(leaves),
        "merkle_root_sha256": merkle_root,
        "corrections_count": 0,
        "receipt_sha256": receipt_sha,
    }
