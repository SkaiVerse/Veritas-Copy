import unittest
from pathlib import Path


class DeepSeekQuickBudgetGuardTests(unittest.TestCase):
    def test_quick_open_checks_budget_and_cancellation_after_final_row(self):
        source = Path("App/Sources/Editor/DocsQuickIndex.swift").read_text(encoding="utf-8")
        method = source[source.index("func matchingDestinations"):source.index("private func matchingDestination")]
        helper = source[source.index("private func matchingDestination"):source.index("private func checkedMatch")]
        self.assertIn("now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }", method)
        self.assertIn("let started = now()", method)
        self.assertIn("for row in rows", method)
        self.assertIn("if try matchingDestination(row, started: started, now: now)", method)
        self.assertEqual((method + helper).count("checkedMatch(row)"), 1)
        self.assertIn("guard now() - started <= 0.1 else", method)
        self.assertIn("return try checkedMatch(row)", helper)
        self.assertNotIn("rows.filter", method)
        after_loop = method[method.index("matches.append(row)"):method.index("return matches")]
        guard_at = after_loop.index("guard now() - started <= 0.1 else")
        self.assertIn("try Task.checkCancellation()", after_loop[:guard_at])
        self.assertIn("try Task.checkCancellation()", after_loop[guard_at:])
        self.assertLess(after_loop.index("guard now() - started <= 0.1 else"), after_loop.rindex("try Task.checkCancellation()"))

        hosted = Path("Regression/iOS/DeepSeekQuickBudgetTests.swift").read_text(encoding="utf-8")
        for name in ("testSingleFinalPatternRowOverrunIsNotPublished",
                     "testLastRowOverrunWithEarlierMatchesIsNotPublished",
                     "testBudgetThresholdBoundaryIsUnchanged",
                     "testLiteralNegativeAndEarlyMissRowsEnforceFinalBudget",
                     "testLiteralNegativeAndMissSemanticsWithoutOverrun",
                     "testOversizedLaterFieldStillFailsForPositiveAndNegativePatterns",
                     "testCancellationDuringFinalLiteralRowIsNotDelivered",
                     "testCancellationAtFinalPatternDeliveryIsObserved"):
            self.assertIn("func " + name, hosted)
        self.assertIn("matchingDestinations([single], now: clock.read)", hosted)
        self.assertIn("matchingDestinations([target], now: clock.read)", hosted)
        self.assertIn("matchingDestinations(rows, now: clock.read)", hosted)
        self.assertIn("TestClock([0, 0, 0, 0.1001])", hosted)
        self.assertNotIn("DocsSearchQuery(\"project\", now:", hosted)
        self.assertNotIn("sleep", hosted)
        self.assertNotIn("Thread.sleep", hosted)

        legacy = Path("Regression/iOS/DeepSeekQuickQueryTests.swift").read_text(encoding="utf-8")
        for name in ("testPatternDestinationChecksEveryFieldInEitherOrder",
                     "testNegativePatternCannotHideOversizedLaterField",
                     "testPatternLimitSurfacesAfterEarlierTermMiss"):
            self.assertIn("func " + name, legacy)


if __name__ == "__main__":
    unittest.main()
