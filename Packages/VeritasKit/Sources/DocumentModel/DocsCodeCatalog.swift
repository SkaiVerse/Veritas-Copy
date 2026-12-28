import Foundation

/// Pure-Foundation RGB color token for code syntax themes (`Code-menu.csv`).
public struct DocsCodeColor: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(hex: UInt32, alpha: Double = 1.0) {
        self.red = Double((hex >> 16) & 0xFF) / 255.0
        self.green = Double((hex >> 8) & 0xFF) / 255.0
        self.blue = Double(hex & 0xFF) / 255.0
        self.alpha = alpha
    }

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// Complete palette for one code syntax theme (`D04.2`, independent of block/document color).
public struct DocsCodePalette: Equatable, Hashable, Sendable {
    public let background: DocsCodeColor
    public let gutterBackground: DocsCodeColor
    public let activeLineBackground: DocsCodeColor
    public let foreground: DocsCodeColor
    public let keyword: DocsCodeColor
    public let string: DocsCodeColor
    public let number: DocsCodeColor
    public let comment: DocsCodeColor
    public let lineNumber: DocsCodeColor
    public let border: DocsCodeColor
    public let isDark: Bool
}

/// Native Docs code language catalog matching `Engineering/Code-menu.csv` (37 entries).
/// Stored separately via optional `TextBlock.codeLanguageID` so `TextBlockContent.Language`
/// retains its original 6 cases and older builds safely decode newer code blocks.
public struct DocsCodeLanguage: Identifiable, Equatable, Hashable, Sendable {
    public enum Family: String, Sendable {
        case plain
        case swift
        case cLike
        case pythonLike
        case jsLike
        case json
        case sql
        case shell
        case markup
        case css
        case markdown
        case yaml
        case functional
        case matlabR
        case rubyPerlLua
        case dockerfile
        case prolog
        case vbNet
        case ada
    }

    public let id: String
    public let displayName: String
    public let fence: String
    public let legacyLanguage: TextBlockContent.Language
    public let family: Family

    public init(
        id: String,
        displayName: String,
        fence: String,
        legacyLanguage: TextBlockContent.Language,
        family: Family
    ) {
        self.id = id
        self.displayName = displayName
        self.fence = fence
        self.legacyLanguage = legacyLanguage
        self.family = family
    }

    /// Exact 37-entry native picker list in `Engineering/Code-menu.csv` order.
    public static let all: [DocsCodeLanguage] = [
        .init(id: "plain", displayName: "Plain text", fence: "", legacyLanguage: .plain, family: .plain),
        .init(id: "ada", displayName: "Ada", fence: "ada", legacyLanguage: .plain, family: .ada),
        .init(id: "bash", displayName: "Bash", fence: "bash", legacyLanguage: .plain, family: .shell),
        .init(id: "cpp", displayName: "C++", fence: "cpp", legacyLanguage: .plain, family: .cLike),
        .init(id: "csharp", displayName: "C#", fence: "csharp", legacyLanguage: .plain, family: .cLike),
        .init(id: "css", displayName: "CSS", fence: "css", legacyLanguage: .plain, family: .css),
        .init(id: "dart", displayName: "Dart", fence: "dart", legacyLanguage: .plain, family: .cLike),
        .init(id: "dockerfile", displayName: "Dockerfile", fence: "dockerfile", legacyLanguage: .plain, family: .dockerfile),
        .init(id: "go", displayName: "Go", fence: "go", legacyLanguage: .plain, family: .cLike),
        .init(id: "groovy", displayName: "Groovy", fence: "groovy", legacyLanguage: .plain, family: .cLike),
        .init(id: "haskell", displayName: "Haskell", fence: "haskell", legacyLanguage: .plain, family: .functional),
        .init(id: "html", displayName: "HTML", fence: "html", legacyLanguage: .plain, family: .markup),
        .init(id: "java", displayName: "Java", fence: "java", legacyLanguage: .plain, family: .cLike),
        .init(id: "javascript", displayName: "JavaScript", fence: "javascript", legacyLanguage: .javascript, family: .jsLike),
        .init(id: "json", displayName: "JSON", fence: "json", legacyLanguage: .json, family: .json),
        .init(id: "julia", displayName: "Julia", fence: "julia", legacyLanguage: .plain, family: .pythonLike),
        .init(id: "kotlin", displayName: "Kotlin", fence: "kotlin", legacyLanguage: .plain, family: .cLike),
        .init(id: "lua", displayName: "Lua", fence: "lua", legacyLanguage: .plain, family: .rubyPerlLua),
        .init(id: "markdown", displayName: "Markdown", fence: "markdown", legacyLanguage: .plain, family: .markdown),
        .init(id: "matlab", displayName: "Matlab", fence: "matlab", legacyLanguage: .plain, family: .matlabR),
        .init(id: "objective-c", displayName: "Objective-C", fence: "objective-c", legacyLanguage: .plain, family: .cLike),
        .init(id: "perl", displayName: "Perl", fence: "perl", legacyLanguage: .plain, family: .rubyPerlLua),
        .init(id: "php", displayName: "PHP", fence: "php", legacyLanguage: .plain, family: .cLike),
        .init(id: "prolog", displayName: "Prolog", fence: "prolog", legacyLanguage: .plain, family: .prolog),
        .init(id: "python", displayName: "Python", fence: "python", legacyLanguage: .python, family: .pythonLike),
        .init(id: "r", displayName: "R", fence: "r", legacyLanguage: .plain, family: .matlabR),
        .init(id: "ruby", displayName: "Ruby", fence: "ruby", legacyLanguage: .plain, family: .rubyPerlLua),
        .init(id: "rust", displayName: "Rust", fence: "rust", legacyLanguage: .plain, family: .cLike),
        .init(id: "scala", displayName: "Scala", fence: "scala", legacyLanguage: .plain, family: .cLike),
        .init(id: "shell", displayName: "Shell", fence: "sh", legacyLanguage: .plain, family: .shell),
        .init(id: "sql", displayName: "SQL", fence: "sql", legacyLanguage: .sql, family: .sql),
        .init(id: "swift", displayName: "Swift", fence: "swift", legacyLanguage: .swift, family: .swift),
        .init(id: "typescript", displayName: "TypeScript", fence: "typescript", legacyLanguage: .plain, family: .jsLike),
        .init(id: "vbnet", displayName: "Visual Basic.NET", fence: "vbnet", legacyLanguage: .plain, family: .vbNet),
        .init(id: "xml", displayName: "XML", fence: "xml", legacyLanguage: .plain, family: .markup),
        .init(id: "yaml", displayName: "Yaml", fence: "yaml", legacyLanguage: .plain, family: .yaml),
        .init(id: "other", displayName: "Other", fence: "", legacyLanguage: .plain, family: .plain),
    ]

    public enum Resolved: Equatable, Sendable {
        case known(DocsCodeLanguage)
        case unknown(String)

        public var id: String {
            switch self {
            case .known(let lang): return lang.id
            case .unknown(let raw): return raw
            }
        }

        public var displayName: String {
            switch self {
            case .known(let lang): return lang.displayName
            case .unknown(let raw): return raw
            }
        }

        public var fence: String {
            switch self {
            case .known(let lang): return lang.fence
            case .unknown(let raw): return DocsCodeLanguage.sanitizedFence(raw)
            }
        }

        public var legacyLanguage: TextBlockContent.Language {
            switch self {
            case .known(let lang): return lang.legacyLanguage
            case .unknown: return .plain
            }
        }

        public var storedLanguageID: String? {
            switch self {
            case .known(let lang):
                return lang.legacyLanguage == .plain && lang.id != "plain" ? lang.id : nil
            case .unknown(let raw):
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }

        public var isUnknown: Bool {
            if case .unknown = self { return true }
            return false
        }

        public func tokens(_ source: String) -> [(NSRange, TextBlockContent.Language.Token)] {
            switch self {
            case .known(let lang): return lang.tokens(source)
            case .unknown: return []
            }
        }
    }

    private static let byID: [String: DocsCodeLanguage] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, $0) }
    )

    private static let aliases: [String: String] = [
        "plain": "plain", "plain text": "plain", "text": "plain", "txt": "plain",
        "ada": "ada",
        "bash": "bash", "bashrc": "bash",
        "c++": "cpp", "cpp": "cpp", "cc": "cpp", "cxx": "cpp", "hpp": "cpp", "c": "cpp",
        "c#": "csharp", "csharp": "csharp", "cs": "csharp",
        "css": "css", "scss": "css", "sass": "css",
        "dart": "dart",
        "dockerfile": "dockerfile", "docker": "dockerfile",
        "go": "go", "golang": "go",
        "groovy": "groovy",
        "haskell": "haskell", "hs": "haskell",
        "html": "html", "htm": "html",
        "java": "java",
        "javascript": "javascript", "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "javascript",
        "json": "json", "jsonc": "json",
        "julia": "julia", "jl": "julia",
        "kotlin": "kotlin", "kt": "kotlin", "kts": "kotlin",
        "lua": "lua",
        "markdown": "markdown", "md": "markdown",
        "matlab": "matlab", "m": "matlab", "octave": "matlab",
        "objective-c": "objective-c", "objc": "objective-c", "obj-c": "objective-c", "objectivec": "objective-c",
        "perl": "perl", "pl": "perl",
        "php": "php",
        "prolog": "prolog",
        "python": "python", "py": "python", "python3": "python",
        "r": "r",
        "ruby": "ruby", "rb": "ruby",
        "rust": "rust", "rs": "rust",
        "scala": "scala",
        "shell": "shell", "sh": "shell", "zsh": "shell",
        "sql": "sql", "sqlite": "sql", "postgres": "sql",
        "swift": "swift",
        "typescript": "typescript", "ts": "typescript", "tsx": "typescript",
        "visual basic.net": "vbnet", "visual basic": "vbnet", "vbnet": "vbnet", "vb.net": "vbnet", "vb": "vbnet",
        "xml": "xml", "svg": "xml", "plist": "xml",
        "yaml": "yaml", "yml": "yaml",
        "other": "other",
    ]

    public static func from(legacy: TextBlockContent.Language) -> DocsCodeLanguage {
        switch legacy {
        case .plain: return byID["plain"]!
        case .swift: return byID["swift"]!
        case .python: return byID["python"]!
        case .javascript: return byID["javascript"]!
        case .json: return byID["json"]!
        case .sql: return byID["sql"]!
        }
    }

    public static func resolved(id: String?, fallback: TextBlockContent.Language) -> Resolved {
        if let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let key = raw.lowercased()
            if let canonical = aliases[key], let known = byID[canonical] {
                return .known(known)
            }
            return .unknown(raw)
        }
        return .known(from(legacy: fallback))
    }

    public static func fromLabelOrID(_ label: String) -> Resolved {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .known(byID["plain"]!) }
        return resolved(id: trimmed, fallback: .plain)
    }

    /// Ensures unknown fence labels can never inject backticks, newlines or whitespace.
    public static func sanitizedFence(_ raw: String) -> String {
        let filtered = raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) ||
                   (v >= 0x61 && v <= 0x7A) || v == 0x2B || v == 0x2D || v == 0x2E || v == 0x5F
        }
        return String(String.UnicodeScalarView(filtered))
    }

    /// Lexical highlighting bounded to `65536` UTF-16 units with `NSString` ranges.
    /// Never mutates source text and never executes code.
    public func tokens(_ source: String) -> [(NSRange, TextBlockContent.Language.Token)] {
        guard source.utf16.count <= 65536 else { return [] }
        switch family {
        case .plain:
            return []
        case .swift, .json, .sql:
            return legacyLanguage.tokens(source)
        case .pythonLike:
            let words = id == "julia"
                ? "function end if elseif else for while in begin struct mutable abstract module using import export return const let global local true false nothing try catch finally do"
                : "True False None if else elif for in while def class return import from try except finally as with pass raise yield lambda and or not is async await match case"
            return Self.regexTokens(
                source,
                comment: #"#[^\r\n]*"#,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*'"#,
                words: words,
                caseInsensitive: false
            )
        case .jsLike:
            let words = id == "typescript"
                ? "var let const function return async await if else for of in while true false null undefined class extends implements interface type enum readonly private public protected static this new try catch finally import export default from as namespace"
                : "var let const function return async await if else for of in while true false null undefined class this new try catch finally import export default"
            return Self.regexTokens(
                source,
                comment: #"//[^\r\n]*|/\*[\s\S]*?\*/"#,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*'"#,
                words: words,
                caseInsensitive: false
            )
        case .cLike:
            let words: String
            switch id {
            case "cpp":
                words = "int long short char bool float double void auto const constexpr static inline virtual override final class struct enum namespace template typename public private protected return if else for while do switch case break continue try catch throw new delete nullptr true false using include"
            case "csharp":
                words = "int long short char bool float double decimal string object var void async await public private protected internal static readonly const class struct interface enum record namespace using return if else for foreach in while do switch case break continue try catch finally throw new null true false this"
            case "rust":
                words = "fn let mut const static pub struct enum impl trait for in while loop if else match return use mod crate where as ref move async await unsafe type true false Some None Ok Err self Self"
            case "go":
                words = "package import func var const type struct interface map chan go defer return if else for range switch case default break continue select nil true false"
            case "java", "groovy", "scala", "kotlin", "dart":
                words = "class interface enum object trait struct fun func def val var final const static public private protected abstract override return if else for while do in when switch case break continue try catch finally throw throws new null nil true false this super import package async await"
            case "objective-c":
                words = "interface implementation end protocol property synthesize dynamic import class id BOOL YES NO nil self super void int float double char const static return if else for in while switch case break continue try catch throw"
            case "php":
                words = "function class interface trait public private protected static final abstract return if else elseif for foreach as while do switch case break continue try catch finally throw new null true false echo namespace use"
            default:
                words = "if else for while return class struct func var let const true false null"
            }
            let extraComment = id == "php" ? #"|#[^\r\n]*"# : ""
            return Self.regexTokens(
                source,
                comment: #"//[^\r\n]*|/\*[\s\S]*?\*/"# + extraComment,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*'"#,
                words: words,
                caseInsensitive: false
            )
        case .shell:
            return Self.regexTokens(
                source,
                comment: #"#[^\r\n]*"#,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'[^'\r\n]*'"#,
                words: "if then elif else fi for in do done while until case esac function return export local readonly echo exit cd ls grep sed awk source",
                caseInsensitive: false
            )
        case .dockerfile:
            return Self.regexTokens(
                source,
                comment: #"#[^\r\n]*"#,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'[^'\r\n]*'"#,
                words: "FROM RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL AS",
                caseInsensitive: true
            )
        case .markup:
            let pattern = #"(<!--[\s\S]*?-->)|("(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*')|(\b\d+(?:\.\d+)?\b)|(</?[A-Za-z][A-Za-z0-9:_-]*|/?>)"#
            return Self.customRegexTokens(source, pattern: pattern, caseInsensitive: false)
        case .css:
            return Self.regexTokens(
                source,
                comment: #"/\*[\s\S]*?\*/"#,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*'"#,
                words: "display position flex grid margin padding color background font border width height top left right bottom media import keyframes important none auto block inline",
                caseInsensitive: true
            )
        case .markdown:
            let pattern = #"(^#{1,6}\s+[^\r\n]*)|(`[^`\r\n]+`)|(\b\d+(?:\.\d+)?\b)|(\*\*[^*\r\n]+\*\*|\*[^*\r\n]+\*)"#
            return Self.customRegexTokens(source, pattern: pattern, caseInsensitive: false, multiline: true)
        case .yaml:
            let pattern = #"(#[^\r\n]*)|("(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*')|(\b\d+(?:\.\d+)?\b)|\b(true|false|null|yes|no)\b"#
            return Self.customRegexTokens(source, pattern: pattern, caseInsensitive: true)
        case .functional:
            return Self.regexTokens(
                source,
                comment: #"--[^\r\n]*|\{-[\s\S]*?-\}"#,
                strings: #""(?:[^"\\\r\n]|\\.)*""#,
                words: "module import where let in data type newtype class instance deriving if then else case of do return True False",
                caseInsensitive: false
            )
        case .matlabR:
            let comment = id == "matlab" ? #"%[^\r\n]*"# : #"#[^\r\n]*"#
            let words = id == "matlab"
                ? "function end if elseif else for while switch case otherwise try catch return break continue classdef properties methods true false"
                : "function if else for while in repeat next break return library require TRUE FALSE NULL NA Inf NaN"
            return Self.regexTokens(
                source,
                comment: comment,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'[^'\r\n]*'"#,
                words: words,
                caseInsensitive: false
            )
        case .rubyPerlLua:
            let comment = id == "lua" ? #"--[^\r\n]*"# : #"#[^\r\n]*"#
            let words: String
            switch id {
            case "lua":
                words = "local function end if then elseif else for in do while repeat until return break and or not true false nil"
            case "perl":
                words = "my our local sub if elsif else unless for foreach while until do return last next package use require print undef"
            default:
                words = "def end class module if elsif else unless case when for in while until do return yield break next true false nil require include attr_accessor"
            }
            return Self.regexTokens(
                source,
                comment: comment,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*'"#,
                words: words,
                caseInsensitive: false
            )
        case .prolog:
            return Self.regexTokens(
                source,
                comment: #"%[^\r\n]*|/\*[\s\S]*?\*/"#,
                strings: #""(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*'"#,
                words: "is mod rem true false fail halt not module use_module dynamic",
                caseInsensitive: false
            )
        case .vbNet:
            return Self.regexTokens(
                source,
                comment: #"'[^\r\n]*"#,
                strings: #""(?:[^"\r\n]|"")*""#,
                words: "Imports Namespace Module Class Structure Interface Enum Sub Function End Property Dim As New If Then ElseIf Else For Each In To Next While Do Loop Return Try Catch Finally Throw True False Nothing Public Private Protected Friend Shared Overrides Overridable",
                caseInsensitive: true
            )
        case .ada:
            return Self.regexTokens(
                source,
                comment: #"--[^\r\n]*"#,
                strings: #""(?:[^"\r\n]|"")*""#,
                words: "with use package body is begin end procedure function return if then elsif else for in loop while case when type record array subtype constant null true false and or not xor",
                caseInsensitive: true
            )
        }
    }

    private static func regexTokens(
        _ source: String,
        comment: String,
        strings: String,
        words: String,
        caseInsensitive: Bool
    ) -> [(NSRange, TextBlockContent.Language.Token)] {
        let pattern = "(\(comment))|(\(strings))|(\\b\\d+(?:\\.\\d+)?\\b)|\\b(\(words.replacingOccurrences(of: " ", with: "|")))\\b"
        return customRegexTokens(source, pattern: pattern, caseInsensitive: caseInsensitive)
    }

    private static func customRegexTokens(
        _ source: String,
        pattern: String,
        caseInsensitive: Bool,
        multiline: Bool = false
    ) -> [(NSRange, TextBlockContent.Language.Token)] {
        var opts: NSRegularExpression.Options = []
        if caseInsensitive { opts.insert(.caseInsensitive) }
        if multiline { opts.insert(.anchorsMatchLines) }
        guard let regex = try? NSRegularExpression(pattern: pattern, options: opts) else { return [] }
        var tokens: [(NSRange, TextBlockContent.Language.Token)] = []
        regex.enumerateMatches(in: source, options: [.reportProgress],
                               range: NSRange(location: 0, length: source.utf16.count)) { match, _, stop in
            if Task.isCancelled { stop.pointee = true; return }
            guard let match else { return }
            let kind: TextBlockContent.Language.Token
            if match.range(at: 1).location != NSNotFound { kind = .comment }
            else if match.range(at: 2).location != NSNotFound { kind = .string }
            else if match.range(at: 3).location != NSNotFound { kind = .number }
            else { kind = .keyword }
            tokens.append((match.range, kind))
        }
        return Task.isCancelled ? [] : tokens
    }
}

/// Native Docs syntax theme catalog matching `Engineering/Code-menu.csv` (19 entries).
/// Separate from both source language and document block color.
public struct DocsCodeTheme: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    /// `nil` means follow current paper / system appearance (`Auto`).
    public let fixedPalette: DocsCodePalette?

    public init(id: String, displayName: String, fixedPalette: DocsCodePalette?) {
        self.id = id
        self.displayName = displayName
        self.fixedPalette = fixedPalette
    }

    public var isDarkHint: Bool? { fixedPalette?.isDark }

    public func palette(dark: Bool) -> DocsCodePalette {
        fixedPalette ?? (dark ? Self.autoDark : Self.autoLight)
    }

    public static let autoDark = DocsCodePalette(
        background: .init(hex: 0x1E1F22), gutterBackground: .init(hex: 0x16171A),
        activeLineBackground: .init(hex: 0xFFFFFF, alpha: 0.06),
        foreground: .init(hex: 0xF2F3F5), keyword: .init(hex: 0xEDADFF),
        string: .init(hex: 0xFFC487), number: .init(hex: 0x62D8F5),
        comment: .init(hex: 0x8CE0A8), lineNumber: .init(hex: 0x8B8E95),
        border: .init(hex: 0xFFFFFF, alpha: 0.12), isDark: true
    )

    public static let autoLight = DocsCodePalette(
        background: .init(hex: 0xF4F5F7), gutterBackground: .init(hex: 0xEAECEF),
        activeLineBackground: .init(hex: 0x000000, alpha: 0.045),
        foreground: .init(hex: 0x1B1F23), keyword: .init(hex: 0x7A2EBA),
        string: .init(hex: 0x9A5016), number: .init(hex: 0x005CC5),
        comment: .init(hex: 0x1F6B3B), lineNumber: .init(hex: 0x6A737D),
        border: .init(hex: 0x000000, alpha: 0.12), isDark: false
    )

    /// Exact 19-entry native theme list in `Engineering/Code-menu.csv` order.
    public static let all: [DocsCodeTheme] = [
        .init(id: "auto", displayName: "Auto", fixedPalette: nil),
        .init(id: "atom-one", displayName: "Atom One", fixedPalette: .init(
            background: .init(hex: 0x282C34), gutterBackground: .init(hex: 0x21252B),
            activeLineBackground: .init(hex: 0x2C313C), foreground: .init(hex: 0xABB2BF),
            keyword: .init(hex: 0xC678DD), string: .init(hex: 0x98C379),
            number: .init(hex: 0xD19A66), comment: .init(hex: 0x5C6370),
            lineNumber: .init(hex: 0x636D83), border: .init(hex: 0x3E4451), isDark: true)),
        .init(id: "aura", displayName: "Aura", fixedPalette: .init(
            background: .init(hex: 0x15141B), gutterBackground: .init(hex: 0x110F18),
            activeLineBackground: .init(hex: 0x29263C), foreground: .init(hex: 0xEDECEE),
            keyword: .init(hex: 0xA277FF), string: .init(hex: 0x61FFCA),
            number: .init(hex: 0xFFCA85), comment: .init(hex: 0x6D6D6D),
            lineNumber: .init(hex: 0x6D6D6D), border: .init(hex: 0x2F2B42), isDark: true)),
        .init(id: "bbedit", displayName: "BBEdit", fixedPalette: .init(
            background: .init(hex: 0xFFFFFF), gutterBackground: .init(hex: 0xF3F3F3),
            activeLineBackground: .init(hex: 0xFFFFCC, alpha: 0.55), foreground: .init(hex: 0x000000),
            keyword: .init(hex: 0x0000FF), string: .init(hex: 0xFF0080),
            number: .init(hex: 0x800080), comment: .init(hex: 0x804000),
            lineNumber: .init(hex: 0x7A7A7A), border: .init(hex: 0xDCDCDC), isDark: false)),
        .init(id: "darcula", displayName: "Darcula", fixedPalette: .init(
            background: .init(hex: 0x2B2B2B), gutterBackground: .init(hex: 0x313335),
            activeLineBackground: .init(hex: 0x323232), foreground: .init(hex: 0xA9B7C6),
            keyword: .init(hex: 0xCC7832), string: .init(hex: 0x6A8759),
            number: .init(hex: 0x6897BB), comment: .init(hex: 0x808080),
            lineNumber: .init(hex: 0x606366), border: .init(hex: 0x3C3F41), isDark: true)),
        .init(id: "dracula", displayName: "Dracula", fixedPalette: .init(
            background: .init(hex: 0x282A36), gutterBackground: .init(hex: 0x21222C),
            activeLineBackground: .init(hex: 0x44475A, alpha: 0.55), foreground: .init(hex: 0xF8F8F2),
            keyword: .init(hex: 0xFF79C6), string: .init(hex: 0xF1FA8C),
            number: .init(hex: 0xBD93F9), comment: .init(hex: 0x6272A4),
            lineNumber: .init(hex: 0x6272A4), border: .init(hex: 0x44475A), isDark: true)),
        .init(id: "github-dark", displayName: "GitHub Dark", fixedPalette: .init(
            background: .init(hex: 0x0D1117), gutterBackground: .init(hex: 0x090D13),
            activeLineBackground: .init(hex: 0x161B22), foreground: .init(hex: 0xC9D1D9),
            keyword: .init(hex: 0xFF7B72), string: .init(hex: 0xA5D6FF),
            number: .init(hex: 0x79C0FF), comment: .init(hex: 0x8B949E),
            lineNumber: .init(hex: 0x6E7681), border: .init(hex: 0x30363D), isDark: true)),
        .init(id: "github-light", displayName: "GitHub Light", fixedPalette: .init(
            background: .init(hex: 0xFFFFFF), gutterBackground: .init(hex: 0xF6F8FA),
            activeLineBackground: .init(hex: 0xF1F8FF), foreground: .init(hex: 0x24292F),
            keyword: .init(hex: 0xCF222E), string: .init(hex: 0x0A3069),
            number: .init(hex: 0x0550AE), comment: .init(hex: 0x6E7781),
            lineNumber: .init(hex: 0x8C959F), border: .init(hex: 0xD0D7DE), isDark: false)),
        .init(id: "gruvbox-dark", displayName: "Gruvbox Dark", fixedPalette: .init(
            background: .init(hex: 0x282828), gutterBackground: .init(hex: 0x1D2021),
            activeLineBackground: .init(hex: 0x3C3836), foreground: .init(hex: 0xEBDBB2),
            keyword: .init(hex: 0xFB4934), string: .init(hex: 0xB8BB26),
            number: .init(hex: 0xD3869B), comment: .init(hex: 0x928374),
            lineNumber: .init(hex: 0x7C6F64), border: .init(hex: 0x504945), isDark: true)),
        .init(id: "gruvbox-light", displayName: "Gruvbox Light", fixedPalette: .init(
            background: .init(hex: 0xFBF1C7), gutterBackground: .init(hex: 0xF2E5BC),
            activeLineBackground: .init(hex: 0xEBDBB2), foreground: .init(hex: 0x3C3836),
            keyword: .init(hex: 0x9D0006), string: .init(hex: 0x79740E),
            number: .init(hex: 0x8F3F71), comment: .init(hex: 0x928374),
            lineNumber: .init(hex: 0x7C6F64), border: .init(hex: 0xD5C4A1), isDark: false)),
        .init(id: "material-dark", displayName: "Material Dark", fixedPalette: .init(
            background: .init(hex: 0x263238), gutterBackground: .init(hex: 0x1E272C),
            activeLineBackground: .init(hex: 0x2F3D44), foreground: .init(hex: 0xEEFFFF),
            keyword: .init(hex: 0xC792EA), string: .init(hex: 0xC3E88D),
            number: .init(hex: 0xF78C6C), comment: .init(hex: 0x78909C),
            lineNumber: .init(hex: 0x546E7A), border: .init(hex: 0x37474F), isDark: true)),
        .init(id: "material-light", displayName: "Material Light", fixedPalette: .init(
            background: .init(hex: 0xFAFAFA), gutterBackground: .init(hex: 0xF0F0F0),
            activeLineBackground: .init(hex: 0xE7EAEC), foreground: .init(hex: 0x263238),
            keyword: .init(hex: 0x7C4DFF), string: .init(hex: 0x618228),
            number: .init(hex: 0xD85719), comment: .init(hex: 0x7A8B94),
            lineNumber: .init(hex: 0x90A4AE), border: .init(hex: 0xDCDFE2), isDark: false)),
        .init(id: "noctis-lilac", displayName: "Noctis Lilac", fixedPalette: .init(
            background: .init(hex: 0xF2F1F8), gutterBackground: .init(hex: 0xE8E5F3),
            activeLineBackground: .init(hex: 0xE1DDF0), foreground: .init(hex: 0x0C006B),
            keyword: .init(hex: 0xB30059), string: .init(hex: 0x008A5E),
            number: .init(hex: 0xD14D00), comment: .init(hex: 0x7E7896),
            lineNumber: .init(hex: 0x7E7896), border: .init(hex: 0xD3CEE6), isDark: false)),
        .init(id: "nord", displayName: "Nord", fixedPalette: .init(
            background: .init(hex: 0x2E3440), gutterBackground: .init(hex: 0x272C36),
            activeLineBackground: .init(hex: 0x3B4252), foreground: .init(hex: 0xECEFF4),
            keyword: .init(hex: 0x81A1C1), string: .init(hex: 0xA3BE8C),
            number: .init(hex: 0xB48EAD), comment: .init(hex: 0x7B88A1),
            lineNumber: .init(hex: 0x616E88), border: .init(hex: 0x434C5E), isDark: true)),
        .init(id: "sublime", displayName: "Sublime", fixedPalette: .init(
            background: .init(hex: 0x272822), gutterBackground: .init(hex: 0x1F201B),
            activeLineBackground: .init(hex: 0x3E3D32), foreground: .init(hex: 0xF8F8F2),
            keyword: .init(hex: 0xF92672), string: .init(hex: 0xE6DB74),
            number: .init(hex: 0xAE81FF), comment: .init(hex: 0x75715E),
            lineNumber: .init(hex: 0x75715E), border: .init(hex: 0x49483E), isDark: true)),
        .init(id: "tokyo-night", displayName: "Tokyo Night", fixedPalette: .init(
            background: .init(hex: 0x1A1B26), gutterBackground: .init(hex: 0x16161E),
            activeLineBackground: .init(hex: 0x24283B), foreground: .init(hex: 0xC0CAF5),
            keyword: .init(hex: 0xBB9AF7), string: .init(hex: 0x9ECE6A),
            number: .init(hex: 0xFF9E64), comment: .init(hex: 0x6A7296),
            lineNumber: .init(hex: 0x565F89), border: .init(hex: 0x3B4261), isDark: true)),
        .init(id: "tokyo-night-day", displayName: "Tokyo Night Day", fixedPalette: .init(
            background: .init(hex: 0xE1E2E7), gutterBackground: .init(hex: 0xD5D6DB),
            activeLineBackground: .init(hex: 0xC4C8DA, alpha: 0.55), foreground: .init(hex: 0x3760BF),
            keyword: .init(hex: 0x9854F1), string: .init(hex: 0x587539),
            number: .init(hex: 0xB15C00), comment: .init(hex: 0x6C7394),
            lineNumber: .init(hex: 0x6C7394), border: .init(hex: 0xB4B5B9), isDark: false)),
        .init(id: "tokyo-night-storm", displayName: "Tokyo Night Storm", fixedPalette: .init(
            background: .init(hex: 0x24283B), gutterBackground: .init(hex: 0x1F2335),
            activeLineBackground: .init(hex: 0x292E42), foreground: .init(hex: 0xC0CAF5),
            keyword: .init(hex: 0xBB9AF7), string: .init(hex: 0x9ECE6A),
            number: .init(hex: 0xFF9E64), comment: .init(hex: 0x6E7AA8),
            lineNumber: .init(hex: 0x565F89), border: .init(hex: 0x3B4261), isDark: true)),
        .init(id: "vscode-dark", displayName: "VS Code Dark", fixedPalette: .init(
            background: .init(hex: 0x1E1E1E), gutterBackground: .init(hex: 0x1A1A1A),
            activeLineBackground: .init(hex: 0x2A2D2E), foreground: .init(hex: 0xD4D4D4),
            keyword: .init(hex: 0x569CD6), string: .init(hex: 0xCE9178),
            number: .init(hex: 0xB5CEA8), comment: .init(hex: 0x6A9955),
            lineNumber: .init(hex: 0x858585), border: .init(hex: 0x3E3E42), isDark: true)),
    ]

    public enum Resolved: Equatable, Sendable {
        case known(DocsCodeTheme)
        case unknown(String)

        public var id: String {
            switch self {
            case .known(let theme): return theme.id
            case .unknown(let raw): return raw
            }
        }

        public var displayName: String {
            switch self {
            case .known(let theme): return theme.displayName
            case .unknown(let raw): return raw
            }
        }

        public var storedThemeID: String? {
            switch self {
            case .known(let theme): return theme.id == "auto" ? nil : theme.id
            case .unknown(let raw):
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }

        public var isUnknown: Bool {
            if case .unknown = self { return true }
            return false
        }

        public func palette(dark: Bool) -> DocsCodePalette {
            switch self {
            case .known(let theme): return theme.palette(dark: dark)
            case .unknown: return dark ? DocsCodeTheme.autoDark : DocsCodeTheme.autoLight
            }
        }
    }

    private static let byID: [String: DocsCodeTheme] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, $0) }
    )

    public static func resolved(id: String?) -> Resolved {
        guard let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .known(byID["auto"]!)
        }
        if let found = byID[raw.lowercased()] { return .known(found) }
        if let byName = all.first(where: { $0.displayName.lowercased() == raw.lowercased() }) {
            return .known(byName)
        }
        return .unknown(raw)
    }
}
