"""Permanent guards for CircleCI 352. Hosted assertions remain authoritative."""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class Build352Contracts(unittest.TestCase):
    def test_inventory_diagnostic_and_filename_check_both_precede_restore(self):
        source = (ROOT / "App/Sources/BackupManager/FilesFolderBackupManager.swift").read_text(encoding="utf-8")
        loop = source.split("for file in noteFiles.sorted", 1)[1].split("incoming.sanitizeCanvasElements()", 1)[0]
        record = loop.index("guard record.id == incoming.id")
        digest = loop.index("VeritasLibraryStore.sha256Hex(of: data)", record)
        diagnostic = loop.index("Note identity or digest differs", digest)
        filename = loop.index("noteID(fromNoteFilename: file.lastPathComponent) == incoming.id")
        self.assertLess(diagnostic, filename)
        self.assertLess(filename, loop.index("DocsPrivateBoardRules.validateManifest(in: incoming)"))
        self.assertIn("throw CocoaError(.fileReadCorruptFile)", loop[filename:])

    def test_capture_verifies_both_typed_and_slash_preparation(self):
        source = (ROOT / "Regression/iOS/DocsInsertionWorkflowTests.swift").read_text(encoding="utf-8")
        prepared = source.split("func prepared(_ request:", 1)[1].split("private(set) var inlineTitle", 1)[0]
        for expected in ("request.insertion.typedBlock", "expected.substring(with: typed.range), typed.token",
                         "request.target.offset, typed.range.location", "request.insertion.slash?.range",
                         "XCTAssertEqual(request.target.rich.string, expected as String)"):
            self.assertIn(expected, prepared)

    def test_indented_handle_assertions_compare_screen_points(self):
        source = (ROOT / "Regression/iOS/GeminiP1GeometryTests.swift").read_text(encoding="utf-8")
        for expected in ("min(row.maxX * zoom, 500)", "band.hitFrame.maxX * zoom, visibleRight",
                         "band.iconCenter.x * zoom, visibleRight - 18", "band.hitFrame.width * zoom, 44"):
            self.assertIn(expected, source)
