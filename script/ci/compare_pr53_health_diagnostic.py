#!/usr/bin/env python3
"""Compare isolated PR53 base/head outcomes for the full-only Health regression.

Diagnostic only: never turns a missing full-suite detection into success.
"""
import argparse
import json
from pathlib import Path
import sys

EXPECTED = "HealthControllerTest#test_detail_Health_page_has_no_self-navigation_or_duplicated_Statement_drill-down"


def observe(path, exit_path):
    data = json.loads(path.read_text())
    rows = data["tests"]
    if len(rows) != 1 or rows[0].get("id") != EXPECTED:
        raise ValueError(f"Expected exactly the targeted Health test in {path}")
    row = rows[0]
    status = row.get("outcome")
    if status not in ("pass", "failure", "error", "skip"):
        raise ValueError("Unsupported test outcome")
    exit_code = int(exit_path.read_text().strip())
    if exit_code not in (0, 1):
        raise ValueError("Unexpected guarded test runner exit")
    if (status in ("failure", "error")) != (exit_code != 0):
        raise ValueError("Test result and runner exit status disagree")
    return {"test_id": EXPECTED, "outcome": status, "assertions": row.get("assertions"),
            "failure_classes": row.get("failure_classes", []), "exit_code": exit_code}


def compare(baseline, head):
    if baseline["outcome"] == "pass" and head["outcome"] == "pass":
        conclusion = "FOCUSED_TEST_PASSES_BOTH_ORDER_OR_INTERACTION_NOT_EXCLUDED"
    elif baseline["outcome"] in ("failure", "error") and head["outcome"] in ("failure", "error"):
        conclusion = "FOCUSED_FAILURE_PRESENT_ON_BOTH_BASE_AND_HEAD"
    elif baseline["outcome"] == "pass" and head["outcome"] in ("failure", "error"):
        conclusion = "FOCUSED_FAILURE_CANDIDATE_ONLY"
    elif baseline["outcome"] in ("failure", "error") and head["outcome"] == "pass":
        conclusion = "FOCUSED_FAILURE_BASELINE_ONLY"
    else:
        conclusion = "FOCUSED_COMPARISON_INCONCLUSIVE"
    return {"schema_version": 1, "status": "DIAGNOSTIC_ONLY",
            "conclusion": conclusion,
            "baseline": baseline, "head": head,
            "limitation": "Single isolated test cannot establish full-suite order sensitivity or source-level causation; full-suite rebase verdict remains independent"}


def markdown(report):
    return ("\n".join([
        "## PR53 base vs head — focused Health test",
        "",
        f"Baseline: **{report['baseline']['outcome']}**; "
        f"PR53 head: **{report['head']['outcome']}**.",
        f"Classification: {report['conclusion']}",
        "",
        "This is diagnostic evidence, not an override of the full-suite failure "
        "or a claim of regression-selection equivalence.",
        "",
    ]))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for flag in ("baseline", "head", "baseline-exit", "head-exit", "output", "summary"):
        p.add_argument("--" + flag, type=Path, required=True)
    a = p.parse_args()
    try:
        report = compare(observe(a.baseline, a.baseline_exit),
                         observe(a.head, a.head_exit))
        a.output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
        a.summary.write_text(markdown(report))
        print(markdown(report))
        return 0
    except (OSError, ValueError, TypeError, KeyError, json.JSONDecodeError) as e:
        print("Cannot classify focused Health test: " + str(e), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
