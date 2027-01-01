import unittest
from pathlib import Path


class DeepSeekScopedExportTests(unittest.TestCase):
    def test_scoped_markdown_frontmatter_uses_bounded_yaml_escaping(self):
        payload = Path("App/Sources/Editor/DocsExportPayload.swift").read_text(encoding="utf-8")
        self.assertNotIn('JSONEncoder().encode(title)', payload)
        self.assertIn("private static func yamlQuoted(_ value: String) -> String", payload)
        helper = payload.split("private static func yamlQuoted(", 1)[1].split("func text(", 1)[0]
        self.assertIn("0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029", helper)
        self.assertIn("lines.append(\"title: \" + Self.yamlQuoted(title))", payload)
        hosted = Path("Regression/iOS/DeepSeekScopedExportTests.swift").read_text(encoding="utf-8")
        for name in [
            "testScopedMarkdownFrontmatterEscapesTitleWithoutLeakingHiddenTitle",
            "testScopedBundleKeepsRootMediaPerReferenceAndIgnoresMissingExcludedChild",
            "testMissingRequiredRootAssetFailsAndCleansStagingContainer",
        ]:
            self.assertIn("func " + name, hosted)
        self.assertIn("includeSubpages: false", hosted)
        self.assertIn("missing-child.pdf", hosted)
        self.assertIn("bundleContainers", hosted)


if __name__ == "__main__":
    unittest.main()
