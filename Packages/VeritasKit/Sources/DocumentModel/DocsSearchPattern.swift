import Foundation

/// A deliberately bounded subset for local Docs search. No user expression is
/// forwarded to SQLite, an external provider or the handwriting index.
public struct DocsSearchPattern: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case invalid, unsupported, tooLong, tooMuchWork

        public var errorDescription: String? {
            switch self {
            case .invalid: return "Enter a valid pattern that matches nonempty text."
            case .unsupported: return "Use simple groups, alternatives, classes and at most one repeated character or class."
            case .tooLong: return "Shorten the pattern to 128 UTF-16 units."
            case .tooMuchWork: return "This search is too large. Narrow the pattern or use Text."
            }
        }
    }

    public static let maxInput = 262_144
    private let expression: NSRegularExpression

    public init(_ source: String, matchCase: Bool = false) throws {
        guard !source.isEmpty else { throw Failure.invalid }
        guard source.utf16.prefix(129).count <= 128 else { throw Failure.tooLong }
        // Check scalars, not grapheme clusters. A combining mark must not mask
        // a metacharacter. Never compile backreferences, flags or group repeats.
        var escaped = false, inClass = false, repeatable = false
        var repeats = 0, alternatives = 0, depth = 0
        for scalar in source.unicodeScalars {
            if escaped {
                guard "dDsSwWnrt".unicodeScalars.contains(scalar) ||
                        "\\.[](){}|*+?^$- /".unicodeScalars.contains(scalar) else { throw Failure.unsupported }
                escaped = false
                repeatable = true
                continue
            }
            if scalar == "\\" { escaped = true; continue }
            if inClass {
                if scalar == "[" || scalar == "&" { throw Failure.unsupported }
                if scalar == "]" { inClass = false; repeatable = true }
                continue
            }
            switch scalar {
            case "[": inClass = true; repeatable = false
            case "(":
                depth += 1
                guard depth <= 6 else { throw Failure.unsupported }
                repeatable = false
            case ")":
                depth -= 1
                guard depth >= 0 else { throw Failure.invalid }
                repeatable = false
            case "|":
                alternatives += 1
                guard alternatives <= 6 else { throw Failure.unsupported }
                repeatable = false
            case "+", "*", "?":
                guard repeatable, repeats == 0 else { throw Failure.unsupported }
                repeats += 1
                repeatable = false
            case "{", "}", "]": throw Failure.unsupported
            case "^", "$": repeatable = false
            default: repeatable = true
            }
        }
        guard depth == 0, !escaped, !inClass,
              let compiled = try? NSRegularExpression(pattern: source, options: matchCase ? [] : [.caseInsensitive]),
              compiled.firstMatch(in: "", range: NSRange(location: 0, length: 0)) == nil else {
            throw Failure.invalid
        }
        expression = compiled
    }

    /// On interruption discard the entire scan. A truncated match set is never
    /// a safe input to Replace All or a negative filter.
    public func ranges(in text: String, limit: Int = .max) throws -> [NSRange] {
        try Task.checkCancellation()
        guard limit > 0, !text.isEmpty else { return [] }
        guard text.utf16.prefix(Self.maxInput + 1).count <= Self.maxInput else { throw Failure.tooMuchWork }
        let ns = text as NSString
        let start = ProcessInfo.processInfo.systemUptime
        var hits = [NSRange]()
        var interrupted = false
        expression.enumerateMatches(in: text, options: [.reportProgress],
                                    range: NSRange(location: 0, length: ns.length)) { match, flags, stop in
            if flags.contains(.internalError) || Task.isCancelled ||
                ProcessInfo.processInfo.systemUptime - start > 0.05 {
                interrupted = true
                stop.pointee = true
                return
            }
            guard let range = match?.range, range.location != NSNotFound, range.length > 0,
                  ns.rangeOfComposedCharacterSequences(for: range) == range else { return }
            guard hits.count < 10_000 else {
                interrupted = true
                stop.pointee = true
                return
            }
            hits.append(range)
            if hits.count == limit { stop.pointee = true }
        }
        try Task.checkCancellation()
        guard !interrupted else { throw Failure.tooMuchWork }
        return hits
    }
}
