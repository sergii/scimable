"""Fail closed on missing diagnostic evidence; do not reclassify RFC outcomes."""
import collections
import json
import pathlib
import sys


def main(root):
    summary = {}
    for mode in ("raw", "adapted", "optional"):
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
        independent_log = (path / "independent-host.log").read_text()
        independent_calls = {key: independent_log.splitlines().count(key) for key in calls}
        if any(independent_calls[key] > calls[key] for key in calls):
            raise ValueError(f"{mode}: inconsistent callback evidence")
        if not all(independent_calls[key] for key in ("GENERIC_PATCH User", "GENERIC_PATCH Group")):
            raise ValueError(f"{mode}: independent PATCH callback coverage missing")
        probe_calls = {key: calls[key] - independent_calls[key] for key in calls}
        if not all(probe_calls[key] for key in ("GENERIC_FILTER User", "GENERIC_FILTER Group")):
            raise ValueError(f"{mode}: first-party filter callback coverage missing")
        probes = json.loads((path / "filter-probes.json").read_text())
        probe_trace = json.loads((path / "filter-probe-http-trace.json").read_text())
        expected = {"create-user-A", "create-user-B", "create-group", "user-get-filter",
                    "user-post-filter", "group-value-path", "group-negation", "invalid-filter",
                    "cleanup-group", "cleanup-user-0", "cleanup-user-1"}
        expected |= {prefix + token for prefix in ("create-foreign-", "foreign-own-filter-", "foreign-id-filter-", "cleanup-foreign-") for token in ("a-two", "b")}
        if mode == "optional":
            active = [row for row in rows if row["id"] == "check_remove_attribute[User][active]"]
            if len(active) != 1 or active[0]["outcome"] != "PASSED":
                raise ValueError("Optional active: independent remove-active witness did not pass")
        if (len(probes) != len(expected) or {p["id"] for p in probes} != expected or
                not all(p["passed"] is True for p in probes) or not probe_trace):
            raise ValueError(f"{mode}: incomplete or failed first-party probes")
        summary[mode] = {
            "outcomes": dict(collections.Counter(row["outcome"] for row in rows)),
            "statuses": dict(collections.Counter(row["status"] for row in rows)),
            "http_exchanges": len(trace),
            "independent_generic_callbacks": independent_calls,
            "first_party_generic_callbacks": probe_calls,
            "first_party_filter_checks": len(probes),
            "first_party_http_exchanges": len(probe_trace),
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
