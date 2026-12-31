from pathlib import Path
import re
import sqlite3
import unittest


ROOT = Path(__file__).resolve().parents[1]


class CodexIndexRecoveryTests(unittest.TestCase):
    def test_atomic_clear_statements_rollback_on_state_failure(self):
        source = (ROOT / "Packages/VeritasKit/Sources/SearchCore/SQLiteFTS5Index.swift").read_text(encoding="utf-8")
        clear = source.split("public func clearAll() throws", 1)[1].split("///", 1)[0]
        commands = re.findall(r'execute\("([^"]+)"\)', clear)
        self.assertIn("throw error", clear)
        self.assertNotIn('try? execute("DELETE', clear)
        db = sqlite3.connect(":memory:", isolation_level=None)
        self.addCleanup(db.close)
        db.executescript("""
            CREATE TABLE search_fts(content);
            CREATE TABLE indexed_page_state(signature);
            INSERT INTO search_fts VALUES ('fixture');
            INSERT INTO indexed_page_state VALUES ('stamp');
            CREATE TRIGGER refuse BEFORE DELETE ON indexed_page_state
            BEGIN SELECT RAISE(ABORT, 'fixture'); END;
        """)
        def clear_all():
            try:
                for statement in commands[:-1]:
                    db.execute(statement)
            except sqlite3.DatabaseError:
                db.execute(commands[-1])
                raise

        with self.assertRaisesRegex(sqlite3.IntegrityError, "fixture"):
            clear_all()
        self.assertFalse(db.in_transaction)
        for table in ("search_fts", "indexed_page_state"):
            self.assertEqual(db.execute("SELECT count(*) FROM " + table).fetchone(), (1,))
        db.execute("DROP TRIGGER refuse")
        clear_all()
        self.assertFalse(db.in_transaction)
        for table in ("search_fts", "indexed_page_state"):
            self.assertEqual(db.execute("SELECT count(*) FROM " + table).fetchone(), (0,))

    def test_preflight_precedes_cache_writes_and_work_cancellation(self):
        source = (ROOT / "App/Sources/HandwritingSearch/VisionOCRIndexer.swift").read_text(encoding="utf-8")
        reconcile, rebuild = source.split("public func rebuildAllActiveNotes(", 1)
        self.assertLess(reconcile.index("meta.id == owner"), reconcile.index("activeMetaByID[meta.id]"))
        self.assertLess(reconcile.index("guard complete, !store.requiresRestoreRecovery"),
                        reconcile.index("ftsIndex.deleteStaleEntries"))
        self.assertIn("defer { completion() }", reconcile)
        self.assertNotIn("text-blocks-4-live-private-destinations", reconcile)
        self.assertLess(rebuild.index("doc.id == id"), rebuild.index("try ftsIndex.clearAll()"))
        self.assertLess(rebuild.index("try ftsIndex.clearAll()"), rebuild.index("work.cancel()"))
        self.assertNotIn("try? ftsIndex.clearAll()", rebuild)
