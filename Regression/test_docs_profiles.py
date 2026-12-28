"""Synthetic parser controls. These values are never device measurements."""
import csv
from io import StringIO
import unittest

from docs_profiles import FIELDS, PROFILES, compare, compare_variants, template


class ProfileTests(unittest.TestCase):
    def rows(self):
        rows = list(template(2))
        for row in rows:
            first = row["role"] == "baseline"
            row.update(sha=("a" if first else "b") * 40, build=row["role"], device="test-unit",
                       os="test-os", configuration="Release", pane="secondary", orientation="portrait",
                       setup="dummy", fixture=str(PROFILES.index(row["profile"])) * 64,
                       trace="control-" + row["role"], marker=row["repeat"])
            for field in FIELDS:
                if row[field] == "":
                    row[field] = "0"
            row["elapsed_ms"] = str(int(row["repeat"]) * (2 if first else 4))
        return rows

    def test_paired_distributions_keep_tail_and_worst_event(self):
        data = StringIO()
        writer = csv.DictWriter(data, fieldnames=self.rows()[0])
        writer.writeheader()
        writer.writerows(self.rows())
        data.seek(0)
        result = compare(csv.DictReader(data))
        self.assertEqual(set(result["profiles"]), {"short", "long", "5000", "10000", "50000"})
        for key in ("5000/cold/filter/elapsed_ms", "long/warm/reverse/elapsed_ms"):
            pair = result["profiles"][key.split("/")[0]]["/".join(key.split("/")[1:])]
            self.assertEqual(pair["baseline"]["median"], 3)
            self.assertEqual(pair["candidate"]["p95"], 8)
            self.assertEqual(pair["candidate"]["worst_marker"], "2")
            self.assertEqual(pair["median_change"], 3)
        self.assertEqual(result["anomalies"], [])

    def test_partial_duplicate_or_empty_profiles_cannot_compare(self):
        rows = self.rows()
        reused = [dict(row, fixture="c" * 64) for row in rows]
        for broken in ([], reused, rows[:-1], rows + rows[:1], [r for r in rows if r["profile"] != "50000"],
                       [r for r in rows if r["role"] != "baseline"], [r for r in rows if r["repeat"] == "1"], list(template(1))):
            with self.assertRaises(ValueError):
                compare(broken)

    def test_mismatch_or_invalid_measurement_stops_comparison(self):
        for field, value in (("device", "other"), ("os", "other"), ("configuration", "Debug"),
                             ("fixture", "d" * 64), ("pane", "primary"), ("trace", ""),
                             ("sha", "a" * 40), ("build", ""), ("setup", "other"), ("marker", ""),
                             ("elapsed_ms", "NaN"), ("peak_mb", "inf"), ("dropped", "0.5"),
                             ("writes", "-1"), ("elapsed_ms", ""), ("anchor_pt", "-1")):
            with self.subTest(field=field), self.assertRaises(ValueError):
                rows = self.rows()
                next(row for row in rows if row["role"] == "candidate" and row["event"] == "stop")[field] = value
                compare(rows)

    def test_collection_variants_require_distinct_matching_controls(self):
        original = self.rows()
        other = [dict(row, trace="unassigned-" + row["role"]) for row in original]
        with self.assertRaises(ValueError):
            compare_variants(original, other)
        for row in other:
            if row["profile"].isdigit():
                row["fixture"] = str(PROFILES.index(row["profile"]) + 4) * 64
        report = compare_variants(original, other)
        self.assertEqual(set(report), {"assigned", "unassigned"})
        for change in ({"device": "other"}, {"configuration": "Debug"}, {"setup": "different"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                compare_variants(original, [dict(row, **change) for row in other])
        with self.assertRaises(ValueError):
            compare_variants(original, [dict(row, trace="control-" + row["role"]) for row in other])

    def test_five_repeat_blank_sheet_and_same_build_are_not_evidence(self):
        blank = list(template(5))
        self.assertEqual(len(blank), 1500)
        with self.assertRaises(ValueError):
            compare(blank)
        with self.assertRaises(ValueError):
            compare([dict(row, build="same") for row in self.rows()])

    def test_lost_key_or_stale_result_keeps_source_marker(self):
        rows = self.rows()
        bad = next(row for row in rows if row["role"] == "candidate" and row["event"] == "type-X")
        bad.update(lost_keys="1", stale="1", jumps="1", tick_writes="4")
        result = compare(rows)
        self.assertEqual(len(result["anomalies"]), 1)
        self.assertEqual(result["anomalies"][0]["trace"], "control-candidate")
        self.assertEqual(result["anomalies"][0]["lost_keys"], "1")
