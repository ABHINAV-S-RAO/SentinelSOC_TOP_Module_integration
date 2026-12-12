#!/usr/bin/env python3
"""Triage Ibex UVM regression logs, summarize failures, and write cov_flow/exclude.txt.

Usage (from dv/uvm/core_ibex):
  python3 cov_flow/triage_regression.py out_s1 [out_s2 ...]
"""

import argparse
import collections
import pathlib
import re
import sys
from typing import Optional, Tuple


PASSED_KEY_RE = re.compile(r"^passed:\s*(.+?)\s*$")
FAILURE_MODE_RE = re.compile(r"^failure_mode:\s*(.+?)\s*$")


def inspect_rtl_log(log_path: pathlib.Path) -> Tuple[bool, str, str]:
    """Check rtl_sim.log using the same rules as ibex_log_to_trace_csv.py."""
    if not log_path.is_file():
        return False, "MISSING_RTL_LOG", f"Missing {log_path}"

    passed = False
    failed = False
    test_result_seen = False
    first_err = ""

    with log_path.open("r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if (
                ("UVM_ERROR" in line or "UVM_FATAL" in line or "Error" in line)
                and not test_result_seen
            ):
                if not first_err:
                    first_err = line.strip()
                failed = True
            if "RISC-V UVM TEST PASSED" in line:
                test_result_seen = True
                passed = True
            if "RISC-V UVM TEST FAILED" in line:
                test_result_seen = True
                failed = True
                if not first_err:
                    first_err = line.strip()
                break

    if failed:
        if "TIMEOUT" in first_err.upper():
            return False, "TIMEOUT", first_err
        if "UVM_FATAL" in first_err:
            return False, "UVM_FATAL", first_err
        if "UVM_ERROR" in first_err:
            return False, "UVM_ERROR", first_err
        return False, "LOG_ERROR", first_err or "Saw Error / TEST FAILED"

    if passed:
        return True, "PASS", ""

    return False, "NO_RESULT_IN_LOG", "Simulation did not reach RISC-V UVM TEST PASSED"


def inspect_trr_yaml(trr_path: pathlib.Path) -> Optional[Tuple[bool, str]]:
    """Parse trr.yaml if present. Returns (passed, failure_mode) or None."""
    if not trr_path.is_file():
        return None
    passed_val = None
    failure_mode = ""
    with trr_path.open("r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            m_pass = PASSED_KEY_RE.match(line)
            if m_pass:
                passed_val = m_pass.group(1).strip()
            m_mode = FAILURE_MODE_RE.match(line)
            if m_mode:
                failure_mode = m_mode.group(1).strip()
    if passed_val == "True":
        return True, "PASS"
    return False, (failure_mode or "TRR_FAILED")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Triage Ibex UVM test directories and generate cov_flow/exclude.txt"
    )
    parser.add_argument(
        "out_dirs",
        nargs="+",
        help="Regression output directories (e.g. out_s1 out_s2)",
    )
    parser.add_argument(
        "--exclude-out",
        default="cov_flow/exclude.txt",
        help="Output exclude list path for merge_cov.csh (default: cov_flow/exclude.txt)",
    )
    parser.add_argument(
        "--summary-out",
        default="cov_flow/triage_summary.txt",
        help="Output human-readable summary path (default: cov_flow/triage_summary.txt)",
    )
    args = parser.parse_args()

    passing = []
    failing = []
    reason_counts = collections.Counter()

    for out_dir_str in args.out_dirs:
        out_dir = pathlib.Path(out_dir_str).resolve()
        tests_dir = out_dir / "run" / "tests"
        if not tests_dir.is_dir():
            print(f"WARNING: {tests_dir} does not exist, skipping.", file=sys.stderr)
            continue

        for test_dir in sorted(tests_dir.iterdir()):
            if not test_dir.is_dir():
                continue

            rtl_log = test_dir / "rtl_sim.log"
            trr_yaml = test_dir / "trr.yaml"

            log_ok, log_reason, err_line = inspect_rtl_log(rtl_log)
            trr_info = inspect_trr_yaml(trr_yaml)

            # Pass only if rtl_sim.log passed (and trr.yaml, if present, also says True)
            is_pass = log_ok and (trr_info is None or trr_info[0])
            if is_pass:
                passing.append(test_dir)
            else:
                reason = log_reason
                if log_ok and trr_info is not None and not trr_info[0]:
                    reason = trr_info[1]
                reason_counts[reason] += 1
                failing.append((test_dir, reason, err_line))

    total = len(passing) + len(failing)
    if total == 0:
        print("ERROR: No test directories found under <out_dir>/run/tests/.", file=sys.stderr)
        return 1

    exclude_path = pathlib.Path(args.exclude_out)
    exclude_path.parent.mkdir(parents=True, exist_ok=True)
    if failing:
        with exclude_path.open("w", encoding="utf-8") as fh:
            for test_dir, _, _ in failing:
                # Trailing slash prevents prefix collision (e.g. test.1 vs test.10)
                fh.write(f"{test_dir}/\n")
    else:
        if exclude_path.exists():
            exclude_path.unlink()

    summary_lines = [
        f"Total tests scanned : {total}",
        f"Passing tests       : {len(passing)}",
        f"Failing tests       : {len(failing)}",
        "",
        "Failure breakdown:",
    ]
    if not failing:
        summary_lines.append("  (none)")
    else:
        for reason, count in reason_counts.most_common():
            summary_lines.append(f"  {reason:<20s} : {count}")
        summary_lines.append("")
        summary_lines.append("Failing tests (test_dir | reason | first error line):")
        for test_dir, reason, err_line in failing:
            summary_lines.append(f"  {test_dir} | {reason} | {err_line}")

    summary_path = pathlib.Path(args.summary_out)
    summary_path.parent.mkdir(parents=True, exist_ok=True)
    summary_path.write_text("\n".join(summary_lines) + "\n", encoding="utf-8")

    # Print concise terminal output
    print(f"Total: {total} | PASS: {len(passing)} | FAIL: {len(failing)}")
    if failing:
        print("\nFailure breakdown:")
        for reason, count in reason_counts.most_common():
            print(f"  {reason:<20s} : {count}")
        print("\nFirst 15 failing tests:")
        for test_dir, reason, err_line in failing[:15]:
            print(f"  [{reason}] {test_dir.name}: {err_line[:120]}")
        print(f"\nWrote {len(failing)} exclusions to {exclude_path}")
    else:
        print(f"\nAll tests passed! Removed {exclude_path} if present.")
    print(f"Full list written to {summary_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
