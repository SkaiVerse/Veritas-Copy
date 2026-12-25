# 8M.2 · Document sidebar, search and links in Docs

Base `084e6c5f47e981d659f76cee42ae5dfe8f85e037` on `codex/craft-tables`. [Scope](docs-8g-work.md#m2) · [Prior page style and Focus](docs-8m1.md) · [Regression cases](regression-tests.md#ix-indexing-and-backlinks).

## Before editing

| Baseline and dependencies | Preservation and change |
|---|---|
| `outlineDockPanel` showed a small heading-only popup; `inNoteSearchStrip` showed a top search bar; `TextBlockBacklinks` and `@` mention had no recents. | Modern Docs (`!classicToolbars`) now presents a Craft-style 4-tab Document Inspector Sidebar (`DocsInspectorSidebar`) docked at wide widths (`>= 780 pt`) and dismissible overlay when narrow, plus `DocsPageInfoSheet` and `Recently Used` targets in `@` mentions. Classic toolbars keep `outlineDockPanel` and `inNoteSearchStrip` untouched. |
| `TextDocumentEditorView` PF-30 TextKit stability. | Sidebar sits in `.overlay(alignment: .topLeading)` with leading content padding inset at wide widths so `UITextView` is never recreated across open/close/tab changes. |
| Offline-first stats without paywalls. | `DocsPageInfoSheet` shows real local counts (words, chars, reading time, blocks, nested pages, tasks, images, tables, collections, links, audio, created/modified) with zero fake cloud backups or upgrade gates. |

Rollback by reverting the 8M.2 commit. Zero schema or storage changes.

## Evidence reviewed

Keyframes extracted outside Git from Craft references:

- **V08 (`1798168833`, 66 s, 99 s, 116 s):** 4-icon segmented pill bar (`list.bullet`, `checkmark.circle`, `paperclip`, `doc.text.magnifyingglass`), `ATTACHMENTS` empty copy, `View >` submenu (`Page Info`, `Tasks`, `Attachments`, `Stats`), paywalled stats modal replaced with real local Veritas stats.
- **V09 (`1798168950`, 8 s, 25 s, 51 s) & V35 (`1798177494`, 3 s):** Sidebar header (doc thumbnail, title, relative modified time, menu button with `Enable Focus Mode`), `TABLE OF CONTENTS` with disclosure chevrons for nested pages/toggles.
- **V11 (`1798169221`, 16 s):** `TASKS` tab grouped by ancestor breadcrumb (`When? > Why?`) with checkboxes mirrored to source blocks.
- **V14 (`1798169527`, 5 s, 11 s, 25 s, 42 s):** `Find` tab with search input, clear `×`, `"N results in doc"`, `↑`/`↓` step buttons, ancestor-grouped results including matching attachment names.
- **V33 (`1798177340`, 4 s, 12 s, 20 s):** `@` mention popover with `RECENTLY USED` section showing icon + ancestor breadcrumb (`→ When?`), and `@Links To This Page` backlink entry.

## Implemented changes

- [DocsInspectorModel.swift](../App/Sources/Editor/DocsInspectorModel.swift): Pure projection (`DocsInspectorTab`, `DocsInspectorOutlineItem`, `DocsInspectorTaskItem`, `DocsInspectorAttachmentItem`, `DocsInspectorFindHit`, `DocsDocumentStats`, `DocsInspectorProjection`). Excludes empty/unfinished task lines (`V11`). Uses exact `VeritasImageObject`, `VeritasTableObject` (`rows`/`columns`), `VeritasAudioTrack` (`durationSeconds`), and `TextBlockTask` (`due`) properties.
- [DocsInspectorSidebar.swift](../App/Sources/Editor/DocsInspectorSidebar.swift): Craft 1:1 4-tab sidebar with header menu (`Enable Focus Mode`, `Page Info & Stats`, `Hide Sidebar`), disclosure-foldable `TABLE OF CONTENTS`, ancestor-grouped `TASKS`, kind-grouped `ATTACHMENTS`, `FIND` with clear/count/step/optional Replace, and local `DocsPageInfoSheet` with backlinks shortcut.
- [DocsStylePanel.swift](../App/Sources/Editor/DocsStylePanel.swift): Added in-memory `DocsRecentMentionCache` (capped at 6 per note) and `Recently Used` section with page/paragraph icons and `→ ancestor` breadcrumb inside `DocsInlineSheet`.
- [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift): Wired `modernInspectorOverlay` (docked `>= 780 pt` / floating `< 780 pt`), `toggleFind()` opening `.find` tab in modern Docs, `Page Info & Stats` / `Tasks` / `Attachments` entries in `docsMore` `View >` submenu, and `DocsPageInfoSheet` presentation. Classic toolbars retain `outlineDockPanel` and `inNoteSearchStrip`.
- Tests: [DocsInspectorTests.swift](../Regression/iOS/DocsInspectorTests.swift) (4 hosted methods covering empty-task exclusion, attachment/find projection, stats calculation, and recent mention cache deduplication/capping).

## Build 296 repair

Supplied CircleCI step 107 log (`Debug-iphonesimulator`, Xcode `26.6`, base `e55e67b2c328140069c91e880aab72d95ff41f2b`) failed in `EmitSwiftModule` with exit 65 on one missing conformance:

- `App/Sources/Editor/DocsInspectorModel.swift:92`: `DocsInspectorFindHit` declared `Hashable` while its associated-value enum `Source` declared only `Sendable`.

Added `Hashable` conformance to `DocsInspectorFindHit.Source` (and verified all other nested enums in 8M.2 files). No model, schema, or data changes.

Rollback by reverting this repair commit.

## Known gaps and next steps

1. **Apple & device verification open:** Windows lacks `swift`, `xcodegen`, `xcodebuild`, Apple simulator, and physical iPad. Run `python3 Regression/check.py --full` and physical iPad walkthrough for `IX-08`, `BL-16`, `DS-03`, `DS-05`, `IX-01`–`07`, `BL-07`–`12`.
2. **Stop point:** Stop after Phase 8M.2. Next planned milestone is **Phase 8M.3** (Tasks, reminders and daily notes inside Docs) — not started.
