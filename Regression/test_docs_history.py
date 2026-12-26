"""BK-13 design simulation only. Never reads Veritas files or changes app storage."""
import hashlib
import json
import os
import tempfile
import unittest
from pathlib import Path


def restore_copy(root, snapshot, *, reviewed_revision, destination, available, before_publish):
    """Model publication as one new envelope. A collision must never replace an existing file."""
    live = root / "original"
    if destination == live or destination.parent != root or destination.exists():
        raise FileExistsError("Destination is not a fresh sibling")
    if snapshot["mode"] != "textDocument":
        raise ValueError("Docs only")
    staged = dict(snapshot, identity=destination.name)
    data = json.dumps(staged, sort_keys=True).encode()
    if len(data) > available:
        raise OSError("Insufficient budget")
    with tempfile.TemporaryDirectory(dir=root) as scratch:
        file = Path(scratch) / "pending"
        file.write_bytes(data)
        before_publish()
        if json.loads(live.read_bytes())["revision"] != reviewed_revision:
            raise ValueError("Review the newer draft")
        for key in set(snapshot["assets"]):
            if hashlib.sha256((root / key).read_bytes()).hexdigest() != key:
                raise ValueError("Asset mismatch")
        # Simulate atomic no-replace publication, independent of the production store.
        os.link(file, destination)


class DocsRecoveryProposalTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.live = self.root / "original"
        self.live.write_bytes(b'{"revision":2,"children":[]}')
        self.copy = self.root / "recovered"
        key = hashlib.sha256(b"image").hexdigest()
        self.asset = self.root / key
        self.asset.write_bytes(b"image")
        self.snapshot = dict(mode="textDocument", identity="original", revision=1,
                             children=["deleted child"], assets=[key, key])

    def recover(self, callback=lambda: None, available=4096):
        restore_copy(self.root, self.snapshot, reviewed_revision=2, destination=self.copy,
                     available=available, before_publish=callback)

    def test_recover_deleted_child_as_separate_copy_and_keep_shared_asset(self):
        original = self.live.read_bytes()
        self.recover()
        restored = json.loads(self.copy.read_bytes())
        self.assertEqual(restored["children"], ["deleted child"])
        self.assertEqual(restored["identity"], "recovered")
        self.assertEqual(self.live.read_bytes(), original)
        self.assertEqual(self.asset.read_bytes(), b"image")
        self.assertEqual(len(list(self.root.iterdir())), 3)

    def test_stale_writer_and_destination_collision(self):
        with self.assertRaises(ValueError):
            self.recover(lambda: self.live.write_bytes(b'{"revision":3}'))
        self.assertFalse(self.copy.exists())
        self.assertEqual(json.loads(self.live.read_bytes())["revision"], 3)
        self.live.write_bytes(b'{"revision":2}')
        with self.assertRaises(FileExistsError):
            self.recover(lambda: self.copy.write_bytes(b"another writer"))
        self.assertEqual(self.copy.read_bytes(), b"another writer")

    def test_missing_or_damaged_asset_blocks_publication(self):
        with self.assertRaises(FileNotFoundError):
            self.recover(self.asset.unlink)
        with self.assertRaises(ValueError):
            self.recover(lambda: self.asset.write_bytes(b"bad"))
        self.assertFalse(self.copy.exists())
        self.assertTrue(self.live.exists())

    def test_interrupt_low_budget_and_non_docs(self):
        def interrupt():
            raise InterruptedError("Stopped before publish")
        with self.assertRaises(InterruptedError):
            self.recover(interrupt)
        with self.assertRaises(OSError):
            self.recover(available=0)
        for mode in ("whiteboard", "singlePage", "seamless"):
            self.snapshot["mode"] = mode
            with self.assertRaises(ValueError):
                self.recover()
        self.assertEqual(set(self.root.iterdir()), {self.live, self.asset})
