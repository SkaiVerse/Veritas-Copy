import SwiftUI
import UIKit
import UniformTypeIdentifiers
import DocumentModel
import FileParsers

struct DocsMarkdownRequest: Identifiable {
    let insertion: DocsInsertion
    let url: URL
    var id: UUID { insertion.id }
}

struct DocsMarkdownReview: Identifiable {
    let insertion: DocsInsertion
    let staged: StagedMarkdownImport
    var id: UUID { insertion.id }
}

/// Isolated staged Markdown import payload for modern Docs (`D04.4`).
/// Leaves protected `LibraryRootView` / `UniversalFileImportPicker` and existing
/// `TXT`/`CSV`/`RTF`/`DOCX`/`XLSX`/`PPTX`/`EPUB`/`FB2`/`MOBI`/`PDF` flows untouched.
struct StagedMarkdownImport: Identifiable {
    let id = UUID()
    let sourceFilename: String
    let parsed: ParsedMarkdownDocument
    let document: VeritasDocument
    let warnings: [String]
}

@MainActor
enum DocsMarkdownImportBridge {
    nonisolated static func readSource(from url: URL) async throws -> ParsedMarkdownDocument {
        try Task.checkCancellation()
        guard url.isFileURL else { throw FileParseError.unsupportedFormat("remote Markdown") }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension
        guard MarkdownImporter.isMarkdownExtension(ext) else {
            throw FileParseError.unsupportedFormat(ext.isEmpty ? "file" : ext)
        }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > MarkdownImporter.maxFileBytes { throw MarkdownImporter.Limit.file }
        var data = Data()
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try readLimited(into: &data) { try handle.read(upToCount: $0) }
        } catch is CancellationError {
            throw CancellationError()
        } catch let limit as MarkdownImporter.Limit {
            throw limit
        } catch {
            throw FileParseError.corruptFile(url.lastPathComponent)
        }
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        return try MarkdownImporter.parse(data: data, fallbackTitle: fallbackTitle)
    }

    /// File size metadata can be missing or stale. Probe one byte past
    /// the capacity without retaining it, even when the provider short-reads.
    nonisolated static func readLimited(into data: inout Data, read: (Int) throws -> Data?) throws {
        while true {
            try Task.checkCancellation()
            let remaining = MarkdownImporter.maxFileBytes - data.count
            guard remaining >= 0 else { throw MarkdownImporter.Limit.file }
            guard let chunk = try read(min(256 * 1024, remaining + 1)), !chunk.isEmpty else { return }
            guard chunk.count <= remaining else { throw MarkdownImporter.Limit.file }
            data.append(chunk)
        }
    }

    static func stage(_ parsed: ParsedMarkdownDocument, from url: URL, dark: Bool, width: CGFloat) async throws -> StagedMarkdownImport {
        try Task.checkCancellation()
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let doc = try await buildDocument(from: parsed, fallbackTitle: fallbackTitle, dark: dark, width: width)
        return StagedMarkdownImport(
            sourceFilename: url.lastPathComponent,
            parsed: parsed,
            document: doc,
            warnings: parsed.warnings
        )
    }

    static func buildDocument(
        from parsed: ParsedMarkdownDocument,
        fallbackTitle: String,
        dark: Bool,
        width: CGFloat
    ) async throws -> VeritasDocument {
        try Task.checkCancellation()
        guard parsed.blocks.count <= MarkdownImporter.maxBlocks else { throw MarkdownImporter.Limit.structure }
        var remaining = MarkdownImporter.maxGridCells
        var runsLeft = MarkdownImporter.maxInlineRuns
        for item in parsed.blocks {
            switch item {
            case let .table(headers, rows):
                let columns = max(1, headers.count)
                guard rows.count < remaining / columns, rows.allSatisfy({ $0.count <= columns }) else {
                    throw MarkdownImporter.Limit.grid
                }
                remaining -= (rows.count + 1) * columns
            case let .paragraph(runs), let .heading(_, runs), let .listItem(_, _, _, runs), let .blockquote(runs):
                guard runs.count <= runsLeft else { throw MarkdownImporter.Limit.structure }
                runsLeft -= runs.count
            default: break
            }
        }
        let fg: UIColor = dark
            ? UIColor(white: 0.93, alpha: 1)
            : UIColor(red: 0.11, green: 0.12, blue: 0.14, alpha: 1)

        var lines = [NSMutableAttributedString]()
        var blocks = [TextBlock]()
        var tables = [VeritasTableObject]()
        var runningUTF16 = 0

        func styledRuns(_ runs: [ParsedMarkdownDocument.InlineRun], size: CGFloat, baseBold: Bool = false, italicPrefix: Bool = false) async throws -> NSMutableAttributedString {
            let line = NSMutableAttributedString()
            for (index, run) in runs.enumerated() {
                if index > 0 && index.isMultiple(of: 256) { await Task.yield(); try Task.checkCancellation() }
                var traits: UIFontDescriptor.SymbolicTraits = []
                if baseBold || run.bold { traits.insert(.traitBold) }
                if italicPrefix || run.italic { traits.insert(.traitItalic) }
                let baseFont: UIFont = run.code
                    ? DocsInlineCode.font(from: UIFont.systemFont(ofSize: max(12.5, size - 1)))
                    : UIFont.systemFont(ofSize: size)
                let font: UIFont
                if !run.code, !traits.isEmpty, let desc = baseFont.fontDescriptor.withSymbolicTraits(traits) {
                    font = UIFont(descriptor: desc, size: size)
                } else {
                    font = baseFont
                }
                var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
                if run.strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let urlStr = run.linkURL, let url = URL(string: urlStr) {
                    attrs[.link] = url
                }
                line.append(NSAttributedString(string: run.text, attributes: attrs))
            }
            return line
        }

        func appendLine(_ attr: NSMutableAttributedString, block: TextBlock, restoredLength: Int? = nil) {
            if !lines.isEmpty { runningUTF16 += 1 } // "\n" separator
            lines.append(attr)
            blocks.append(block)
            runningUTF16 += restoredLength ?? attr.length
        }

        for (index, item) in parsed.blocks.enumerated() {
            if index.isMultiple(of: 64) { await Task.yield(); try Task.checkCancellation() }
            switch item {
            case let .heading(level, runs):
                let size: CGFloat
                switch level {
                case 1: size = 24
                case 2: size = 20
                case 3: size = 18
                default: size = 16
                }
                let attr = try await styledRuns(runs, size: size, baseBold: true)
                let block = TextBlock(kind: level <= 2 ? .section : .paragraph, depth: 0)
                appendLine(attr, block: block)

            case let .paragraph(runs):
                appendLine(try await styledRuns(runs, size: 15.5), block: TextBlock())

            case let .blockquote(runs):
                let quoted = try await styledRuns(runs, size: 15.5, italicPrefix: true)
                quoted.insert(NSAttributedString(string: "│ ", attributes: [.font: UIFont.systemFont(ofSize: 15.5), .foregroundColor: UIColor.secondaryLabel]), at: 0)
                appendLine(quoted, block: TextBlock())

            case let .listItem(ordered, depth, isTask, runs):
                let indent = String(repeating: "    ", count: max(0, min(8, depth)))
                let prefix: String
                var block = TextBlock()
                if let done = isTask {
                    prefix = done ? "☑ " : "○ "
                    block.task = TextBlockTask()
                } else {
                    prefix = ordered ? "1. " : "• "
                }
                let attr = try await styledRuns(runs, size: 15.5)
                attr.insert(NSAttributedString(string: indent + prefix, attributes: [.font: UIFont.systemFont(ofSize: 15.5), .foregroundColor: fg]), at: 0)
                appendLine(attr, block: block)

            case let .codeBlock(rawLangID, source, _):
                let resolved = DocsCodeLanguage.fromLabelOrID(rawLangID ?? "")
                var block = TextBlock(content: .code(resolved.legacyLanguage, source))
                block.codeLanguageID = resolved.storedLanguageID
                let title = resolved.id == "plain" ? "Code" : "\(resolved.displayName) code"
                appendLine(NSMutableAttributedString(string: title, attributes: [.font: UIFont.systemFont(ofSize: 15.5), .foregroundColor: fg]), block: block)

            case let .equationBlock(source, _):
                let block = TextBlock(content: .equation(source))
                appendLine(NSMutableAttributedString(string: "Equation", attributes: [.font: UIFont.systemFont(ofSize: 15.5), .foregroundColor: fg]), block: block)

            case let .table(headers, rows):
                let allRows = [headers] + rows
                let rowCount = max(1, allRows.count)
                let colCount = max(1, headers.count)
                let tblWidth = max(240.0, min(Double(width), 620.0))
                var table = VeritasTableObject(
                    rect: RectD(x: 0, y: 0, width: tblWidth, height: Double(rowCount * 36)),
                    rows: rowCount,
                    columns: colCount,
                    placement: .anchored,
                    anchorCharIndex: runningUTF16 + (lines.isEmpty ? 0 : 1)
                )
                table.setHeaders(row: true, column: false)
                for r in 0..<rowCount {
                    if r.isMultiple(of: 128) { await Task.yield(); try Task.checkCancellation() }
                    for c in 0..<colCount where r < allRows.count && c < allRows[r].count {
                        // The default grid is row-major. Header flags do not change the order.
                        table.cells[r * colCount + c].text = allRows[r][c]
                    }
                }
                tables.append(table)
                appendLine(NSMutableAttributedString(string: "", attributes: [.font: UIFont.systemFont(ofSize: 15.5)]), block: TextBlock())

            case .pageBreak:
                appendLine(NSMutableAttributedString(string: ""), block: TextBlock(content: .pageBreak))

            case .divider:
                let attr = NSMutableAttributedString(
                    string: DocsRule.regular.token,
                    attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.tertiaryLabel]
                )
                // Table anchors address the live TextKit attachment, not its serialized marker.
                appendLine(attr, block: TextBlock(), restoredLength: 1)
            }
        }

        if lines.isEmpty {
            appendLine(NSMutableAttributedString(string: "", attributes: [.font: UIFont.systemFont(ofSize: 15.5)]), block: TextBlock())
        }

        let combined = NSMutableAttributedString()
        for (idx, line) in lines.enumerated() {
            if idx.isMultiple(of: 256) { await Task.yield(); try Task.checkCancellation() }
            if idx > 0 { combined.append(NSAttributedString(string: "\n")) }
            combined.append(line)
        }
        let plain = DocsRule.plain(combined.string)
        try Task.checkCancellation()
        let rtf = try combined.data(
            from: NSRange(location: 0, length: combined.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )

        try Task.checkCancellation()
        var doc = VeritasDocument(
            title: parsed.title ?? fallbackTitle,
            layoutMode: .textDocument,
            paperSize: .letter,
            paperPattern: .blank,
            paperColor: .white,
            pages: [VeritasPage(index: 0, width: 612, height: 792)],
            tables: tables,
            richBodyRTFData: rtf,
            richBodyPlainText: plain
        )
        doc.textBlocks = blocks
        doc.modifiedAt = Date()
        return doc
    }
}

struct DocsMarkdownDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = []
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let markdown = UTType(filenameExtension: "markdown") { types.append(markdown) }
        if types.isEmpty { types = [.plainText] }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            controller.viewIfLoaded?.endEditing(true)
            if let first = urls.first { onPick(first) } else { onCancel() }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            controller.viewIfLoaded?.endEditing(true)
            onCancel()
        }
    }
}

struct DocsMarkdownImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let staged: StagedMarkdownImport
    let onInsert: () throws -> Void
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Convert to Editable Content") {
                    Text(staged.sourceFilename)
                        .font(.subheadline.weight(.semibold))
                    Text("Converting inserts editable blocks into this document in one Undo step. To keep the raw Markdown file unchanged, cancel and use Attach File instead.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Detected Structure") {
                    LabeledContent("Headings", value: "\(staged.parsed.headingCount)")
                    LabeledContent("Tasks", value: "\(staged.parsed.taskCount)")
                    LabeledContent("Code blocks", value: "\(staged.parsed.codeBlockCount)")
                    LabeledContent("Equations", value: "\(staged.parsed.equationBlockCount)")
                    LabeledContent("Tables", value: "\(staged.parsed.tableCount)")
                    if staged.parsed.pageBreakCount > 0 {
                        LabeledContent("Page breaks", value: "\(staged.parsed.pageBreakCount)")
                    }
                }

                if !staged.warnings.isEmpty {
                    Section("Import Warnings (\(staged.warnings.count))") {
                        ForEach(staged.warnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                if let failure {
                    Section {
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Import Markdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Insert Editable Blocks") {
                        do {
                            try onInsert()
                            dismiss()
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                }
            }
        }
    }
}
