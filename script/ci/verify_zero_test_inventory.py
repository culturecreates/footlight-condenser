#!/usr/bin/env python3
"""Fail-closed validator for intentionally zero-test Minitest inventory discovery."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

ZERO_RUN = re.compile(r"(?m)^0 runs, 0 assertions, 0 failures, 0 errors, 0 skips\s*$")
ANY_RUN = re.compile(r"(?m)^\d+ runs, \d+ assertions, \d+ failures, \d+ errors, \d+ skips\s*$")

def verify(root, inventory_path, log_path, exit_code):
    if exit_code not in (0, 1):
        raise ValueError(f"Unexpected inventory runner exit code {exit_code}")
    if not inventory_path.is_file() or not log_path.is_file():
        raise ValueError("Missing inventory or execution log")
    log = log_path.read_text(encoding="utf-8", errors="replace")
    summaries = ANY_RUN.findall(log)
    if len(summaries) != 1 or not ZERO_RUN.fullmatch(summaries[0]):
        raise ValueError("Minitest did not finish exactly one clean zero-test discovery")
    if "# Running:" not in log or "Finished in " not in log:
        raise ValueError("No complete Minitest execution receipt")
    if re.search(r"(?im)^(?:error|fatal|traceback|\d+\) (?:error|failure)):|^rake aborted!", log):
        raise ValueError("Discovery output contains a failure indicator")
    result = json.loads(inventory_path.read_text())
    if result.get("schema_version") != 1 or result.get("collection") != "runtime_discovery_without_execution":
        raise ValueError("Wrong inventory schema or collection type")
    rows = result.get("tests")
    if not isinstance(rows, list) or len(rows) == 0:
        raise ValueError("Empty or malformed test inventory")
    ids = set()
    for row in rows:
        test_id, path = row.get("id"), row.get("file")
        if not isinstance(test_id, str) or "#" not in test_id or test_id in ids:
            raise ValueError("Invalid or duplicate Minitest runtime ID")
        ids.add(test_id)
        if not isinstance(path, str) or not path.startswith("test/"):
            raise ValueError(f"Unexpected test source for {test_id}")
        full = (root / path).resolve()
        if not full.is_relative_to(root.resolve()) or not full.is_file():
            raise ValueError(f"Test source escapes checkout or is missing: {path}")
        expected = row.get("source_sha256")
        if expected != hashlib.sha256(full.read_bytes()).hexdigest():
            raise ValueError(f"Inventory source hash differs from current file: {path}")
    return {"status": "VERIFIED_ZERO_TEST_DISCOVERY", "tests_discovered": len(ids),
            "runner_exit_code": exit_code, "inventory_sha256": hashlib.sha256(inventory_path.read_bytes()).hexdigest(),
            "log_sha256": hashlib.sha256(log_path.read_bytes()).hexdigest()}

def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--root", required=True, type=Path)
    p.add_argument("--inventory", required=True, type=Path)
    p.add_argument("--log", required=True, type=Path)
    p.add_argument("--exit-code", required=True, type=int)
    p.add_argument("--receipt", required=True, type=Path)
    args = p.parse_args(argv)
    try:
        data = verify(args.root, args.inventory, args.log, args.exit_code)
        args.receipt.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
        print(f"Validated {data['tests_discovered']} runtime test IDs with zero test executions; "
              f"recorded runner exit {args.exit_code}.", flush=True)
        return 0
    except (OSError, ValueError, TypeError, KeyError, json.JSONDecodeError) as exc:
        print(f"Inventory discovery cannot be trusted: {exc}", file=sys.stderr)
        return 1

if __name__ == "__main__":
    raise SystemExit(main())
