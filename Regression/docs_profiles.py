"""Prepare and compare paired, manually instrumented physical iPad Release runs.

This tool checks structure and summarizes observations. It cannot authenticate a
trace, establish that a frame was correct, or authorize a performance pass.
"""
import argparse
import csv
import json
import math
from pathlib import Path
import re
from statistics import median
import sys


ROLES = ("baseline", "candidate")
PROFILES = ("short", "long", "5000", "10000", "50000")
EVENTS = ("first-view", "slow-scroll", "flick", "stop", "reverse", "type-X",
          "query", "filter", "switch", "cancel", "return", "index", "save", "reopen", "export")
CONTEXT = ("device", "os", "configuration", "pane", "orientation", "setup")
IDENTITY = ("sha", "build")
KEY = ("profile", "start", "event", "repeat", "role")
ALERTS = ("lost_keys", "stale", "jumps", "tick_writes", "blanks")
COUNTS = ("dropped", "writes") + ALERTS
FIELDS = ("elapsed_ms", "input_ms", "anchor_pt", "peak_mb", "retained_mb", "write_bytes") + COUNTS
COLUMNS = KEY + ("repeats",) + IDENTITY + CONTEXT + ("fixture", "trace", "marker") + FIELDS


def template(repeats):
    if repeats < 1:
        raise ValueError("Choose a positive repetition count")
    for profile in PROFILES:
        for start in ("cold", "warm"):
            for repeat in range(1, repeats + 1):
                for event in EVENTS:
                    for role in ROLES:
                        row = dict.fromkeys(COLUMNS, "")
                        row.update(repeats=str(repeats), profile=profile, start=start, event=event, repeat=str(repeat), role=role)
                        if event not in ("type-X", "query"):
                            row["input_ms"] = "-"
                        if event not in ("slow-scroll", "flick", "stop", "reverse", "type-X", "return", "reopen"):
                            row["anchor_pt"] = "-"
                        yield row


def distribution(samples):
    ordered = sorted(samples, key=lambda pair: pair[0])
    values = [value for value, _ in ordered]
    worst = ordered[-1][1]
    return dict(n=len(values), median=median(values), p95=values[math.ceil(len(values) * .95) - 1],
                worst=values[-1], worst_trace=worst["trace"], worst_marker=worst["marker"],
                worst_repeat=worst["repeat"])


def compare(rows):
    samples = {}
    context = None
    identities, fixtures, traces = {}, {}, {}
    for line, row in enumerate(rows, 2):
        if set(row) != set(COLUMNS) or not all(v and v.strip() for v in row.values()):
            raise ValueError(f"Line {line} missing or unexpected data")
        key = tuple(row[k] for k in KEY)
        if key in samples:
            raise ValueError(f"Duplicate event {key}")
        for field in ("fixture", "sha"):
            if not re.fullmatch("[a-f0-9]{64}" if field == "fixture" else "[a-f0-9]{40}", row[field]):
                raise ValueError(f"Line {line} requires full {field}")
        current = {k: row[k] for k in CONTEXT}
        if (row["configuration"] != "Release" or row["pane"] not in ("single", "primary", "secondary")
                or row["orientation"] not in ("portrait", "landscape") or context and current != context):
            raise ValueError(f"Unmatched environment at {key}")
        context = current
        role = row["role"]
        identity = {k: row[k] for k in IDENTITY}
        if identities.setdefault(role, identity) != identity or traces.setdefault(row["trace"], role) != role:
            raise ValueError(f"Mixed build or trace at {key}")
        if fixtures.setdefault(row["profile"], row["fixture"]) != row["fixture"]:
            raise ValueError(f"Unmatched fixture at {key}")
        samples[key] = row

    if set(identities) != set(ROLES) or len({v["sha"] for v in identities.values()}) != 2:
        raise ValueError("Need two distinct source revisions")
    if len({v["build"] for v in identities.values()}) != 2:
        raise ValueError("Need distinct build labels for baseline and candidate")
    if len(set(fixtures.values())) != len(fixtures):
        raise ValueError("Each size needs its own source fixture")
    # Derive the count from the row count, never a user-supplied maximum index.
    block = len(PROFILES) * 2 * len(EVENTS) * len(ROLES)
    if len(samples) % block:
        raise ValueError("Incomplete paired profiles")
    groups, anomalies = {}, []
    for expected in template(len(samples) // block):
        key = tuple(expected[k] for k in KEY)
        row = samples.get(key)
        if not row or row["repeats"] != expected["repeats"]:
            raise ValueError(f"Missing {key}")
        for field in FIELDS:
            if expected[field] == "-":
                if row[field] != "-":
                    raise ValueError(f"Unexpected {field} at {key}")
                continue
            value = float(row[field])
            if not math.isfinite(value) or value < 0 or (
                field in COUNTS + ("write_bytes",) and not value.is_integer()
            ):
                raise ValueError(f"Invalid {field} at {key}")
            group = (row["profile"], row["start"], row["event"], field)
            groups.setdefault(group, {}).setdefault(row["role"], []).append((value, row))
        if any(float(row[field]) for field in ALERTS):
            anomalies.append({k: row[k] for k in KEY + ALERTS + ("trace", "marker")})

    profiles = {}
    for (profile, start, event, field), series in groups.items():
        pair = {role: distribution(series[role]) for role in ROLES}
        for metric in ("median", "p95", "worst"):
            pair[metric + "_change"] = pair["candidate"][metric] - pair["baseline"][metric]
        profiles.setdefault(profile, {})[f"{start}/{event}/{field}"] = pair
    return dict(context=context, builds=identities, fixture_hashes=fixtures, profiles=profiles,
                anomalies=anomalies, review="Inspect original traces and every regression. No automatic acceptance.")


def compare_variants(assigned, unassigned):
    """Keep unlike distributions separate, with matched revision and setup."""
    left, right = list(assigned), list(unassigned)
    first, second = compare(left), compare(right)
    if (len(left) != len(right) or first["context"] != second["context"]
            or first["builds"] != second["builds"]):
        raise ValueError("Both variants need the same builds, setup and repeat count")
    if {r["trace"] for r in left} & {r["trace"] for r in right}:
        raise ValueError("Identify separate trace runs for the unassigned variant")
    a, b = first["fixture_hashes"], second["fixture_hashes"]
    if any(a[p] != b[p] for p in ("short", "long")):
        raise ValueError("Use identical short and long document controls")
    if any(b[p] in a.values() for p in PROFILES if p.isdigit()):
        raise ValueError("The every-tenth-unassigned Collections need separate fixture hashes")
    return {"assigned": first, "unassigned": second}


def read_sheet(path):
    with path.open(encoding="utf-8-sig", newline="") as source:
        reader = csv.DictReader(source)
        if reader.fieldnames != list(COLUMNS):
            raise ValueError("Expected the original template header")
        yield from reader


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csv", type=Path)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--unassigned", type=Path, help="Compare a second run with every tenth record unassigned")
    modes.add_argument("--template", type=int, metavar="REPEATS", help="Create an empty run sheet")
    args = parser.parse_args()
    if args.template is not None:
        rows = template(args.template)
        first = next(rows)
        with args.csv.open("x", encoding="utf-8", newline="") as target:
            writer = csv.DictWriter(target, fieldnames=COLUMNS)
            writer.writeheader()
            writer.writerow(first)
            writer.writerows(rows)
        return 0
    if args.unassigned:
        result = compare_variants(read_sheet(args.csv), read_sheet(args.unassigned))
        anomalies = any(run["anomalies"] for run in result.values())
    else:
        result = compare(read_sheet(args.csv))
        anomalies = bool(result["anomalies"])
    json.dump(result, sys.stdout, indent=2, allow_nan=False)
    print()
    return 1 if anomalies else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError) as error:
        sys.exit(str(error))
