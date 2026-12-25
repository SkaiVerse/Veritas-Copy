import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import DocumentModel

/// The drag contains no property values or page text. A fresh session must still
/// validate every identity, the current revision and membership before writing.
private struct BoardDrag: Codable, Transferable {
    let source: CollectionCardSource

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.veritas.notes.collection-card", conformingTo: .data))
            .visibility(.ownProcess)
    }
}

struct CollectionCard: View {
    let record: CollectionRecord
    let fields: [CollectionField]
    let palette: VeritasThemePalette
    var docsGallery = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                if docsGallery, let data = record.docsCoverJPEG {
                    DocsCoverView(data: data, pixels: 540).frame(height: 136)
                }
                if let first = fields.first {
                    Label(first.display(record.values[first.id]) ?? "Untitled record", systemImage: first.kind.symbol)
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(3)
                        .accessibilityLabel("\(first.name), \(first.display(record.values[first.id]) ?? "Blank")")
                } else {
                    Label("Record", systemImage: "doc.text").font(.headline)
                }
                if let page = record.pageText, !page.isEmpty {
                    Text(String(page.prefix(240))).font(.subheadline).lineLimit(3)
                        .foregroundStyle(palette.secondaryText)
                }
                if fields.count > 1 {
                    Divider()
                    ForEach(fields.dropFirst()) { field in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(field.name).font(.caption).foregroundStyle(palette.secondaryText)
                            Text(field.display(record.values[field.id]) ?? "—").font(.subheadline)
                                .foregroundStyle(palette.primaryText).lineLimit(2)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open record page")
    }
}

struct CollectionBoardView: View {
    let item: VeritasCollection
    let view: CollectionSavedView
    let field: CollectionField
    let result: CollectionViewResult
    let palette: VeritasThemePalette
    let open: (CollectionRecord) -> Void
    let create: (CollectionRecord) -> Void
    let move: (CollectionCardSource, UUID?, Bool) -> Void
    @ScaledMetric(relativeTo: .body) private var columnWidth: CGFloat = 274
    @State private var dropTarget: UUID?
    @State private var clearing: CollectionCardSource?
    @State private var failure: String?

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(result.groups) { group in
                        column(group)
                            .frame(width: min(columnWidth, max(180, geometry.size.width - 38)),
                                   height: max(1, geometry.size.height - 16), alignment: .top)
                    }
                }.padding(.horizontal).padding(.vertical, 8)
            }
        }
        .collectionError($failure)
        .confirmationDialog("Clear all choices for \(field.name)?", isPresented: Binding(
            get: { clearing != nil }, set: { if !$0 { clearing = nil } }
        ), titleVisibility: .visible, presenting: clearing) { source in
            Button("Move to Unassigned", role: .destructive) { move(source, nil, true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The record will leave every assigned column for this field.")
        }
    }

    private func column(_ group: CollectionViewResult.Group) -> some View {
        let destination = group.choiceID
        // Choice and field IDs are unique within the Collection.
        let targetID = destination ?? field.id
        let name = field.display(group.id) ?? "Unassigned"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name).font(.headline).foregroundStyle(palette.primaryText).lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityLabel("\(name), \(group.rows.count) records")
                Text("\(group.rows.count)").font(.subheadline.monospacedDigit()).accessibilityHidden(true)
                    .foregroundStyle(palette.secondaryText)
                Spacer(minLength: 0)
                Button {
                    do { create(try view.newCard(in: item.fields, column: destination)) }
                    catch { failure = collectionErrorMessage(error) }
                } label: {
                    Image(systemName: "plus.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("Add record to \(name)")
            }
            ScrollView {
                LazyVStack(spacing: 10) {
                    if group.rows.isEmpty {
                        Text(view.configuration.filters.isEmpty ? "No records" : "No matching records")
                            .font(.subheadline).foregroundStyle(palette.secondaryText).padding()
                    }
                    ForEach(group.rows) { row in
                        boardCard(item.records[row.index], row: row.index, column: destination)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .background(palette.cardBorder.opacity(0.25), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            if dropTarget == targetID {
                RoundedRectangle(cornerRadius: 16).strokeBorder(palette.accentBlue, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: BoardDrag.self) { drags, _ in
            guard drags.count == 1, let source = drags.first?.source,
                  source.collectionID == item.id, source.revision == item.revision,
                  source.viewID == view.id, source.column != destination else { return false }
            requestMove(source, to: destination)
            return true
        } isTargeted: { active in
            if active { dropTarget = targetID }
            else if dropTarget == targetID { dropTarget = nil }
        }
    }

    private func boardCard(_ record: CollectionRecord, row: Int, column: UUID?) -> some View {
        let source = CollectionCardSource(item: item, viewID: view.id, recordID: record.id, column: column)
        return VStack(alignment: .trailing, spacing: 0) {
            CollectionCard(record: record, fields: result.fields, palette: palette) { open(record) }
                .draggable(BoardDrag(source: source))
            Menu {
                ForEach(result.groups) { destination in
                    if destination.choiceID != column {
                        Button(field.display(destination.id) ?? "Unassigned") {
                            requestMove(source, to: destination.choiceID)
                        }
                    }
                }
            } label: {
                Label("Move", systemImage: "arrow.left.arrow.right").font(.subheadline)
                    .frame(minHeight: 44).padding(.horizontal, 10)
            }
            .accessibilityLabel("Move record \(row + 1) to another \(field.name) column")
        }
    }

    private func requestMove(_ source: CollectionCardSource, to destination: UUID?) {
        if destination == nil, field.kind == .multipleChoice,
           let record = item.records.first(where: { $0.id == source.recordID }),
           case .multipleChoice(let choices) = record.values[field.id], choices.count > 1 {
            clearing = source
        } else {
            move(source, destination, false)
        }
    }
}

private extension CollectionViewResult.Group {
    var choiceID: UUID? {
        if case .singleChoice(let id) = self.id { return id }
        return nil
    }
}
