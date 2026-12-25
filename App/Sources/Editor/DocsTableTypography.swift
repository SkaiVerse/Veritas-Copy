import SwiftUI
import UIKit
import DocumentModel

enum DocsTableFace: String, CaseIterable {
    case system = "System", mono = "Mono", serif = "Serif", round = "Round"

    var design: UIFontDescriptor.SystemDesign {
        switch self {
        case .system: return .default
        case .mono: return .monospaced
        case .serif: return .serif
        case .round: return .rounded
        }
    }
}

extension VeritasTableCell {
    func docsTypeface(header: Bool) -> UIFont {
        let size = max(1, CGFloat(fontSize))
        let base = UIFont.systemFont(ofSize: size, weight: isBold || header ? .bold : .regular)
        if docsFont == nil, docsCode != true, !isItalic { return base }
        let face: DocsTableFace = docsCode == true ? .mono : (DocsTableFace(rawValue: docsFont ?? "") ?? .system)
        var descriptor = base.fontDescriptor.withDesign(face.design) ?? base.fontDescriptor
        if isItalic {
            descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) ?? descriptor
        }
        return UIFont(descriptor: descriptor, size: size)
    }
}

/// SwiftUI Text does not expose justified paragraphs.
struct DocsJustifiedCell: UIViewRepresentable {
    let text: String
    let cell: VeritasTableCell
    let header: Bool
    let color: UIColor

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: cell.docsTypeface(header: header), .foregroundColor: color,
            .paragraphStyle: paragraph, .underlineStyle: cell.isUnderline ? 1 : 0,
            .strikethroughStyle: cell.isStrikethrough ? 1 : 0
        ])
    }
}
