"""CLI Entrypoint: `pit-gate check-clocks | check-prefix | stamp-receipt | verify-receipt`."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys
from pit_receipt_gate import (
    FiveClockObservation,
    check_five_clocks,
    check_prefix_invariance,
    stamp_receipt,
)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="pit-gate", description="Point-in-time filtration & Merkle receipt verifier")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_clk = sub.add_parser("check-clocks", help="Validate 5-clock admissibility at a decision freeze timestamp")
    p_clk.add_argument("--input", type=Path, required=True)
    p_clk.add_argument("--freeze-ms", type=int, required=True)

    p_pre = sub.add_parser("check-prefix", help="Verify zero-byte mutation of historical cells when future rows arrive")
    p_pre.add_argument("--truncated", type=Path, required=True)
    p_pre.add_argument("--extended", type=Path, required=True)

    p_st = sub.add_parser("stamp-receipt", help="Compute domain-separated SHA-256 Merkle root and canonical receipt")
    p_st.add_argument("--edition-id", required=True)
    p_st.add_argument("--provenance", default="public_prospective")
    p_st.add_argument("--generated-ms", type=int, required=True)
    p_st.add_argument("--leaves-json", type=Path, required=True)
    p_st.add_argument("--output", type=Path, required=True)

    p_ver = sub.add_parser("verify-receipt", help="Verify leaf payloads against a stamped Merkle receipt")
    p_ver.add_argument("--receipt", type=Path, required=True)
    p_ver.add_argument("--leaves-json", type=Path, required=True)

    args = parser.parse_args(argv)
    if args.cmd == "check-clocks":
        raw = json.loads(args.input.read_text(encoding="utf-8"))
        obs = [FiveClockObservation(**r) for r in raw]
        _, errs = check_five_clocks(obs, args.freeze_ms)
        if errs:
            print("\n".join(errs), file=sys.stderr)
            return 2
        print(f"PASS: {len(obs)} observations admitted.")
        return 0

    if args.cmd == "check-prefix":
        t_map = {tuple(k.split(":", 1)): v for k, v in json.loads(args.truncated.read_text(encoding="utf-8")).items()}
        e_map = {tuple(k.split(":", 1)): v for k, v in json.loads(args.extended.read_text(encoding="utf-8")).items()}
        errs = check_prefix_invariance(t_map, e_map)
        if errs:
            print("\n".join(errs), file=sys.stderr)
            return 2
        print("PASS: 100% prefix-invariant.")
        return 0

    if args.cmd == "stamp-receipt":
        leaves = json.loads(args.leaves_json.read_text(encoding="utf-8"))
        rcpt = stamp_receipt(args.edition_id, args.provenance, args.generated_ms, leaves)
        args.output.write_text(json.dumps(rcpt, indent=2, sort_keys=True), encoding="utf-8")
        print(rcpt["receipt_sha256"])
        return 0

    if args.cmd == "verify-receipt":
        rcpt = json.loads(args.receipt.read_text(encoding="utf-8"))
        leaves = json.loads(args.leaves_json.read_text(encoding="utf-8"))
        expected = stamp_receipt(rcpt["edition_id"], rcpt["provenance_class"], rcpt["generated_at_ms"], leaves)
        if expected["merkle_root_sha256"] != rcpt["merkle_root_sha256"]:
            print("FAIL: Merkle root tampering detected!", file=sys.stderr)
            return 2
        if expected["receipt_sha256"] != rcpt["receipt_sha256"]:
            print("FAIL: Receipt envelope digest mismatch!", file=sys.stderr)
            return 2
        print("PASS: Merkle root and receipt digest verified.")
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
