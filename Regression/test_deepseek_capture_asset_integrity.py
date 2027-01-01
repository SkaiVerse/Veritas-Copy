import unittest
from pathlib import Path


class DeepSeekCaptureAssetIntegrityTests(unittest.TestCase):
    def test_image_capture_verifies_stored_bytes_before_publishing_reference(self):
        capture = Path("App/Sources/Editor/DocsCapture.swift").read_text(encoding="utf-8")
        image = capture.split("if kind == .image, let photo, let store {", 1)[1].split("if kind == .image", 1)[0]
        self.assertLess(image.index("importDeduplicatedAssetDataOrThrow"),
                        image.index("store.globalAssetURL(for: name)"))
        self.assertIn("stored == asset.data", image)
        self.assertIn("throw TextBlockError.cannotSave", image)
        self.assertLess(image.index("stored == asset.data"), image.index("updated.images.append"))
        hosted = Path("Regression/iOS/DeepSeekCaptureAssetIntegrityTests.swift").read_text(encoding="utf-8")
        self.assertIn("func testImageCaptureRejectsCorruptStoredAssetAndRetriesAfterRestore", hosted)
        self.assertIn("func testIdenticalTitledRecordsKeepTracksRequestsAndFailedImportsIsolated", hosted)
        self.assertIn("bodyA.assets", hosted)
        self.assertIn("reopened.document.audioTracks", hosted)


if __name__ == "__main__":
    unittest.main()
