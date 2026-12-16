import Foundation
import CoreGraphics

/// PresentationML (`.pptx`) reader. Each slide becomes a page: positioned text
/// placeholders and pictures are extracted so the note renders and annotates
/// like an imported PDF page.
public enum PPTXParser {

    public static func parse(_ data: Data) throws -> ParsedPresentation {
        let archive: ZipArchiveReader
        do {
            archive = try ZipArchiveReader(data: data)
        } catch {
            throw FileParseError.corruptFile("PPTX container")
        }
        return try parse(archive: archive)
    }

    public static func parse(archive: ZipArchiveReader) throws -> ParsedPresentation {
        var slideSize = CGSize(width: 720, height: 540) // 10 x 7.5 in fallback
        var orderedSlides: [String] = []

        if let presentationData = archive.dataIfPresent("ppt/presentation.xml"),
           let presentation = try? OOXMLSupport.parsePart(presentationData) {

            if let size = presentation.firstDescendant(named: "sldSz") {
                if let cx = size.attribute("cx").flatMap({ Double($0) }),
                   let cy = size.attribute("cy").flatMap({ Double($0) }),
                   cx > 0, cy > 0 {
                    slideSize = CGSize(
                        width: OOXMLUnit.points(fromEMU: cx),
                        height: OOXMLUnit.points(fromEMU: cy)
                    )
                }
            }

            let relationships = loadRelationships(archive: archive, part: "ppt/_rels/presentation.xml.rels")
            if let slideIDList = presentation.firstDescendant(named: "sldIdLst") {
                for slideID in slideIDList.children(named: "sldId") {
                    guard let relationshipID = slideID.namespacedAttribute("id"),
                          let target = relationships[relationshipID] else { continue }
                    orderedSlides.append(resolve(target: target, base: "ppt"))
                }
            }
        }

        if orderedSlides.isEmpty {
            orderedSlides = archive.entryNames(withSuffix: ".xml")
                .filter { $0.hasPrefix("ppt/slides/slide") && !$0.contains("_rels") }
                .sorted { slideNumber(in: $0) < slideNumber(in: $1) }
        }

        var slides: [ParsedSlide] = []
        let imageCache = ImageCacheStore()
        for part in orderedSlides {
            guard let slideData = archive.dataIfPresent(part),
                  let slideRoot = try? OOXMLSupport.parsePart(slideData) else { continue }
            let relationships = loadRelationships(
                archive: archive,
                part: replacingLastComponent(of: part, with: "\(lastComponent(of: part)).rels")
            )
            slides.append(makeSlide(from: slideRoot,
                                    size: slideSize,
                                    relationships: relationships,
                                    archive: archive,
                                    imageCache: imageCache))
        }

        if slides.isEmpty {
            throw FileParseError.missingContent("slides")
        }
        return ParsedPresentation(size: slideSize, slides: slides)
    }

    /// Deduplicates media records shared between slides within one deck.
    private final class ImageCacheStore {
        private var storage: [String: ParsedImage] = [:]
        func image(for key: String) -> ParsedImage? { storage[key] }
        func store(_ image: ParsedImage, for key: String) { storage[key] = image }
    }

    // MARK: - Slide assembly

    private static func makeSlide(from slideRoot: XMLNode,
                                  size: CGSize,
                                  relationships: [String: String],
                                  archive: ZipArchiveReader,
                                  imageCache: ImageCacheStore) -> ParsedSlide {
        var textFrames: [ParsedTextFrame] = []
        var images: [ParsedSlideImage] = []
        var unpositionedIndex = 0
        var titleAssigned = false

        guard let tree = slideRoot.firstDescendant(named: "spTree") else {
            return ParsedSlide(size: size)
        }

        func visit(_ node: XMLNode, offset: CGPoint) {
            for child in node.children {
                switch child.name {
                case "sp":
                    handleShape(child,
                                size: size,
                                offset: offset,
                                relationships: relationships,
                                archive: archive,
                                textFrames: &textFrames,
                                images: &images,
                                unpositionedIndex: &unpositionedIndex,
                                titleAssigned: &titleAssigned,
                                imageCache: imageCache)
                case "pic":
                    if let (frame, image) = makePicture(child,
                                                         offset: offset,
                                                         relationships: relationships,
                                                         archive: archive,
                                                         imageCache: imageCache) {
                        images.append(ParsedSlideImage(frame: frame, image: image))
                    }
                case "graphicFrame", "tbl":
                    if let (frame, runs) = makeTable(child, offset: offset), !runs.isEmpty {
                        textFrames.append(ParsedTextFrame(frame: frame, runs: runs, fontSize: 12, alignment: .leading))
                    }
                case "grpSp":
                    let groupOffset = frame(from: child).map { CGPoint(x: offset.x + $0.minX, y: offset.y + $0.minY) } ?? offset
                    visit(child, offset: groupOffset)
                case "cxnSp", "contentPart":
                    continue
                default:
                    if !child.children.isEmpty { visit(child, offset: offset) }
                }
            }
        }

        visit(tree, offset: .zero)
        return ParsedSlide(size: size, textFrames: textFrames, images: images)
    }

    private static func handleShape(_ shape: XMLNode,
                                    size: CGSize,
                                    offset: CGPoint,
                                    relationships: [String: String],
                                    archive: ZipArchiveReader,
                                    textFrames: inout [ParsedTextFrame],
                                    images: inout [ParsedSlideImage],
                                    unpositionedIndex: inout Int,
                                    titleAssigned: inout Bool,
                                    imageCache: ImageCacheStore) {
        // A picture placeholder carries its image in the fill, not a text body.
        if let blip = shape.firstDescendant(named: "blip"),
           let embed = blip.attribute("embed"),
           let image = makeImage(embed: embed, relationships: relationships, archive: archive, imageCache: imageCache) {
            let resolved = frame(from: shape).map { offsetFrame($0, by: offset) } ?? fallbackFrame(size: size, index: unpositionedIndex)
            images.append(ParsedSlideImage(frame: resolved, image: image))
            unpositionedIndex += 1
            return
        }

        guard let body = shape.firstDescendant(named: "txBody") else { return }

        var runs: [ParsedRun] = []
        var fontSize: Double = 18
        var alignment: ParsedTextAlignment = .leading
        var firstRunInParagraph = true

        for paragraph in body.children(named: "p") {
            if !runs.isEmpty { runs.append(ParsedRun(text: "\n")) }

            if let properties = paragraph.firstChild(named: "pPr") {
                if let align = properties.attribute("algn")?.lowercased() {
                    if align == "ctr" { alignment = .center }
                    else if align == "r" { alignment = .trailing }
                }
                if let sizeText = properties.firstChild(named: "defRPr")?.attribute("sz"),
                   let size = Double(sizeText), size > 0 {
                    fontSize = size / 100
                }
            }

            firstRunInParagraph = true
            for element in paragraph.children {
                switch element.name {
                case "r":
                    var bold = false
                    var italic = false
                    if let properties = element.firstChild(named: "rPr") {
                        if let b = properties.attribute("b") { bold = b == "1" || b.lowercased() == "true" }
                        if let i = properties.attribute("i") { italic = i == "1" || i.lowercased() == "true" }
                        if firstRunInParagraph, let sizeText = properties.attribute("sz"), let size = Double(sizeText), size > 0 {
                            fontSize = size / 100
                        }
                    }
                    let text = element.firstChild(named: "t")?.allText ?? element.descendants(named: "t").map(\.allText).joined()
                    if !text.isEmpty {
                        runs.append(ParsedRun(text: text, bold: bold, italic: italic, underline: false))
                        firstRunInParagraph = false
                    }
                case "fld":
                    let text = element.firstChild(named: "t")?.allText ?? ""
                    if !text.isEmpty {
                        runs.append(ParsedRun(text: text, bold: false, italic: false, underline: false))
                        firstRunInParagraph = false
                    }
                case "br":
                    runs.append(ParsedRun(text: "\n"))
                default:
                    continue
                }
            }
        }

        let visible = runs.filter { !$0.text.isEmpty }
        let combined = visible.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { return }

        let placeholder = shape.firstDescendant(named: "ph")?.attribute("type")?.lowercased()
        let resolvedFrame: CGRect
        if let explicit = frame(from: shape) {
            resolvedFrame = offsetFrame(explicit, by: offset)
        } else if placeholder == "title" || placeholder == "ctrTitle", !titleAssigned {
            titleAssigned = true
            resolvedFrame = CGRect(x: 36, y: 28, width: max(120, size.width - 72), height: 88)
        } else {
            resolvedFrame = fallbackFrame(size: size, index: unpositionedIndex)
            unpositionedIndex += 1
        }

        let isTitle = (placeholder == "title" || placeholder == "ctrTitle")
        textFrames.append(ParsedTextFrame(
            frame: resolvedFrame,
            runs: visible,
            fontSize: isTitle ? max(fontSize, 24) : fontSize,
            alignment: isTitle ? .center : alignment
        ))
    }

    private static func makePicture(_ picture: XMLNode,
                                    offset: CGPoint,
                                    relationships: [String: String],
                                    archive: ZipArchiveReader,
                                    imageCache: ImageCacheStore) -> (CGRect, ParsedImage)? {
        guard let blip = picture.firstDescendant(named: "blip"),
              let embed = blip.attribute("embed"),
              let image = makeImage(embed: embed, relationships: relationships, archive: archive, imageCache: imageCache) else {
            return nil
        }
        let resolved = frame(from: picture).map { offsetFrame($0, by: offset) } ?? CGRect(x: 40, y: 40, width: 200, height: 150)
        return (resolved, image)
    }

    private static func makeImage(embed: String,
                                  relationships: [String: String],
                                  archive: ZipArchiveReader,
                                  imageCache: ImageCacheStore) -> ParsedImage? {
        guard let target = relationships[embed] else { return nil }
        let path = resolve(target: target, base: "ppt/slides")
        if let cached = imageCache.image(for: path) { return cached }
        guard let payload = archive.dataIfPresent(path), payload.count > 32 else { return nil }
        let ext = (path as NSString).pathExtension.lowercased()
        let image = ParsedImage(
            id: path,
            data: payload,
            fileExtension: ext.isEmpty ? ImageFormatSniffer.fileExtension(for: payload) : ext
        )
        imageCache.store(image, for: path)
        return image
    }

    private static func makeTable(_ node: XMLNode, offset: CGPoint) -> (CGRect, [ParsedRun])? {
        guard let table = node.firstDescendant(named: "tbl") else { return nil }
        var lines: [String] = []
        for row in table.children(named: "tr") {
            var cells: [String] = []
            for cell in row.children(named: "tc") {
                let text = cell.descendants(named: "t").map(\.allText).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                cells.append(text)
            }
            lines.append(cells.joined(separator: "\t"))
        }
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return nil }
        let resolved = frame(from: node).map { offsetFrame($0, by: offset) } ?? CGRect(x: 40, y: 40, width: 400, height: 200)
        return (resolved, [ParsedRun(text: joined)])
    }

    // MARK: - Geometry

    private static func frame(from node: XMLNode) -> CGRect? {
        guard let transform = node.firstDescendant(named: "xfrm") else { return nil }
        guard let offsetNode = transform.firstChild(named: "off"),
              let extentNode = transform.firstChild(named: "ext") else { return nil }
        guard let x = offsetNode.attribute("x").flatMap({ Double($0) }),
              let y = offsetNode.attribute("y").flatMap({ Double($0) }),
              let cx = extentNode.attribute("cx").flatMap({ Double($0) }),
              let cy = extentNode.attribute("cy").flatMap({ Double($0) }) else { return nil }
        return CGRect(
            x: OOXMLUnit.points(fromEMU: x),
            y: OOXMLUnit.points(fromEMU: y),
            width: max(OOXMLUnit.points(fromEMU: cx), 8),
            height: max(OOXMLUnit.points(fromEMU: cy), 8)
        )
    }

    private static func offsetFrame(_ frame: CGRect, by offset: CGPoint) -> CGRect {
        frame.offsetBy(dx: offset.x, dy: offset.y)
    }

    private static func fallbackFrame(size: CGSize, index: Int) -> CGRect {
        let top = 140.0 + Double(index) * 96.0
        let maxHeight = max(48.0, size.height - top - 32)
        return CGRect(x: 36, y: top, width: max(120, size.width - 72), height: min(88, maxHeight))
    }

    // MARK: - Supporting parts

    private static func loadRelationships(archive: ZipArchiveReader, part: String) -> [String: String] {
        guard let data = archive.dataIfPresent(part),
              let root = try? OOXMLSupport.parsePart(data) else { return [:] }
        var result: [String: String] = [:]
        for relationship in root.children(named: "Relationship") {
            guard let id = relationship.attribute("Id"),
                  let target = relationship.attribute("Target") else { continue }
            guard (relationship.attribute("TargetMode") ?? "Internal") == "Internal" else { continue }
            result[id] = target
        }
        return result
    }

    private static func lastComponent(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private static func replacingLastComponent(of path: String, with replacement: String) -> String {
        var components = path.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return replacement }
        components.removeLast()
        components.append("_rels/\(replacement)")
        return components.joined(separator: "/")
    }

    private static func resolve(target: String, base: String) -> String {
        let normalized = target.replacingOccurrences(of: "\\", with: "/")
        if normalized.hasPrefix("/") {
            return normalized.split(separator: "/").map(String.init).filter { $0 != "." }.joined(separator: "/")
        }
        var stack = base.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        for component in normalized.split(separator: "/").map(String.init) {
            if component == "." { continue }
            if component == ".." {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            stack.append(component)
        }
        return stack.joined(separator: "/")
    }

    private static func slideNumber(in path: String) -> Int {
        let digits = path.drop(while: { !$0.isNumber }).prefix(while: { $0.isNumber })
        return Int(digits) ?? 0
    }
}
