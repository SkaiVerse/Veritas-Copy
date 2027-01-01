import unittest
from pathlib import Path


class DeepSeekQuickQueryGuardTests(unittest.TestCase):
    def test_pattern_queries_evaluate_every_destination_field_without_short_circuit(self):
        source = Path("App/Sources/Editor/DocsQuickIndex.swift").read_text(encoding="utf-8")
        search = source[source.index("private func checkedMatch"):source.index("struct DocsQuickRow")]
        self.assertIn("for field in [row.title, row.path, row.aliases]", search)
        self.assertIn("try !pattern.ranges(in: field, limit: 1).isEmpty", search)
        self.assertIn("matched = false", search)
        self.assertIn("found != excluded.contains(index)", search)
        self.assertNotIn(".contains { field", search)
        self.assertNotIn("allSatisfy", search)
        self.assertLess(search.index("for field in [row.title, row.path, row.aliases]"),
                        search.index("found = hit"))
        self.assertLess(search.index("found = hit"), search.index("found != excluded.contains(index)"))
        destinations = source[source.index("func matchingDestinations"):source.index("private func checkedMatch")]
        self.assertIn("try Task.checkCancellation()", destinations)
        self.assertIn("ProcessInfo.processInfo.systemUptime", destinations)
        self.assertIn("now() - started <= 0.1", destinations)
        self.assertIn("return try checkedMatch(row)", destinations)
        self.assertIn("throw DocsSearchPattern.Failure.tooMuchWork", destinations)
        self.assertIn("guard problem == nil else { throw DocsSearchPattern.Failure.invalid }", destinations)
        self.assertNotIn("saveDocument(", source)
        hosted = Path("Regression/iOS/DeepSeekQuickQueryTests.swift").read_text(encoding="utf-8")
        for name in ("testPatternDestinationChecksEveryFieldInEitherOrder",
                     "testNegativePatternCannotHideOversizedLaterField",
                     "testPatternLimitSurfacesAfterEarlierTermMiss",
                     "testQuotedSmartEmojiAndExcludedFieldSemanticsRemain",
                     "testInvalidQueryProblemsFailClosedWithoutReturningRows",
                     "testMatchingDestinationsPropagatesCancellation"):
            self.assertIn("func " + name, hosted)
        quick = Path("App/Sources/Editor/DocsQuickOpen.swift").read_text(encoding="utf-8")
        activate = quick[quick.index("private func activate"):quick.index("private func filter")]
        self.assertIn(".matches(row)", activate)
        self.assertLess(activate.index(".matches(row)"), activate.index("try choose(row.target)"))
        branch = quick[quick.index("else if search.usesPatterns"):quick.index("} else if let currentTag {")]
        for token in ("try search.matchingDestinations(rows)", "catch",
                      "queryProblem = error.localizedDescription", "results = []"):
            self.assertIn(token, branch)


if __name__ == "__main__":
    unittest.main()
