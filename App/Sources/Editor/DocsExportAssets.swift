import UIKit
import CryptoKit
import PencilKit
import DocumentModel

enum DocsExportAssetError: LocalizedError {
    case unavailable
    var errorDescription: String? {
        "An included asset or link could not be verified. Check the original and retry. Nothing was shared."
    }
}

/// Local to Docs output. A file URL alone is never evidence of a complete copy.
enum DocsExportFiles {
    static func assetLocation(_ filename: String, directory: URL) -> URL? {
        guard !filename.isEmpty, filename != ".", filename != "..",
              !filename.contains("/"), !filename.contains("\\"), !filename.contains("\0") else { return nil }
        guard directory.isFileURL else { return nil }
        // Only a per-note directory can fall back to its shared Assets root.
        // A caller already at Assets must never look beside the library manifest.
        let shared = directory.deletingLastPathComponent()
        let perNote = shared.lastPathComponent == "Assets" && directory.lastPathComponent != "Assets"
        let roots = perNote ? [directory, shared] : [directory]
        for root in roots {
            if (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { return nil }
        }
        let url = perNote ? PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: directory)
                          : directory.appendingPathComponent(filename)
        let parent = url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
        return roots.contains { $0.resolvingSymlinksInPath().standardizedFileURL.path == parent } ? url : nil
    }

    static func localAsset(_ filename: String, directory: URL) -> URL? {
        guard let url = assetLocation(filename, directory: directory),
              let metadata = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              metadata.isRegularFile == true, metadata.isSymbolicLink != true else { return nil }
        return url
    }

    struct Fingerprint: Equatable, Sendable {
        let count: Int64
        let digest: Data
    }

    static func fingerprint(_ url: URL) throws -> Fingerprint {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var count: Int64 = 0
        while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
            count += Int64(chunk.count)
        }
        let digest = Data(hash.finalize())
        if VeritasLibraryStore.isContentAddressedAssetName(url.lastPathComponent) {
            let hex = digest.map { String(format: "%02x", $0) }.joined()
            guard url.deletingPathExtension().lastPathComponent.lowercased() == hex else {
                throw DocsExportAssetError.unavailable
            }
        }
        return Fingerprint(count: count, digest: digest)
    }

    static func bundleFingerprints(_ fragments: [DocsExportPlan.Fragment], directory: URL) throws -> [String: Fingerprint] {
        var result = [String: Fingerprint]()
        func add(_ name: String) throws {
            if result[name] != nil { return }
            guard let url = localAsset(name, directory: directory) else { throw DocsExportAssetError.unavailable }
            result[name] = try fingerprint(url)
        }
        for part in fragments {
            switch part {
            case .file(let file):
                try add(file.assetFilename)
                guard result[file.assetFilename]?.count == file.byteCount else { throw DocsExportAssetError.unavailable }
            case .image(let image):
                try add(image.assetFilename)
                if let ink = image.markupFilename { try add(ink) }
            case .sketch(let sketch): try add(sketch.drawingFilename)
            default: continue
            }
        }
        return result
    }

    static func checkedBytes(_ url: URL, expected: Fingerprint?) throws -> Data {
        let data = try Data(contentsOf: url)
        guard let expected, Int64(data.count) == expected.count,
              Data(SHA256.hash(data: data)) == expected.digest else { throw DocsExportAssetError.unavailable }
        return data
    }

    static func stage(_ data: Data, filename: String) throws -> URL {
        guard !data.isEmpty, !filename.isEmpty, !filename.contains("/"), !filename.contains("\\"),
              !filename.contains("\0"), filename != ".", filename != ".." else {
            throw CollectionExportError.rendering
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        do {
            let url = root.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            try Task.checkCancellation()
            guard try Data(contentsOf: url, options: .mappedIfSafe) == data else { throw DocsExportAssetError.unavailable }
            return url
        } catch {
            try? fm.removeItem(at: root)
            throw error
        }
    }
}

extension DocsExportPayload {
    static func localAsset(_ filename: String, directory: URL) -> URL? {
        DocsExportFiles.localAsset(filename, directory: directory)
    }

    /// Match editor group membership after separating the middle of a trio.
    /// Reorder only the scoped render copy. Every other fragment ends the run.
    static func printFragments(_ fragments: [DocsExportPlan.Fragment]) -> [DocsExportPlan.Fragment] {
        var result = [DocsExportPlan.Fragment]()
        var run = [VeritasImageObject]()
        func flush() {
            guard !run.isEmpty else { return }
            let groups = Dictionary(grouping: run.filter { $0.groupID != nil }, by: \.groupID)
            var emitted = Set<UUID>()
            for var image in run {
                guard let id = image.groupID, let row = groups[id],
                      (2...DocsPhotoRows.maxItemsPerRow).contains(row.count),
                      row.allSatisfy({ $0.displaySize != .large }),
                      Set(row.map(\.id)).count == row.count else {
                    image.groupID = nil
                    result.append(.image(image))
                    continue
                }
                if emitted.insert(id).inserted {
                    result.append(contentsOf: row.map { .image($0) })
                }
            }
            run.removeAll(keepingCapacity: true)
        }
        for fragment in fragments {
            guard case .image(let image) = fragment, image.isAnchored, let anchor = image.anchorCharIndex else {
                flush()
                result.append(fragment)
                continue
            }
            if let first = run.first, first.anchorCharIndex != anchor { flush() }
            run.append(image)
        }
        flush()
        return result
    }

    static func photoRow(at position: Int, in fragments: [DocsExportPlan.Fragment]) -> [VeritasImageObject] {
        guard fragments.indices.contains(position), case .image(let first) = fragments[position] else { return [] }
        guard let group = first.groupID, let anchor = first.anchorCharIndex,
              first.isAnchored, first.displaySize != .large else { return [first] }
        var row = [first]
        for part in fragments.dropFirst(position + 1).prefix(DocsPhotoRows.maxItemsPerRow - 1) {
            guard case .image(let next) = part, next.groupID == group, next.isAnchored,
                  next.anchorCharIndex == anchor, next.displaySize != .large,
                  !row.contains(where: { $0.id == next.id }) else { break }
            row.append(next)
        }
        return row
    }

    /// Flatten markup before sharing so the original unmarked photo is not in the bundle.
    static func photo(_ item: VeritasImageObject, directory: URL,
                      reviewed: [String: DocsExportFiles.Fingerprint]? = nil) -> UIImage? {
        guard let url = localAsset(item.assetFilename, directory: directory) else { return nil }
        let base: UIImage
        if let reviewed {
            guard let bytes = try? DocsExportFiles.checkedBytes(url, expected: reviewed[item.assetFilename]),
                  let image = PDFAndExportManager.downsampledImage(data: bytes, maxPixelEdge: 2048) else { return nil }
            base = image
        } else {
            guard (try? DocsExportFiles.fingerprint(url)) != nil,
                  let image = PDFAndExportManager.downsampledImage(at: url, maxPixelEdge: 2048) else { return nil }
            base = image
        }
        guard let filename = item.markupFilename else { return base }
        guard let ink = localAsset(filename, directory: directory) else { return nil }
        let expected: DocsExportFiles.Fingerprint?
        if let reviewed { expected = reviewed[filename] }
        else { expected = try? DocsExportFiles.fingerprint(ink) }
        guard let expected, let data = try? DocsExportFiles.checkedBytes(ink, expected: expected),
              let drawing = try? PKDrawing(data: data) else { return nil }
        return flattenedPhoto(item, base: base, drawing: drawing)
    }

    static func flattenedPhoto(_ item: VeritasImageObject, base: UIImage, drawing: PKDrawing) -> UIImage? {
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

    static func sketchImage(_ sketch: DocsSketchObject, directory: URL,
                            reviewed: [String: DocsExportFiles.Fingerprint]? = nil) -> UIImage? {
        let name = sketch.drawingFilename
        guard let url = localAsset(name, directory: directory) else { return nil }
        let expected: DocsExportFiles.Fingerprint?
        if let reviewed { expected = reviewed[name] }
        else { expected = try? DocsExportFiles.fingerprint(url) }
        guard let expected, let data = try? DocsExportFiles.checkedBytes(url, expected: expected),
              let drawing = try? PKDrawing(data: data) else { return nil }
        return DocsSketchPage.exportImage(sketch, drawing: drawing)
    }

    func writeBundle(directory: URL, reviewed: [String: DocsExportFiles.Fingerprint]? = nil) throws -> URL {
        let pins = try reviewed ?? DocsExportFiles.bundleFingerprints(fragments, directory: directory)
        let fm = FileManager.default
        let container = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = DocsExportBuilder.sanitizedFilename(title: title, format: .markdown)
        let bundle = container.appendingPathComponent(String(name.dropLast(3)) + ".textbundle", isDirectory: true)
        let assets = bundle.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: container, withIntermediateDirectories: false)
        var complete = false
        defer { if !complete { try? fm.removeItem(at: container) } }
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        func writeChecked(_ bytes: Data, to url: URL) throws {
            try bytes.write(to: url, options: .atomic)
            guard try Data(contentsOf: url, options: .mappedIfSafe) == bytes else { throw DocsExportAssetError.unavailable }
        }
        var paths = [UUID: String]()
        for (index, part) in fragments.enumerated() {
            try Task.checkCancellation()
            func target(_ id: UUID, ext: String) throws -> URL {
                guard paths[id] == nil else { throw DocsExportAssetError.unavailable }
                let name = "item-\(index + 1)." + ext
                paths[id] = "assets/" + name
                return assets.appendingPathComponent(name)
            }
            switch part {
            case .file(let file):
                guard let src = Self.localAsset(file.assetFilename, directory: directory) else { throw DocsExportAssetError.unavailable }
                let ext = src.pathExtension
                let valid = (1...16).contains(ext.count) && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                guard let expected = pins[file.assetFilename] else { throw DocsExportAssetError.unavailable }
                let destination = try target(file.id, ext: valid ? ext : "bin")
                guard expected.count == file.byteCount else { throw DocsExportAssetError.unavailable }
                try fm.copyItem(at: src, to: destination)
                guard try DocsExportFiles.fingerprint(destination) == expected else { throw DocsExportAssetError.unavailable }
            case .image(let image):
                guard let png = Self.photo(image, directory: directory, reviewed: pins)?.pngData() else { throw DocsExportAssetError.unavailable }
                try writeChecked(png, to: target(image.id, ext: "png"))
            case .sketch(let sketch):
                guard let data = Self.sketchImage(sketch, directory: directory, reviewed: pins)?.pngData()
                else { throw DocsExportAssetError.unavailable }
                try writeChecked(data, to: target(sketch.id, ext: "png"))
            default: continue
            }
        }
        let info = ["version": 2, "type": "net.daringfireball.markdown", "transient": false,
                    "creatorIdentifier": "com.veritas.notes"] as [String: Any]
        try writeChecked(JSONSerialization.data(withJSONObject: info), to: bundle.appendingPathComponent("info.json"))
        let body = text(.markdown, assets: paths)
        guard paths.values.allSatisfy({ body.contains("(\($0))") }) else { throw DocsExportAssetError.unavailable }
        try writeChecked(Data(body.utf8), to: bundle.appendingPathComponent("text.md"))
        guard try DocsExportFiles.bundleFingerprints(fragments, directory: directory) == pins else {
            throw DocsExportAssetError.unavailable
        }
        try Task.checkCancellation()
        complete = true
        return bundle
    }
}
