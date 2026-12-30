import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsPageStyleFocusTests: XCTestCase {
    func testDraftCancelIsInertAndDetectsNewBentoChanges() {
        var doc = VeritasDocument(title: "Note", layoutMode: .textDocument, richBodyPlainText: "Body")
        var draft = DocsPageDraft(doc)
        XCTAssertFalse(draft.hasChanges)
        XCTAssertTrue(draft.accepts(doc, reading: false))
        XCTAssertFalse(draft.accepts(doc, reading: true))

        draft.style.documentColorHex = "#EEF6FF"
        XCTAssertTrue(draft.hasChanges)
        XCTAssertNil(doc.textPageStyle) // Draft never mutates source document before Apply

        // Stale document check rejects changed paper or style
        doc.paperColor = .cream
        XCTAssertFalse(draft.accepts(doc, reading: false))
    }

    func testSeparatorSamplesMatchTextKitForAllPageRules() throws {
        let size = CGSize(width: 320, height: 18)
        var samples = Set<Data>()
        for rule in TextPageStyle.SeparatorStyle.allCases {
            let attachment = VeritasDividerAttachment(isDark: false, width: size.width, separatorOverride: rule)
            let preview = UIGraphicsImageRenderer(size: size).image { renderer in
                DocsSeparatorDrawing.draw(rule, size: size, in: renderer.cgContext,
                                          color: UIColor.black.withAlphaComponent(0.22).cgColor)
            }
            let bytes = try XCTUnwrap(preview.pngData())
            XCTAssertEqual(bytes, attachment.image?.pngData(), rule.rawValue)
            XCTAssertTrue(samples.insert(bytes).inserted)
        }
        XCTAssertEqual(samples.count, 8)
    }

    func testIllustratedCoversAreBoundedIndependentAndCancelRestoresThePhoto() throws {
        var doc = VeritasDocument(title: "Walk", layoutMode: .textDocument)
        var style = TextPageStyle()
        style.coverFilename = "original.jpg"
        style.coverDescription = "Trailhead"
        style.coverPosition = 0.72
        doc.textPageStyle = style
        var draft = DocsPageDraft(doc)
        var samples = Set<Data>()
        for design in DocsCoverDesign.allCases {
            design.stage(in: &draft)
            let image = try XCTUnwrap(draft.coverPhoto)
            XCTAssertEqual(image.size, CGSize(width: 1840, height: 560))
            XCTAssertEqual(image.scale, 1)
            XCTAssertTrue(samples.insert(try XCTUnwrap(image.pngData())).inserted)
            XCTAssertEqual(draft.style.coverDescription, design.description)
            XCTAssertEqual(draft.style.coverPosition, 0.5)
            XCTAssertTrue(draft.hasChanges)
            XCTAssertEqual(doc.textPageStyle, style)
            draft.restoreInitial()
            XCTAssertNil(draft.coverPhoto)
            XCTAssertEqual(draft.style, style)
        }
    }

    func testAllPresetCompositionsAreDistinctWithoutChangingStoredSnapshots() {
        let doc = VeritasDocument(title: "Layout", layoutMode: .textDocument)
        var combinations = Set<String>()
        for preset in DocsPagePreset.all {
            var draft = DocsPageDraft(doc)
            draft.style.spacing = .relaxed
            draft.style.wide = true
            preset.apply(to: &draft)
            if preset.id == "original" {
                XCTAssertNil(preset.layout)
                XCTAssertEqual(draft.style.spacing, .relaxed)
                XCTAssertTrue(draft.style.wide)
            } else {
                XCTAssertNotNil(preset.layout)
                let key = "\(draft.style.face.rawValue)-\(draft.style.spacing.rawValue)-\(draft.style.wide)-\(preset.separator.rawValue)"
                XCTAssertTrue(combinations.insert(key).inserted, preset.name)
            }
            XCTAssertTrue(preset.matches(draft))
            draft.restoreInitial()
            XCTAssertFalse(draft.hasChanges)
        }
        XCTAssertEqual(combinations.count, 15)
        XCTAssertNil(doc.textPageStyle)
    }

    func testPageStyleDraftRejectsDismissedReopenedAndPeerPhotoResults() {
        let doc = VeritasDocument(title: "Journal", layoutMode: .textDocument)
        var draft = DocsPageDraft(doc)
        let pending = draft
        draft.style.showTitle.toggle()
        XCTAssertTrue(pending.belongs(to: draft, document: doc.id))
        XCTAssertFalse(pending.belongs(to: nil, document: doc.id))
        XCTAssertFalse(pending.belongs(to: DocsPageDraft(doc), document: doc.id))
        XCTAssertFalse(pending.belongs(to: draft, document: UUID()))
        let request = UUID()
        XCTAssertFalse(DocsCardPhotoRequest.accepts(request, current: nil, cancelled: false))
        XCTAssertFalse(DocsCardPhotoRequest.accepts(request, current: UUID(), cancelled: false))
    }

    func testExportRendersDifferentCoverPixelsForTopAndBottomWithoutStretching() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 460, height: 800), format: format).image { renderer in
            UIColor.red.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 460, height: 400))
            UIColor.blue.setFill()
            renderer.fill(CGRect(x: 0, y: 400, width: 460, height: 400))
        }
        let top = DocsExportRenderer.coverStrip(image, position: 0)
        let bottom = DocsExportRenderer.coverStrip(image, position: 1)
        XCTAssertEqual(top.size, CGSize(width: 460, height: 100))
        XCTAssertEqual(bottom.size, top.size)
        let topData = try XCTUnwrap(top.pngData())
        let bottomData = try XCTUnwrap(bottom.pngData())
        XCTAssertNotEqual(topData, bottomData)
        XCTAssertEqual(image.size.height, 800)
    }

    func testPrintColorsHonorTheDraftSnapshotWhitePaperAndDarkOverride() throws {
        var doc = VeritasDocument(title: "Study", layoutMode: .textDocument)
        var options = DocsExportOptions()
        XCTAssertFalse(options.usePageColors)
        for preset in DocsPagePreset.all {
            var draft = DocsPageDraft(doc)
            preset.apply(to: &draft)
            doc.textPageStyle = draft.style
            doc.paperColor = draft.paper
            options.usePageColors = true
            let colors = DocsExportRenderer.printColors(doc, options: options)
            if let paper = preset.documentColorHex {
                XCTAssertEqual(DocsPageLayout.hexString(from: colors.paper), paper)
                XCTAssertEqual(DocsPageLayout.hexString(from: colors.ink), preset.textColorHex)
            }
            XCTAssertGreaterThanOrEqual(DocsPageLayout.contrastRatio(colors.ink, colors.paper), 4.5)
            options.useDarkAppearance = true
            XCTAssertTrue(DocsPageLayout.isDarkColor(DocsExportRenderer.printColors(doc, options: options).paper))
            options.useDarkAppearance = false
            options.usePageColors = false
            XCTAssertEqual(DocsPageLayout.hexString(from: DocsExportRenderer.printColors(doc, options: options).paper), "#FFFFFF")
        }
    }

    func testStudyPlannerAndJournalApplyOnlyToDraftAndPreservePersonalCover() throws {
        var doc = VeritasDocument(title: "Fieldwork", layoutMode: .textDocument, richBodyPlainText: "Body")
        var original = TextPageStyle()
        original.presetID = "paper"
        original.coverFilename = "coast.jpg"
        original.coverPosition = 0.29
        original.coverDescription = "North shore"
        doc.textPageStyle = original
        let cases: [(String, TextPageStyle.Face, TextPageStyle.Spacing, Bool)] = [
            ("paper", .serif, .relaxed, false), ("midnight", .system, .tight, true),
            ("sunset", .rounded, .regular, false)
        ]
        for (id, face, spacing, wide) in cases {
            var draft = DocsPageDraft(doc)
            let preset = try XCTUnwrap(DocsPagePreset.all.first { $0.id == id })
            XCTAssertFalse(preset.matches(draft))
            preset.apply(to: &draft)
            XCTAssertTrue(preset.matches(draft))
            XCTAssertEqual(draft.style.face, face)
            XCTAssertEqual(draft.style.spacing, spacing)
            XCTAssertEqual(draft.style.wide, wide)
            XCTAssertFalse(draft.updateBody)
            XCTAssertEqual(draft.style.coverFilename, "coast.jpg")
            XCTAssertEqual(draft.style.coverPosition, 0.29)
            XCTAssertEqual(draft.style.coverDescription, "North shore")
            draft.style.wide.toggle()
            XCTAssertFalse(preset.matches(draft))
            draft.restoreInitial()
            XCTAssertEqual(draft.style, original)
            XCTAssertFalse(draft.hasChanges)
        }
        XCTAssertEqual(doc.textPageStyle, original)
    }

    func testStyleGalleryUsesPortraitSamplesAndAccessibleColumns() {
        XCTAssertEqual(DocsStyleGrid.columns(width: 540, accessibility: false), 3)
        XCTAssertEqual(DocsStyleGrid.columns(width: 1024, accessibility: false), 3)
        XCTAssertEqual(DocsStyleGrid.columns(width: 320, accessibility: false), 2)
        XCTAssertEqual(DocsStyleGrid.columns(width: 540, accessibility: true), 2)
        XCTAssertEqual(DocsStyleGrid.columns(width: 320, accessibility: true), 1)
        let sample = DocsStyleGrid.sample(in: CGSize(width: 160, height: 200))
        XCTAssertEqual(sample.width, 73.6, accuracy: 0.01)
        XCTAssertEqual(sample.height, 112, accuracy: 0.01)
    }

    func testRepeatPresetAndResetWithoutChangesAreInert() throws {
        var doc = VeritasDocument(title: "Study", layoutMode: .textDocument, richBodyPlainText: "Body")
        var draft = DocsPageDraft(doc)
        draft.resetToOriginal()
        XCTAssertFalse(draft.hasChanges)
        let preset = try XCTUnwrap(DocsPagePreset.all.first { $0.id == "meadow" })
        preset.apply(to: &draft)
        doc.textPageStyle = draft.resolvedStyle
        doc.paperColor = draft.paper
        var repeatDraft = DocsPageDraft(doc)
        preset.apply(to: &repeatDraft)
        XCTAssertFalse(repeatDraft.hasChanges)
        doc.textPageStyle?.backdropFilename = "old.jpg"
        var clearing = DocsPageDraft(doc)
        clearing.removeBackdrop = true
        XCTAssertTrue(clearing.hasChanges)
        XCTAssertNil(clearing.resolvedStyle.backdropFilename)
        clearing.restoreInitial()
        XCTAssertFalse(clearing.hasChanges)
        XCTAssertEqual(clearing.resolvedStyle.backdropFilename, "old.jpg")
    }

    func testPresetsAreUniqueSearchableAndApplyCleanly() {
        let ids = Set(DocsPagePreset.all.map(\.id))
        XCTAssertEqual(ids.count, DocsPagePreset.all.count)
        XCTAssertGreaterThanOrEqual(DocsPagePreset.all.count, 12)

        let matches = DocsPagePreset.matching("midnight")
        XCTAssertEqual(matches.map(\.id), ["midnight"])
        XCTAssertEqual(DocsPagePreset.matching("").count, DocsPagePreset.all.count)

        let doc = VeritasDocument(title: "Daily", layoutMode: .textDocument, richBodyPlainText: "Tasks")
        var draft = DocsPageDraft(doc)
        guard let meadow = DocsPagePreset.all.first(where: { $0.id == "meadow" }) else {
            return XCTFail("Missing meadow preset")
        }
        meadow.apply(to: &draft)
        XCTAssertEqual(draft.style.presetID, "meadow")
        XCTAssertEqual(draft.style.face, .rounded)
        XCTAssertEqual(draft.style.separatorStyle, .wavy)
        XCTAssertTrue(DocsPageLayout.hasBackdrop(draft.style))
        XCTAssertTrue(draft.removeBackdrop)
    }

    func testHexColorContrastAndDarkDetection() {
        let dark = DocsPageLayout.uiColor(hex: "#191B20")
        let light = DocsPageLayout.uiColor(hex: "#F1F3F7")
        XCTAssertNotNil(dark)
        XCTAssertNotNil(light)
        XCTAssertTrue(DocsPageLayout.isDarkColor(dark!))
        XCTAssertFalse(DocsPageLayout.isDarkColor(light!))
        XCTAssertGreaterThan(DocsPageLayout.contrastRatio(light!, dark!), 10.0)
        XCTAssertLessThan(DocsPageLayout.contrastRatio(light!, light!), 1.1)
        XCTAssertEqual(DocsPageLayout.hexString(from: dark!), "#191B20")
        XCTAssertNil(DocsPageLayout.uiColor(hex: "invalid"))
    }

    func testRestyleSupportsRoundedAndPreservesLinks() {
        let text = NSMutableAttributedString(string: "Body Link", attributes: [
            .font: DocsPageLayout.font(.system, size: 15.5)
        ])
        text.addAttribute(.link, value: URL(string: "https://example.com")!, range: NSRange(location: 5, length: 4))
        var next = TextPageStyle()
        next.face = .rounded
        let restyled = DocsPageLayout.restyle(text, from: nil, to: next)

        let bodyFont = restyled.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        let linkFont = restyled.attribute(.font, at: 5, effectiveRange: nil) as? UIFont
        let expectedRounded = DocsPageLayout.font(.rounded, size: 15.5)
        XCTAssertEqual(bodyFont?.fontName, expectedRounded.fontName)
        XCTAssertEqual(linkFont?.fontName, DocsPageLayout.font(.system, size: 15.5).fontName)
    }

    func testFocusModeDisabledInReadingAndAvailableInEditingModes() {
        XCTAssertTrue(TextDocViewMode.pageless.showsFocus(true))
        XCTAssertTrue(TextDocViewMode.pages.showsFocus(true))
        XCTAssertFalse(TextDocViewMode.reading.showsFocus(true))
        XCTAssertFalse(TextDocViewMode.pageless.showsFocus(false))
    }
}
