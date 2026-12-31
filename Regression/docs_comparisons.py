"""Validate the private Docs comparison ledger. No media or user documents are read."""
import argparse
import csv
import re
from collections import Counter
from pathlib import Path


def rows(path, expected):
    with path.open(encoding="utf-8-sig", newline="") as source:
        result = list(csv.DictReader(source))
    keys = [item.get("ID") for item in result]
    if len(keys) != len(expected) or set(keys) != {str(i) for i in expected}:
        raise ValueError(f"{path.name} has missing, unexpected or duplicate IDs")
    return result


def inspect(folder, sha):
    if not re.fullmatch("[0-9a-f]{40}", sha):
        raise ValueError("Supply the full candidate SHA")
    comparisons = rows(folder / "Comparisons.csv", range(1, 177))
    traces = rows(folder / "Evidence.csv", range(1, 5))
    excluded = {148, 149, *range(158, 177)}
    for trace in traces:
        target = "61" if int(trace["ID"]) <= 2 else "62"
        if trace["Comparison"] != target or trace["Fixture"] != "P1":
            raise ValueError("Incorrect P1 report association")
        if trace["Result"] == "Passed":
            required = ("Owner", "UTC", "Build", "Device and OS", "Pane and appearance",
                        "Reference and timecode", "Candidate evidence", "Observed result")
            if trace["SHA"] != sha or any(not trace[key].strip() for key in required):
                raise ValueError("P1 evidence missing or from a different candidate")
        elif trace["Result"] not in {"Unverified", "Failed", "Pending"} or not trace["Blocker"].strip():
            raise ValueError("P1 requires a precise result or blocker")
    counts = Counter()
    for item in comparisons:
        key = item["ID"]
        status = item["Candidate result"]
        if not item["Owner"].strip() or not item["Next action"].strip():
            raise ValueError(f"Comparison {key} needs an owner and next action")
        if int(key) in excluded:
            if status != "Not applicable" or item["Scope decision"] != "Outside scope":
                raise ValueError(f"Comparison {key} is outside the approved scope")
        elif status == "Passed":
            if item["Build and SHA"] != sha or not item["Proof"].strip() or item["Blocker"].strip():
                raise ValueError(f"Comparison {key} needs unblocked proof at the requested revision")
            if any(t["Comparison"] == key and t["Result"] != "Passed" for t in traces):
                raise ValueError(f"Comparison {key} has an open P1 trace")
        elif status not in {"Failed", "Unverified", "Pending"}:
            raise ValueError(f"Unsupported result for comparison {key}")
        if status != "Passed" and not item["Blocker"].strip():
            raise ValueError(f"Comparison {key} lacks an explanation")
        counts[status] += 1
    return counts


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("sha")
    args = parser.parse_args()
    print(dict(inspect(args.folder, args.sha)))
    print("Ledger structure only. Review actual matched recordings before accepting a result.")
