import XCTest
import UIKit
import SwiftUI
import UniformTypeIdentifiers
import DocumentModel
@testable import Veritas

final class DocsWritingTests: XCTestCase {
    func testCaretListIndicatorDistinguishesTogglePlainAndMixedRows() {
        var state = TextDocStyleSnapshot()
        XCTAssertEqual(state.activeList, .noneSelected)
        state.list = .bullet
        XCTAssertEqual(state.activeList, .bullet)
        state.list = .task
        XCTAssertEqual(state.activeList, .task)
        state.list = .number
        XCTAssertEqual(state.activeList, .number)
        state.isToggle = true
        XCTAssertEqual(state.activeList, .toggle)
        state.mixed = true
        XCTAssertNil(state.activeList)
    }

    @MainActor
    func testStyleAtInteriorCaretUsesPendingTypingAttributesAndRangeUsesText() {
        let view = UITextView()
        view.attributedText = NSAttributedString(string: "A🌊BC", attributes: [.foregroundColor: UIColor.red])
        view.selectedRange = NSRange(location: 3, length: 0)
        view.typingAttributes = [.foregroundColor: UIColor.blue, .underlineStyle: 1]
        func attributes(modern: Bool) -> [NSAttributedString.Key: Any] {
            TextDocStyleSnapshot.attributes(in: view, modern: modern, emptyLine: false)
        }
        XCTAssertEqual(attributes(modern: true)[.foregroundColor] as? UIColor, UIColor.blue)
        XCTAssertEqual(attributes(modern: true)[.underlineStyle] as? Int, 1)
        XCTAssertEqual(attributes(modern: false)[.foregroundColor] as? UIColor, UIColor.red)
        view.selectedRange = NSRange(location: 1, length: 2)
        XCTAssertEqual(attributes(modern: true)[.foregroundColor] as? UIColor, UIColor.red)
        XCTAssertNil(attributes(modern: true)[.underlineStyle])
        XCTAssertEqual(view.text, "A🌊BC")
    }

    @MainActor
    func testQuickHighlightPreviewMatchesAppliedCommandOnEachPaper() {
        XCTAssertEqual(DocsQuickHighlight.allCases.count, 7)
        for dark in [false, true] {
            var adaptive = 0
            for item in DocsQuickHighlight.allCases {
                let displayed = item.fill(dark: dark)
                let actual: UIColor?
                switch item.command(dark: dark) {
                case .highlight(let shade):
                    adaptive += 1
                    actual = shade?.color(dark: dark)
                case .customFill(let color):
                    actual = color
                default:
                    return XCTFail("Unexpected highlight command")
                }
                XCTAssertTrue(DocsWritingPalette.matches(actual, displayed, mixed: false))
                XCTAssertFalse(DocsWritingPalette.matches(actual, displayed, mixed: true))
                XCTAssertFalse(DocsWritingPalette.matches(actual, item.fill(dark: !dark), mixed: false))
            }
            XCTAssertEqual(adaptive, 3)
        }
    }

    @MainActor
    func testB04PaletteTracksAppliedColorWithoutMarkingMixedRuns() {
        for dark in [false, true] {
            let colors = DocsWritingPalette.swatches(dark: dark)
            XCTAssertEqual(colors.count, 11)
            XCTAssertEqual(colors.first, DocsWritingPalette.defaultInk(dark: dark))
            XCTAssertEqual(colors.count, DocsWritingPalette.labels.count)
            for current in colors {
                XCTAssertEqual(colors.filter { DocsWritingPalette.matches(current, $0, mixed: false) }.count, 1)
                XCTAssertFalse(DocsWritingPalette.matches(current, current, mixed: true))
                XCTAssertFalse(DocsWritingPalette.matches(nil, current, mixed: false))
            }
        }
        let original = UIColor(red: 0, green: 211.0 / 255, blue: 243.0 / 255, alpha: 1)
        let rounded = UIColor(red: 0, green: 212.0 / 255, blue: 243.0 / 255, alpha: 1)
        XCTAssertTrue(DocsWritingPalette.matches(rounded, original, mixed: false))
        XCTAssertFalse(DocsWritingPalette.matches(original.withAlphaComponent(0.6), original, mixed: false))
    }

    @MainActor
    func testStylePaletteMountsWithoutChangingItsTarget() {
        for width in [CGFloat(320), 480] {
            var state = TextDocStyleSnapshot()
            state.mixed = width == 320
            let palette = DocsStylePanel(state: state, wholeRows: !state.mixed, dark: true, copied: false,
                                         command: { _ in XCTFail() }, convert: { _ in XCTFail() },
                                         card: { XCTFail() }, pageSelected: false, cardSelected: false,
                                         copy: { XCTFail() }, more: { XCTFail() }, close: { XCTFail() })
            let host = UIHostingController(rootView: palette)
            host.view.frame = CGRect(x: 0, y: 0, width: width, height: 240)
            host.view.layoutIfNeeded()
            XCTAssertEqual(host.view.bounds.width, width)
        }
    }

    @MainActor
    func testListChangesOnlyMarkersAndRenumbersNestedItems() throws {
        let rich = NSMutableAttributedString(string: "One\nTwo\nThree\nEnd")
        let url = try XCTUnwrap(URL(string: "https://example.org"))
        rich.addAttribute(.link, value: url, range: NSRange(location: 4, length: 3))
        var typing: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 16)]
        let selection = DocsLists.apply(rich, index: TextBlockIndex(rich.string),
                                        selection: NSRange(location: 0, length: 13), kind: .number, typing: &typing)
        XCTAssertEqual(rich.string, "1. One\n2. Two\n3. Three\nEnd")
        XCTAssertEqual(rich.attributedSubstring(from: selection).string, "One\n2. Two\n3. Three")
        let middle = (rich.string as NSString).range(of: "Two")
        let nested = DocsLists.apply(rich, index: TextBlockIndex(rich.string), selection: middle, indent: 1, typing: &typing)
        XCTAssertEqual(rich.string, "1. One\n1. Two\n2. Three\nEnd")
        XCTAssertEqual(rich.attributedSubstring(from: nested).string, "Two")
        XCTAssertEqual(rich.attribute(.link, at: nested.location, effectiveRange: nil) as? URL, url)
        XCTAssertNil(rich.attribute(.link, at: nested.location - 1, effectiveRange: nil))
        let paragraph = rich.attribute(.paragraphStyle, at: nested.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(DocsLists.depth(paragraph), 1)
        _ = DocsLists.apply(rich, index: TextBlockIndex(rich.string), selection: nested, indent: -1, typing: &typing)
        XCTAssertEqual(rich.string, "1. One\n2. Two\n3. Three\nEnd")
        let final = DocsLists.apply(rich, index: TextBlockIndex(rich.string), selection: nested, kind: .task, typing: &typing)
        XCTAssertEqual(rich.attributedSubstring(from: final).string, "Two")
        XCTAssertEqual(rich.string, "1. One\n○ Two\n1. Three\nEnd")
        XCTAssertEqual(DocsMarker("☑ Done").next, "○ ")
        XCTAssertEqual(DocsMarker("19. Item").next, "20. ")
        XCTAssertEqual(DocsMarker("19.7").kind, .plain)
    }

    @MainActor
    func testFormatAndClipboardRepresentations() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org"))
        let source = DocsFormat([.font: UIFont.boldSystemFont(ofSize: 18), .link: url,
                                 .underlineStyle: 1, .foregroundColor: UIColor.blue], line: "8. Source", focus: true)
        XCTAssertNil(source.attributes[.link])
        XCTAssertNil(source.attributes[.underlineStyle])
        XCTAssertEqual(source.list, .number)
        let rich = NSMutableAttributedString(string: "Different")
        let range = NSRange(location: 0, length: rich.length)
        source.paste(into: rich, range: range)
        XCTAssertEqual(rich.string, "Different")
        XCTAssertNil(rich.attribute(.link, at: 0, effectiveRange: nil))
        let plain = try DocsCopy.plain.payload(rich)
        XCTAssertEqual(plain[UTType.utf8PlainText.identifier] as? String, "Different")
        let markdown = try DocsCopy.markdown.payload(rich)
        XCTAssertEqual(markdown[UTType.utf8PlainText.identifier] as? String, "**Different**")
        let rtf = try XCTUnwrap(try DocsCopy.rtf.payload(rich)[UTType.rtf.identifier] as? Data)
        let decoded = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                             documentAttributes: nil)
        XCTAssertEqual(decoded.string, "Different")
        let html = try XCTUnwrap(try DocsCopy.html.payload(rich)[UTType.html.identifier] as? Data)
        XCTAssertTrue(String(decoding: html, as: UTF8.self).contains("Different"))
        XCTAssertEqual(DocsFormat.contrast(.black, .white), 21, accuracy: 0.01)
        XCTAssertEqual(DocsFormat.contrast(.black, .black), 1, accuracy: 0.01)
    }

    @MainActor
    func testB04DividerRefreshIsLocalAndExplicitRulesSurvivePageStyle() throws {
        for rule in DocsRule.allCases {
            let original = VeritasDividerAttachment(isDark: false, width: 620, rule: rule)
            let peer = NSAttributedString(attachment: original)
            let local = NSMutableAttributedString(attributedString: peer)
            VeritasDividerAttachment.refresh(in: local, isDark: true, width: 320, pageRule: .wavy)
            let copy = try XCTUnwrap(local.attribute(.attachment, at: 0, effectiveRange: nil) as? VeritasDividerAttachment)
            XCTAssertFalse(copy === original)
            XCTAssertEqual(copy.rule, rule)
            XCTAssertTrue(copy.isDarkPaper)
            XCTAssertEqual(copy.lineWidth, 320)
            XCTAssertEqual(copy.separatorOverride, rule == .regular ? .wavy : nil)
            XCTAssertEqual(original.lineWidth, 620)
            XCTAssertFalse(original.isDarkPaper)
            XCTAssertNil(original.separatorOverride)
            VeritasDividerAttachment.refresh(in: local, isDark: true, width: 320, pageRule: .wavy)
            XCTAssertTrue((local.attribute(.attachment, at: 0, effectiveRange: nil) as? VeritasDividerAttachment) === copy)
        }
    }

    @MainActor
    func testEachSeparatorRoundTripsAsOneAttachment() throws {
        for rule in DocsRule.allCases {
            let divider = VeritasDividerAttachment(isDark: false, width: 420, rule: rule)
            let source = NSAttributedString(attachment: divider)
            let note = try TextBlockRTF.saving(source, into: VeritasDocument(layoutMode: .textDocument))
            XCTAssertEqual(note.richBodyPlainText, "---")
            let rtf = try XCTUnwrap(note.richBodyRTFData)
            let rich = try NSMutableAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                     documentAttributes: nil)
            XCTAssertEqual(rich.string, rule.token)
            TextBlockRTF.restoreDividers(in: rich, isDark: true, width: 260)
            XCTAssertEqual(rich.length, 1)
            let item = try XCTUnwrap(rich.attribute(.attachment, at: 0, effectiveRange: nil) as? VeritasDividerAttachment)
            XCTAssertEqual(item.rule, rule)
            XCTAssertTrue(item.isDarkPaper)
        }
    }
}
