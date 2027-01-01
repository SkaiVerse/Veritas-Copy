import SwiftUI
import UIKit
import DocumentModel

struct DocsTablePaper {
    let background: Color
    let foreground: Color
    var header: Color { foreground.opacity(0.055) }
}

private struct DocsTablePaperKey: EnvironmentKey {
    static let defaultValue: DocsTablePaper? = nil
}

extension EnvironmentValues {
    var docsTablePaper: DocsTablePaper? {
        get { self[DocsTablePaperKey.self] }
        set { self[DocsTablePaperKey.self] = newValue }
    }
}

extension DocsStyleRequest {
    var range: VeritasTableCellRange { selection ?? .axis(table) }

    /// One default sample is sufficient for mixed-state detection, even when
    /// a sparse grid has thousands of absent coordinates.
    func samples(in draft: VeritasTableObject) -> [VeritasTableCell] {
        let scope = range
        var cells = draft.cells.filter { scope.contains(row: $0.row, col: $0.col) }
        if cells.count < scope.cellCount { cells.append(VeritasTableCell(row: 0, col: 0)) }
        return cells
    }

    func previewMembers(limit: Int = 4) -> [VeritasTableCellCoord] {
        let scope = range
        if let members = scope.customCells { return Array(members.sorted().prefix(limit)) }
        var result = [VeritasTableCellCoord]()
        for row in scope.rowRange {
            for col in scope.colRange {
                if result.count == limit { return result }
                result.append(.init(row: row, col: col))
            }
        }
        return result
    }
}

struct DocsTableFormat: View {
    private enum Page: String {
        case cell = "Format", font = "Font", number = "Cell Format", table = "Table Style", header = "Header"
        case band = "Alternating Row Color", fill = "Cell Fill Color", ink = "Text Color"
        case tint = "Header Color", border = "Grid Color"
    }
    private struct Headers: Equatable {
        let row: Bool
        let column: Bool
    }

    @State private var capture: DocsStyleRequest
    @State private var draft: VeritasTableObject
    @State private var page: Page
    @State private var previous: Page = .cell
    @State private var column: Int
    @State private var discard = false
    @State private var currencyPicker = false
    @State private var stale = false
    @State private var calculation: TableCalculation?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @Environment(\.docsTablePaper) private var suppliedPaper
    private var paper: DocsTablePaper {
        suppliedPaper ?? DocsTablePaper(background: darkPaper ? Color(white: 0.125) : .white,
                                         foreground: darkPaper ? .white : .black)
    }
    let embedded: Bool
    let darkPaper: Bool
    let invert: Bool
    let pageTitles: [UUID: String]
    let valid: (VeritasTableObject, VeritasTableCellRange?) -> Bool
    let cancel: () -> Void
    let apply: (VeritasTableObject) -> Void

    init(request: DocsStyleRequest, headersOnly: Bool = false, embedded: Bool = false, darkPaper: Bool, invert: Bool,
         pageTitles: [UUID: String] = [:],
         valid: @escaping (VeritasTableObject, VeritasTableCellRange?) -> Bool,
         cancel: @escaping () -> Void, apply: @escaping (VeritasTableObject) -> Void) {
        _capture = State(initialValue: request)
        _draft = State(initialValue: request.table)
        _column = State(initialValue: request.range.colRange.lowerBound)
        _page = State(initialValue: headersOnly ? .header : request.tab == .table ? .table :
                      request.tab == .format ? .number : .cell)
        self.embedded = embedded
        self.darkPaper = darkPaper
        self.invert = invert
        self.pageTitles = pageTitles
        self.valid = valid
        self.cancel = cancel
        self.apply = apply
    }

    private var range: VeritasTableCellRange { capture.range }
    private var current: Bool { !stale && valid(capture.table, capture.selection) }
    private var dirty: Bool { draft != capture.table }
    private var samples: [VeritasTableCell] { capture.samples(in: draft) }

    var body: some View {
        let headers = Headers(row: draft.hasHeaderRow, column: draft.hasHeaderColumn)
        return VStack(spacing: 6) {
            HStack {
                if embedded || (page != .cell && page != .header) {
                    Button {
                        switch page {
                        case .ink, .fill, .band, .tint, .border: page = previous
                        case .cell, .header: exit()
                        default: page = .cell
                        }
                    } label: { Image(systemName: "chevron.backward").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(DocsStrings.label("Back"))
                }
                Text(DocsStrings.label(page.rawValue)).font(.headline)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.85)
                Spacer()
                Button { exit() } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                    .accessibilityLabel(DocsStrings.label("Close"))
            }
            Divider()
            if !current {
                Label(DocsStrings.label("Selection changed or locked. Reopen Format."), systemImage: "lock")
            } else {
                ScrollView {
                    content.id(page)
                        .transition(reduce ? .identity : .scale(scale: 0.96).combined(with: .opacity))
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(idealHeight: height, maxHeight: height)
                preview
            }
            Divider()
            HStack {
                Button(DocsStrings.label("Cancel"), action: cancel).keyboardShortcut(.cancelAction)
                    .frame(minHeight: 44).contentShape(Rectangle())
                Spacer()
                Text(range.docsLabel).font(.caption.monospacedDigit())
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
                Spacer()
                Button(DocsStrings.label("Apply")) {
                    guard current, dirty else { return }
                    apply(draft)
                    UIAccessibility.post(notification: .announcement, argument: "Applied to " + range.docsLabel)
                }.buttonStyle(.borderedProminent).frame(minHeight: 44).disabled(!dirty || !current)
            }.frame(minHeight: 44)
        }
        .padding(.horizontal, 14).padding(.vertical, 7).font(.subheadline)
        .modifier(DocsToolSurface())
        .background { DocsDraftDismissal(dirty: dirty && current) { discard = true } }
        .animation(reduce ? nil : .easeInOut(duration: 0.17), value: page)
        .onChange(of: current) { _, valid in if !valid { stale = true } }
        .confirmationDialog(DocsStrings.label("Discard table formatting?"), isPresented: $discard, titleVisibility: .visible) {
            Button(DocsStrings.label("Discard"), role: .destructive, action: cancel)
            Button(DocsStrings.label("Keep Editing"), role: .cancel) {}
        }
        .task(id: headers) {
            let snapshot = draft
            calculation = nil
            let next = await Task.detached(priority: .userInitiated) { TableCalculation(snapshot) }.value
            if !Task.isCancelled { calculation = next }
        }
    }

    private func exit() {
        if current && dirty { discard = true } else { cancel() }
    }

    private var height: CGFloat {
        switch page {
        case .header: return 106
        case .font: return 275
        case .band, .fill, .ink, .tint, .border: return 255
        default: return 365
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .cell: cellPanel
        case .font: fontPanel
        case .number: numberPanel
        case .table: tablePanel
        case .header: headerPanel
        default: palette
        }
    }

    private func display(_ value: ColorRGBA) -> Color {
        Color(rgba: invert ? value.invertedForDarkPaper() : value)
    }

    struct SamplePresentation: Equatable {
        let text: String
        let accessibilityValue: String
        let isJustified: Bool
        let isPage: Bool
    }

    /// Builds an exact-ID lookup table once per Format presentation without
    /// trapping on duplicate IDs or caching stale page titles on requests.
    nonisolated static func pageTitleMap(from entries: [DocsCellPages.Entry]) -> [UUID: String] {
        var titles = [UUID: String]()
        titles.reserveCapacity(entries.count)
        for entry in entries {
            titles[entry.id] = entry.title
        }
        return titles
    }

    nonisolated static func samplePresentation(
        for cell: VeritasTableCell,
        calculation: TableCalculation?,
        pageTitles: [UUID: String] = [:],
        locale: Locale = .current
    ) -> SamplePresentation {
        let address = TableAddress(cell.row, cell.col)
        if let pageID = cell.docsPageID {
            let lookup = pageTitles[pageID]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = !lookup.isEmpty ? lookup : (!fallback.isEmpty ? fallback : "Page")
            return SamplePresentation(
                text: label,
                accessibilityValue: "\(address.name), Page: \(label)",
                isJustified: false,
                isPage: true
            )
        }
        if cell.hasUnsupportedFormula {
            let shown = calculation?.display(at: address) ?? "…"
            let label = shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "\(address.name), unsupported formula"
                : "\(address.name), \(shown), unsupported formula"
            return SamplePresentation(
                text: shown,
                accessibilityValue: label,
                isJustified: false,
                isPage: false
            )
        }
        let value = calculation?.value(at: address) ?? .text(cell.isFormula == true ? "…" : cell.text)
        let text = cell.numberFormat?.display(value, locale: locale) ?? value.display
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return SamplePresentation(
            text: text,
            accessibilityValue: empty ? "\(address.name), empty" : "\(address.name), \(text)",
            isJustified: cell.alignmentRaw == 3,
            isPage: false
        )
    }

    private var preview: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(capture.previewMembers(), id: \.self) { point in
                    sample(draft.cell(row: point.row, col: point.col))
                }
            }
            .background(paper.background)
        }
        .frame(minHeight: 60)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DocsStrings.label("Selected cell preview"))
    }

    private func sample(_ cell: VeritasTableCell) -> some View {
        let address = TableAddress(cell.row, cell.col)
        let header = draft.isHeader(row: cell.row, col: cell.col)
        let pres = Self.samplePresentation(for: cell, calculation: calculation, pageTitles: pageTitles, locale: locale)
        let fg = cell.textColor.map(display) ?? paper.foreground
        let alignment: Alignment = cell.alignmentRaw == 1 ? .center : cell.alignmentRaw == 2 ? .trailing : .leading
        return VStack(spacing: 2) {
            Text(address.name).font(.caption2.monospaced())
            if pres.isPage {
                Label(pres.text, systemImage: "doc.text")
                    .font(Font(cell.docsTypeface(header: header)))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .frame(maxWidth: .infinity, alignment: alignment)
            } else if pres.isJustified {
                DocsJustifiedCell(text: pres.text.isEmpty ? " " : pres.text, cell: cell, header: header, color: UIColor(fg))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(pres.text.isEmpty ? " " : pres.text).font(Font(cell.docsTypeface(header: header)))
                    .underline(cell.isUnderline).strikethrough(cell.isStrikethrough)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .frame(maxWidth: .infinity, alignment: alignment)
            }
        }
        .padding(.horizontal, 6)
        .frame(minWidth: 122, maxWidth: typeSize.isAccessibilitySize ? 260 : 220, minHeight: 56)
        .foregroundStyle(fg)
        .background(draft.fillColor(for: cell).map(display) ?? (header ? paper.header : .clear))
        .overlay {
            Rectangle().strokeBorder(draft.hasCustomBorder ? display(draft.borderColor) : DocsGridLayout.ruleColor(darkPaper: darkPaper),
                                     lineWidth: draft.hasCustomBorder ? CGFloat(draft.borderWidth) * 0.7 : DocsGridLayout.ruleWidth)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pres.accessibilityValue)
    }

    private func link(_ name: String, _ target: Page, value: String = "") -> some View {
        Button { previous = page; page = target } label: {
            HStack {
                Text(name)
                Spacer()
                if !value.isEmpty { Text(value).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 10).frame(minHeight: 44)
                .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func effectiveFontName(_ cell: VeritasTableCell) -> String? {
        cell.docsCode == true ? DocsTableFace.mono.rawValue : cell.docsFont
    }

    private func setFontFace(_ name: String?) {
        draft.applyDocsTrait(\.docsFont, value: name, range: range)
        draft.applyDocsTrait(\.docsCode, value: nil, range: range)
    }

    private var cellPanel: some View {
        let cells = samples
        let alignments = Set(cells.map(\.alignmentRaw))
        let names = Set(cells.map(effectiveFontName))
        let formats = Set(cells.map(\.numberFormat))
        let firstFormat: TableNumberFormat? = formats.first ?? nil
        let format = formats.count > 1 ? DocsStrings.label("Mixed") : (firstFormat?.kind.rawValue.capitalized ?? DocsStrings.label("Plain Text"))
        return VStack(spacing: 7) {
            HStack(spacing: 0) {
                trait("Bold", "bold", \.isBold, cells)
                trait("Italic", "italic", \.isItalic, cells)
                trait("Strikethrough", "strikethrough", \.isStrikethrough, cells)
                trait("Underline", "underline", \.isUnderline, cells)
                let code = Set(cells.map { $0.docsCode == true })
                option("Code", "chevron.left.forwardslash.chevron.right", code == [true], code.count > 1) {
                    draft.applyDocsTrait(\.docsCode, value: code == [true] ? nil : true, range: range)
                }
            }
            HStack(spacing: 0) {
                ForEach(0...3, id: \.self) { i in
                    option(["Left", "Center", "Right", "Justified"][i],
                           ["text.alignleft", "text.aligncenter", "text.alignright", "text.justify"][i],
                           alignments == [i], alignments.count > 1) {
                        draft.applyDocsTrait(\.alignmentRaw, value: i, range: range)
                    }
                }
            }
            Divider().padding(.vertical, 2)
            link("Aa  " + (names.count > 1 ? DocsStrings.label("Mixed") : ((names.first ?? nil) ?? DocsStrings.label("Default Font"))), .font)
            Text(DocsStrings.label("Cell Format")).font(.caption.smallCaps()).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            link(format, .number)
            Divider().padding(.vertical, 2)
            Text(DocsStrings.label("Cell Style")).font(.caption.smallCaps()).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            colorRow(.band)
            colorRow(.fill)
            colorRow(.ink)
            Divider().padding(.vertical, 2)
            link(DocsStrings.label("Table Style"), .table)
            Button(DocsStrings.label("Clear Cell Style")) {
                draft.clearFormatting { range.contains(row: $0, col: $1) }
            }.frame(minHeight: 44)
        }
    }

    private func option(_ title: String, _ icon: String, _ active: Bool, _ mixed: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? Color.cyan.opacity(0.2) : Color.secondary.opacity(0.1))
                .overlay(alignment: .bottom) { if mixed { Capsule().fill(Color.cyan).frame(width: 10, height: 2) } }
        }.buttonStyle(.plain)
            .accessibilityLabel(DocsStrings.label(title))
            .accessibilityValue(DocsStrings.label(mixed ? "Mixed" : active ? "On" : "Off"))
    }

    private func trait(_ title: String, _ icon: String, _ key: WritableKeyPath<VeritasTableCell, Bool>,
                       _ cells: [VeritasTableCell]) -> some View {
        let flags = Set(cells.map { $0[keyPath: key] })
        return option(title, icon, flags == [true], flags.count > 1) {
            draft.applyDocsTrait(key, value: flags != [true], range: range)
        }
    }

    private func check(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fontPanel: some View {
        let names = Set(samples.map(effectiveFontName))
        let sizes = Set(samples.map(\.fontSize))
        let size: Double = sizes.count == 1 ? sizes.first ?? 15 : 15
        return VStack(spacing: 2) {
            check(DocsStrings.label("Default Font"), selected: names == [nil]) { setFontFace(nil) }
            ForEach(DocsTableFace.allCases, id: \.self) { face in
                check(face.rawValue, selected: names == [face.rawValue]) {
                    setFontFace(face.rawValue)
                }
            }
            Stepper(sizes.count > 1 ? "Size · Mixed" : "Size · \(size.formatted()) pt",
                    value: Binding(get: { size }, set: { draft.applyDocsTrait(\.fontSize, value: $0, range: range) }),
                    in: 10...72)
        }
    }

    private func setFormat(_ format: TableNumberFormat?) {
        if format == nil { draft.setNumberFormat(nil) { range.contains(row: $0, col: $1) } }
        else { draft.applyDocsTrait(\.numberFormat, value: format, range: range) }
    }

    private var numberPanel: some View {
        let formats = Set(samples.map(\.numberFormat))
        let value = formats.count == 1 ? formats.first ?? nil : nil
        return VStack(spacing: 3) {
            if formats.count > 1 { Text(DocsStrings.label("Mixed")).foregroundStyle(.secondary) }
            check(DocsStrings.label("Plain Text"), selected: formats == [nil]) { setFormat(nil) }
            ForEach([TableNumberFormat.Kind.number, .percent, .currency], id: \.self) { kind in
                check(DocsStrings.label(kind.rawValue.capitalized), selected: value?.kind == kind) {
                    if value?.kind != kind {
                        setFormat(TableNumberFormat(kind, places: value?.places ?? 2, grouping: value?.grouping ?? true,
                                                    currencyCode: locale.currency?.identifier ?? "USD"))
                    }
                }
            }
            if let value { precision(value) }
        }
    }

    private func precision(_ value: TableNumberFormat) -> some View {
        VStack {
            Stepper("Decimal Places · \(value.places)", value: Binding(get: { value.places }, set: {
                setFormat(TableNumberFormat(value.kind, places: $0, grouping: value.grouping, currencyCode: value.currencyCode))
            }), in: TableNumberFormat.precisionRange)
            Toggle(DocsStrings.label("Group Thousands"), isOn: Binding(get: { value.grouping }, set: {
                setFormat(TableNumberFormat(value.kind, places: value.places, grouping: $0, currencyCode: value.currencyCode))
            }))
            if value.kind == .currency {
                Button { currencyPicker = true } label: {
                    LabeledContent(DocsStrings.label("Currency"), value: value.currencyCode)
                }
                .sheet(isPresented: $currencyPicker) {
                    NavigationStack {
                        TableCurrencyList(code: Binding(get: { value.currencyCode }, set: {
                            setFormat(TableNumberFormat(.currency, places: value.places, grouping: value.grouping, currencyCode: $0))
                        }))
                        .toolbar { Button(DocsStrings.label("Cancel")) { currencyPicker = false } }
                    }
                }
                Text(DocsStrings.label("Changing currency does not convert amounts.")).font(.caption)
            }
            if value.kind == .percent { Text(DocsStrings.label("1 represents 100%.")).font(.caption) }
        }
    }

    private var headerPanel: some View {
        VStack(spacing: 12) {
            Toggle(isOn: Binding(get: { draft.hasHeaderRow }, set: {
                draft.setHeaders(row: $0, column: draft.hasHeaderColumn)
            })) { Label(DocsStrings.label("Header Row"), systemImage: "rectangle.topthird.inset.filled") }
            Toggle(isOn: Binding(get: { draft.hasHeaderColumn }, set: {
                draft.setHeaders(row: draft.hasHeaderRow, column: $0)
            })) { Label(DocsStrings.label("Header Column"), systemImage: "rectangle.leftthird.inset.filled") }
        }.tint(.cyan).padding(.vertical, 6)
    }

    private var tablePanel: some View {
        VStack(spacing: 5) {
            headerPanel
            colorRow(.band)
            colorRow(.tint)
            colorRow(.border)
            Stepper("Grid Weight · \(draft.borderWidth.formatted()) pt", value: $draft.borderWidth, in: 1...4, step: 0.25)
            Button(DocsStrings.label("Reset Table Appearance")) { draft.resetTableAppearance() }.frame(minHeight: 44)
            if draft.columns > 1 { widths }
            link(DocsStrings.label("Cell Formatting"), .cell)
        }
    }

    private var widths: some View {
        let divider = min(column + 1, draft.columns - 1)
        let sign = column == divider ? -1.0 : 1.0
        let width = draft.columnLayout(width: CGFloat(draft.rect.width)).width(column)
        return VStack {
            Picker(DocsStrings.label("Column"), selection: $column) {
                ForEach(0..<draft.columns, id: \.self) { i in Text(String(TableAddress(0, i).name.dropLast())).tag(i) }
            }
            Stepper("Width · \(Double(width).formatted(.number.precision(.fractionLength(1)))) pt",
                    onIncrement: { draft.resizeDivider(divider, by: sign) },
                    onDecrement: { draft.resizeDivider(divider, by: -sign) })
            Button(DocsStrings.label("Reset Column Size")) { draft.resetColumnWidth(column) }.frame(minHeight: 44)
            Button(DocsStrings.label("Equalize All Columns")) { draft.equalizeColumns() }.frame(minHeight: 44)
        }
    }

    private func colors(_ target: Page) -> Set<ColorRGBA?> {
        switch target {
        case .ink: return Set(samples.map(\.textColor))
        case .fill: return Set(samples.map(\.fillColor))
        case .tint: return [draft.headerColor]
        case .border: return [draft.borderColor]
        default: return [draft.bandColor]
        }
    }

    private func colorRow(_ target: Page) -> some View {
        let choices = colors(target)
        let color = choices.count == 1 ? choices.first ?? nil : nil
        return Button { previous = page; page = target } label: {
            HStack {
                Text(DocsStrings.label(target.rawValue))
                Spacer()
                if choices.count > 1 { Text(DocsStrings.label("Mixed")).foregroundStyle(.secondary) }
                RoundedRectangle(cornerRadius: target == .ink ? 12 : 6)
                    .fill(color.map(display) ?? .clear)
                    .overlay(RoundedRectangle(cornerRadius: target == .ink ? 12 : 6)
                        .stroke(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center), lineWidth: 2))
                    .frame(width: 22, height: 22)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func paint(_ color: ColorRGBA?, target: Page) {
        switch target {
        case .ink: draft.applyDocsTrait(\.textColor, value: color, range: range)
        case .fill: draft.applyDocsTrait(\.fillColor, value: color, range: range)
        case .tint: draft.headerColor = color
        case .border: draft.borderColor = color ?? VeritasTableObject.defaultBorderColor
        default: draft.bandColor = color
        }
    }

    nonisolated static let swatches = [
        "353638", "57585B", "858689", "E45BF6", "459BFA", "09C7DF",
        "929396", "BDBEC0", "F2F2F4", "F3C9FB", "BAD9FE", "96F1FB",
        "30D9C0", "48DB9D", "FFE576", "FFC623", "FF5259", "FF90C4",
        "B5F6EC", "BDF9DF", "FFF69B", "FFF0BD", "FFDADC"
    ]

    nonisolated static func swatchName(_ hex: String) -> String {
        switch hex.uppercased() {
        case "353638": return "Charcoal"
        case "57585B": return "Graphite"
        case "858689": return "Slate Gray"
        case "E45BF6": return "Magenta"
        case "459BFA": return "Sky Blue"
        case "09C7DF": return "Cyan"
        case "929396": return "Medium Gray"
        case "BDBEC0": return "Silver Gray"
        case "F2F2F4": return "Light Gray"
        case "F3C9FB": return "Light Lavender"
        case "BAD9FE": return "Light Blue"
        case "96F1FB": return "Light Cyan"
        case "30D9C0": return "Teal"
        case "48DB9D": return "Mint Green"
        case "FFE576": return "Warm Yellow"
        case "FFC623": return "Amber"
        case "FF5259": return "Coral Red"
        case "FF90C4": return "Rose Pink"
        case "B5F6EC": return "Pale Teal"
        case "BDF9DF": return "Pale Mint"
        case "FFF69B": return "Pale Yellow"
        case "FFF0BD": return "Cream"
        case "FFDADC": return "Blush Pink"
        default: return "Color \(hex)"
        }
    }

    struct PaletteState: Equatable {
        let uniform: ColorRGBA?
        let isMixed: Bool
        let pickerSeed: ColorRGBA
    }

    nonisolated static func paletteState(from selected: Set<ColorRGBA?>, defaultColor: ColorRGBA) -> PaletteState {
        if selected.count == 1, let sole = selected.first {
            return PaletteState(uniform: sole, isMixed: false, pickerSeed: sole ?? defaultColor)
        }
        return PaletteState(uniform: nil, isMixed: selected.count > 1, pickerSeed: defaultColor)
    }

    private func defaultPickerColor(for target: Page) -> ColorRGBA {
        switch target {
        case .band: return ColorRGBA(hex: "#09C7DF", alpha: 0.25)
        case .border: return draft.borderColor
        case .fill: return darkPaper ? ColorRGBA(r: 0.125, g: 0.125, b: 0.125, a: 1) : ColorRGBA(r: 1, g: 1, b: 1, a: 1)
        case .tint: return ColorRGBA(hex: "#858689", alpha: 0.2)
        default: return darkPaper ? ColorRGBA(r: 1, g: 1, b: 1, a: 1) : ColorRGBA.black
        }
    }

    private var palette: some View {
        let target = page
        let selected = colors(target)
        let state = Self.paletteState(from: selected, defaultColor: defaultPickerColor(for: target))
        let currentColor = state.pickerSeed
        return VStack {
            if state.isMixed {
                Text("Mixed selection. Choose a color to apply to all selected cells.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 6) {
                ForEach(Self.swatches, id: \.self) { hex in
                    let color = ColorRGBA(hex: "#" + hex, alpha: target == .band ? 0.25 : 1)
                    Button { paint(color, target: target); page = previous } label: {
                        RoundedRectangle(cornerRadius: target == .ink ? 20 : 8)
                            .fill(display(color)).frame(minHeight: 44)
                            .overlay {
                                if selected == [color] { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .black) }
                            }
                    }
                    .accessibilityLabel("\(target.rawValue), \(Self.swatchName(hex))")
                    .accessibilityAddTraits(selected == [color] ? .isSelected : [])
                }
                ColorPicker(DocsStrings.label("Custom Color"), selection: Binding(get: { Color(rgba: currentColor) }, set: { value in
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    if UIColor(value).getRed(&r, green: &g, blue: &b, alpha: &a) {
                        paint(ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a)), target: target)
                    }
                })).labelsHidden().frame(minWidth: 44, minHeight: 44)
            }.buttonStyle(.plain)
            Button(DocsStrings.label("Automatic")) { paint(nil, target: target); page = previous }.frame(minHeight: 44)
        }
    }
}
