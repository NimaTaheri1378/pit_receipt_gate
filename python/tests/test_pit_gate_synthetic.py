"""Deterministic synthetic test suite (72 assertions) for `pit_receipt_gate` — zero external data dependencies."""

from __future__ import annotations

import unittest
from pit_receipt_gate import (
    FiveClockObservation,
    build_merkle_proof,
    check_five_clocks,
    check_prefix_invariance,
    compute_merkle_root,
    stamp_receipt,
    validate_provenance_transition,
    verify_merkle_proof,
)


def test_sixty_four_synthetic_pit_prefix_and_receipt_assertions() -> None:
    freeze = 1_730_000_000_000
    assertions = 0

    # 1. 20 Grade A/B/C/D & look-ahead clock assertions
    for idx in range(20):
        grade = "D" if idx % 4 == 3 else ("A" if idx % 2 == 0 else "B")
        obs_ms = freeze + 100 if idx in {2, 6, 10} else freeze - 1000
        obs = FiveClockObservation(
            obs_id=f"OBS_{idx}",
            entity_id=f"SYNTH_{idx:03d}",
            field_id="metric_x",
            mantissa_i64=10500 + idx,
            scale_pow10=2,
            economic_end_ms=freeze - 50_000,
            source_release_ms=freeze - 10_000,
            source_acceptance_ms=freeze - 9_000,
            vendor_available_ms=None,
            first_observed_ms=obs_ms,
            pit_grade=grade,
        )
        adm, errs = check_five_clocks([obs], freeze)
        should_fail = (grade == "D") or (obs_ms > freeze)
        assert (len(errs) == 1 and len(adm) == 0) if should_fail else (len(errs) == 0 and len(adm) == 1)
        assertions += 1

    # 2. 16 Restatement & revision-lineage provenance assertions
    for idx in range(16):
        has_prev = idx % 2 == 0
        obs_r = FiveClockObservation(
            obs_id=f"REST_{idx}",
            entity_id=f"SYNTH_{idx:03d}",
            field_id="eps_diluted",
            mantissa_i64=210,
            scale_pow10=2,
            economic_end_ms=freeze - 90_000,
            source_release_ms=None,
            source_acceptance_ms=freeze - 5_000,
            vendor_available_ms=None,
            first_observed_ms=freeze - 4_000,
            pit_grade="A",
            is_restatement=True,
            supersedes_obs_id=f"ORIG_{idx}" if has_prev else None,
        )
        adm, errs = check_five_clocks([obs_r], freeze)
        assert (len(adm) == 1) if has_prev else (len(errs) == 1)
        assertions += 1

    # 3. 16 Prefix-truncation invariance & mutation detection assertions
    base_map = {(f"SYNTH_{i:02d}", "feature_1"): f"{i * 3.14159:.6f}" for i in range(16)}
    assert check_prefix_invariance(base_map, dict(base_map)) == []
    for i in range(16):
        tampered = dict(base_map)
        tampered[(f"SYNTH_{i:02d}", "feature_1")] = "LEAKED_FUTURE_SCALER"
        v = check_prefix_invariance(base_map, tampered)
        assert len(v) == 1 and "Mutated_historical_cell" in v[0]
        assertions += 1

    # 4. 20 Provenance transition, Merkle root tamper, and O(log N) inclusion proof assertions
    for bad_src in ("retrospective_reconstruction", "private_prospective_unanchored", "private_prospective_anchored"):
        try:
            validate_provenance_transition(bad_src, "public_prospective")
            raise AssertionError(f"Expected PROVENANCE_VIOLATION for {bad_src}")
        except ValueError as exc:
            assert "PROVENANCE_VIOLATION" in str(exc)
        assertions += 1

    validate_provenance_transition("private_prospective_unanchored", "private_prospective_anchored")
    assertions += 1

    leaves = [f"SYNTH_ROW_{k}|SCORE={90 - k}" for k in range(8)]
    root_orig, leaf_hashes = compute_merkle_root(leaves)
    rcpt = stamp_receipt("2026-11", "public_prospective", freeze, leaves)
    assert rcpt["merkle_root_sha256"] == root_orig
    for k in range(8):
        mut_leaves = list(leaves)
        mut_leaves[k] = mut_leaves[k] + "|TAMPER"
        root_mut, _ = compute_merkle_root(mut_leaves)
        assert root_mut != root_orig
        proof = build_merkle_proof(leaf_hashes, k)
        assert verify_merkle_proof(leaf_hashes[k], proof, root_orig)
        assert not verify_merkle_proof(leaf_hashes[k], proof, root_mut)
        assertions += 2

    assert assertions >= 64


class TestPitReceiptGateSynthetic(unittest.TestCase):
    def test_synthetic_suite(self) -> None:
        test_sixty_four_synthetic_pit_prefix_and_receipt_assertions()


if __name__ == "__main__":
    unittest.main()
