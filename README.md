# `pit_receipt_gate`

**Bitemporal five-clock leakage linter, prefix-invariance verifier, and domain-separated SHA-256 Merkle receipts for longitudinal ML, financial filings, and AI agent benchmarks.**

[![CI](https://github.com/NimaTaheri1378/pit_receipt_gate/actions/workflows/ci.yml/badge.svg)](https://github.com/NimaTaheri1378/pit_receipt_gate/actions/workflows/ci.yml)
[![License: MIT OR Apache-2.0](https://img.shields.io/badge/license-MIT%20OR%20Apache--2.0-blue.svg)](LICENSE-MIT-APACHE)
[![OCaml 5.1+](https://img.shields.io/badge/OCaml-5.1%2B-EC6813.svg)](ocaml_core/dune-project)
[![Python 3.11+](https://img.shields.io/badge/Python-3.11%2B-3776AB.svg)](python/pyproject.toml)

- **Live Production Observatory (2,678 U.S. Equities):** https://farsight-preview.pages.dev/
- **Interactive 51-Trap Leakage Playground:** https://farsight-preview.pages.dev/omega_flagship_bundle/ctf_51trap_interactive_playground.html

---

## Why This Exists

When a model or AI agent evaluates historical corporate filings, macro releases, or clinical cohorts as of decision date $F$, standard pipelines almost always filter on a single date column (`period_end <= F`). In practice, that leaks future information through four quiet channels:

1. **Filing-acceptance lag:** Q3 ends on September 30 (`economic_end`), but the Form 10-Q is not accepted by SEC EDGAR until November 8 at 16:14 ET (`source_acceptance_at`).
2. **Silent restatement overwrites:** A Form 10-K/A filed eighteen months later overwrites historical earnings in commercial and open tables without preserving the original vintage or a `supersedes_obs_id` link.
3. **Unverified backfills (`Grade D`):** Vendor tables add surviving firms retroactively with synthetic historical timestamps.
4. **Full-sample normalization & backtest backdating:** Rolling scalers, imputers, or survival universes recomputed on `[t0 .. F + delta]` subtly mutate historical feature bytes at `F`, and retrospective backtests get presented as prospective outputs.

In an audit of **16 widely starred open-source financial ML repositories across 51 benchmark tasks**, **0 of 16** enforced SEC EDGAR filing-acceptance timestamps or prefix-truncation invariance. `pit_receipt_gate` is the small, zero-dependency gate built to catch these leaks deterministically before any training run or public forecast freeze.

---

## Architecture: Three Orthogonal Gates

```text
Raw Bitemporal Row
  ├─ economic_end_ms         (e.g., fiscal quarter end)
  ├─ source_release_ms       (press release / wire timestamp)
  ├─ source_acceptance_ms    (SEC EDGAR accession acceptance timestamp)
  ├─ vendor_available_ms     (feed ingestion timestamp)
  └─ first_observed_ms       (local immutable capture clock)
          │
          ▼  conservative_usable_ms = max(non-null arrival clocks)
  ┌──────────────────────────────────────────────────────────────────┐
  │ 1. Five-Clock Gate (`Pit_clocks` / `check-clocks`)              │
  │    • Static OCaml GADT `'g admissible_grade` blocks Grade D     │
  │    • Rejects usable_ms > decision_freeze_ms (look-ahead)        │
  │    • Rejects economic_end_ms > usable_ms (causality inversion)  │
  │    • Rejects is_restatement=true without supersedes_obs_id      │
  └──────────────────────────────────────────────────────────────────┘
          │
          ▼
  ┌──────────────────────────────────────────────────────────────────┐
  │ 2. Prefix-Invariance Gate (`Prefix_invariance` / `check-prefix`)│
  │    • Hashes canonical (entity_id, field_id) cells on [t0 .. F]  │
  │    • Verifies 0 historical bytes mutate when [F + Δ] arrives    │
  └──────────────────────────────────────────────────────────────────┘
          │
          ▼
  ┌──────────────────────────────────────────────────────────────────┐
  │ 3. Merkle Forecast Receipt (`Forecast_receipt` / `stamp-receipt`)│
  │    • RFC-6962 domain-separated SHA-256 tree (0x00 leaf / 0x01)  │
  │    • O(log N) inclusion proofs + RFC 3161 / OpenTimestamps hook │
  │    • 4-state automaton blocks promoting backtests to prospective│
  └──────────────────────────────────────────────────────────────────┘
```

### Repository Layout

| Path | Description |
|---|---|
| `ocaml_core/` | Reference OCaml 5.1+ kernel (`Base`, `Yojson`, `Digestif`, `Zarith`) using GADTs (`type _ admissible_grade`) so `Grade_D` records cannot inhabit `'grade Admitted_observation.t` at compile time. |
| `python/` | Zero-dependency Python 3.11+ package and `pit-gate` CLI implementing identical five-clock rules, prefix-invariance checks, and byte-identical SHA-256 Merkle receipts (optional `pyarrow` / `polars` extras). |
| `examples/` | Bundled synthetic CI fixtures demonstrating valid admission, future-leakage and Grade-D rejection, prefix invariance, and Merkle tamper detection (zero proprietary vendor data). |
| `funding.json` | Machine-readable [FLOSS/fund](https://floss.fund/) v1.0.0 open-source manifest. |

---

## 30-Second Quickstart (Python 3.11+, Zero External Dependencies)

```bash
# Optional editable install (exposes `pit-gate` CLI):
python -m pip install -e ./python

# Or run directly from source with zero dependencies:
PYTHONPATH=python python -m unittest discover -s python/tests -p "test_*.py" -v
```

### Run the 4 CLI Gates on Bundled Fixtures

```bash
# 1. Admit valid bitemporal observations at freeze timestamp 1730000000000:
$ PYTHONPATH=python python -m pit_receipt_gate.cli check-clocks \
    --input examples/clocks_valid.json --freeze-ms 1730000000000
PASS: 2 observations admitted.

# 2. Catch post-freeze look-ahead leakage and unverified Grade-D backfills (exits non-zero):
$ PYTHONPATH=python python -m pit_receipt_gate.cli check-clocks \
    --input examples/clocks_leak.json --freeze-ms 1730000000000
PIT_REJECT [Future_leakage_violation]: entity=SYNTH_003 usable=1731586400000>freeze=1730000000000
PIT_REJECT [Unadmissible_grade_d]: entity=SYNTH_004 field=unverified_backfill

# 3. Verify zero-byte causal prefix-truncation invariance:
$ PYTHONPATH=python python -m pit_receipt_gate.cli check-prefix \
    --truncated examples/prefix_truncated.json --extended examples/prefix_extended.json
PASS: 100% prefix-invariant.

# 4. Verify a stamped SHA-256 Merkle receipt (and catch 1-cell tampering):
$ PYTHONPATH=python python -m pit_receipt_gate.cli verify-receipt \
    --receipt examples/receipt_2026_11.json --leaves-json examples/leaves.json
PASS: Merkle root and receipt digest verified.

$ PYTHONPATH=python python -m pit_receipt_gate.cli verify-receipt \
    --receipt examples/receipt_2026_11.json --leaves-json examples/leaves_tampered.json
FAIL: Merkle root tampering detected!
```

---

## OCaml 5 Reference Kernel (`ocaml_core/`)

In `ocaml_core/lib/pit_clocks.ml`, data-quality grades are encoded at the type level using a Generalized Algebraic Data Type (GADT):

```ocaml
type grade_a
type grade_b
type grade_c
type grade_d (* uninhabited in admissible_grade *)

type _ admissible_grade =
  | Grade_A_captured_accession : grade_a admissible_grade
  | Grade_B_verified_vintage : grade_b admissible_grade
  | Grade_C_documented_lag_rule : grade_c admissible_grade
```

Because `grade_d` has no constructor in `admissible_grade`, no downstream feature builder or receipt stamper accepting `'g Admitted_observation.t` can ever receive an unverified backfill without passing an explicit dynamic rejection boundary (`admit_dynamic`).

```bash
cd ocaml_core
opam install . --deps-only
dune runtest
dune exec pit-gate-ocaml -- self-check
```

---

## Python API Example (Merkle Receipts & $O(\log N)$ Inclusion Proofs)

```python
from pit_receipt_gate import (
    build_merkle_proof,
    compute_merkle_root,
    stamp_receipt,
    verify_merkle_proof,
)

leaves = [
    "ENT_001|2026-11|q10=-0.142|q50=+0.031|q90=+0.198",
    "ENT_002|2026-11|q10=-0.089|q50=+0.018|q90=+0.114",
    "ENT_003|2026-11|q10=-0.215|q50=-0.012|q90=+0.164",
]

receipt = stamp_receipt(
    edition_id="2026-11",
    provenance_class="public_prospective",
    generated_at_ms=1732752000000,
    leaf_payloads=leaves,
)

root, leaf_hashes = compute_merkle_root(leaves)
proof_for_ent2 = build_merkle_proof(leaf_hashes, index=1)
assert verify_merkle_proof(leaf_hashes[1], proof_for_ent2, receipt["merkle_root_sha256"])
```

---

## Production Snapshot Manifest (Edition `2026-11`, 2,678 U.S. Equities)

Public SHA-256 commitments sealing the November 27, 2026 production snapshot on [FarSight Equity Research](https://farsight-preview.pages.dev/):

```text
merkle_root_2678_stocks_sha256    : b4120d06dcfd8b74a7e365eadf2286202e177ac77fab69eabf9cd35b843067d8
canonical_receipt_sha256          : 8658422553f3b4b75018183709aba4604c30e2d1deb7fb72c1629b6160ed231d
live_45_portfolio_holdings_sha256 : e6a66cd22d36a9857f55967642d05c554c267525c8ca703a167a0df2d4ba9420
bundle_sha256                     : 1e238469bce54dff77e9f420935ed075409ccb05a59e7dc1f1f61396010fa34c
```

---

## Citation & Contact

Maintained by **Nima Taheri Hosseinkhani** (Rutgers Business School · `Nt612@rutgers.edu`).  
Dual-licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE) at your option.
