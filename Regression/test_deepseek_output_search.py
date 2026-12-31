"""Portable guards for DeepSeek-owned output and content-search fixes.

Cases: G05 IT-08 IT-14 AC-11 S02 IX-25 IX-29 IX-30.
These protect source-level contracts; Swift/hosted execution and device
rendering remain open on Apple hosts.
"""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class DeepSeekOutputAndSearchTests(unittest.TestCase):
    def test_export_source_preserves_hidden_scope_privacy_in_child_back_links(self):
        source = read("App/Sources/Editor/DocsExportSource.swift")
        fragments = source.split("func fragments(_ options: DocsExportOptions", 1)[1].split("/// Copy only portable emphasis", 1)[0]
        self.assertIn('title: options.showTitle ? title(options.scope) : "Parent"', fragments)
        self.assertIn("scope: options.scope, activePageID: pageID", fragments)
        # The visible document/page title still follows showTitle in payload/renderers.
        payload = read("App/Sources/Editor/DocsExportPayload.swift")
        self.assertIn('var title: String { options.showTitle ? source.title(options.scope) : "Document" }', payload)
        export_plan = read("Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift")
        self.assertIn("parentTitle: title.isEmpty ? \"Document\" : title", export_plan)
        self.assertIn("parentTitle: child.title", export_plan)
        hosted = read("Regression/iOS/DeepSeekExportParentTitleTests.swift")
        self.assertIn("testHiddenScopeUsesNeutralParentAndVisibleScopeUsesRealTitle", hosted)
        self.assertIn("let firstHeader = try XCTUnwrap(headers.first)", hosted)
        self.assertIn("XCTAssertEqual(firstHeader.1, \"Parent\")", hosted)
        self.assertIn("XCTAssertEqual(shownHeader.1, \"Handout\")", hosted)

    def test_content_search_divider_occurrence_normalizes_live_attachment_and_maps_range(self):
        source = read("App/Sources/Editor/DocsContentSearch.swift")
        occurrence = source.split("struct Occurrence", 1)[1].split("struct ViewFields", 1)[0]
        self.assertIn('let normalized = live.replacingOccurrences(of: "\\u{FFFC}", with: "---")', occurrence)
        self.assertIn("guard normalized.utf16.elementsEqual(paragraph.utf16) else { return nil }", occurrence)
        self.assertIn("let width = unit == 0xFFFC ? 3 : 1", occurrence)
        self.assertIn("guard NSMaxRange(result) <= text.length else { return nil }", occurrence)
        # Ordinary paragraphs with no divider keep the direct offset path.
        self.assertLess(occurrence.index("if live.utf16.elementsEqual(paragraph.utf16)"),
                        occurrence.index("let normalized = live"))
        self.assertIn("let highlight = occurrence.resolve(hit.id", read("App/Sources/Editor/TextDocumentEditorView.swift"))
        self.assertIn("return NSRange(location: line.location + relative.location, length: relative.length)", occurrence)
        hosted = read("Regression/iOS/DeepSeekSearchDividerTests.swift")
        self.assertIn("testDividerBlockHitResolvesToLiveAttachmentRange", hosted)
        self.assertIn("NSRange(location: 0, length: 1)", hosted)
        self.assertIn("\\u{FFFC}\\nTail", hosted)
        self.assertIn("let changed = \"Changed\\nTail\"", hosted)
        self.assertIn("XCTAssertNil(occurrence.resolve(doc.id, index: changedIndex", hosted)
        self.assertIn("XCTAssertEqual(occurrence.resolve(doc.id, index: refreshedIndex", hosted)

    def test_html_metadata_entity_decoder_is_single_pass(self):
        source = read("Packages/VeritasKit/Sources/DocumentModel/DocsMediaAndLinks.swift")
        decoder = source.split("private static func decodeBasicEntities", 1)[1].split("public static func displayRenamePreservingExtension", 1)[0]
        self.assertNotIn('.replacingOccurrences(of: "&amp;", with: "&")', decoder)
        self.assertIn("let replacements: [String: String]", decoder)
        self.assertIn("var j = i + 1", decoder)
        self.assertIn('"amp": "&", "lt": "<", "gt": ">", "quot": "\\""', decoder)
        self.assertIn('"#39": "\'", "apos": "\'", "nbsp": " "', decoder)
        self.assertIn("i = j + 1", decoder)
        package_test = read("Packages/VeritasKit/Tests/VeritasKitTests/DeepSeekMediaAndLinksTests.swift")
        self.assertIn("testHTMLMetadataDecodesBasicEntitiesInOnePass", package_test)
        self.assertIn("A &amp;lt; B", package_test)
        self.assertIn('A &lt; B', package_test)

    def test_safe_external_url_matches_word_link_policy(self):
        source = read("Packages/VeritasKit/Sources/DocumentModel/DocsMediaAndLinks.swift")
        validation = source.split("public static func safeExternalURL", 1)[1].split("public static func validateAttachmentSize", 1)[0]
        self.assertIn("url.user == nil, url.password == nil", validation)
        self.assertIn("url.absoluteString.utf8.count <= 8192", validation)
        word = read("App/Sources/Editor/DocsWordDocument.swift")
        link = word.split("mutating func link(", 1)[1].split("mutating func picture(", 1)[0]
        self.assertIn("url.user == nil, url.password == nil", link)
        self.assertIn("url.absoluteString.utf8.count <= 8192", link)
        package_test = read("Packages/VeritasKit/Tests/VeritasKitTests/DeepSeekMediaAndLinksTests.swift")
        self.assertIn("testSafeExternalURLMatchesWordLinkPolicyForCredentialsAndLength", package_test)
        self.assertIn("https://user:pass@example.com/secret", package_test)


    def test_legacy_card_does_not_expose_rejected_target(self):
        export = read("Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift")
        self.assertEqual(export.count("where card.validURL != nil"), 2)
        self.assertEqual(export.count("filter { $0.validURL != nil }"), 2)
        ui = read("App/Sources/Editor/DocsMediaAndLinks.swift")
        self.assertNotIn("Text(card.urlString)", ui)
        self.assertNotIn("UIPasteboard.general.string = card.urlString", ui)
        self.assertIn("card.validURL?.absoluteString ?? card.hostLabel", ui)
        search = read("App/Sources/Editor/DocsContentSearch.swift")
        self.assertIn("where card.validURL != nil", search)


    def test_markdown_inline_text_preserves_scoped_emphasis(self):
        payload = read("App/Sources/Editor/DocsExportPayload.swift")
        inline = payload.split("private func inlineText", 1)[1].split("func text(_ style:", 1)[0]
        self.assertIn('if bold { run = "**" + run + "**" }', inline)
        self.assertIn('if italic { run = "*" + run + "*" }', inline)
        self.assertIn('if struck { run = "~~" + run + "~~" }', inline)
        self.assertIn('if pendingBold { span = "**" + span + "**" }', inline)
        self.assertIn("finishCode()", inline)
        hosted = read("Regression/iOS/DeepSeekExportEmphasisTests.swift")
        self.assertIn("testMarkdownPreservesScopedInlineEmphasis", hosted)
        self.assertIn('markdown.contains("**bold**")', hosted)

    def test_task_title_edit_preserves_scoped_title_attributes(self):
        source = read("App/Sources/Editor/TextTaskEditor.swift")
        block = source.split("if let replacementTitle {", 1)[1].split("guard snapshot.titles[i].hasPrefix(prefix)", 1)[0]
        self.assertIn("rich.attributedSubstring(from: oldTitleRange)", block)
        self.assertIn(".link, .backgroundColor, .underlineStyle", block)
        self.assertIn("insertion.append(NSAttributedString(string: text, attributes: charAttrs))", block)
        hosted = read("Regression/iOS/DeepSeekTaskTitleFormattingTests.swift")
        self.assertIn("testEditingTaskTitlePreservesLinkAndEmphasis", hosted)
        self.assertIn("testPrefixInsertionKeepsLinkOnOriginalWord", hosted)
        self.assertIn("XCTAssertEqual(linked, [range])", hosted)
        self.assertNotIn("unitOffset * oldTitle.length", block)
        self.assertIn("body.attribute(.link, at: range.location", hosted)

    def test_inline_tag_exclusions_use_equal_length_backtick_runs(self):
        source = read("App/Sources/Editor/DocsInlineTags.swift")
        self.assertIn("private static func inlineCodeRanges(in line: String) -> [NSRange]", source)
        self.assertIn("if next == run { close = j + next; break }", source)
        self.assertIn("let skips = excluded.matches(in: line, range: local).map(\\.range) + inlineCodeRanges(in: line)", source)
        self.assertNotIn(r"\x60[^\x60\r\n]*(?:\x60|$)", source)
        self.assertIn(r"\$\$[^$\r\n]*\$\$|\$[^$\r\n]*\$", source)
        hosted = read("Regression/iOS/DeepSeekInlineTagCodeSpanTests.swift")
        self.assertIn("testMultiBacktickCodeSpanHidesTagsAndKeepsAdjacentTags", hosted)

if __name__ == "__main__":
    unittest.main()
