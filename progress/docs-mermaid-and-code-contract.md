# Veritas Docs Code Catalog, Diagrams (Mermaid) & Markdown Import Contract

Status: **Implemented code/equation/import contract & unenabled Mermaid proposal** (Phase 09 — `D04.1`, `D04.2`, `D04.3`, `D04.4`).
S03 adds display-only math for bounded, readable double-dollar expressions in modern Docs. Source stays editable and no new inline representation is saved. No external Mermaid engine, WebView JavaScript renderer or shared Library import change is enabled.

## 1. Native Code Languages & Themes Compatibility Contract (`D04.1`, `D04.2`)

- **Source of truth:** `Packages/VeritasKit/Sources/DocumentModel/DocsCodeCatalog.swift` (`DocsCodeLanguage` = **37** exact `Engineering/Code-menu.csv` entries; `DocsCodeTheme` = **19** exact `Engineering/Code-menu.csv` entries).
- **Backwards-compatible storage:**
  - `TextBlockContent.Language` stays at its original **6** cases (`Plain text`, `Swift`, `Python`, `JavaScript`, `JSON`, `SQL`) so older app builds continue to decode every saved `.veritas.json` note cleanly.
  - Extended language and theme selections live in optional `decodeIfPresent` / `encodeIfPresent` fields on `TextBlock`:
    - `codeLanguageID: String? = nil` (`nil` for the original 6 core languages; canonical slug such as `"cpp"`, `"csharp"`, `"rust"`, `"typescript"`, `"yaml"`, `"vbnet"`, `"other"`, or an untouched unknown custom ID).
    - `codeThemeID: String? = nil` (`nil` for `"auto"`; canonical slug such as `"darcula"`, `"dracula"`, `"github-dark"`, `"vscode-dark"`, or an untouched unknown custom ID).
  - Older builds opening a `C++` or `Rust` block decode `content` as `.code(.plain, source)` with **100% literal source intact** and ignore unknown optional keys.
  - Unknown future IDs round-trip **verbatim** through `Codable`, `TextBlockIndex.replace` join, `TextBlockPlan.duplicate`, `TextBlockTemplate`, Undo snapshots, and `.veritas` archives, falling back visually to plain tokenization / `Auto` theme without overwriting user metadata.
- **Three independent axes (`Clip-10`):**
  1. **Source language** (`codeLanguageID` / `TextBlockContent.Language`) — lexical family tokenizer (`<= 65,536` UTF-16 units, never mutating source, never executing code) and Markdown fence spelling.
  2. **Syntax theme** (`codeThemeID`) — editor/preview palette (`background`, `gutterBackground`, `activeLineBackground`, `foreground`, `keyword`, `string`, `number`, `comment`, `lineNumber`, `border`) with live `"Aa"` dark/light awareness.
  3. **Document block color** — existing Docs paragraph/block styling, untouched and completely independent.
- **Recovery & gutter (`D04.1`):**
  - `DocsSynchronizedCodeEditor` synchronizes logical line numbers directly to `NSLayoutManager.enumerateLineFragments(forGlyphRange:)` and `contentOffset.y` so soft-wrapped continuation lines keep the gutter blank and baselines aligned across scroll, zoom, and rotation.
  - `DocsPendingInstallationRetryBanner` clearly labels already-saved pending insertions (`"Saved to document — Retry showing the insertion"`) and retries installation exactly once without duplicating the block or Undo step.
  - `TextBlockContent.codeMarkdown(fence:source:)` sanitizes unknown fence strings (stripping backticks, newlines, and whitespace) and uses dynamic backtick fence lengths (`max(2, longestBacktickRun) + 1`).

## 2. Equation Recovery & Proposed Offline Mermaid / Diagram Contract (`D04.3`)

- **Current implemented behavior:**
  - `TextEquation.parse` keeps its bounded offline TeX subset (`<= 1,024` UTF-16 units, depth `< 16`, Greek symbols, operators, paired scripts, fractions, indexed roots, measured matrices, aligned rows and cases).
  - `DocsEquationEditorSheet` pins the Preview pane directly above the editable TeX source across keyboard show/hide, keeps incomplete source editable (`x^2` → `\frac{x^2}{` → `\frac{x^2}{2}`), retains the last valid rendered image with a `"Last valid preview"` badge during intermediate errors, explains when saving unparsed TeX stores it verbatim as monospace, and discards drafts cleanly on Cancel.
- **Mermaid / Diagram engine — Proposal only (NOT enabled):**
  - Per `Phases/09.md` and `Owner-decisions.md`, **no Mermaid engine or third-party JS renderer is integrated**. Users can store `graph LR\nA --> B` today inside a code block with exact literal source and dynamic Markdown fences.
  - Before enabling a live offline diagram block in a future authorized phase, the following contract must be satisfied:
    1. **Distinct data type:** Separate optional case/metadata (never hijacking `.code` or `.whiteboard`), preserving raw diagram source verbatim and ignoring unknown diagram types in older builds.
    2. **Offline-first rendering & security:** Zero CDN fetches, zero remote font/asset requests, zero arbitrary JavaScript/HTML/SVG execution (`securityLevel: 'strict'` or preferably a pure-Swift deterministic parser/renderer drawing `CoreGraphics` vector nodes & edges with no `WKWebView`).
    3. **Licensing review:** Verify exact MIT license attribution if embedding any external library vs writing a clean-room Swift flowchart/sequence subset parser.
    4. **Incremental state machine:**
       - *Empty / incomplete:* Prompt shows `"Incomplete diagram source"` without crashing or writing partial errors to disk.
       - *Single node (`graph LR\nA`):* Preview draws node `A` before any edge exists.
       - *Connected edge (`graph LR\nA --> B`):* Preview draws nodes `A`, `B` and directed edge without changing source.
       - *Syntax error:* Keeps source editable beside diagnostic, preserves last valid preview visually, and never overwrites saved source until explicit Save.
       - *Offline reopen & export fallback:* Reopens identically with zero network; plain/Markdown export uses fenced literal source; PDF export shows rendered vector preview or readable monospaced source fallback.

### S03.10 · Isolated diagram evaluation

[Craft 3.4](https://www.craft.do/blog/craft-update-3-4) describes multiple live diagram families, editing, fullscreen and PDF. The [flowchart syntax](https://mermaid.js.org/syntax/flowchart) informs a small independently written Swift experiment under Regression/iOS. It imports no third-party renderer, license or asset. A bounded node or directed chain is only a feasibility fixture. It keeps invalid input separate from its last valid parse. It cannot access the network, run code or publish a Doc.

S03.11 adds a test-only Core Graphics vector layout with measured text, fixed clearances and a 1024-point page bound. An Apple hosted test reads back the generated PDF page count and bounds and checks literal Markdown. These assertions remain unexecuted until the Apple suite runs. Other Mermaid grammars, arbitrary branching, styling, timelines, app insertion and app PDF rendering are outside this experiment.

Keep the shipping engine off. An ordinary code block is never a diagram discriminator. A distinct representation needs S01 old-reader, downgrade, backup and restore proof before activation. No diagram slash action or rendered export is claimed. Existing code export remains literal. Test AC-20 separately from the current code language and theme menu.

## 3. Isolated Docs Markdown Import Contract (`D04.4`)

- **Protected boundary:** `LibraryRootView` / `UniversalFileImportPicker` and existing `TXT`/`CSV`/`RTF`/`DOCX`/`XLSX`/`PPTX`/`EPUB`/`FB2`/`MOBI`/`PDF` flows in `TextAndEbookImportManager.swift` remain **completely unchanged**.
- **Pure-Foundation parser (`Packages/VeritasKit/Sources/FileParsers/MarkdownImporter.swift`):**
  - Recognizes `.md` and `.markdown` case-insensitively.
  - Reuses `PlainTextImporter.decodeText(_:)` (UTF-8 BOM, UTF-16 BOM/BOM-less, UTF-8, CP1252, Latin1, macOS Roman; empty & >30 MB rejection) and rejects binary NUL bytes.
  - Converts ATX headings (`#`–`######`), paragraphs, nested bullet/ordered lists, task items (`- [ ]` / `- [x]`), blockquotes, dividers, fenced code blocks (preserving exact whitespace, Unicode, and unknown language IDs), `$$ ... $$` equations, GFM pipe tables, and inline emphasis/code/strike/safe-scheme links (`http`/`https`/`mailto`).
  - **Strict offline safety:** Never fetches remote URLs, never executes unsafe link schemes (`javascript:`, `file:`), and never reads relative local image/file paths from disk. Referenced images, relative links, raw HTML, YAML frontmatter, and unclosed fences remain visible as literal text with concise warnings.
- **Staged Docs UI (`App/Sources/DocumentIO/DocsMarkdownImportBridge.swift`):**
  - Modern Docs menu (`!classicToolbars && !docViewMode.isReadOnly`) exposes `"Import Markdown…"`, separate from `"Attach File"`.
  - Shows node counts and warnings before mutating anything. `Cancel` leaves the destination document 100% untouched (zero writes, zero Undo steps). Confirming inserts editable blocks in **one Undo step** via `insertTemplate`.
- **Rollback:** Revert only the `[Phase-9]` commit to restore `7ae3d6a35bb325eee0b45b304db22e90e907e5e0`. Existing documents without `codeLanguageID`/`codeThemeID` continue decoding identically.
