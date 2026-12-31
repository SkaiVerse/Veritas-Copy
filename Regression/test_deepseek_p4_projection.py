"""Portable P4 projection guards for DeepSeek-owned Collection surfaces.

Cases: CL-117, CL-105, CL-114, CL-109, ST-07.
These checks protect the single visible-field projection shared by the
Collection table header, grouped/ungrouped rows and footer, plus per-view
width isolation. They do not claim SwiftUI pixels, RTL or device input.
"""
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class DeepSeekP4ProjectionTests(unittest.TestCase):
    def test_visible_field_projection_is_shared_by_all_table_bands(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        self.assertIn("private var visibleFields: [CollectionField] { projection.result.fields }", table)
        body = table.split("var body: some View {", 1)[1].split("private func apply(", 1)[0]
        self.assertIn("let fields = visibleFields", body)
        # Header, empty state and footer consume the same visible projection.
        self.assertIn("headerRow(fields, extra: extraPerCol)", body)
        self.assertIn("emptyState(extra: extraPerCol, fields: fields)", body)
        self.assertIn("footerRow(fields, extra: extraPerCol)", body)
        # Grouped and ungrouped rows go through positionedRow, never a second field list.
        self.assertIn("positionedRow(row, group: entry.group, ordinal: entry.ordinal", body)
        self.assertIn("groupHeader(entry.group, field: gf, visibleCount: entry.rows.count)", body)
        positioned = table.split("private func positionedRow(", 1)[1].split("private func positionActions(", 1)[0]
        self.assertIn("dataRow(row, displayNumber: localIndex + 1, fields: visibleFields, extra: extra, groupID: group.id)", positioned)
        self.assertNotIn("projection.item.fields", positioned)
        header = table.split("private func headerRow(", 1)[1].split("private func rowsArea(", 1)[0]
        self.assertIn("ForEach(Array(fields.enumerated()), id: \\.element.id)", header)
        self.assertNotIn("projection.item.fields", header)
        footer = table.split("private func footerRow(", 1)[1].split("struct DocsSummaryFooterCell", 1)[0]
        self.assertIn("ForEach(Array(fields.enumerated()), id: \\.element.id)", footer)
        self.assertNotIn("projection.item.fields", footer)
        data_row = table.split("private func dataRow(", 1)[1].split("@ViewBuilder", 1)[0]
        self.assertIn("ForEach(Array(fields.enumerated()), id: \\.element.id)", data_row)
        self.assertIn("DocsRecordDraft.titleField(in: projection.item.fields)?.id", data_row)
        self.assertIn("field.id == titleID", data_row)
        actions = table.split("private func positionActions(", 1)[1].split("private func dataRow(", 1)[0]
        self.assertIn('Button("Open Record"', actions)
        self.assertIn("onOpenRecordWithOrigin(row.id, String(describing: group.id), index)", actions)
        self.assertIn("if !readOnly", actions)

    def test_saved_widths_are_per_view_field_and_survive_hidden_slots(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        self.assertIn("if let saved = projection.view.configuration.docsFieldWidths?[field.id] { return CGFloat(saved) }", table)
        self.assertIn("try next.configuration.setDocsWidth(width.map { Double(max(80, min(720, $0))) }, field: field)", table)
        widths = table.split("struct DocsTableWidths: Equatable", 1)[1].split("struct DocsRowLift", 1)[0]
        self.assertIn("private var values: [UUID: [UUID: CGFloat]] = [:]", widths)
        self.assertIn("if let preview, preview.view == view, preview.field == field, preview.width.isFinite", widths)
        self.assertIn("return values[view]?[field] ?? automatic", widths)
        self.assertIn("values[view, default: [:]][field] = bounded(width)", widths)
        # Header, row cells and footer pass the field ID through displayWidth;
        # resize previews are isolated by view and field.
        self.assertIn("tableWidths.width(view: projection.view.id, field: field.id,", table)
        self.assertEqual(table.count("displayWidth(field, index, extra)"), 3)
        self.assertIn("state = .init(view: view, field: field.id, width: base + sign * input.translation.width)", table)
        # Model: hidden fields keep their optional stored width slot for the view.
        configuration = read("Packages/VeritasKit/Sources/DocumentModel/CollectionViewConfiguration.swift")
        self.assertIn("public private(set) var docsFieldWidths: [UUID: Double]?", configuration)
        self.assertIn("next[field] = width", configuration)
        self.assertIn("docsFieldWidths?[field] = nil", configuration)
        self.assertIn("ids.isSuperset(of: widths.keys)", configuration)
        # The reviewed package test exercises grouped and peer views with hidden B.
        test = read("Packages/VeritasKit/Tests/VeritasKitTests/CollectionProjectionOrderTests.swift")
        self.assertIn("func testUngroupedVisibleFieldOrderWidthsFilterAndStoredSchemaRemainStable()", test)
        self.assertIn("func testGroupedVisibleFieldOrderWidthsFilterAndPeerViewRemainStable()", test)
        self.assertIn("assertWidths(peerWidths", test)
        self.assertIn("XCTUnwrap(alphaGroup", test)
        self.assertIn("fixture.item.records.indices.contains(row.index)", test)
        self.assertIn("guard fixture.records.indices.contains(index) else", test)
        self.assertNotIn("result.groups[", test)


if __name__ == "__main__":
    unittest.main()
