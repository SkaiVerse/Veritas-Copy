import XCTest
import DocumentModel
@testable import Veritas

final class DocsTemplatePresentationTests: XCTestCase {
    private static let allLanguages = [
        "en", "de", "es", "fr", "hu", "it", "ja", "ko", "pl", "pt-BR", "vi", "zh-Hans", "zh-Hant"
    ]

    private func makeSummary(title: String, id: UUID = UUID()) -> NoteCardSummary {
        var doc = VeritasDocument(id: id, title: title, layoutMode: .textDocument, richBodyPlainText: "")
        doc.isContentTemplate = true
        return NoteCardSummary(from: doc)
    }

    private func lprojBundle(_ language: String) throws -> Bundle {
        if let url = Bundle.main.url(forResource: language, withExtension: "lproj"),
           let bundle = Bundle(url: url) {
            return bundle
        }
        if language == "en" {
            return .main
        }
        return try XCTUnwrap(nil, language)
    }

    func testSavedTemplateWithNonMatchingQueryDoesNotShowEmptyLibraryState() {
        let saved = [makeSummary(title: "Weekly Sync")]

        let bothMiss = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: saved,
            failures: 0,
            query: "zzzz-no-match",
            locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(bothMiss.personal, .noMatches)
        XCTAssertTrue(bothMiss.showCombinedNoResults)
        XCTAssertFalse(bothMiss.showNoPersonalMatchesNote)
        XCTAssertFalse(bothMiss.showNoBuiltInMatchesNote)

        let builtInOnly = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: saved,
            failures: 0,
            query: "expense",
            locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(builtInOnly.personal, .noMatches)
        XCTAssertFalse(builtInOnly.showCombinedNoResults)
        XCTAssertTrue(builtInOnly.showNoPersonalMatchesNote)
        XCTAssertTrue(builtInOnly.builtIns.contains { $0.id == "expense-tracker" })

        let personalOnly = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: saved,
            failures: 0,
            query: "Weekly Sync",
            locale: Locale(identifier: "en_US")
        )
        XCTAssertTrue(personalOnly.builtIns.isEmpty)
        XCTAssertEqual(personalOnly.personal, .results(saved))
        XCTAssertTrue(personalOnly.showNoBuiltInMatchesNote)
        XCTAssertFalse(personalOnly.showCombinedNoResults)
    }

    func testLoadingEmptyAndReadFailureStatesRemainDistinct() {
        let locale = Locale(identifier: "en_US")
        let alpha = [makeSummary(title: "Alpha")]

        // Loading ignores stale failure counts and never claims a miss.
        let loading = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: nil,
            failures: 2,
            query: "zzzz-no-match",
            locale: locale
        )
        XCTAssertEqual(loading.personal, .loading)
        XCTAssertEqual(loading.readFailureCount, 0)
        XCTAssertFalse(loading.showCombinedNoResults)
        XCTAssertFalse(loading.showNoPersonalMatchesNote)
        XCTAssertFalse(loading.showNoBuiltInMatchesNote)

        // Clean empty library with whitespace and invisible edge characters.
        let empty = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: [],
            failures: 0,
            query: "  \t\n\u{200B}\u{FEFF} ",
            locale: locale
        )
        XCTAssertEqual(empty.normalizedQuery, "")
        XCTAssertEqual(empty.personal, .emptyLibrary)
        XCTAssertEqual(empty.builtIns.count, DocsTemplateCardDescriptor.builtIns.count)

        // Clean empty library with non-matching query reports definitive miss.
        let cleanEmptyMiss = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: [],
            failures: 0,
            query: "zzzz-no-match",
            locale: locale
        )
        XCTAssertEqual(cleanEmptyMiss.personal, .noMatches)
        XCTAssertTrue(cleanEmptyMiss.showCombinedNoResults)

        // Zero eligible cards + failures (e.g. non-templates or currentID filtered out) stays neutral incomplete.
        let zeroCardsEmptyQuery = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: [],
            failures: 2,
            query: "",
            locale: locale
        )
        XCTAssertEqual(zeroCardsEmptyQuery.personal, .incomplete(count: 2))
        XCTAssertFalse(zeroCardsEmptyQuery.showCombinedNoResults)
        XCTAssertFalse(zeroCardsEmptyQuery.showNoPersonalMatchesNote)

        let zeroCardsBuiltInHit = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: [],
            failures: 1,
            query: "expense",
            locale: locale
        )
        XCTAssertEqual(zeroCardsBuiltInHit.personal, .incomplete(count: 1))
        XCTAssertTrue(zeroCardsBuiltInHit.builtIns.contains { $0.id == "expense-tracker" })
        XCTAssertFalse(zeroCardsBuiltInHit.showNoPersonalMatchesNote)
        XCTAssertFalse(zeroCardsBuiltInHit.showCombinedNoResults)
        XCTAssertFalse(zeroCardsBuiltInHit.showNoBuiltInMatchesNote)

        let zeroCardsBuiltInMiss = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: [],
            failures: 1,
            query: "zzzz-no-match",
            locale: locale
        )
        XCTAssertEqual(zeroCardsBuiltInMiss.personal, .incomplete(count: 1))
        XCTAssertTrue(zeroCardsBuiltInMiss.showNoBuiltInMatchesNote)
        XCTAssertFalse(zeroCardsBuiltInMiss.showCombinedNoResults)
        XCTAssertFalse(zeroCardsBuiltInMiss.showNoPersonalMatchesNote)

        // Partial scan with readable Alpha and matching query preserves Alpha and surfaces failure count.
        let partialHit = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: alpha,
            failures: 1,
            query: "alpha",
            locale: locale
        )
        XCTAssertEqual(partialHit.personal, .results(alpha))
        XCTAssertEqual(partialHit.readFailureCount, 1)
        XCTAssertTrue(partialHit.showNoBuiltInMatchesNote)

        // Partial scan with query missing Alpha and all built-ins MUST NOT show combined miss.
        let partialMissBoth = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: alpha,
            failures: 1,
            query: "zzzz-no-match",
            locale: locale
        )
        XCTAssertEqual(partialMissBoth.personal, .incomplete(count: 1))
        XCTAssertFalse(partialMissBoth.showCombinedNoResults)
        XCTAssertFalse(partialMissBoth.showNoPersonalMatchesNote)
        XCTAssertTrue(partialMissBoth.showNoBuiltInMatchesNote)

        // Partial scan with built-in hit only MUST NOT show definitive personal miss.
        let partialBuiltInOnly = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: alpha,
            failures: 1,
            query: "expense",
            locale: locale
        )
        XCTAssertEqual(partialBuiltInOnly.personal, .incomplete(count: 1))
        XCTAssertTrue(partialBuiltInOnly.builtIns.contains { $0.id == "expense-tracker" })
        XCTAssertFalse(partialBuiltInOnly.showNoPersonalMatchesNote)
        XCTAssertFalse(partialBuiltInOnly.showCombinedNoResults)

        // Query reset keeps partial failure visible while restoring readable Alpha.
        let afterQueryReset = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: alpha,
            failures: 1,
            query: "",
            locale: locale
        )
        XCTAssertEqual(afterQueryReset.personal, .results(alpha))
        XCTAssertEqual(afterQueryReset.readFailureCount, 1)

        // Clean retry resolves incomplete state to a definitive miss.
        let afterCleanRetry = DocsTemplatePresentation.galleryState(
            builtIns: DocsTemplateCardDescriptor.builtIns,
            sources: alpha,
            failures: 0,
            query: "zzzz-no-match",
            locale: locale
        )
        XCTAssertEqual(afterCleanRetry.personal, .noMatches)
        XCTAssertTrue(afterCleanRetry.showCombinedNoResults)
    }

    func testDuplicateTitlesSortDeterministicallyAndBlankTitlesGetDisplayFallback() throws {
        // Prior Checkpoint 02 fixture placed "   " after "Notes" using the English "Untitled" fallback.
        // That contradicted the assignment to preserve baseline ordering (dbaf62e M6c sorted raw stored
        // titles with localizedStandardCompare) and could reorder blanks across UI languages or collide
        // with a real "Untitled" template. Compare directly against the baseline comparator oracle.
        let emptyA = makeSummary(title: "", id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        let emptyB = makeSummary(title: "", id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
        let spaces = makeSummary(title: "   ", id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!)
        let untitled = makeSummary(title: "Untitled", id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!)
        let notesA = makeSummary(title: "Notes", id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!)
        let notesB = makeSummary(title: "Notes", id: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!)
        let notesLower = makeSummary(title: "notes", id: UUID(uuidString: "00000000-0000-0000-0000-000000000007")!)
        let cafe = makeSummary(title: "cafe", id: UUID(uuidString: "00000000-0000-0000-0000-000000000008")!)
        let cafeNFC = makeSummary(title: "café", id: UUID(uuidString: "00000000-0000-0000-0000-000000000009")!)
        let cafeNFD = makeSummary(title: "cafe\u{0301}", id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
        let aAcute = makeSummary(title: "á", id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
        let bLetter = makeSummary(title: "b", id: UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!)
        let template10 = makeSummary(title: "Template 10", id: UUID(uuidString: "00000000-0000-0000-0000-00000000000D")!)
        let template2 = makeSummary(title: "Template 2", id: UUID(uuidString: "00000000-0000-0000-0000-00000000000E")!)

        let sampleSet = [
            template10, notesB, bLetter, untitled, cafeNFD, emptyB,
            spaces, aAcute, notesLower, cafeNFC, template2, notesA, cafe, emptyA
        ]
        let expected = sampleSet.sorted { lhs, rhs in
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let sortedForward = DocsTemplatePresentation.sortSources(sampleSet)
        let sortedReversed = DocsTemplatePresentation.sortSources(Array(sampleSet.reversed()))
        XCTAssertEqual(sortedForward.map(\.id), expected.map(\.id))
        XCTAssertEqual(sortedReversed.map(\.id), expected.map(\.id))

        let ids = sortedForward.map(\.id)
        func index(_ item: NoteCardSummary) throws -> Int {
            try XCTUnwrap(ids.firstIndex(of: item.id), item.title)
        }
        // Exact ties (blank, duplicate titles, canonically equivalent accents) break by UUID.
        XCTAssertLessThan(try index(emptyA), try index(emptyB))
        XCTAssertLessThan(try index(notesA), try index(notesB))
        if cafeNFC.title.localizedStandardCompare(cafeNFD.title) == .orderedSame {
            XCTAssertLessThan(try index(cafeNFC), try index(cafeNFD))
        }
        // Raw blank and whitespace titles stay before "Notes" and "Untitled" instead of moving to the fallback label.
        XCTAssertLessThan(try index(emptyA), try index(notesA))
        XCTAssertLessThan(try index(spaces), try index(notesA))
        XCTAssertLessThan(try index(spaces), try index(untitled))
        // localizedStandardCompare preserves natural numeric order.
        XCTAssertLessThan(try index(template2), try index(template10))

        // Localized "Untitled" remains strictly a display fallback and never mutates literal titles.
        let en = try lprojBundle("en")
        let de = try lprojBundle("de")
        XCTAssertEqual(DocsTemplatePresentation.personalDisplayTitle("", bundle: en), "Untitled")
        XCTAssertEqual(DocsTemplatePresentation.personalDisplayTitle("   ", bundle: en), "Untitled")
        XCTAssertEqual(DocsTemplatePresentation.personalDisplayTitle("Lab Notes", bundle: en), "Lab Notes")
        XCTAssertEqual(DocsTemplatePresentation.personalDisplayTitle("", bundle: de), DocsStrings.label("Untitled", bundle: de))
        XCTAssertEqual(DocsTemplatePresentation.personalDisplayTitle("Untitled", bundle: de), "Untitled")
    }

    func testStaleTemplateErrorMapsByContextAndGuardsPreviewExit() throws {
        let en = try lprojBundle("en")

        let previewOutcome = DocsTemplatePresentation.applyOutcome(for: TextBlockError.stale, context: .preview, bundle: en)
        XCTAssertFalse(previewOutcome.message.contains("Pages & Blocks"))
        XCTAssertFalse(previewOutcome.exitPreview)
        XCTAssertTrue(previewOutcome.refreshSources)
        XCTAssertFalse(previewOutcome.disableRetry)

        let sourceOutcome = DocsTemplatePresentation.applyOutcome(for: TextBlockError.stale, context: .source, bundle: en)
        XCTAssertFalse(sourceOutcome.message.contains("Pages & Blocks"))
        XCTAssertTrue(sourceOutcome.message.contains("refreshed list"))
        XCTAssertTrue(sourceOutcome.exitPreview)
        XCTAssertTrue(sourceOutcome.refreshSources)
        XCTAssertTrue(sourceOutcome.disableRetry)

        let insertionOutcome = DocsTemplatePresentation.applyOutcome(for: TextBlockError.stale, context: .insertion, bundle: en)
        XCTAssertFalse(insertionOutcome.message.contains("Pages & Blocks"))
        XCTAssertFalse(insertionOutcome.message.contains("This template changed"))
        XCTAssertFalse(insertionOutcome.exitPreview)
        XCTAssertFalse(insertionOutcome.refreshSources)
        XCTAssertTrue(insertionOutcome.disableRetry)

        let designationOutcome = DocsTemplatePresentation.applyOutcome(for: TextBlockError.stale, context: .designation, bundle: en)
        XCTAssertFalse(designationOutcome.message.contains("Pages & Blocks"))
        XCTAssertFalse(designationOutcome.message.contains("This template changed"))
        XCTAssertFalse(designationOutcome.exitPreview)
        XCTAssertFalse(designationOutcome.refreshSources)
        XCTAssertFalse(designationOutcome.disableRetry)

        for context in [DocsTemplateErrorContext.preview, .source, .insertion, .designation] {
            let cannotSave = DocsTemplatePresentation.applyOutcome(for: TextBlockError.cannotSave, context: context, bundle: en)
            XCTAssertEqual(cannotSave.message, TextBlockError.cannotSave.localizedDescription)
            XCTAssertFalse(cannotSave.exitPreview)
            XCTAssertFalse(cannotSave.refreshSources)
            XCTAssertFalse(cannotSave.disableRetry)

            let missingFile = CocoaError(.fileNoSuchFile)
            let fileOutcome = DocsTemplatePresentation.applyOutcome(for: missingFile, context: context, bundle: en)
            XCTAssertEqual(fileOutcome.message, missingFile.localizedDescription)
            XCTAssertFalse(fileOutcome.exitPreview)
            XCTAssertFalse(fileOutcome.refreshSources)
            XCTAssertFalse(fileOutcome.disableRetry)
        }

        let docA = VeritasDocument(title: "Alpha", layoutMode: .textDocument, richBodyPlainText: "")
        let docB = VeritasDocument(title: "Beta", layoutMode: .textDocument, richBodyPlainText: "")
        let sampleA = DocsTemplateSample(document: docA, accent: "#42768E")
        let sampleB = DocsTemplateSample(document: docB, accent: "#42768E")

        let obsolete = DocsTemplatePresentation.stalePreviewDecision(
            candidate: sampleA,
            activeSample: sampleB,
            message: sourceOutcome.message
        )
        XCTAssertFalse(obsolete.shouldExit)
        XCTAssertNil(obsolete.errorMessage)

        let closed = DocsTemplatePresentation.stalePreviewDecision(
            candidate: sampleA,
            activeSample: nil,
            message: sourceOutcome.message
        )
        XCTAssertFalse(closed.shouldExit)
        XCTAssertNil(closed.errorMessage)

        let matching = DocsTemplatePresentation.stalePreviewDecision(
            candidate: sampleA,
            activeSample: sampleA,
            message: sourceOutcome.message
        )
        XCTAssertTrue(matching.shouldExit)
        XCTAssertEqual(matching.errorMessage, sourceOutcome.message)
    }

    func testPreviewLoadStateIsolatesCancelledAndRetriedAttempts() {
        let sourceA = UUID(uuidString: "00000000-0000-0000-0000-000000000010")!
        let sourceB = UUID(uuidString: "00000000-0000-0000-0000-000000000020")!
        let docA1 = VeritasDocument(id: sourceA, title: "A1", layoutMode: .textDocument, richBodyPlainText: "")
        let docA2 = VeritasDocument(id: sourceA, title: "A2", layoutMode: .textDocument, richBodyPlainText: "")
        let docB = VeritasDocument(id: sourceB, title: "B", layoutMode: .textDocument, richBodyPlainText: "")

        // A1 cancel -> A2: late A1 success and late A1 error must not clear or cancel A2.
        var state = DocsTemplatePreviewLoadState()
        let a1 = state.start(sourceID: sourceA)
        state.cancel()
        let a2 = state.start(sourceID: sourceA)
        XCTAssertNotEqual(a1.attemptID, a2.attemptID)

        if case .ignored = state.complete(attemptID: a1.attemptID, isCancelled: false, result: .success(docA1)) {
        } else { XCTFail("Late A1 success must be ignored") }
        XCTAssertEqual(state.active, a2)

        if case .ignored = state.complete(attemptID: a1.attemptID, isCancelled: true, result: DocsTemplatePreviewLoadResult<VeritasDocument>.failure(TextBlockError.stale)) {
        } else { XCTFail("Late A1 error must be ignored") }
        XCTAssertEqual(state.active, a2)

        if case .show(let loaded) = state.complete(attemptID: a2.attemptID, isCancelled: false, result: .success(docA2)) {
            XCTAssertEqual(loaded.title, "A2")
        } else { XCTFail("Latest A2 success must publish once") }
        XCTAssertNil(state.active)

        // A1 cancel -> B: late A1 completion must leave B active.
        let oldA = state.start(sourceID: sourceA)
        state.cancel()
        let reqB = state.start(sourceID: sourceB)
        if case .ignored = state.complete(attemptID: oldA.attemptID, isCancelled: false, result: .success(docA1)) {
        } else { XCTFail("Late A success must not affect B") }
        XCTAssertEqual(state.active, reqB)
        if case .show(let loadedB) = state.complete(attemptID: reqB.attemptID, isCancelled: false, result: .success(docB)) {
            XCTAssertEqual(loadedB.title, "B")
        } else { XCTFail("B must publish cleanly") }
        XCTAssertNil(state.active)

        // A1 cancel -> B cancel -> A2: old A1 still cannot affect A2.
        let earlierA = state.start(sourceID: sourceA)
        state.cancel()
        _ = state.start(sourceID: sourceB)
        state.cancel()
        let newerA = state.start(sourceID: sourceA)
        if case .ignored = state.complete(attemptID: earlierA.attemptID, isCancelled: false, result: DocsTemplatePreviewLoadResult<VeritasDocument>.failure(TextBlockError.stale)) {
        } else { XCTFail("Earlier A1 must not affect newer A2 after B") }
        XCTAssertEqual(state.active, newerA)

        // Lone cancel leaves idle state and drops late success and error.
        state.cancel()
        XCTAssertNil(state.active)
        if case .ignored = state.complete(attemptID: newerA.attemptID, isCancelled: true, result: .success(docA2)) {
        } else { XCTFail("Cancelled request must not publish") }
        XCTAssertNil(state.active)

        // Active cancellation without replacement clears the active request without publishing.
        let solo = state.start(sourceID: sourceA)
        if case .ignored = state.complete(attemptID: solo.attemptID, isCancelled: true, result: DocsTemplatePreviewLoadResult<VeritasDocument>.failure(TextBlockError.stale)) {
        } else { XCTFail("Cancelled active request must stay ignored") }
        XCTAssertNil(state.active)

        // Active non-cancelled stale error asks to refresh sources and clears ownership.
        let staleReq = state.start(sourceID: sourceA)
        if case .fail(_, let refreshSources) = state.complete(
            attemptID: staleReq.attemptID,
            isCancelled: false,
            result: DocsTemplatePreviewLoadResult<VeritasDocument>.failure(TextBlockError.stale)
        ) {
            XCTAssertTrue(refreshSources)
        } else { XCTFail("Active stale failure must request source refresh") }
        XCTAssertNil(state.active)

        // Active non-cancelled non-stale error preserves no-refresh semantics and clears ownership.
        let ioReq = state.start(sourceID: sourceA)
        if case .fail(_, let refreshSources) = state.complete(
            attemptID: ioReq.attemptID,
            isCancelled: false,
            result: DocsTemplatePreviewLoadResult<VeritasDocument>.failure(TextBlockError.cannotSave)
        ) {
            XCTAssertFalse(refreshSources)
        } else { XCTFail("Active non-stale failure must not request source refresh") }
        XCTAssertNil(state.active)

        // Double-start without cancel supersedes first request.
        let first = state.start(sourceID: sourceA)
        let second = state.start(sourceID: sourceA)
        if case .ignored = state.complete(attemptID: first.attemptID, isCancelled: false, result: .success(docA1)) {
        } else { XCTFail("Superseded request must be ignored") }
        XCTAssertEqual(state.active, second)
    }

    @MainActor
    func testSampleCachesFallbackRowIDsAndDetectsFormulaCells() {
        let legacy = VeritasDocument(title: "Legacy", layoutMode: .textDocument, richBodyPlainText: "Line 1\nLine 2")
        let sample = DocsTemplateSample(document: legacy, accent: "#42768E")
        XCTAssertEqual(sample.rows(filled: false).map(\.id), sample.rows(filled: false).map(\.id))
        XCTAssertFalse(DocsTemplatePresentation.hasFormulas(in: legacy))

        let budget = TextTemplatePreset.expenseReview(filled: false)
        XCTAssertTrue(DocsTemplatePresentation.hasFormulas(in: budget))
    }

    func testLocalizedSearchMatchesTranslatedAndEnglishAliasesWithoutDuplicates() throws {
        let all = DocsTemplateCardDescriptor.builtIns
        let de = try lprojBundle("de")
        let deLocale = Locale(identifier: "de")

        let deTitle = DocsTemplatePresentation.filterBuiltIns(all, query: "  AUSGABENÜBERSICHT ", bundle: de, locale: deLocale)
        XCTAssertEqual(deTitle.map(\.id), ["expense-tracker"])

        let deCategory = DocsTemplatePresentation.filterBuiltIns(all, query: "planung", bundle: de, locale: deLocale)
        XCTAssertTrue(deCategory.contains { $0.id == "meeting-notes" })
        XCTAssertEqual(Set(deCategory.map(\.id)).count, deCategory.count)

        let englishAlias = DocsTemplatePresentation.filterBuiltIns(all, query: "EXPENSE", bundle: de, locale: deLocale)
        XCTAssertEqual(englishAlias.map(\.id), ["expense-tracker"])

        let ja = try lprojBundle("ja")
        XCTAssertEqual(
            DocsTemplatePresentation.filterBuiltIns(all, query: "実験", bundle: ja, locale: Locale(identifier: "ja")).map(\.id),
            ["lab-report"]
        )
        let ko = try lprojBundle("ko")
        XCTAssertEqual(
            DocsTemplatePresentation.filterBuiltIns(all, query: "지출", bundle: ko, locale: Locale(identifier: "ko")).map(\.id),
            ["expense-tracker"]
        )
        let zh = try lprojBundle("zh-Hans")
        XCTAssertEqual(
            DocsTemplatePresentation.filterBuiltIns(all, query: "旅行规划", bundle: zh, locale: Locale(identifier: "zh-Hans")).map(\.id),
            ["trip-planner"]
        )
        let vi = try lprojBundle("vi")
        XCTAssertEqual(
            DocsTemplatePresentation.filterBuiltIns(all, query: "chi tieu", bundle: vi, locale: Locale(identifier: "vi")).map(\.id),
            ["expense-tracker"]
        )
        let en = try lprojBundle("en")
        let duplicate = DocsTemplateCardDescriptor.builtIns[0]
        XCTAssertEqual(
            DocsTemplatePresentation.filterBuiltIns([duplicate, duplicate], query: "", bundle: en, locale: Locale(identifier: "en_US")).count,
            1
        )
    }

    func testPersonalSearchHandlesAccentsWidthCaseAndPreservesUIStringsVerbatim() throws {
        let cafe = makeSummary(title: "Café Résumé")
        let literalKey = makeSummary(title: "Templates")
        let de = try lprojBundle("de")
        let deLocale = Locale(identifier: "de")

        XCTAssertEqual(
            DocsTemplatePresentation.filterPersonal([cafe], query: "cafe resume", bundle: de, locale: deLocale).map(\.id),
            [cafe.id]
        )
        XCTAssertEqual(
            DocsTemplatePresentation.filterPersonal([cafe], query: "ＣＡＦＥ", bundle: de, locale: deLocale).map(\.id),
            [cafe.id]
        )

        // A personal template named like a UI key stays literal and does not match the translated UI word.
        XCTAssertEqual(DocsTemplatePresentation.personalDisplayTitle(literalKey.title, bundle: de), "Templates")
        XCTAssertTrue(
            DocsTemplatePresentation.filterPersonal([literalKey], query: "Vorlagen", bundle: de, locale: deLocale).isEmpty
        )
        XCTAssertEqual(
            DocsTemplatePresentation.filterPersonal([literalKey], query: "templates", bundle: de, locale: deLocale).map(\.id),
            [literalKey.id]
        )
    }

    func testAllReferenceLocalesFormatCountsAndPreviewTitlesWithoutMutatingData() throws {
        let sampleBuiltIn = DocsTemplateSample(
            document: TextTemplatePreset.lab.document,
            summary: "summary",
            accent: "#2E6BE6",
            displayTitle: "Laborbericht"
        )
        XCTAssertEqual(DocsTemplatePresentation.previewNavigationTitle(for: sampleBuiltIn), "Laborbericht")
        XCTAssertEqual(sampleBuiltIn.document.title, "Lab Report")

        let blankDisplayOverride = DocsTemplateSample(
            document: TextTemplatePreset.lab.document,
            summary: "summary",
            accent: "#2E6BE6",
            displayTitle: "   "
        )
        XCTAssertEqual(DocsTemplatePresentation.previewNavigationTitle(for: blankDisplayOverride), "Lab Report")

        var personalDoc = VeritasDocument(title: "Templates", layoutMode: .textDocument, richBodyPlainText: "")
        personalDoc.isContentTemplate = true
        let de = try lprojBundle("de")
        XCTAssertEqual(
            DocsTemplatePresentation.previewNavigationTitle(
                for: DocsTemplateSample(document: personalDoc, accent: "#42768E"),
                bundle: de
            ),
            "Templates"
        )

        for lang in Self.allLanguages {
            let bundle = try lprojBundle(lang)
            let locale = Locale(identifier: lang)
            let counts = DocsTemplatePresentation.assetCountsLabel(images: 1, links: 3, bundle: bundle, locale: locale)
            XCTAssertTrue(counts.contains("1") && counts.contains("3"), lang)
            XCTAssertFalse(counts.contains("%"), lang)

            let partial = DocsTemplatePresentation.partialReadFailureMessage(count: 2, bundle: bundle, locale: locale)
            XCTAssertTrue(partial.contains("2"), lang)
            XCTAssertFalse(partial.contains("%"), lang)

            let miss = DocsTemplatePresentation.noResultsDescription(query: "xyz", bundle: bundle, locale: locale)
            XCTAssertTrue(miss.contains("xyz"), lang)
            XCTAssertFalse(miss.contains("%"), lang)
        }
    }

    func testAdaptiveCardSizingLineLimitsAndScrollIndicatorRules() {
        // Before measurement, preserve the established portrait card widths.
        XCTAssertEqual(DocsTemplatePresentation.cardWidth(availableWidth: 0, isAccessibilitySize: false, isLargeType: false), 156)
        XCTAssertEqual(DocsTemplatePresentation.cardWidth(availableWidth: 0, isAccessibilitySize: true, isLargeType: true), 218)

        // Narrow panes clamp cleanly inside the available viewport with margins.
        let narrowStandard = DocsTemplatePresentation.cardWidth(availableWidth: 320, isAccessibilitySize: false, isLargeType: false)
        let narrowAX = DocsTemplatePresentation.cardWidth(availableWidth: 320, isAccessibilitySize: true, isLargeType: true)
        let ultraNarrowAX = DocsTemplatePresentation.cardWidth(availableWidth: 200, isAccessibilitySize: true, isLargeType: true)
        XCTAssertEqual(narrowStandard, 156)
        XCTAssertEqual(narrowAX, 240)
        XCTAssertLessThanOrEqual(ultraNarrowAX, 152)

        // Wide sheets keep cards compact rather than stretching to screen width.
        XCTAssertEqual(DocsTemplatePresentation.cardWidth(availableWidth: 700, isAccessibilitySize: false, isLargeType: false), 156)
        XCTAssertEqual(DocsTemplatePresentation.cardWidth(availableWidth: 700, isAccessibilitySize: false, isLargeType: true), 184)
        XCTAssertEqual(DocsTemplatePresentation.cardWidth(availableWidth: 700, isAccessibilitySize: true, isLargeType: true), 240)

        // Longer localized titles lift the 2-line limit from .xLarge upward.
        XCTAssertEqual(DocsTemplatePresentation.cardLineLimit(isAccessibilitySize: false, isLargeType: false), 2)
        XCTAssertNil(DocsTemplatePresentation.cardLineLimit(isAccessibilitySize: false, isLargeType: true))
        XCTAssertNil(DocsTemplatePresentation.cardLineLimit(isAccessibilitySize: true, isLargeType: true))

        XCTAssertFalse(DocsTemplatePresentation.showsShelfScrollIndicators(availableWidth: 540, isAccessibilitySize: false))
        XCTAssertTrue(DocsTemplatePresentation.showsShelfScrollIndicators(availableWidth: 320, isAccessibilitySize: false))
        XCTAssertTrue(DocsTemplatePresentation.showsShelfScrollIndicators(availableWidth: 540, isAccessibilitySize: true))
    }
}
