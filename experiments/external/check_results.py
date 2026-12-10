"""Fail closed on new failures, missing checks, or stale expected deviations."""
import argparse
import collections
import json
from pathlib import Path


def unique_mapping(rows, key, value):
    result = {}
    for row in rows:
        name = row[key]
        if name in result:
            raise ValueError(f"Duplicate check: {name}")
        result[name] = value(row)
    return result


def verify(expected, actual, label):
    missing = expected.keys() - actual.keys()
    extra = actual.keys() - expected.keys()
    changed = {k: (expected[k], actual[k]) for k in expected.keys() & actual.keys()
               if expected[k] != actual[k]}
    if missing or extra or changed:
        raise ValueError(f"{label}: missing={sorted(missing)}, extra={sorted(extra)}, changed={changed}")
    print(f"{label}: {len(actual)} checks matched reviewed baseline", flush=True)


def check(root):
    expected = json.loads(Path(__file__).with_name("expected-results.json").read_text())
    for mode in ("raw", "normal", "default", "optional"):
        rows = json.loads((root / mode / "rfc-results.json").read_text())
        actual = unique_mapping(rows, "id", lambda r: [r["outcome"], r["status"]])
        verify(expected[mode], actual, mode)
        for r in rows:
            if r["outcome"] == "FAILED":
                reason = ("Invalid provisioning request" if mode == "raw"
                          else "Failed to remove attribute 'active': Invalid provisioning request")
                if r["reason"] != reason:
                    raise ValueError(f"Unexpected deviation reason: {r['id']}: {r['reason']}")
            if r["outcome"] == "SKIPPED" and r["reason"] != "PATCH operations not supported by server":
                raise ValueError(f"Unexpected skip: {r['id']}: {r['reason']}")
        print(dict(collections.Counter(r["outcome"] for r in rows)))
    for flavor in ("okta", "entra"):
        obj = json.loads((root / "mock" / f"{flavor}-conformance.json").read_text())
        actual = unique_mapping(obj["checks"], "name", lambda r: r["result"])
        verify(expected["mock-" + flavor], actual, "mock-" + flavor)
        if (obj["flavor"], obj["passed"], obj["failed"], obj["warned"]) != (flavor, 24, 0, 0):
            raise ValueError(f"Unexpected {flavor} summary")
    rows = json.loads((root / "entra" / "entra-results.json").read_text())
    actual = unique_mapping(rows, "name", lambda r: r["passed"])
    verify(expected["entra-emulator"], actual, "entra-emulator")
    # Minitest also enforces exit status in the shell; reject zero-test runs.
    import re
    log = (root / "doorkeeper" / "run.log").read_text()
    if not re.search(r"^5 runs, 33 assertions, 0 failures, 0 errors, 0 skips$", log, re.M):
        raise ValueError("Doorkeeper acceptance summary missing or changed")
    print("doorkeeper: 5 tests, 33 assertions")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    check(parser.parse_args().output)
