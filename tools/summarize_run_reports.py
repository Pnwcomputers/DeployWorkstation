#!/usr/bin/env python3
"""Summarize local DeployWorkstation run reports without exposing report details."""

import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import sys
from uuid import UUID

MAX_BYTES = 8 * 1024 * 1024
EXIT_BY_STATUS = {"SUCCESS": 0, "WARNING": 2, "FAILED": 1}


def unique_object(pairs):
    """Reject ambiguous JSON rather than silently taking the last value."""
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result


def reject_constant(_value):
    raise ValueError("nonstandard JSON constant")


def read_report(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError("not a regular file")
    with path.open("rb") as stream:
        data = stream.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise ValueError("report too large")
    report = json.loads(
        data.decode("utf-8-sig"), object_pairs_hook=unique_object,
        parse_constant=reject_constant,
    )
    if type(report) is not dict or type(report.get("SchemaVersion")) is not int:
        raise ValueError("missing schema version")
    if report["SchemaVersion"] != 1:
        raise ValueError("unsupported schema")
    raw_id = report.get("RunId")
    if not isinstance(raw_id, str):
        raise ValueError("missing run ID")
    run_id = str(UUID(raw_id))
    if raw_id.lower() != run_id or path.name.lower() != f"deployworkstation-{run_id}.json":
        raise ValueError("run ID does not match filename")
    status, mode = report.get("OverallStatus"), report.get("Mode")
    if not isinstance(status, str) or status not in EXIT_BY_STATUS:
        raise ValueError("invalid overall status")
    if mode not in ("DEPLOY", "UPDATE"):
        raise ValueError("invalid mode")
    exit_code, reboot = report.get("ExitCode"), report.get("RebootNeeded")
    if type(exit_code) is not int or exit_code != EXIT_BY_STATUS[status] or type(reboot) is not bool:
        raise ValueError("invalid exit or reboot field")
    results, fatal = report.get("Results"), report.get("FatalError")
    if type(results) is not list or type(fatal) is not str or any(
        type(row) is not dict or any(type(row.get(k)) is not str for k in ("Section", "Item", "Status", "Detail"))
        for row in results
    ):
        raise ValueError("incomplete result fields")
    # Content comparison is insensitive to whitespace, object order and UTF-8 BOM.
    canonical = json.dumps(report, sort_keys=True, separators=(",", ":"), allow_nan=False)
    return run_id, sha256(canonical.encode("ascii")).digest(), (status, mode, reboot)


def summarize(directories):
    runs, conflicts, copies = {}, set(), Counter()
    counts = Counter()
    for directory in directories:
        try:
            paths = list(directory.iterdir())
        except OSError:
            counts["unreadable_directories"] += 1
            continue
        for path in paths:
            name = path.name.lower()
            if not (name.startswith("deployworkstation-") and name.endswith(".json")):
                continue
            counts["candidate_files"] += 1
            try:
                run_id, digest, fields = read_report(path)
            except (OSError, ValueError, RecursionError):
                counts["invalid_files"] += 1
                continue
            copies[run_id] += 1
            if run_id in conflicts:
                continue
            if run_id in runs and runs[run_id][0] != digest:
                conflicts.add(run_id)
                del runs[run_id]
            elif run_id not in runs:
                runs[run_id] = (digest, fields)
    outcomes = Counter(fields[0] for _, fields in runs.values())
    modes = Counter(fields[1] for _, fields in runs.values())
    partial = bool(counts["invalid_files"] or counts["unreadable_directories"] or conflicts)
    return {
        "rollup_schema_version": 1,
        "state": "partial" if partial else "complete" if runs else "empty",
        "valid_runs": len(runs),
        "outcomes": {key: outcomes[key] for key in EXIT_BY_STATUS},
        "modes": {key: modes[key] for key in ("DEPLOY", "UPDATE")},
        "reboot_needed": sum(fields[2] for _, fields in runs.values()),
        "coverage": {
            **{key: counts[key] for key in (
                "candidate_files", "invalid_files", "unreadable_directories"
            )},
            "duplicate_copies": sum(copies[key] - 1 for key in runs),
            "conflicting_run_ids": len(conflicts),
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="+", help="local directory of structured JSON reports")
    args = parser.parse_args()
    summary = summarize(args.directory)
    print(json.dumps(summary, indent=2))
    return {"complete": 0, "empty": 1, "partial": 2}[summary["state"]]


if __name__ == "__main__":
    sys.exit(main())
