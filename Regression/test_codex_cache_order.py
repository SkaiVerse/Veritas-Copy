from pathlib import Path
import unittest


class CacheOrderTests(unittest.TestCase):
    def test_mutation_is_serialized_and_never_replayed(self):
        code = (Path(__file__).resolve().parents[1] / "Packages/VeritasKit/Sources/DocumentModel/VeritasLibraryStore.swift").read_text(encoding="utf8")
        scheduled = code.split("public func scheduleSaveDocument(", 1)[1].split("public func flushPendingSaves(", 1)[0]
        self.assertLess(scheduled.index("ioQueue.async"), scheduled.index("upsertLinksAndTagsEntry"))
        self.assertLess(scheduled.index("= PendingDocSave("), scheduled.index("upsertLinksAndTagsEntry"))
        mutation = code.split("private func updateLinksAndTagsEntry(", 1)[1].split("private func syncLinksAndTagsDeletionFlags", 1)[0]
        self.assertIn("dispatchPrecondition(condition: .onQueue(ioQueue))", mutation)
        self.assertNotIn("ioQueue.async", mutation)
        self.assertIn("scheduleDeferredLinksAndTagsRebuild()", mutation)
        self.assertIn("Self.buildLinksAndTagsEntry(from: pending.document)", code)

    def test_legacy_restore_checks_owner_before_comparing_local(self):
        code = (Path(__file__).resolve().parents[1] / "App/Sources/BackupManager/FilesFolderBackupManager.swift").read_text(encoding="utf8")
        body = code.split("incoming = try dec.decode(VeritasDocument.self, from: data)", 1)[1]
        self.assertLess(body.index("fromNoteFilename: file.lastPathComponent) == incoming.id"), body.index("shouldApplyIncomingNote"))
