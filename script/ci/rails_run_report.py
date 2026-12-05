#!/usr/bin/env python3
"""Summarize one Rails CI run; preserve provenance and a cheap test-file inventory.

No database access, test selection, remote calls, or baseline mutation.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

COUNTS = re.compile(r"(?m)^\s*(\d+) runs, (\d+) assertions, (\d+) failures, (\d+) errors, (\d+) skips\s*$")
DURATION = re.compile(r"(?m)^\s*Finished in (\d+(?:\.\d+)?)s(?:,|\.)")
COVERAGE = re.compile(r"(?m)^\s*(Line|Branch) Coverage: (\d+(?:\.\d+)?)% \((\d+)\s*/\s*(\d+)\)\s*$")


def git(repo, *args):
    return subprocess.check_output(["git", "-C", str(repo), *args], stderr=subprocess.PIPE).decode().strip()


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def test_inventory(repo):
    tracked = subprocess.check_output(["git", "-C", str(repo), "ls-files", "-z", "--", "test"], stderr=subprocess.PIPE)
    files = {}
    for raw in tracked.split(b"\x00"):
        if not raw:
            continue
        name = raw.decode("utf-8", errors="strict")
        if not name.endswith("_test.rb"):
            continue
        p = repo / name
        if not p.is_file():
            raise ValueError(f"Tracked test file missing from checkout: {name}")
        files[name] = sha256(p)
    return dict(sorted(files.items()))


def parse_log(log):
    summaries = list(COUNTS.finditer(log))
    counts = dict(zip(("runs", "assertions", "failures", "errors", "skips"),
                      (int(x) for x in summaries[-1].groups()))) if summaries else None
    durations = DURATION.findall(log)
    coverages = {}
    for kind, percent, covered, total in COVERAGE.findall(log):
        coverages[kind.lower()] = {"percent": float(percent), "covered": int(covered), "total": int(total)}
    return counts, float(durations[-1]) if durations else None, coverages


def compare(previous, current):
    if previous.get("schema_version") != 1 or not isinstance(previous.get("test_files"), dict):
        raise ValueError("Prior report is not a schema_version=1 test inventory")
    before, after = previous["test_files"], current["test_files"]
    if not all(isinstance(k, str) and re.fullmatch(r"[a-f0-9]{64}", v or "") for k, v in before.items()):
        raise ValueError("Prior report has invalid test file hashes")
    return {"added": sorted(after.keys() - before.keys()),
            "removed": sorted(before.keys() - after.keys()),
            "modified": sorted(k for k in before.keys() & after.keys() if before[k] != after[k])}


def report_markdown(report):
    counts, coverage, delta = report["counts"], report["coverage"], report.get("test_file_delta")
    result = ["## Rails regression · " + report["status"].upper(), "",
              f"Source: \`{report['source_sha'][:12]}\` · Trigger: \`{report['trigger_ref']}\` · Runner exit: \`{report['runner_exit_code']}\`"]
    if counts:
        result += [f"Tests: **{counts['runs']}** · Assertions: {counts['assertions']} · "
                   f"Failures: **{counts['failures']}** · Errors: **{counts['errors']}** · Skips: {counts['skips']}"]
    else:
        result += ["No completed Rails test summary was found in the log."]
    if report["duration_seconds"] is not None:
        result += [f"Rails duration: {report['duration_seconds']:.1f} s (excludes CI setup)"]
    if coverage:
        result += ["Coverage: " + " · ".join(f"{kind} {item['percent']:.2f}% ({item['covered']}/{item['total']})"
                                             for kind, item in sorted(coverage.items()))]
    result += [f"Tracked test files: **{len(report['test_files'])}** (SHA-256 inventory only; not a selection model)"]
    if delta is None:
        result += ["Inventory comparison: unavailable (no previous report supplied)."]
    else:
        result += [f"Test-file changes since supplied baseline: +{len(delta['added'])} added / "
                   f"~{len(delta['modified'])} modified / -{len(delta['removed'])} removed"]
        for label in ("added", "modified", "removed"):
            if delta[label]:
                paths = ", ".join(f"\`{p}\`" for p in delta[label][:5])
                result += [f"{label.title()}: {paths}" + (f" (+{len(delta[label]) - 5} more)" if len(delta[label]) > 5 else "")]
    if report["problems"]:
        result += ["Warnings: " + "; ".join(report["problems"])]
    result += ["", "The full suite remains authoritative. No tests were selected, excluded or rebaselined by this report.", ""]
    return "\n".join(result)


def generate(repo, ci_dir, previous=None):
    source = git(repo, "rev-parse", "HEAD")
    committed = (ci_dir / "source-commit.txt").read_text().strip()
    log_path, exit_path = ci_dir / "full-rails.log", ci_dir / "exit-code.txt"
    if not log_path.is_file() or not exit_path.is_file():
        raise ValueError("Missing full-rails.log or exit-code.txt; Rails run did not produce both receipts")
    if source != committed:
        raise ValueError(f"Source SHA mismatch: checked out {source}, recorded {committed}")
    try:
        exit_code = int(exit_path.read_text().strip())
    except ValueError as e:
        raise ValueError("Invalid Rails exit-code receipt") from e
    if exit_code < 0 or exit_code > 255:
        raise ValueError("Rails exit code outside 0..255")
    log = log_path.read_text(encoding="utf-8", errors="replace")
    counts, duration, coverage = parse_log(log)
    problems = []
    if not counts:
        problems.append("Rails test summary missing")
    if duration is None:
        problems.append("Rails runtime missing")
    if not {"line", "branch"}.issubset(coverage):
        problems.append("line or branch coverage missing")
    if counts and exit_code == 0 and (counts["failures"] or counts["errors"]):
        problems.append("Rails runner exited 0 despite reported failures/errors")
    if problems:
        status = "incomplete" if not counts else "failed"
    elif exit_code != 0 or counts["failures"] or counts["errors"]:
        status = "failed"
    else:
        status = "passed"
    trigger_file = ci_dir / "manual-trigger-ref.txt"
    report = {"schema_version": 1, "status": status, "source_sha": source,
              "trigger_ref": trigger_file.read_text().strip() if trigger_file.exists() else "unknown",
              "runner_exit_code": exit_code, "log_sha256": sha256(log_path),
              "counts": counts, "duration_seconds": duration, "coverage": coverage,
              "test_files": test_inventory(repo), "problems": problems}
    if previous is not None:
        report["comparison_source_sha"] = previous.get("source_sha")
        report["test_file_delta"] = compare(previous, report)
    return report


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd())
    parser.add_argument("--ci-dir", type=Path, default=Path("tmp/ci"))
    parser.add_argument("--previous", type=Path, help="Optional prior report.json; comparison only")
    parser.add_argument("--github-summary", type=Path, help="Append report to GitHub Actions step summary")
    args = parser.parse_args(argv)
    try:
        previous = json.loads(args.previous.read_text()) if args.previous else None
        result = generate(args.repo.resolve(), args.ci_dir, previous)
        args.ci_dir.mkdir(parents=True, exist_ok=True)
        (args.ci_dir / "report.json").write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
        markdown = report_markdown(result)
        (args.ci_dir / "report.md").write_text(markdown)
        if args.github_summary:
            with args.github_summary.open("a") as f:
                f.write(markdown)
        print(markdown)
        return 0 if result["status"] == "passed" else 1
    except (ValueError, OSError, subprocess.CalledProcessError, json.JSONDecodeError) as exc:
        print(f"Cannot create trustworthy Rails report: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
