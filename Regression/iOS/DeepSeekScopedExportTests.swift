import XCTest
import Foundation
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DeepSeekScopedExportTests: XCTestCase {
    private func makeSource(_ note: VeritasDocument) throws -> DocsExportSource {
        let snapshot = try DocsCapture.snapshot(note)
        return try XCTUnwrap(DocsExportSource(document: note, snapshot: snapshot, route: DocsPageRoute()))
    }

    private func writeAsset(_ data: Data, ext: String, in directory: URL) throws -> String {
        let name = VeritasLibraryStore.deduplicatedAssetFilename(for: data, fileExtension: ext)
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        return name
    }

    private func makeImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 32, height: 20)).image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 20))
        }
    }

    func testScopedMarkdownFrontmatterEscapesTitleWithoutLeakingHiddenTitle() throws {
        let rawTitle = "Path\\A \"Quote\"\nLine\t\u{2028}para\u{2029}del\u{7F}\u{85}"
        var note = VeritasDocument(title: rawTitle, layoutMode: .textDocument, richBodyPlainText: "Body")
        note.textBlocks = [TextBlock()]
        let source = try makeSource(note)
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown, includeFrontmatter: true)
        let payload = DocsExportPayload(source: source, options: options, includeSubpages: false, previews: [:])
        let markdown = payload.text(.markdown)
        let titleLine = try XCTUnwrap(markdown.components(separatedBy: .newlines).first { $0.hasPrefix("title: ") })
        XCTAssertEqual(titleLine,
                       "title: \"Path\\\\A \\\"Quote\\\"\\nLine\\t\\u2028para\\u2029del\\u007F\\u0085\"")
        XCTAssertFalse(markdown.contains("\u{2028}"))
        XCTAssertFalse(markdown.contains("\u{2029}"))
        XCTAssertFalse(markdown.contains("\u{7F}"))
        XCTAssertFalse(markdown.contains("\u{85}"))
        XCTAssertTrue(markdown.contains("# Path\\\\A \"Quote\"<br>Line\t<br>para<br>del<br>"))

        let hiddenOptions = DocsExportOptions(scope: .wholeDocument, format: .markdown,
                                              showTitle: false, includeFrontmatter: true)
        let hiddenPayload = DocsExportPayload(source: source, options: hiddenOptions,
                                              includeSubpages: false, previews: [:])
        let hiddenMarkdown = hiddenPayload.text(.markdown)
        XCTAssertFalse(hiddenMarkdown.contains("Path"))
        XCTAssertFalse(hiddenMarkdown.contains("Quote"))
        XCTAssertFalse(hiddenMarkdown.components(separatedBy: .newlines).contains { $0.hasPrefix("title: ") })
        let hiddenHTML = hiddenPayload.text(.html)
        XCTAssertTrue(hiddenHTML.contains("<title>Document</title>"))
        XCTAssertFalse(hiddenHTML.contains("Quote"))
        XCTAssertEqual(hiddenPayload.title, "Document")
        XCTAssertFalse(DocsExportBuilder.sanitizedFilename(title: hiddenPayload.title, format: .markdown)
            .contains("Path"))
    }

    func testScopedBundleKeepsRootMediaPerReferenceAndIgnoresMissingExcludedChild() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let assets = root.appendingPathComponent("Assets", isDirectory: true)
        let noteDir = assets.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: noteDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let body = "Root\n\nChild\nSecret"
        let blocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(kind: .page), TextBlock(depth: 1)]
        var note = VeritasDocument(title: "Bundle", layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        XCTAssertEqual(index.blocks, blocks)

        let firstBytes = Data("first-root-file".utf8)
        let firstName = try writeAsset(firstBytes, ext: "pdf", in: noteDir)
        let secondBytes = Data("second-root-file".utf8)
        let secondName = try writeAsset(secondBytes, ext: "pdf", in: noteDir)
        let photo = makeImage()
        let png = try XCTUnwrap(photo.pngData())
        let photoName = try writeAsset(png, ext: "png", in: noteDir)
        let stamp = Date(timeIntervalSince1970: 100)
        let rootFile = DocsFileAttachment(assetFilename: firstName, displayName: "Report.pdf",
                                          fileExtension: "pdf", byteCount: Int64(firstBytes.count),
                                          addedAt: stamp, blockID: blocks[0].id)
        var repeated = rootFile
        repeated.id = UUID()
        repeated.displayName = "Report copy.pdf"
        let sameName = DocsFileAttachment(assetFilename: secondName, displayName: "Report.pdf",
                                          fileExtension: "pdf", byteCount: Int64(secondBytes.count),
                                          addedAt: stamp.addingTimeInterval(1), blockID: blocks[0].id)
        let childFile = DocsFileAttachment(assetFilename: "missing-child.pdf", displayName: "Child.pdf",
                                           fileExtension: "pdf", byteCount: 99, addedAt: stamp,
                                           blockID: blocks[3].id)
        note.docsFiles = [rootFile, repeated, sameName, childFile]
        note.images = [VeritasImageObject(assetFilename: photoName,
                                          rect: RectD(x: 0, y: 0, width: 64, height: 40),
                                          placement: .anchored, anchorCharIndex: index.starts[0])]

        let source = try makeSource(note)
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown)
        let payload = DocsExportPayload(source: source, options: options,
                                        includeSubpages: false, previews: [:])
        let bundle = try payload.writeBundle(directory: noteDir)
        defer { try? fm.removeItem(at: bundle.deletingLastPathComponent()) }
        let bundleAssets = bundle.appendingPathComponent("assets")
        let members = try fm.contentsOfDirectory(atPath: bundleAssets.path).sorted()
        let text = try String(contentsOf: bundle.appendingPathComponent("text.md"), encoding: .utf8)
        XCTAssertEqual(members.count, 4)
        XCTAssertTrue(text.contains("<!-- pagebreak -->"))
        XCTAssertFalse(text.contains("Child"))
        XCTAssertFalse(text.contains("Secret"))
        XCTAssertEqual(text.components(separatedBy: "[File: Report.pdf]").count - 1, 2)
        XCTAssertEqual(text.components(separatedBy: "[File: Report copy.pdf]").count - 1, 1)
        for member in members {
            XCTAssertTrue(text.contains("(assets/\(member))"), member)
        }
        let fileMembers = members.filter { $0.hasSuffix(".pdf") }
        XCTAssertEqual(fileMembers.count, 3)
        let copied = try fileMembers.map {
            try Data(contentsOf: bundleAssets.appendingPathComponent($0))
        }
        XCTAssertEqual(copied.filter { $0 == firstBytes }.count, 2)
        XCTAssertEqual(copied.filter { $0 == secondBytes }.count, 1)
        let imageMembers = members.filter { $0.hasSuffix(".png") }
        XCTAssertEqual(imageMembers.count, 1)
        let imageData = try Data(contentsOf: bundleAssets.appendingPathComponent(try XCTUnwrap(imageMembers.first)))
        XCTAssertNotNil(UIImage(data: imageData))
        XCTAssertEqual(try Data(contentsOf: noteDir.appendingPathComponent(firstName)), firstBytes)

        // The missing child file is only required when subpages are included.
        let whole = DocsExportPayload(source: source, options: options,
                                      includeSubpages: true, previews: [:])
        XCTAssertThrowsError(try whole.writeBundle(directory: noteDir))
    }

    func testMissingRequiredRootAssetFailsAndCleansStagingContainer() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let noteDir = root.appendingPathComponent("Assets", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: noteDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let body = "Root"
        let block = TextBlock()
        var note = VeritasDocument(title: "Missing", layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [block]
        let missingBytes = Data("missing-root-file".utf8)
        let missingName = VeritasLibraryStore.deduplicatedAssetFilename(for: missingBytes, fileExtension: "pdf")
        note.docsFiles = [DocsFileAttachment(assetFilename: missingName, displayName: "Missing.pdf",
                                             fileExtension: "pdf", byteCount: Int64(missingBytes.count),
                                             blockID: block.id)]
        let source = try makeSource(note)
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown)
        let payload = DocsExportPayload(source: source, options: options,
                                        includeSubpages: false, previews: [:])
        let temp = fm.temporaryDirectory
        let before = Set(try fm.contentsOfDirectory(atPath: temp.path))
        XCTAssertThrowsError(try payload.writeBundle(directory: noteDir)) { error in
            guard let assetError = error as? DocsExportAssetError, case .unavailable = assetError else {
                return XCTFail("Expected unavailable asset error, got \(error)")
            }
        }
        func bundleContainers(since names: Set<String>) throws -> [String] {
            let after = Set(try fm.contentsOfDirectory(atPath: temp.path))
            return after.subtracting(names).sorted().filter { name in
                guard let children = try? fm.contentsOfDirectory(atPath: temp.appendingPathComponent(name).path) else {
                    return false
                }
                return children.contains { $0.hasSuffix(".textbundle") }
            }
        }
        XCTAssertTrue(try bundleContainers(since: before).isEmpty)

        // A failure after container creation (reviewed pins, source removed) also cleans up.
        let bytes = Data("root-file".utf8)
        let name = try writeAsset(bytes, ext: "pdf", in: noteDir)
        note.docsFiles = [DocsFileAttachment(assetFilename: name, displayName: "Root.pdf",
                                             fileExtension: "pdf", byteCount: Int64(bytes.count),
                                             blockID: block.id)]
        let validSource = try makeSource(note)
        let validPayload = DocsExportPayload(source: validSource, options: options,
                                             includeSubpages: false, previews: [:])
        let pins = try DocsExportFiles.bundleFingerprints(validPayload.fragments, directory: noteDir)
        try fm.removeItem(at: noteDir.appendingPathComponent(name))
        let beforeFailure = Set(try fm.contentsOfDirectory(atPath: temp.path))
        XCTAssertThrowsError(try validPayload.writeBundle(directory: noteDir, reviewed: pins))
        XCTAssertTrue(try bundleContainers(since: beforeFailure).isEmpty)
    }
}
