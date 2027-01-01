import Foundation
import DocumentModel

/// UI-only personal template section state for the modern Docs gallery (`TK-20`, `KA-10`).
enum DocsTemplatePersonalState: Equatable {
    case loading
    case emptyLibrary
    case incomplete(count: Int)
    case noMatches
    case results([NoteCardSummary])
}

/// Unique identity for each personal-template preview request so cancelled reads
/// cannot clear or supersede a later retry for the same source ID (`TK-20`).
struct DocsTemplatePreviewRequest: Equatable, Sendable {
    let attemptID: UUID
    let sourceID: UUID

    init(sourceID: UUID, attemptID: UUID = UUID()) {
        self.sourceID = sourceID
        self.attemptID = attemptID
    }
}

enum DocsTemplatePreviewLoadResult<Value> {
    case success(Value)
    case failure(Error)
}

enum DocsTemplatePreviewLoadOutcome<Value> {
    case ignored
    case show(Value)
    case fail(Error, refreshSources: Bool)
}

/// Deterministic state machine governing personal-template preview loading,
/// cancellation, late completions, and cleanup.
struct DocsTemplatePreviewLoadState: Equatable {
    private(set) var active: DocsTemplatePreviewRequest?

    var isLoading: Bool { active != nil }

    mutating func start(sourceID: UUID, attemptID: UUID = UUID()) -> DocsTemplatePreviewRequest {
        let request = DocsTemplatePreviewRequest(sourceID: sourceID, attemptID: attemptID)
        active = request
        return request
    }

    mutating func cancel() {
        active = nil
    }

    mutating func complete<Value>(
        attemptID: UUID,
        isCancelled: Bool,
        result: DocsTemplatePreviewLoadResult<Value>
    ) -> DocsTemplatePreviewLoadOutcome<Value> {
        guard let current = active, current.attemptID == attemptID else {
            return .ignored
        }
        active = nil
        guard !isCancelled else {
            return .ignored
        }
        switch result {
        case .success(let value):
            return .show(value)
        case .failure(let error):
            return .fail(error, refreshSources: DocsTemplatePresentation.shouldRefreshAfterError(error))
        }
    }
}

enum DocsTemplateErrorContext: Equatable, Sendable {
    case preview
    case source
    case insertion
    case designation
}

struct DocsTemplateApplyOutcome: Equatable {
    let message: String
    let exitPreview: Bool
    let refreshSources: Bool
    let disableRetry: Bool
}

/// Combined deterministic display state derived from the current query and library scan.
struct DocsTemplateGalleryState: Equatable {
    let normalizedQuery: String
    let builtIns: [DocsTemplateCardDescriptor]
    let personal: DocsTemplatePersonalState
    let readFailureCount: Int

    var hasQuery: Bool { !normalizedQuery.isEmpty }

    var showCombinedNoResults: Bool {
        guard hasQuery, builtIns.isEmpty, readFailureCount == 0 else { return false }
        if case .noMatches = personal { return true }
        return false
    }

    var showNoBuiltInMatchesNote: Bool {
        guard hasQuery, builtIns.isEmpty else { return false }
        switch personal {
        case .results, .incomplete:
            return true
        case .loading, .emptyLibrary, .noMatches:
            return false
        }
    }

    var showNoPersonalMatchesNote: Bool {
        guard hasQuery, !builtIns.isEmpty, readFailureCount == 0 else { return false }
        if case .noMatches = personal { return true }
        return false
    }
}

/// Pure UI presentation helpers for `DocsTemplateGallerySheet`, `DocsTemplateThumbnail`,
/// and `DocsTemplatePreview`. Keeps canonical English descriptors, saved identifiers,
/// user titles, and persisted note data untouched.
enum DocsTemplatePresentation {
    private static let edgeTrimCharacters: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines
        // Trim pasted invisible format markers at query edges without altering interior ZWJ emoji.
        set.insert(charactersIn: "\u{200B}\u{200C}\u{200D}\u{2060}\u{FEFF}")
        return set
    }()

    static func normalizeQuery(_ query: String) -> String {
        query.trimmingCharacters(in: edgeTrimCharacters)
    }

    static func matchesQuery(_ candidate: String, normalizedQuery: String, locale: Locale) -> Bool {
        guard !normalizedQuery.isEmpty else { return true }
        return candidate.range(
            of: normalizedQuery,
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: locale
        ) != nil
    }

    static func categoryLabel(_ category: DocsTemplateCategory, bundle: Bundle = .main) -> String {
        DocsStrings.label(category.rawValue, bundle: bundle)
    }

    static func builtInTitle(_ item: DocsTemplateCardDescriptor, bundle: Bundle = .main) -> String {
        DocsStrings.label(item.title, bundle: bundle)
    }

    static func builtInSummary(_ item: DocsTemplateCardDescriptor, bundle: Bundle = .main) -> String {
        DocsStrings.label(item.summary, bundle: bundle)
    }

    static func builtInPreviewLines(_ item: DocsTemplateCardDescriptor, bundle: Bundle = .main) -> [String] {
        item.previewLines.map { DocsStrings.label($0, bundle: bundle) }
    }

    /// Deterministic ordering matching the baseline raw-title `localizedStandardCompare`,
    /// breaking only exact `.orderedSame` ties by UUID. Localized "Untitled" remains
    /// strictly a display and search fallback.
    static func sortSources(_ sources: [NoteCardSummary]) -> [NoteCardSummary] {
        sources.sorted { lhs, rhs in
            let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// Display-only fallback for untitled personal templates without mutating saved titles
    /// or translating user-authored names that happen to match UI keys.
    static func personalDisplayTitle(_ title: String, bundle: Bundle = .main) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? DocsStrings.label("Untitled", bundle: bundle) : title
    }

    static func previewNavigationTitle(
        for sample: DocsTemplateSample,
        bundle: Bundle = .main
    ) -> String {
        if let displayTitle = sample.displayTitle,
           !displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return displayTitle
        }
        return sample.document.isContentTemplate == true
            ? personalDisplayTitle(sample.document.title, bundle: bundle)
            : sample.document.title
    }

    /// Matches both canonical English descriptor fields and localized display copy,
    /// preserving original order and emitting each descriptor ID at most once.
    static func filterBuiltIns(
        _ items: [DocsTemplateCardDescriptor],
        query: String,
        bundle: Bundle = .main,
        locale: Locale = .current
    ) -> [DocsTemplateCardDescriptor] {
        let q = normalizeQuery(query)
        var seen = Set<String>()
        return items.filter { item in
            guard seen.insert(item.id).inserted else { return false }
            guard !q.isEmpty else { return true }
            let candidates = [
                item.title,
                item.summary,
                item.category.rawValue,
                builtInTitle(item, bundle: bundle),
                builtInSummary(item, bundle: bundle),
                categoryLabel(item.category, bundle: bundle)
            ]
            return candidates.contains { matchesQuery($0, normalizedQuery: q, locale: locale) }
        }
    }

    static func filterPersonal(
        _ sources: [NoteCardSummary],
        query: String,
        bundle: Bundle = .main,
        locale: Locale = .current
    ) -> [NoteCardSummary] {
        let q = normalizeQuery(query)
        guard !q.isEmpty else { return sources }
        return sources.filter { source in
            matchesQuery(
                personalDisplayTitle(source.title, bundle: bundle),
                normalizedQuery: q,
                locale: locale
            )
        }
    }

    static func galleryState(
        builtIns: [DocsTemplateCardDescriptor],
        sources: [NoteCardSummary]?,
        failures: Int,
        query: String,
        bundle: Bundle = .main,
        locale: Locale = .current
    ) -> DocsTemplateGalleryState {
        let normalized = normalizeQuery(query)
        let hasQuery = !normalized.isEmpty
        let failureCount = max(0, failures)
        let matchedBuiltIns = filterBuiltIns(builtIns, query: normalized, bundle: bundle, locale: locale)

        guard let sources else {
            return DocsTemplateGalleryState(
                normalizedQuery: normalized,
                builtIns: matchedBuiltIns,
                personal: .loading,
                readFailureCount: 0
            )
        }

        let personal: DocsTemplatePersonalState
        if !hasQuery {
            if !sources.isEmpty {
                personal = .results(sources)
            } else if failureCount > 0 {
                personal = .incomplete(count: failureCount)
            } else {
                personal = .emptyLibrary
            }
        } else {
            let matchedPersonal = filterPersonal(sources, query: normalized, bundle: bundle, locale: locale)
            if !matchedPersonal.isEmpty {
                personal = .results(matchedPersonal)
            } else if failureCount > 0 {
                personal = .incomplete(count: failureCount)
            } else {
                personal = .noMatches
            }
        }

        return DocsTemplateGalleryState(
            normalizedQuery: normalized,
            builtIns: matchedBuiltIns,
            personal: personal,
            readFailureCount: failureCount
        )
    }

    static func noResultsDescription(
        query: String,
        bundle: Bundle = .main,
        locale: Locale = .current
    ) -> String {
        let format = DocsStrings.label(
            "No templates matched “%1$@”. Try another term or clear the search.",
            bundle: bundle
        )
        return String(format: format, locale: locale, query)
    }

    static func partialReadFailureMessage(
        count: Int,
        bundle: Bundle = .main,
        locale: Locale = .current
    ) -> String {
        let format = DocsStrings.label("Some Docs could not be read (%1$lld).", bundle: bundle)
        return String(format: format, locale: locale, Int64(max(0, count)))
    }

    static func assetCountsLabel(
        images: Int,
        links: Int,
        bundle: Bundle = .main,
        locale: Locale = .current
    ) -> String {
        let format = DocsStrings.label("Photos: %1$lld · Collection links: %2$lld", bundle: bundle)
        return String(format: format, locale: locale, Int64(max(0, images)), Int64(max(0, links)))
    }

    static func applyOutcome(
        for error: Error,
        context: DocsTemplateErrorContext,
        bundle: Bundle = .main
    ) -> DocsTemplateApplyOutcome {
        if case TextBlockError.stale = error {
            switch context {
            case .preview:
                return DocsTemplateApplyOutcome(
                    message: DocsStrings.label(
                        "This template changed or is no longer available. Refresh and try again.",
                        bundle: bundle
                    ),
                    exitPreview: false,
                    refreshSources: true,
                    disableRetry: false
                )
            case .source:
                return DocsTemplateApplyOutcome(
                    message: DocsStrings.label(
                        "This template changed or is no longer available. Select it again from the refreshed list.",
                        bundle: bundle
                    ),
                    exitPreview: true,
                    refreshSources: true,
                    disableRetry: true
                )
            case .insertion:
                return DocsTemplateApplyOutcome(
                    message: DocsStrings.label(
                        "The note changed. Close Templates and reopen it from the current insertion point.",
                        bundle: bundle
                    ),
                    exitPreview: false,
                    refreshSources: false,
                    disableRetry: true
                )
            case .designation:
                return DocsTemplateApplyOutcome(
                    message: DocsStrings.label(
                        "The note changed. Close Templates and reopen it to update template status.",
                        bundle: bundle
                    ),
                    exitPreview: false,
                    refreshSources: false,
                    disableRetry: false
                )
            }
        }
        return DocsTemplateApplyOutcome(
            message: error.localizedDescription,
            exitPreview: false,
            refreshSources: false,
            disableRetry: false
        )
    }

    static func errorMessage(
        for error: Error,
        context: DocsTemplateErrorContext = .source,
        bundle: Bundle = .main
    ) -> String {
        applyOutcome(for: error, context: context, bundle: bundle).message
    }

    /// Determine whether a stale source error belongs to the currently active preview.
    /// Returns a pure decision value to avoid `inout` exclusivity issues with SwiftUI `@State`.
    struct StalePreviewDecision: Equatable {
        let shouldExit: Bool
        let errorMessage: String?
    }

    static func stalePreviewDecision(
        candidate: DocsTemplateSample,
        activeSample: DocsTemplateSample?,
        message: String
    ) -> StalePreviewDecision {
        guard activeSample === candidate else {
            return StalePreviewDecision(shouldExit: false, errorMessage: nil)
        }
        return StalePreviewDecision(shouldExit: true, errorMessage: message)
    }

    static func shouldRefreshAfterError(_ error: Error) -> Bool {
        if case TextBlockError.stale = error {
            return true
        }
        return false
    }

    static func hasFormulas(in document: VeritasDocument) -> Bool {
        document.tables.contains { table in
            table.cells.contains { $0.isFormula == true }
        }
    }

    /// Adaptive portrait card width that respects narrow Split View panes and large text
    /// without hardcoding screen widths. Returns the existing 156/218 pt defaults before measurement.
    static func cardWidth(
        availableWidth: Double,
        isAccessibilitySize: Bool,
        isLargeType: Bool
    ) -> Double {
        guard availableWidth > 0 else {
            return isAccessibilitySize ? 218 : (isLargeType ? 176 : 156)
        }
        let usable = max(120, availableWidth - 48)
        if isAccessibilitySize {
            return min(240, usable)
        }
        if isLargeType {
            return min(184, usable)
        }
        return min(156, usable)
    }

    /// Lift the 2-line card title cap starting at `.xLarge` so longer translations stay legible.
    static func cardLineLimit(isAccessibilitySize: Bool, isLargeType: Bool) -> Int? {
        (isAccessibilitySize || isLargeType) ? nil : 2
    }

    static func showsShelfScrollIndicators(
        availableWidth: Double,
        isAccessibilitySize: Bool
    ) -> Bool {
        isAccessibilitySize || (availableWidth > 0 && availableWidth < 400)
    }
}
