#!/usr/bin/env python3
"""Advisory rebase of PR #49's validated cache selection onto a real PR #53 test inventory.

Only selects execution; all ordinary Rails test definitions remain loaded.
No model fingerprints are rebased automatically, and no tests are deleted.
"""
import argparse
import hashlib
import json
import pathlib
import subprocess
import sys

CACHE_CHANGE = "app/services/distillator/cache_index_query.rb"
PR49_CORE_SIZE = 621


def run_git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], stderr=subprocess.PIPE).decode().strip()


def inventory(path):
    raw = json.loads(path.read_text())
    tests = raw["tests"]
    index = {x["id"]: x for x in tests}
    if not index or len(index) != len(tests):
        raise ValueError("Empty or duplicate runtime inventory")
    if any(not x.get("file", "").startswith("test/") for x in tests):
        raise ValueError("Unexpected test source path")
    return index


def changed_tests(candidate, base, head):
    paths = subprocess.check_output(["git", "-C", str(candidate), "diff", "--name-only", "-z",
                                     base, head, "--", "test"])
    result = set()
    for raw in paths.split(b"\0"):
        if not raw:
            continue
        path = raw.decode()
        if path.startswith("test/") and path.endswith("_test.rb"):
            result.add(path)
    return result


def reference_core(audit):
    source = audit / "docs/qa/hierarchical-clusters/ci-selection-model.json"
    model = json.loads(source.read_text())
    script_dir = audit / "script/qa"
    sys.path.insert(0, str(script_dir))
    from select_hierarchical_clusters import select
    plan = select(model, [CACHE_CHANGE], "leaf")
    ids = set(plan["test_ids"])
    if plan["full_pipeline"] or len(ids) != PR49_CORE_SIZE:
        raise ValueError("PR #49 cache leaf is no longer the verified 621-ID reference")
    return ids, hashlib.sha256(source.read_bytes()).hexdigest()


def construct(core, base_inventory, head_inventory, delta_files):
    baseline_ids, head_ids = set(base_inventory), set(head_inventory)
    new_ids = head_ids - baseline_ids
    updated_ids = {test_id for test_id, item in head_inventory.items()
                   if item["file"] in delta_files}
    survivors = core & head_ids
    selected = survivors | updated_ids | new_ids
    if not selected or not selected <= head_ids:
        raise ValueError("Empty or impossible rebased selection")
    return {
        "test_ids": sorted(selected),
        "reference_core_ids": sorted(core),
        "missing_reference_ids": sorted(core - head_ids),
        "new_runtime_ids": sorted(new_ids),
        "changed_test_file_ids": sorted(updated_ids),
        "changed_test_files": sorted(delta_files),
        "head_count": len(head_ids),
        "base_count": len(baseline_ids),
        "surviving_core_count": len(survivors),
        "selected_count": len(selected),
        "basis": "PR49 reviewed cache leaf + every changed-file and newly discovered runtime test; advisory only",
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--audit", type=pathlib.Path, required=True)
    p.add_argument("--candidate", type=pathlib.Path, required=True)
    p.add_argument("--base-sha", required=True)
    p.add_argument("--head-sha", required=True)
    p.add_argument("--base-inventory", type=pathlib.Path, required=True)
    p.add_argument("--head-inventory", type=pathlib.Path, required=True)
    p.add_argument("--out", type=pathlib.Path, required=True)
    args = p.parse_args()
    if run_git(args.candidate, "rev-parse", "HEAD") != args.head_sha:
        p.error("Candidate source does not match the expected PR #53 SHA")
    if run_git(args.candidate, "merge-base", args.base_sha, args.head_sha) != args.base_sha:
        p.error("PR #53 baseline is not an ancestor of candidate source")
    core, model_hash = reference_core(args.audit)
    base, head = inventory(args.base_inventory), inventory(args.head_inventory)
    changes = changed_tests(args.candidate, args.base_sha, args.head_sha)
    result = construct(core, base, head, changes)
    result.update(schema_version=1, status="ADVISORY_AWAITING_INDEPENDENT_VERIFICATION",
                  audit_model_sha256=model_hash, audit_reference="PR49 cache leaf, 621 IDs",
                  pr53_base_sha=args.base_sha, pr53_head_sha=args.head_sha)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    print("PR53 rebase preview:", result["surviving_core_count"], "old core;",
          len(result["new_runtime_ids"]), "new runtime IDs;",
          len(result["changed_test_files"]), "changed test files;",
          result["selected_count"], "selected.", flush=True)


if __name__ == "__main__":
    main()
