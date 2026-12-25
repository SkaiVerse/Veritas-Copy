# Docs 8M.7 & 8N.1 · Scope Decisions & Full Retrospective 1:1 Craft Parity Audit

Base `d9047f259939d95ae8ea25a27b02609314cb54f3` on `codex/craft-tables`. Permanent case: `DS-16`.

Evidence sources inspected locally (read-only; zero proprietary code, binaries, or assets copied):
- **52 Craft reference recordings** (`V01`–`V52`, keyframe samples extracted outside Git across `8L.3`–`8M.6`).
- **Craft Notes 3.7.3 IPA** (`com.lukilabs.lukiapp_v3.7.3_und3fined.ipa`, build 2834): read-only inspection of bundle inventory, `Payload/Craft.app/PageStyles/default.css`, `comments/comment.content.css`, and `fileRendererIcons.json`. `rea` 6.10.1 + Ghidra 12.2 + JDK 27.0.1.0.3 confirmed healthy locally (nothing newly downloaded or installed).
- **Official Craft Documentation** (`https://support.craft.do/en`) as recorded across `progress/docs-8g-work.md` and `progress/docs-8g-recordings.md`.

---

## Phase 8M.7 · Explicit Scope Decision Matrix

Veritas is **offline-first, local-storage-only** (no iCloud, no remote server, no subscriptions, sideloaded via LiveContainer + SideStore). Every Craft entry point touching collaboration, paid services, or remote backends was explicitly classified:

| Feature / Craft Entry Point | Reference | Status in Veritas Docs | Rationale / Gate |
|---|---|---|---|
| **Local block reactions / comments thread** | `V38` (0:54–1:26), `comment.content.css` | **Deferred pending owner spec** | Requires explicit owner approval on block-ID ownership, undo semantics, export privacy, and backup/trash behavior. Never build as fake cloud collaboration. |
| **AI Assistant / Writing To…** | `V01`, `V32`, `Craft.AIChat` | **Out of scope** | Cloud LLM service; violates offline-first privacy boundary without explicit product approval. |
| **Online stock image search (Unsplash)** | `V07`, `V42`, `UnsplashPhotoPicker` | **Out of scope** | External network search; Veritas uses local Photos, Files, and Camera only. |
| **Secret / Public web links & publishing** | `V29` (1:14), `V43`, `Craft.SharePanel` | **Out of scope** | Requires hosted web infrastructure; Veritas exports locally (`PDF`/`PNG`/`MD`/`HTML`/`RTF`/`TXT`/`.veritas`). |
| **Remote version history / cloud backups** | `V08` (2:12) | **Replaced with truthful local stats** | `DocsPageInfoSheet` shows verified local stats only; real backup/restore stays in `FilesFolderBackupManager`. |
| **Paid Style presets / Pro export paywall** | `V07`, `V28` (1:03), `V31`, `V43` (0:16) | **Unlocked locally (zero paywall)** | All 16 original Veritas presets, `US Letter`/`A4`, `Portrait`/`Landscape`, and `Print` are free offline. |
| **Word (`.docx`) export writer** | `V43` (0:47), `Craft.DocxExport` | **Honestly disclosed unavailable** | Veritas reads `.docx` via `DOCXParser`; `DocsExportSheet` discloses `.docx` writing is not yet implemented and offers RTF/PDF instead. |
| **Collection `Move Out` record conversion** | `V26` (0:47) | **Gated pending owner spec** | Requires confirmed mapping rules for typed properties, relations, and multi-view membership before shipping. |
| **Mermaid live diagram renderer (`M6d`)** | `V47` (0:22–0:28) | **Gated pending owner example** | Video only shows an empty placeholder; requires a populated example and approved offline renderer/export spec. |
| **Global Calendar / Tasks inbox / Library tabs** | `V48`–`V50` | **Outside Docs-only scope** | Existing Library Tasks/Daily Notes remain untouched; Docs keeps in-document Tasks, Daily header pill, and `Move to Daily Note`. |

---

## Phase 8N.1 · Retrospective 1:1 Craft Docs Parity Audit (`8B` → `8M.6`)

| Docs Area | Refs & IPA Evidence | Status | Verified Match / Parity Fix Applied / Remaining Gap |
|---|---|---|---|
| **Shell, Header & Overflow Menu (`8B`, `8M.1`)** | `V08`, `V35`, `V51` | **Aligned (iPad pending)** | Back/Outline/Pages breadcrumb, Undo/Redo, Find, Page Style, Export, and `...` overflow order (`Page Style`, `Text Size`, `Wide Page`, `Find in Page`, `Table of Contents`, `View >`) match V51. |
| **Dynamic Page Title Scaling (`8B`, `8N.1`)** | IPA `default.css` (`.pageTitle` / `Medium` / `Small` at `< 50` / `50...100` / `> 100` chars) | **Fixed in 8N.1 (`DS-16`)** | Previously used fixed `32`/`40 pt` regardless of length. Added `DocsPageLayout.dynamicTitleFontSize(for:compact:)` matching Craft's 3 character-count tiers strictly in modern Docs (`!classicToolbars`). |
| **Typography & 4 Font Families (`8M.1`)** | IPA `default.css` (`system`, `system-serif`, `system-mono`, `system-rounded`) | **Aligned (iPad pending)** | All 4 font families wired end-to-end across editor, style dock, and PDF export. |
| **Page Style Bento Dock & Style Gallery (`8M.1`)** | `V07`, `V31`, `V51` | **Aligned (iPad pending)** | 2-row floating Bento Dock with live preview (zero writes/undo until `Apply`), 7 sub-panels, 16 original presets, 8 vector separators, backdrop blur & `Immersive`/`Faded`. |
| **Focus Mode Chrome (`8M.1`)** | `V35` | **Aligned (iPad pending)** | Minimal top-left circular Exit Focus + Undo/Redo capsule + transient `Focus Mode On` banner; active audio controls stay accessible. |
| **Document Inspector Sidebar & `@` Recents (`8M.2`)** | `V08`, `V09`, `V11`, `V14`, `V33`, `V35` | **Aligned (iPad pending)** | 4-tab sidebar (`Table of Contents` / `Tasks` / `Attachments` / `Find`), docked `>= 780 pt` without remounting TextKit, floating overlay when narrow, verified local `DocsPageInfoSheet`, in-memory `DocsRecentMentionCache`. |
| **Inline Tasks, Reminders & Daily Notes (`8M.3`)** | `V11`, `V32`, `V34`, `V48`–`V51` | **Aligned (iPad pending)** | Fixed native `"○ "`/`"☑ "` recognition in `DocsInspectorModel`; inline sidebar checkbox mirroring; `DocsDailyNoteHeaderBar` (`< d MMM yyyy >`); `DocsDailyTasksCard`; editable title in `DocsTaskDetailsSheet`; LiveContainer-safe offline reminders; `DocsMoveToDailyNoteSheet` saves destination before source removal. |
| **Inline Collection Views & Pinned Gutter (`8L.3`, `8N.1`)** | `V21`, `V23`, `V25`, `V26`, `V27` | **Fixed in 8N.1 (`DS-16`)** | Previously `#`/`1..N`/`+` gutter scrolled horizontally with columns. Refactored `DocsCollectionTable` so **ONE** vertical `ScrollView` wraps both the fixed `36 pt` left gutter and **ONE** horizontal `ScrollView` for header/rows/footer — `0.0 pt` vertical drift AND `0.0 pt` horizontal drift while keeping `#`/`1..N`/`+` pinned! |
| **Media, Files, Rich Links & Photo Markup (`8M.4`)** | `V12`, `V13`, `V37`, `V38`, `V44`, `V45`, `V47` | **Aligned (iPad pending)** | `Fit`/`Fill` + `Auto`/`Large` popover, non-destructive `PKCanvasView` photo markup (`markupFilename`), compact file card + QuickLook, offline-first `Small`/`Regular`/`Card` rich link cards with explicit-only metadata fetch & stale discard. |
| **Scoped Export & Preview (`8M.5`)** | `V28`, `V29`, `V43` | **Aligned (iPad pending)** | Two-pane live preview for `PDF`/`PNG`/`Markdown`/`HTML`/`RTF`/`Plain Text`, `Whole Doc`/`Current Page`/`Selection` scope, unlocked `US Letter`/`A4`/`Portrait`/`Landscape`/`Print`, truthful disclosures, zero write on Cancel. |
| **Code/Math, Single-Page Sketch & Template Gallery (`8M.6`)** | `V40`, `V41`, `V46`, `V47`, `V52` | **Aligned (iPad pending)** | Dark line-numbered code editor, TeX quick-insert editor, bounded single-page `DocsSketchSheet` (separate from unbounded native `Whiteboard`), searchable categorized `DocsTemplateGallerySheet`. |
| **Slash / Insert / Blocks / Tables / Formulas / Cell Pages (`8H`–`8K.4`, `8L.1`–`8L.2`)** | `V01`–`V06`, `V15`–`V20`, `V22`, `V24`, `V28`, `V30`, `V36`, `V39` | **Aligned (device polish open)** | Single native TextKit body, cross-block selection, double-tap gap insertion, Excel-style rails, live formula references, ordinary cell pages with independent copy / explicit link, record pages. Remaining visual/animation micro-timings (spring curves, hover pills, inline card drag insertion markers) require live iPad comparison against recordings. |

---

## Remaining Release Gates (Physical iPad & CI — NOT YET CLOSED)

No release sign-off until the following pass on Apple hardware:
1. **CI Build & Suites:** `swift test --package-path Packages/VeritasKit` (Debug/Release), `Regression/table_tests.py` (Debug/Release), XcodeGen, hosted iPad simulator Debug/Release (`226` test methods across `39` files).
2. **`PF-30` Optimized Launch Check:** Run Release `-O` build first on the affected iPad hardware before testing private repro notes.
3. **Device Walkthrough Matrix:** Verify single-pane and both Split View panes (`.primary`/`.secondary`), portrait & landscape, light & dark mode, software & hardware keyboard, VoiceOver, Dynamic Type, Reduce Motion, LiveContainer local notification availability/denial, DST/midnight rollover, and full backup/restore across `.veritasbackup` / Files folder / ZIP.
4. **Visual & Animation Parity Check:** Side-by-side comparison of spring timings, popover anchor offsets, Kanban cyan drop indicators, and markup alignment after resize/rotation on a physical iPad.

## Changes Made in 8N.1

- [DocsPageStyle.swift](../App/Sources/Editor/DocsPageStyle.swift) — added `dynamicTitleFontSize(for:compact:)` and `dynamicTitleWeight(for:)` implementing Craft 3.7.3 `default.css` character tiers (`< 50` / `50...100` / `> 100`).
- [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift) — wired dynamic title sizing strictly for modern Docs (`!classicToolbars`).
- [DocsCollectionTable.swift](../App/Sources/Editor/DocsCollectionTable.swift) — pinned `#`/`1..N`/`+` left gutter inside a single shared vertical `ScrollView` alongside a single shared horizontal `ScrollView` for header/rows/footer.
- [DocsParityTests.swift](../Regression/iOS/DocsParityTests.swift) — 3 hosted tests verifying Craft dynamic title scaling tiers, compact sizing, and weight progression.
- [regression-tests.md](regression-tests.md) & [check.py](../Regression/check.py) — registered `DS-16` (total catalogue: `487`).

## Rollback

Revert only the `8M.7`/`8N.1` commit on `codex/craft-tables`. Zero schema or storage format changes.
