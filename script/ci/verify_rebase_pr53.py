#!/usr/bin/env python3
"""Independent oracle for PR53 selection rebase: Git diff + runtime inventories + full Rails results.

Does not import or call the rebase planner or reuse its delta calculations.
"""
import argparse
import hashlib
import json
import pathlib
import subprocess
import sys


def obj(path):
    return json.loads(path.read_text())


def runtime(path):
    rows = obj(path)["tests"]
    ids = [x["id"] for x in rows]
    if not rows or len(ids) != len(set(ids)):
        raise ValueError("Missing or duplicated runtime tests: " + str(path))
    return {x["id"]: x for x in rows}


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], stderr=subprocess.PIPE).decode().strip()


def independently_derive_core(model):
    # Independently reconstruct the PR49 cache leaf, not by calling the planner.
    nodes = model["node_test_ids"]
    direct = set()
    for value in model["observed_file_tests"]["app/services/distillator/cache_index_query.rb"]:
        direct.add(model["inventory_ids"][value] if isinstance(value, int) else value)
    result = set(nodes["S29"]) | set(nodes["S28"]) | set(nodes["S23"])
    for ids in model["file_test_ids"].values():
        if direct.intersection(ids):
            result.update(ids)
    if len(result) != 621:
        raise ValueError("Independent PR49 reference does not contain 621 IDs")
    return result


def validate(plan, model, baseline, head, changed, selected, full, selected_exit, full_exit):
    problems = []
    core = independently_derive_core(model)
    expected_new = set(head) - set(baseline)
    expected_delta = {i for i, row in head.items() if row["file"] in changed}
    expected = (core & set(head)) | expected_delta | expected_new
    if set(plan["reference_core_ids"]) != core:
        problems.append("Planner reference disagrees with independent PR49 reconstruction")
    if set(plan["changed_test_files"]) != changed:
        problems.append("Planner changed-file list disagrees with independent Git diff")
    if set(plan["new_runtime_ids"]) != expected_new:
        problems.append("Planner missed or invented new test methods")
    if set(plan["changed_test_file_ids"]) != expected_delta:
        problems.append("Planner missed test methods in modified test files")
    if set(plan["test_ids"]) != expected:
        problems.append("Rebased test selection differs from independent union")
    if set(selected) != expected:
        problems.append("Selected run did not execute the independently expected tests")
    if set(full) != set(head):
        problems.append("Full suite did not execute all candidate runtime tests")
    if any(set(head[i]["file"] for i in expected_new) - changed for _ in [0]):
        problems.append("New runtime test unexpectedly outside the changed test files")
    common = selected.keys() & full.keys()
    outcomes = [i for i in common if selected[i]["outcome"] != full[i]["outcome"]]
    assertions = [i for i in common if selected[i]["assertions"] != full[i]["assertions"]]
    if outcomes:
        problems.append("Different outcomes between full and selected run")
    if assertions:
        problems.append("Different assertion counts between full and selected run")
    failed = lambda rows: {i for i, r in rows.items() if r["outcome"] in ("failure", "error")}
    missed = failed(full) - failed(selected)
    if missed:
        problems.append("Full-suite failures missed by the reduced run")
    if selected_exit or full_exit or failed(selected) or failed(full):
        problems.append("Control runs did not both pass")
    return {
        "status": "PASS_PR53_ADVISORY_REBASE" if not problems else "FAIL_REBASE_PROOF",
        "problems": problems,
        "reference_core_size": len(core),
        "base_runtime_count": len(baseline),
        "head_runtime_count": len(head),
        "new_runtime_count": len(expected_new),
        "new_runtime_ids": sorted(expected_new),
        "changed_test_files": sorted(changed),
        "changed_file_test_count": len(expected_delta),
        "independently_expected_selected_count": len(expected),
        "actual_selected_count": len(selected),
        "actual_full_count": len(full),
        "missing_old_reference_count": len(core - set(head)),
        "common_outcome_differences": sorted(outcomes),
        "common_assertion_differences": sorted(assertions),
        "missed_failures": sorted(missed),
        "selected_failures": sorted(failed(selected)),
        "full_failures": sorted(failed(full)),
        "result_scope": "Pinned PR53 head plus one separately reviewed Health UI fix; not general reduced-suite equivalence or approval of PR53 features",
    }


def markdown(result):
    lines = ["## PR #53 + isolated Health repair — independent regression-core rebase proof", "",
             "**Status: " + result["status"] + "**",
             "",
             f"Runtime IDs: baseline {result['base_runtime_count']}, corrected candidate {result['head_runtime_count']}; "
             f"new IDs: {result['new_runtime_count']}",
             f"Changed test files: {len(result['changed_test_files'])}; selected test count: "
             f"{result['actual_selected_count']}; independent expected count: "
             f"{result['independently_expected_selected_count']}; full count: {result['actual_full_count']}",
             f"Old 621-ID reference not present in PR53 checkout: {result['missing_old_reference_count']}",
             f"Missed full-suite failures: {len(result['missed_failures'])}; "
             f"outcome differences: {len(result['common_outcome_differences'])}; "
             f"assertion differences: {len(result['common_assertion_differences'])}."]
    if result["problems"]:
        lines += ["", "**Issues:**"] + ["- " + p for p in result["problems"]]
    lines += ["", "This trial is advisory. The unfiltered full Rails run remains authoritative.",
              "No application/test sources or selector baseline were merged or modified.", ""]
    return "\n".join(lines)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("candidate", "audit", "plan", "baseline-inventory", "head-inventory",
                "selected-results", "full-results", "output"):
        p.add_argument("--" + key, required=True, type=pathlib.Path)
    for key in ("base-sha", "head-sha"):
        p.add_argument("--" + key, required=True)
    args = p.parse_args()
    try:
        if git(args.candidate, "rev-parse", "HEAD") != args.head_sha:
            raise ValueError("Candidate checkout was changed since the test run")
        if git(args.candidate, "merge-base", args.base_sha, args.head_sha) != args.base_sha:
            raise ValueError("Non-ancestor PR53 baseline")
        plan = obj(args.plan)
        if plan["pr53_base_sha"] != args.base_sha or plan["pr53_head_sha"] != args.head_sha:
            raise ValueError("Plan was generated for a different PR53 source")
        model_path = args.audit / "docs/qa/hierarchical-clusters/ci-selection-model.json"
        model = obj(model_path)
        if plan["audit_model_sha256"] != hashlib.sha256(model_path.read_bytes()).hexdigest():
            raise ValueError("Planner model fingerprint does not match independent checker")
        changed = {p for p in git(args.candidate, "diff", "--name-only", args.base_sha,
                                   args.head_sha, "--", "test").splitlines()
                   if p.startswith("test/") and p.endswith("_test.rb")}
        baseline, head = runtime(args.baseline_inventory), runtime(args.head_inventory)
        selected, full = runtime(args.selected_results), runtime(args.full_results)
        report = validate(plan, model, baseline, head, changed, selected, full,
                          int((args.output.parent / "selected-exit.txt").read_text()),
                          int((args.output.parent / "full-exit.txt").read_text()))
        report.update(schema_version=1, pr53_base_sha=args.base_sha, pr53_head_sha=args.head_sha,
                      audit_model_sha256=plan["audit_model_sha256"])
        args.output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
        md = markdown(report)
        (args.output.parent / "verification.md").write_text(md)
        print(md, flush=True)
        return 0 if report["status"] == "PASS_PR53_ADVISORY_REBASE" else 1
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print("Independent PR53 verification could not establish equivalence: " + str(error), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
