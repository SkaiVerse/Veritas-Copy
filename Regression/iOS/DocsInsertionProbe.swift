import UIKit
import DocumentModel
@testable import Veritas

/// DI-03...06, DI-08. The probe sees only the temporary store and two synthetic
/// Docs in DocsInsertionWorkflowTests. Never serialize a body, title or input.
@MainActor
final class DocsInsertionProbe {
    weak var mounted: UITextView?
    var frames = [UUID: CGRect]()
    var installedRevision: Int?
    var expectedRevision: Int?
    var lastContext: DocsBodyContext?
    var firstMismatch: String?
    var firstSignal: String?

    // Keep projected geometry and search rank separate from proven state
    // failures. Do not let a clean disk read overwrite either observation.
    func signal(_ name: String) {
        if firstSignal == nil { firstSignal = name }
    }

    func environment(_ body: UITextView) -> String {
        mounted = body
        let bundle = Bundle.main
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let traits = body.traitCollection
        return "app=\(version) build=\(build) system=\(UIDevice.current.systemVersion) " +
            "idiom=\(traits.userInterfaceIdiom.rawValue) appearance=\(traits.userInterfaceStyle.rawValue) " +
            "scale=\(traits.displayScale) type=\(traits.preferredContentSizeCategory.rawValue) " +
            "keyboard=UIKeyInput mode=pageless zoom=1 \(geometry(body))"
    }

    // Only compare durable values. A successful layout is allowed to update
    // table rect.y and modifiedAt without changing an anchor or the transaction.
    static func anchors(_ note: VeritasDocument) -> [UUID: Int] {
        var result = [UUID: Int]()
        for item in note.images where item.isAnchored { result[item.id] = item.anchorCharIndex }
        for item in note.tables where item.isAnchored { result[item.id] = item.anchorCharIndex }
        for link in note.collectionReferences { result[link.id] = link.position(in: note).textIndex }
        return result
    }

    static func agrees(_ note: VeritasDocument, with expected: VeritasDocument) -> Bool {
        note.id == expected.id && note.richBodyPlainText == expected.richBodyPlainText &&
            note.richBodyRTFData == expected.richBodyRTFData && note.textBlocks == expected.textBlocks &&
            note.tables.map(\.id) == expected.tables.map(\.id) &&
            note.images.map(\.id) == expected.images.map(\.id) &&
            note.collectionReferences == expected.collectionReferences && anchors(note) == anchors(expected)
    }

    static func decodes(_ note: VeritasDocument) -> Bool {
        guard let data = note.richBodyRTFData,
              let decoded = try? NSAttributedString(data: data,
                  options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        else { return false }
        return DocsRule.plain(decoded.string) == note.richBodyPlainText
    }

    /// The writing view is not the scroll owner. Convert through its enclosing
    /// scroll view so zoom, scrolling and the secondary pane's origin are applied once.
    /// A floating keyboard is a hole, not a reason to truncate every column.
    func geometry(_ body: UITextView, point: CGPoint? = nil) -> String {
        var parent = body.superview
        while let view = parent, !(view is UIScrollView) { parent = view.superview }
        guard let pane = parent as? UIScrollView, let window = body.window else { return "pane=unmounted" }
        let bounds = pane.bounds
        func local(_ box: CGRect) -> CGRect {
            box.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        }
        let clipped = bounds.intersection(pane.convert(window.safeAreaLayoutGuide.layoutFrame, from: window))
        let visible = local(clipped)
        let keyboard = local(pane.convert(window.keyboardLayoutGuide.layoutFrame, from: window)).intersection(visible)
        var output = "scroll=\(pane.contentOffset) viewport=\(visible) excludedKeyboard=\(keyboard)"
        if let position = body.selectedTextRange?.start {
            let caret = local(body.convert(body.caretRect(for: position), to: pane))
            output += " caret=\(caret) clear=\(visible.contains(caret) && !keyboard.intersects(caret))"
        }
        if let point, let position = body.closestPosition(to: point) {
            let offset = body.offset(from: body.beginningOfDocument, to: position)
            let caret = body.caretRect(for: position)
            output += " hit=\(local(body.convert(CGRect(origin: point, size: .zero), to: pane)).origin)"
            output += " nearest=\(offset) lineTop=\(caret.minY) lineBottom=\(caret.maxY)"
        }
        for (id, box) in frames.sorted(by: { $0.value.minY < $1.value.minY }) {
            let rect = local(body.convert(box, to: pane))
            let portion = rect.intersection(visible)
            let exposed = !portion.isEmpty && !keyboard.contains(portion)
            output += " object=\(id) frame=\(rect) exposed=\(exposed)"
        }
        return output
    }
}
