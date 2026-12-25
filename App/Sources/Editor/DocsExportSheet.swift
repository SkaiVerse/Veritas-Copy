import SwiftUI
import UIKit
import PDFKit
import PencilKit
import DocumentModel

/// Pure UIKit renderer producing real preview & share payloads for `DocsExportSheet`.
/// Never writes to disk until the user explicitly taps Export or Share (Cancel is inert).
@MainActor
enum DocsExportRenderer {
    static func renderPDF(
        title: String,
        body: String,
        document: VeritasDocument,
        options: DocsExportOptions,
        assetDirectory: URL
    ) -> Data {
        let size = options.pageSizePoints
        let pageBounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let margin: CGFloat = 44
        let contentWidth = pageBounds.width - margin * 2
        let bgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1) : .white
        let fgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1) : UIColor(white: 0.08, alpha: 1)
        let mutedColor: UIColor = options.useDarkAppearance ? UIColor(white: 0.65, alpha: 1) : UIColor(white: 0.42, alpha: 1)

        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { ctx in
            var pageNumber = 0
            var cursorY: CGFloat = margin

            func beginNewPage() {
                ctx.beginPage()
                pageNumber += 1
                bgColor.setFill()
                ctx.cgContext.fill(pageBounds)
                cursorY = margin
            }

            func drawFooter() {
                guard options.showPageNumbers else { return }
                let label = "\(pageNumber)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                    .foregroundColor: mutedColor
                ]
                let sz = label.size(withAttributes: attrs)
                label.draw(
                    at: CGPoint(x: (pageBounds.width - sz.width) * 0.5, y: pageBounds.height - margin * 0.62),
                    withAttributes: attrs
                )
            }

            beginNewPage()

            if options.showTitle && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                    .foregroundColor: fgColor
                ]
                let tStr = NSAttributedString(string: title, attributes: titleAttrs)
                let rect = tStr.boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                tStr.draw(in: CGRect(x: margin, y: cursorY, width: contentWidth, height: ceil(rect.height)))
                cursorY += ceil(rect.height) + 14
            }

            let cleaned = body.replacingOccurrences(of: "\u{FFFC}", with: "")
            let bodyFont = UIFont.systemFont(ofSize: 12.5)
            for rawLine in cleaned.components(separatedBy: .newlines) {
                let line = rawLine.isEmpty ? " " : rawLine
                let isDone = line.hasPrefix("☑ ")
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: bodyFont,
                    .foregroundColor: isDone ? mutedColor : fgColor
                ]
                if isDone {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                let attrLine = NSAttributedString(string: line, attributes: attrs)
                let rect = attrLine.boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                                                 options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                let lineH = max(16, ceil(rect.height) + 4)
                if cursorY + lineH > pageBounds.height - margin {
                    drawFooter()
                    beginNewPage()
                }
                attrLine.draw(in: CGRect(x: margin, y: cursorY, width: contentWidth, height: lineH))
                cursorY += lineH
            }

            // Include whole-doc photos with non-destructive markup overlay composited cleanly.
            if options.scope == .wholeDocument && !document.images.isEmpty {
                for imgObj in document.images {
                    let imgURL = PDFAndExportManager.resolveAssetURL(filename: imgObj.assetFilename, assetDirectory: assetDirectory)
                    guard let baseImage = PDFAndExportManager.cachedDownsampledImage(at: imgURL, maxPixelEdge: 1600) else { continue }
                    let ratio = baseImage.size.width > 0 ? min(1, contentWidth / baseImage.size.width) : 1
                    let drawW = max(120, min(contentWidth, baseImage.size.width * ratio))
                    let aspect = baseImage.size.width > 0 ? (baseImage.size.height / baseImage.size.width) : 0.65
                    let drawH = min(320, max(90, drawW * aspect))
                    if cursorY + drawH + 24 > pageBounds.height - margin {
                        drawFooter()
                        beginNewPage()
                    }
                    let imgRect = CGRect(x: margin, y: cursorY + 8, width: drawW, height: drawH)
                    baseImage.draw(in: imgRect)
                    if let markupName = imgObj.markupFilename {
                        let mURL = PDFAndExportManager.resolveAssetURL(filename: markupName, assetDirectory: assetDirectory)
                        if let mData = try? Data(contentsOf: mURL),
                           let drawing = try? PKDrawing(data: mData),
                           !drawing.strokes.isEmpty {
                            let overlay = drawing.image(
                                from: drawing.bounds.union(CGRect(origin: .zero, size: CGSize(width: 1000, height: 1000))),
                                scale: 1.0
                            )
                            overlay.draw(in: imgRect)
                        }
                    }
                    cursorY += drawH + 16
                    if let cap = imgObj.caption, !cap.isEmpty {
                        let capAttrs: [NSAttributedString.Key: Any] = [
                            .font: UIFont.italicSystemFont(ofSize: 10.5),
                            .foregroundColor: mutedColor
                        ]
                        (cap as NSString).draw(in: CGRect(x: margin, y: cursorY, width: contentWidth, height: 16), withAttributes: capAttrs)
                        cursorY += 20
                    }
                }
            }

            drawFooter()
        }
    }

    static func renderImage(
        title: String,
        body: String,
        options: DocsExportOptions
    ) -> UIImage {
        let width: CGFloat = options.orientation == .landscape ? 1080 : 820
        let pad: CGFloat = 44
        let innerWidth = width - pad * 2
        let bgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : .white
        let fgColor: UIColor = options.useDarkAppearance ? UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1) : UIColor(white: 0.08, alpha: 1)

        let titleAttr = NSAttributedString(
            string: options.showTitle ? title : "",
            attributes: [.font: UIFont.systemFont(ofSize: 30, weight: .bold), .foregroundColor: fgColor]
        )
        let titleH = options.showTitle && !title.isEmpty
            ? ceil(titleAttr.boundingRect(with: CGSize(width: innerWidth, height: 400),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height) + 18
            : 0
        let cleanBody = body.replacingOccurrences(of: "\u{FFFC}", with: "")
        let bodyAttr = NSAttributedString(
            string: cleanBody,
            attributes: [.font: UIFont.systemFont(ofSize: 17), .foregroundColor: fgColor]
        )
        let bodyH = min(2200, max(180, ceil(bodyAttr.boundingRect(with: CGSize(width: innerWidth, height: 2200),
                                                                  options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)))
        let height = pad * 2 + titleH + bodyH
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        return renderer.image { ctx in
            bgColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            var y = pad
            if titleH > 0 {
                titleAttr.draw(in: CGRect(x: pad, y: y, width: innerWidth, height: titleH))
                y += titleH
            }
            bodyAttr.draw(in: CGRect(x: pad, y: y, width: innerWidth, height: bodyH))
        }
    }

    static func renderRTFData(title: String, body: String, options: DocsExportOptions) -> Data {
        let full = DocsExportBuilder.buildPlainText(title: title, body: body, options: options)
        let attr = NSAttributedString(string: full, attributes: [
            .font: UIFont.systemFont(ofSize: 14)
        ])
        return (try? attr.data(from: NSRange(location: 0, length: attr.length),
                               documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? Data(full.utf8)
    }

    static func writeTemporaryFile(data: Data, filename: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(filename)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// Craft V29 / V43 unified two-pane Scoped Export & Preview sheet for modern Docs (`!classicToolbars`).
/// Zero paywalls; Cancel never writes or shares any file.
struct DocsExportSheet: View {
    let document: VeritasDocument
    let wholeBody: String
    let activePageTitle: String?
    let activePageBody: String?
    let selectedText: String?
    let assetDirectory: URL
    let onExportVeritas: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var options = DocsExportOptions()
    @State private var shareURL: URL?
    @State private var exportError: String?
    @State private var copiedFeedback = false

    private var availableScopes: [DocsExportScope] {
        var list: [DocsExportScope] = [.wholeDocument]
        if activePageBody != nil { list.append(.activePage) }
        if let sel = selectedText, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            list.append(.selection)
        }
        return list
    }

    private var scopedTitle: String {
        switch options.scope {
        case .wholeDocument: return document.title.isEmpty ? "Untitled Document" : document.title
        case .activePage: return activePageTitle ?? document.title
        case .selection: return "\(document.title.isEmpty ? "Document" : document.title) (Selection)"
        }
    }

    private var scopedBody: String {
        switch options.scope {
        case .wholeDocument: return wholeBody
        case .activePage: return activePageBody ?? wholeBody
        case .selection: return selectedText ?? wholeBody
        }
    }

    private var warnings: [String] {
        DocsExportBuilder.omissionWarnings(for: document, options: options)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let wide = geo.size.width >= 680
                if wide {
                    HStack(spacing: 0) {
                        previewPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        controlsPane
                            .frame(width: 310)
                            .frame(maxHeight: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        previewPane
                            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 300)
                        Divider()
                        controlsPane
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .navigationTitle("Export \(options.format.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL {
                    DocsActivityShareSheet(items: [shareURL])
                }
            }
            .onAppear {
                if let sel = selectedText, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    options.scope = .selection
                } else if activePageBody != nil {
                    options.scope = .activePage
                }
            }
        }
    }

    // MARK: - Preview Pane

    private var previewPane: some View {
        Group {
            switch options.format {
            case .pdf:
                let pdfData = DocsExportRenderer.renderPDF(
                    title: scopedTitle, body: scopedBody, document: document,
                    options: options, assetDirectory: assetDirectory
                )
                DocsPDFPreviewRepresentable(data: pdfData)
                    .padding(16)
            case .image:
                let image = DocsExportRenderer.renderImage(
                    title: scopedTitle, body: scopedBody, options: options
                )
                ScrollView {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                        .padding(20)
                }
            case .markdown:
                textPreview(DocsExportBuilder.buildMarkdown(title: scopedTitle, body: scopedBody, document: document, options: options))
            case .html:
                textPreview(DocsExportBuilder.buildHTML(title: scopedTitle, body: scopedBody, document: document, options: options))
            case .rtf, .plainText:
                textPreview(DocsExportBuilder.buildPlainText(title: scopedTitle, body: scopedBody, options: options))
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func textPreview(_ text: String) -> some View {
        ScrollView {
            Text(text.isEmpty ? "(Empty)" : text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
    }

    // MARK: - Controls Pane

    private var controlsPane: some View {
        Form {
            Section("Scope") {
                Picker("Export Scope", selection: $options.scope) {
                    ForEach(availableScopes, id: \.rawValue) { scope in
                        Text(scope.label).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Format") {
                Picker("Format", selection: $options.format) {
                    ForEach(DocsExportFormat.allCases, id: \.rawValue) { fmt in
                        Label(fmt.label, systemImage: fmt.systemImage).tag(fmt)
                    }
                }
                Text("Word (.docx) writing is not yet supported offline; use RTF or PDF instead.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Options") {
                Toggle("Show Title", isOn: $options.showTitle)
                if options.format == .pdf {
                    Picker("Paper Size", selection: $options.paperSize) {
                        ForEach(DocsExportPaperSize.allCases, id: \.rawValue) { sz in
                            Text(sz.label).tag(sz)
                        }
                    }
                    Picker("Orientation", selection: $options.orientation) {
                        ForEach(DocsExportOrientation.allCases, id: \.rawValue) { o in
                            Text(o.label).tag(o)
                        }
                    }
                    Toggle("Show Page Numbers", isOn: $options.showPageNumbers)
                }
                if options.format == .markdown {
                    Toggle("Properties as Frontmatter", isOn: $options.includeFrontmatter)
                }
                if options.format == .pdf || options.format == .image || options.format == .html {
                    Toggle("Dark Appearance", isOn: $options.useDarkAppearance)
                }
                if !document.collectionReferences.isEmpty {
                    Toggle("Include Collection Previews", isOn: $options.includeCollectionPreviews)
                }
            }

            if !warnings.isEmpty {
                Section("Disclosure") {
                    ForEach(warnings, id: \.self) { note in
                        Label(note, systemImage: "info.circle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    performExport()
                } label: {
                    Label("Export \(options.format.label)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)

                if options.format == .markdown || options.format == .html || options.format == .plainText {
                    Button {
                        copyTextPayload()
                    } label: {
                        Label(copiedFeedback ? "Copied!" : "Copy Output", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                }

                if options.format == .pdf {
                    Button {
                        printCurrentPDF()
                    } label: {
                        Label("Print", systemImage: "printer")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button("Export Editable Backup (.veritas)", systemImage: "archivebox") {
                    dismiss()
                    onExportVeritas()
                }
            }

            if let exportError {
                Section {
                    Text(exportError).foregroundStyle(.red).font(.caption)
                }
            }
        }
    }

    private func buildPayloadData() -> Data {
        switch options.format {
        case .pdf:
            return DocsExportRenderer.renderPDF(title: scopedTitle, body: scopedBody, document: document,
                                                options: options, assetDirectory: assetDirectory)
        case .image:
            return DocsExportRenderer.renderImage(title: scopedTitle, body: scopedBody, options: options).pngData() ?? Data()
        case .markdown:
            return Data(DocsExportBuilder.buildMarkdown(title: scopedTitle, body: scopedBody, document: document, options: options).utf8)
        case .html:
            return Data(DocsExportBuilder.buildHTML(title: scopedTitle, body: scopedBody, document: document, options: options).utf8)
        case .rtf:
            return DocsExportRenderer.renderRTFData(title: scopedTitle, body: scopedBody, options: options)
        case .plainText:
            return Data(DocsExportBuilder.buildPlainText(title: scopedTitle, body: scopedBody, options: options).utf8)
        }
    }

    private func performExport() {
        do {
            let filename = DocsExportBuilder.sanitizedFilename(title: scopedTitle, format: options.format)
            let data = buildPayloadData()
            shareURL = try DocsExportRenderer.writeTemporaryFile(data: data, filename: filename)
            exportError = nil
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func copyTextPayload() {
        let output: String
        switch options.format {
        case .markdown:
            output = DocsExportBuilder.buildMarkdown(title: scopedTitle, body: scopedBody, document: document, options: options)
        case .html:
            output = DocsExportBuilder.buildHTML(title: scopedTitle, body: scopedBody, document: document, options: options)
        default:
            output = DocsExportBuilder.buildPlainText(title: scopedTitle, body: scopedBody, options: options)
        }
        UIPasteboard.general.string = output
        copiedFeedback = true
    }

    private func printCurrentPDF() {
        let data = DocsExportRenderer.renderPDF(title: scopedTitle, body: scopedBody, document: document,
                                              options: options, assetDirectory: assetDirectory)
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = scopedTitle
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true, completionHandler: nil)
    }
}

private struct DocsPDFPreviewRepresentable: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        uiView.document = PDFDocument(data: data)
    }
}

private struct DocsActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
