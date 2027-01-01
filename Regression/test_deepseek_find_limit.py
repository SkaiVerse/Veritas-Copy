import unittest
from pathlib import Path


class DeepSeekFindLimitTests(unittest.TestCase):
    def test_pattern_mode_passes_limit_when_no_post_filter_exists(self):
        source = Path("App/Sources/Editor/DocsFind.swift").read_text(encoding="utf-8")
        regex = source.split("if regularExpression {", 1)[1].split("var start = 0", 1)[0]
        self.assertIn("if !wholeWords && allowed == nil", regex)
        self.assertLess(regex.index("if !wholeWords && allowed == nil"),
                        regex.index("return try pattern.ranges(in: text, limit: limit)"))
        self.assertIn("for range in try pattern.ranges(in: text)", regex)
        self.assertLess(regex.index("return try pattern.ranges(in: text, limit: limit)"),
                        regex.index("for range in try pattern.ranges(in: text)"))
        hosted = Path("Regression/iOS/DeepSeekFindLimitTests.swift").read_text(encoding="utf-8")
        self.assertIn("func testPatternLimitStopsRepeatedInputAtCallerBound", hosted)
        self.assertIn("func testPatternPostFiltersStillFindLaterEligibleMatches", hosted)
        self.assertIn("10_001", hosted)


if __name__ == "__main__":
    unittest.main()
