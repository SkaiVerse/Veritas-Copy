"""Run the shipping FTS5 schema and primary query with disposable rows."""
from pathlib import Path
import sqlite3
import unittest


class BoardProvenanceTests(unittest.TestCase):
    def test_title_is_not_board_content(self):
        path = Path(__file__).resolve().parents[1] / "Packages/VeritasKit/Sources/SearchCore/SQLiteFTS5Index.swift"
        source = path.read_text(encoding="utf-8-sig")
        schema = source.split("CREATE VIRTUAL TABLE IF NOT EXISTS search_fts", 1)[1].split('"""', 1)[0]
        family = source.split('static let family = """', 1)[1].split('"""', 1)[0]
        query = source.split("private func runFTSQuery", 1)[1].split('let sql = """', 1)[1].split('"""', 1)[0]
        query = query.replace(r"\(filterClause)", "").replace(r"\(srcClause)", "AND " + family + " IN (?)")
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        db.execute("CREATE VIRTUAL TABLE IF NOT EXISTS search_fts" + schema)
        def search(words, kind):
            expression = " ".join('"' + word + '"*' for word in words.split())
            return [row[7] for row in db.execute(query, (expression, kind, 60))]
        for kind in ("typed", "handwriting"):
            tags = [kind + "|board|" + str(i) + "|3" for i in range(2)]
            for tag in tags + [kind]:
                db.execute("INSERT INTO search_fts VALUES (?,?,?,?,?,?,?,?,?)",
                           ("note", "Orchid", 0, 0, 0, 1, 1, tag, "magnolia" if tag != kind else "peer"))
            self.assertCountEqual(search("magno", kind), tags)
            self.assertEqual(search("Orchid", kind), [kind])
            self.assertEqual(search("orchid magnolia", kind), [])
            self.assertEqual(search("peer", kind), [kind])
