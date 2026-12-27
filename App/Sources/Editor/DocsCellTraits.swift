import SwiftUI
import DocumentModel

enum DocsSwatch: String, CaseIterable, Identifiable {
    case yellow, blue, green, pink, purple, orange, silver, slate
    var id: Self { self }
    private var colors: (String, String) {
        switch self {
        case .yellow: return ("#FEF08A", "#926300")
        case .blue: return ("#BAE6FD", "#145DC3")
        case .green: return ("#BBF7D0", "#127345")
        case .pink: return ("#FBCFE8", "#BC2759")
        case .purple: return ("#DDD6FE", "#693BCD")
        case .orange: return ("#FED7AA", "#B94708")
        case .silver: return ("#E2E8F0", "#687589")
        case .slate: return ("#334155", "#172435")
        }
    }
    var fill: ColorRGBA { ColorRGBA(hex: colors.0) }
    var ink: ColorRGBA { ColorRGBA(hex: colors.1) }
}

struct DocsColorStrip: View {
    let title: String
    let mixed: Bool
    let current: ColorRGBA?
    let choose: (ColorRGBA?) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                swatch("Automatic", nil)
                ForEach(DocsSwatch.allCases) { item in
                    swatch(item.rawValue.capitalized, title == "Fill" ? item.fill : item.ink)
                }
            }
        }.buttonStyle(.plain)
    }

    private func swatch(_ name: String, _ value: ColorRGBA?) -> some View {
        let active = !mixed && current == value
        return Button { choose(value) } label: {
            ZStack {
                if let value { Circle().fill(Color(rgba: value)).frame(width: 30, height: 30) }
                else { Image(systemName: "slash.circle").font(.title2) }
                if active {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black)
                }
            }.frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("\(title), \(name)").accessibilityAddTraits(active ? .isSelected : [])
    }
}

extension VeritasTableObject {
    mutating func applyDocsTrait<T>(_ key: WritableKeyPath<VeritasTableCell, T>, value: T,
                                    range: VeritasTableCellRange) {
        guard !isLocked, range.fits(self) else { return }
        var missing = range.resolvedCells
        for i in cells.indices {
            if missing.remove(.init(row: cells[i].row, col: cells[i].col)) != nil {
                cells[i][keyPath: key] = value
            }
            if missing.isEmpty { break }
        }
        for coord in missing.sorted() {
            var cell = VeritasTableCell(row: coord.row, col: coord.col)
            cell[keyPath: key] = value
            cells.append(cell)
        }
    }
}

struct DocsCellTraits: View {
    @Binding var table: VeritasTableObject
    let range: VeritasTableCellRange
    private var selected: [VeritasTableCell] {
        let materialized = table.cells.filter { range.contains(row: $0.row, col: $0.col) }
        if materialized.count < range.resolvedCells.count {
            return materialized + [VeritasTableCell(row: 0, col: 0)]
        }
        return materialized
    }

    var body: some View {
        let values = selected
        let alignments = Set(values.map(\.alignmentRaw))
        HStack {
            trait("Bold", "bold", \.isBold, values)
            trait("Italic", "italic", \.isItalic, values)
            trait("Underline", "underline", \.isUnderline, values)
            trait("Strikethrough", "strikethrough", \.isStrikethrough, values)
        }.buttonStyle(.borderless)
        Picker("Alignment", selection: Binding(get: { alignments.count == 1 ? alignments.first ?? 0 : -1 },
            set: { table.applyDocsTrait(\.alignmentRaw, value: $0, range: range) })) {
            if alignments.count > 1 { Text("Mixed").tag(-1).disabled(true) }
            Text("Left").tag(0)
            Text("Center").tag(1)
            Text("Right").tag(2)
        }
    }

    private func trait(_ title: String, _ icon: String, _ key: WritableKeyPath<VeritasTableCell, Bool>,
                       _ cells: [VeritasTableCell]) -> some View {
        let flags = Set(cells.map { $0[keyPath: key] })
        let active = flags == [true]
        return Button { table.applyDocsTrait(key, value: !active, range: range) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.accentColor.opacity(active ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 8))
        }.accessibilityLabel(title).accessibilityValue(flags.count > 1 ? "Mixed" : active ? "On" : "Off")
    }
}
