"""Fail closed on missing diagnostic evidence; do not reclassify RFC outcomes."""
import collections
import json
import pathlib
import sys


def main(root):
    summary = {}
    for mode in ("raw", "adapted"):
        path = root / mode
        rows = json.loads((path / "rfc-results.json").read_text())
        trace = json.loads((path / "rfc-http-trace.json").read_text())
        events = json.loads((path / "fixture-events.json").read_text())
        log = (path / "rfc-host.log").read_text()
        if not rows or not trace or len({row["id"] for row in rows}) != len(rows):
            raise ValueError(f"{mode}: incomplete or duplicate checker evidence")
        if mode == "raw" and events:
            raise ValueError("Raw fixture run unexpectedly adapted")
        calls = {key: log.splitlines().count(key) for key in (
            "GENERIC_FILTER User", "GENERIC_FILTER Group", "GENERIC_PATCH User", "GENERIC_PATCH Group"
        )}
        if not all(calls.values()):
            raise ValueError(f"{mode}: generic callback coverage missing: {calls}")
        summary[mode] = {
            "outcomes": dict(collections.Counter(row["outcome"] for row in rows)),
            "statuses": dict(collections.Counter(row["status"] for row in rows)),
            "http_exchanges": len(trace),
            "generic_callbacks": calls,
            "fixture_adaptations": len(events),
            "failed_or_skipped": [
                {"id": row["id"], "status": row["status"], "outcome": row["outcome"], "reason": row["reason"]}
                for row in rows if row["outcome"] != "PASSED"
            ],
        }
    (root / "generic-summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main(pathlib.Path(sys.argv[1]))
