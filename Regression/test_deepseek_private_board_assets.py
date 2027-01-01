"""Portable guards for verified private-board asset publication.

Cases: CL-112, CL-113, CL-101, ST-07.
The shared content-addressed importer reuses existing destinations without
verifying their bytes. Private-board payload/preview publication must verify
the stored regular file before changing the parent document or board entry.
These checks are source guards only; Apple execution remains required.
"""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class DeepSeekPrivateBoardAssetTests(unittest.TestCase):
    def test_board_payload_and_preview_imports_are_read_back_before_publish(self):
        source = read("App/Sources/Editor/DocsPrivateBoardStore.swift")
        verify_start = source.index("static func verifyAssetData(")
        verify_end = source.index("static func importVerifiedAssetData(", verify_start)
        verify = source[verify_start:verify_end]
        self.assertIn("store.globalAssetURL(for: filename)", verify)
        self.assertIn(".isRegularFileKey", verify)
        self.assertIn(".isSymbolicLinkKey", verify)
        self.assertIn("attributes.isRegularFile == true", verify)
        self.assertIn("attributes.isSymbolicLink != true", verify)
        self.assertIn("try Data(contentsOf: url, options: .mappedIfSafe) == data", verify)
        self.assertIn("throw CocoaError(.fileReadCorruptFile)", verify)
        self.assertIn("return filename", verify)

        helper_start = source.index("static func importVerifiedAssetData(")
        helper_end = source.index("/// Stages a brand-new", helper_start)
        helper = source[helper_start:helper_end]
        self.assertIn("importDeduplicatedAssetDataOrThrow(data, fileExtension: fileExtension)", helper)
        self.assertIn("verifyAssetData(data, filename: filename, store: store)", helper)

        stage = source.split("static func stageNew(", 1)[1].split("/// Loads ONLY", 1)[0]
        self.assertIn('try importVerifiedAssetData(data, fileExtension: "json", store: store)', stage)
        self.assertNotIn("importDeduplicatedAssetDataOrThrow(", stage)

        commit = source.split("static func commit(", 1)[1].split("/// D02.2:", 1)[0]
        for check in ["draft.id == entry.id", "boards[index] == entry", "expectedRevision < Int.max",
                      "DocsPrivateBoardError.duplicateBoardID"]:
            self.assertLess(commit.index(check), commit.index("importDeduplicatedAssetDataOrThrow"))
        self.assertLess(commit.index('encoded, fileExtension: "json"'),
                        commit.index("verifyAssetData(encoded, filename: payloadFilename, store: store)"))
        self.assertLess(commit.index('previewData, fileExtension: "png"'),
                        commit.index("verifyAssetData(previewData, filename: previewFilename, store: store)"))
        # Build 354 passed an optional manifest property to a nonoptional verifier.
        imported = 'let previewFilename = try store.importDeduplicatedAssetDataOrThrow(previewData, fileExtension: "png")'
        verified = 'nextPreviewFilename = try verifyAssetData(previewData, filename: previewFilename, store: store)'
        self.assertLess(commit.index(imported), commit.index(verified))
        self.assertLess(commit.index(verified), commit.index("next.previewFilename = nextPreviewFilename"))
        # Imports and checks finish before the parent manifest or entry is changed.
        for verification in ["verifyAssetData(encoded, filename: payloadFilename",
                             "verifyAssetData(previewData, filename: previewFilename"]:
            self.assertLess(commit.index(verification), commit.index("var next = boards[index]"))
        self.assertIn("var updatedParent = parent", commit)

    def test_hosted_regression_covers_valid_and_corrupt_destinations(self):
        test = read("Regression/iOS/DeepSeekPrivateBoardAssetTests.swift")
        self.assertIn("func testVerifiedImportRejectsCorruptDestinationAndKeepsExistingBytes() throws", test)
        self.assertIn("func testBoardCommitRejectsCorruptPreviewDestinationWithoutChangingParent() throws", test)
        self.assertIn("DocsPrivateBoardStore.importVerifiedAssetData(", test)
        self.assertIn("DocsPrivateBoardStore.commit(", test)
        self.assertIn("XCTAssertThrowsError", test)
        self.assertIn("parent.docsPrivateBoards ?? [], [entry]", test)
        self.assertIn(".fileReadCorruptFile", test)


if __name__ == "__main__":
    unittest.main()
