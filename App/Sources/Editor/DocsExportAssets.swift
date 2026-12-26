import UIKit
import PencilKit
import DocumentModel

enum DocsExportAssetError: LocalizedError {
    case unavailable
    var errorDescription: String? {
        "An asset in this scope is missing or unreadable. No TextBundle was shared. Check the files and retry."
    }
}

extension DocsExportPayload {
    static func localAsset(_ filename: String, directory: URL) -> URL? {
        guard !filename.isEmpty, filename != ".", filename != "..",
              !filename.contains("/"), !filename.contains("\\"), !filename.contains("\0") else { return nil }
        let url = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: directory)
        let parent = url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
        let allowed = [directory, directory.deletingLastPathComponent()].map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        guard allowed.contains(parent),
              let metadata = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              metadata.isRegularFile == true, metadata.isSymbolicLink != true else { return nil }
        return url
    }

    /// Flatten markup before sharing so the original unmarked photo is not in the bundle.
    static func photo(_ item: VeritasImageObject, directory: URL) -> UIImage? {
        guard let url = localAsset(item.assetFilename, directory: directory),
              let base = PDFAndExportManager.cachedDownsampledImage(at: url, maxPixelEdge: 2048) else { return nil }
        guard let filename = item.markupFilename else { return base }
        guard let ink = localAsset(filename, directory: directory),
              let data = try? Data(contentsOf: ink), let drawing = try? PKDrawing(data: data) else { return nil }
        let canvas: CGRect
        if let width = item.markupCanvasWidth, let height = item.markupCanvasHeight,
           width.isFinite, height.isFinite, width > 1, height > 1 {
            canvas = CGRect(x: 0, y: 0, width: width, height: height)
        } else {
            canvas = drawing.bounds.union(CGRect(x: 0, y: 0, width: 1000, height: 1000))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let dest = CGRect(origin: .zero, size: base.size)
        let scale = min(2, 2048 / max(canvas.width, canvas.height))
        return UIGraphicsImageRenderer(size: base.size, format: format).image { _ in
            base.draw(in: dest)
            drawing.image(from: canvas, scale: scale).draw(in: dest)
        }
    }

    func writeBundle(directory: URL) throws -> URL {
        let fm = FileManager.default
        let container = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = DocsExportBuilder.sanitizedFilename(title: title, format: .markdown)
        let bundle = container.appendingPathComponent(String(name.dropLast(3)) + ".textbundle", isDirectory: true)
        let assets = bundle.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: container, withIntermediateDirectories: false)
        var complete = false
        defer { if !complete { try? fm.removeItem(at: container) } }
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        var paths = [UUID: String]()
        for (index, part) in fragments.enumerated() {
            func target(_ id: UUID, ext: String) -> URL {
                let name = "item-\(index + 1)." + ext
                paths[id] = "assets/" + name
                return assets.appendingPathComponent(name)
            }
            switch part {
            case .file(let file):
                guard let src = Self.localAsset(file.assetFilename, directory: directory) else { throw DocsExportAssetError.unavailable }
                let ext = src.pathExtension
                let valid = (1...16).contains(ext.count) && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                try fm.copyItem(at: src, to: target(file.id, ext: valid ? ext : "bin"))
            case .image(let image):
                guard let png = Self.photo(image, directory: directory)?.pngData() else { throw DocsExportAssetError.unavailable }
                try png.write(to: target(image.id, ext: "png"), options: .atomic)
            case .sketch(let sketch):
                guard let src = Self.localAsset(sketch.drawingFilename, directory: directory),
                      let drawing = try? PKDrawing(data: Data(contentsOf: src)) else { throw DocsExportAssetError.unavailable }
                let rect = CGRect(x: 0, y: 0, width: sketch.canvasWidth, height: sketch.canvasHeight)
                guard let data = drawing.image(from: rect, scale: 1).pngData() else { throw DocsExportAssetError.unavailable }
                try data.write(to: target(sketch.id, ext: "png"), options: .atomic)
            default: continue
            }
        }
        let info = ["version": 2, "type": "net.daringfireball.markdown", "transient": false,
                    "creatorIdentifier": "com.veritas.notes"] as [String: Any]
        try JSONSerialization.data(withJSONObject: info).write(to: bundle.appendingPathComponent("info.json"), options: .atomic)
        try Data(text(.markdown, assets: paths).utf8).write(to: bundle.appendingPathComponent("text.md"), options: .atomic)
        complete = true
        return bundle
    }
}
