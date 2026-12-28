import XCTest
@testable import DocumentModel

final class DocsCodeCatalogTests: XCTestCase {
    func testAll37LanguagesAnd19ThemesMatchCodeMenuExactly() {
        let expectedLanguages = [
            "Plain text", "Ada", "Bash", "C++", "C#", "CSS", "Dart", "Dockerfile",
            "Go", "Groovy", "Haskell", "HTML", "Java", "JavaScript", "JSON", "Julia",
            "Kotlin", "Lua", "Markdown", "Matlab", "Objective-C", "Perl", "PHP", "Prolog",
            "Python", "R", "Ruby", "Rust", "Scala", "Shell", "SQL", "Swift",
            "TypeScript", "Visual Basic.NET", "XML", "Yaml", "Other",
        ]
        let expectedThemes = [
            "Auto", "Atom One", "Aura", "BBEdit", "Darcula", "Dracula",
            "GitHub Dark", "GitHub Light", "Gruvbox Dark", "Gruvbox Light",
            "Material Dark", "Material Light", "Noctis Lilac", "Nord", "Sublime",
            "Tokyo Night", "Tokyo Night Day", "Tokyo Night Storm", "VS Code Dark",
        ]
        XCTAssertEqual(DocsCodeLanguage.all.map(\.displayName), expectedLanguages)
        XCTAssertEqual(Set(DocsCodeLanguage.all.map(\.id)).count, 37)
        XCTAssertEqual(DocsCodeTheme.all.map(\.displayName), expectedThemes)
        XCTAssertEqual(Set(DocsCodeTheme.all.map(\.id)).count, 19)
        XCTAssertEqual(TextBlockContent.Language.allCases.count, 6)

        // Darcula and Dracula must remain visually distinct.
        let darcula = DocsCodeTheme.resolved(id: "darcula").palette(dark: true)
        let dracula = DocsCodeTheme.resolved(id: "dracula").palette(dark: true)
        XCTAssertNotEqual(darcula.keyword, dracula.keyword)
        XCTAssertNotEqual(darcula.background, dracula.background)
        XCTAssertNil(DocsCodeTheme.all.first(where: { $0.id == "auto" })?.isDarkHint)
        XCTAssertTrue(DocsCodeTheme.resolved(id: "auto").palette(dark: true).isDark)
        XCTAssertFalse(DocsCodeTheme.resolved(id: "auto").palette(dark: false).isDark)
    }

    func testFamilyTokenizersAndDynamicSanitizedFences() {
        let samples: [(String, String)] = [
            ("cpp", "int x = 9; // café\n\"/slash\""),
            ("rust", "let mut n = 42; // ok"),
            ("typescript", "interface Foo { id: number } // 1"),
            ("bash", "# comment\necho \"hi\" 7"),
            ("yaml", "# cfg\nenabled: true\ncount: 3"),
            ("html", "<!-- note --><div id=\"a\">1</div>"),
            ("css", "/* c */ .x { display: flex; color: \"red\"; }"),
            ("haskell", "-- h\nlet x = 1"),
            ("matlab", "% m\nfunction y = f(x)\ny = 2; end"),
            ("vbnet", "' comment\nDim x As Integer = 5"),
        ]
        for (id, src) in samples {
            let lang = DocsCodeLanguage.resolved(id: id, fallback: .plain)
            XCTAssertFalse(lang.isUnknown, "Expected known language \(id)")
            let tokens = lang.tokens(src)
            XCTAssertFalse(tokens.isEmpty, "Expected lexical tokens for \(id)")
            for (range, _) in tokens {
                XCTAssertLessThanOrEqual(NSMaxRange(range), src.utf16.count)
            }
            XCTAssertEqual(lang.legacyLanguage, .plain)
        }
        // Sanitized fence rejects backticks, spaces and newlines.
        let dangerousFence = DocsCodeLanguage.sanitizedFence("zig``` \nrm -rf")
        XCTAssertFalse(dangerousFence.contains("`"))
        XCTAssertFalse(dangerousFence.contains("\n"))
        XCTAssertFalse(dangerousFence.contains(" "))
        let md = TextBlockContent.codeMarkdown(fence: "cpp```", source: "let s = ```hi```")
        XCTAssertTrue(md.hasPrefix("````cpp\n"))
        XCTAssertTrue(md.hasSuffix("\n````"))
    }

    func testUnknownLanguageThemeRoundTripAndCopyPreservation() throws {
        // Legacy JSON without codeLanguageID / codeThemeID must decode to nil.
        let legacyBlock = TextBlock(content: .code(.swift, "let a = 9"))
        let legacyData = try JSONEncoder().encode(legacyBlock)
        let legacyJSON = String(decoding: legacyData, as: UTF8.self)
        XCTAssertFalse(legacyJSON.contains("codeLanguageID"))
        XCTAssertFalse(legacyJSON.contains("codeThemeID"))
        let decodedLegacy = try JSONDecoder().decode(TextBlock.self, from: legacyData)
        XCTAssertNil(decodedLegacy.codeLanguageID)
        XCTAssertNil(decodedLegacy.codeThemeID)

        // Extended & unknown IDs preserve verbatim across Codable, join, duplicate and template.
        var custom = TextBlock(content: .code(.plain, "  fn main() {} // café\n" + String(repeating: "x", count: 140)))
        custom.codeLanguageID = "zig-future"
        custom.codeThemeID = "neon-future"
        let decodedCustom = try JSONDecoder().decode(TextBlock.self, from: JSONEncoder().encode(custom))
        XCTAssertEqual(decodedCustom.codeLanguageID, "zig-future")
        XCTAssertEqual(decodedCustom.codeThemeID, "neon-future")
        let resolvedLang = DocsCodeLanguage.resolved(id: decodedCustom.codeLanguageID, fallback: .plain)
        XCTAssertTrue(resolvedLang.isUnknown)
        XCTAssertEqual(resolvedLang.displayName, "zig-future")
        XCTAssertTrue(resolvedLang.tokens("fn main() {}").isEmpty)
        let resolvedTheme = DocsCodeTheme.resolved(id: decodedCustom.codeThemeID)
        XCTAssertTrue(resolvedTheme.isUnknown)
        XCTAssertEqual(resolvedTheme.palette(dark: true), DocsCodeTheme.autoDark)

        // Join preserves attached metadata when merging into an empty preceding line.
        var index = TextBlockIndex("A\nCode", saved: [TextBlock(), custom])
        index.replace(NSRange(location: 1, length: 1), with: "")
        XCTAssertEqual(index.blocks.first?.codeLanguageID, "zig-future")
        XCTAssertEqual(index.blocks.first?.codeThemeID, "neon-future")

        // Duplicate preserves independent copy with identical metadata.
        var doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Code")
        doc.textBlocks = [custom]
        let plan = try TextBlockPlan(TextBlockIndex("Code", saved: [custom]), first: custom.id, action: .duplicate)
        let duplicated = try plan.applying(to: doc, rendered: "Code\nCode")
        XCTAssertEqual(duplicated.textBlocks?.count, 2)
        XCTAssertEqual(duplicated.textBlocks?[1].codeLanguageID, "zig-future")
        XCTAssertEqual(duplicated.textBlocks?[1].codeThemeID, "neon-future")
    }

    func testEquationRecoveryAndMermaidSourcePreservation() throws {
        XCTAssertNoThrow(try TextEquation.parse("x^2"))
        XCTAssertThrowsError(try TextEquation.parse(#"\frac{x^2}{"#))
        XCTAssertNoThrow(try TextEquation.parse(#"\frac{x^2}{2}"#))

        // Mermaid stays verbatim literal source inside code block (no engine integrated).
        let diagram = "graph LR\nA --> B"
        var block = TextBlock(content: .code(.plain, diagram))
        block.codeLanguageID = "other"
        let decoded = try JSONDecoder().decode(TextBlock.self, from: JSONEncoder().encode(block))
        XCTAssertEqual(decoded.content?.source, diagram)
        XCTAssertEqual(decoded.codeLanguageID, "other")
        XCTAssertEqual(TextBlockContent.codeMarkdown(fence: "", source: diagram), "```\n" + diagram + "\n```")
    }
}
