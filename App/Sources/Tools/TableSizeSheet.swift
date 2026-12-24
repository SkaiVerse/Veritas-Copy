import SwiftUI
import DocumentModel

/// Hold the insertion point in the presenting pane while the sheet is open.
struct TableInsertionPoint<Point>: Identifiable {
    let id: UUID // document ID
    let point: Point
}

struct TableSizeSheet: View {
    let insert: (VeritasTableObject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows = 3
    @State private var columns = 3

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Text("\(rows) × \(columns)")
                        .font(.title.bold().monospacedDigit())
                        .accessibilityLabel("\(rows) rows, \(columns) columns")
                    NavigationLink {
                        SpreadsheetTablePicker { table in
                            dismiss()
                            insert(table)
                        }
                    } label: {
                        Label("Import Excel Table…", systemImage: "square.and.arrow.down")
                    }
                    grid
                    Stepper("Rows · \(rows)", value: $rows, in: 1...9)
                    Stepper("Columns · \(columns)", value: $columns, in: 1...9)
                }
                .frame(maxWidth: 360)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Custom Table")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Insert") {
                        guard let size = TableDimensions(rows: rows, columns: columns) else { return }
                        dismiss()
                        insert(VeritasTableObject(rect: size.canvasRect(center: .zero),
                                                  rows: size.rows, columns: size.columns))
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var grid: some View {
        GeometryReader { proxy in
            let side = max(1, proxy.size.width / 9)
            VStack(spacing: 0) {
                ForEach(1...9, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(1...9, id: \.self) { column in
                            let selected = row <= rows && column <= columns
                            RoundedRectangle(cornerRadius: 4)
                                .fill(selected ? Color.accentColor.opacity(0.24) : Color.secondary.opacity(0.07))
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.4)))
                                .padding(2)
                                .frame(width: side, height: side)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                rows = min(9, max(1, Int(value.location.y / side) + 1))
                columns = min(9, max(1, Int(value.location.x / side) + 1))
            })
        }
        .aspectRatio(1, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}
