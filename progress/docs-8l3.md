# 8L.3 · Inline Collection views and summaries in Docs

Base `d45f52bc92530a49f0828e092e0edd4d11e24db4` on `codex/craft-tables`. [Scope](docs-8g-work.md#l3) · [Prior record pages](docs-8l2.md) · [Creation and recovery](docs-8l1.md) · [Regression cases](regression-tests.md#cl-library-collections).

## Before editing

| Baseline and dependencies | Preservation and change |
|---|---|
| `DocsCollectionCard` rendered truncated `CollectionPreview.Sample` (3 rows × 3 fields, 4 Gallery cards, 1 card × 3 Kanban lanes, 20 views, summaries stripped). | Modern Docs (`!classicToolbars`) now loads `DocsCollectionInlineProjection` (full, untruncated, revision-keyed, cancellable). Classic, canvas previews, and exports keep bounded `CollectionPreview.Sample`. |
| `CollectionModel` schema 5 holds optional Docs metadata (`docsIcon`, `docsFormat`, `docsIncomingName`, `docsColor`, `docsCoverJPEG`). | Added optional default-`nil` Docs view metadata (`docsFavorite`, `docsCardSize`, `docsPreviewMode`, `docsLimitFieldSpace`, `docsColumnWidth`, `docsShowColumnColors`, `docsGroupOrder`, `docsManualLaneOrder`, `docsHiddenLanes`, `docsHideUnassignedLane`). Untouched schema 1–4 files stay unchanged. |
| `CollectionPlacement` stores anchor and size on `VeritasDocument`. | Added optional `DocsPlacementStyle` (`tintIndex`, `customHex`, `borderStyle`, `blockStyle`) strictly on `CollectionPlacement` so two placements of the same view stay independent and never mutate shared records. |
| `CollectionSummary`, `CollectionViewEvaluator`, `CollectionBoard`, `CollectionEditing`. | Reused authoritative evaluators and history. No second aggregate engine or ordinary spreadsheet formula changes. |

Rollback the 8L.3 commits together after a native backup. Preserve existing Collections and placement IDs. Schema 5 readers remain required for Collections using new Docs view metadata. Never drop or delete shared records during rollback.

## Video reference evidence (inspected keyframes)

Keyframes extracted via `ffmpeg` outside Git (never committed):

- **V21 (`1798174721`, 12 s & 16 s):** Header shows bold Collection title, `Table ▾` selector beneath, standalone Search button, grouped 3-icon pill (`+` filled circle, sliders, expand). Table has `#` header, icon+name columns (`Aa Title`, `Items`, `+` add field), numbered rows `1–3`, footer with `+` under `#` and `#` calculation triggers under each column.
- **V23 (`1798175403`, 52 s, 118 s, 149 s):** Sliders menu order: `Select`, `Layout & Visibility` | `Filter`, `Sort`, `Group` | `Star View` / `Rename View` / `Duplicate View` / `Delete View` (disabled when last) | `Export…` | `Configure Collection`. `Switch to Kanban` prompt has `Group By` field + `First → Last ▾`, `Cancel` / cyan `Save`. `Layout & Visibility` has segmented `Table | Gallery | Kanban`, `Card Size`, `Preview` (`No Preview`, `Document`, `Immersive`), `Limit space for visible fields`, and reorderable `Visible Fields` toggles.
- **V25 (`1798176351`, 30.8 s, 31.4 s, 111 s, 192 s):** Kanban drag shows lifted floating card, bright cyan horizontal drop target line right below lane header, tinted lanes with pill headers, counts, `...` and `+`, full-width lane `+` button. Settled state updates chip & count immediately. `Group By` popover adds `Manual` ordering + `Show/Hide groups` toggles. Kanban `Layout & Visibility` adds `Column Width` (`Narrow`/`Regular`/`Wide`) and `Show column colors`.
- **V26 (`1798176473`, 47 s, 68 s):** Gallery item context menu (`Edit Properties`, `Duplicate Item`, `Delete Item`; **`Move Out` remains explicitly gated**). Placement container styling palette: 2×6 rounded-square color chips.
- **V27 (`1798176665`, 74 s, 86 s, 108 s, 142 s):** Inline summary footer scrolls horizontally in lockstep with columns (`SUM 70`, `DATE MIN 2026-1...`). Nested menu: `None`, `Count >` (`Count all`, `Count empty`, `Count not empty`, `Count values`, `Count unique`), `Percent >`, `More >`.
- **V35 (`1798177494`, 25 s, 29 s):** Wide/expanded Collection preserves the aligned horizontally scrolling table and summary footer independently of document Focus mode, with a clean top-left return control.

Craft 3.7.3 IPA (`CraftHandoff/IPA/com.lukilabs.lukiapp_v3.7.3_und3fined.ipa`) was available on disk but **not inspected** (Ghidra not installed; primary recordings covered all 8L.3 behaviors implemented here).

## Implementation by milestone

### 8L.3a — Header, saved views, settings, expansion and return (`CL-102`)
- [DocsCollectionCard](../App/Sources/Editor/DocsCollectionCard.swift) renders Craft V21's header (title rename, view selector listing **all** saved views without the 20-view cap with star favorite badges, standalone Search button toggling inline visible-fields search, grouped `+` / sliders / expand pill; compact/accessibility ellipsis menu keeps all actions reachable).
- [DocsCollectionSlidersMenu](../App/Sources/Editor/DocsCollectionMenus.swift) matches V23 ordering (`Select`, `Layout & Visibility` | `Filter`, `Sort`, `Group` | `Star View` / `Rename View` / `Duplicate View` / `Delete View` | `Export…` | `Configure Collection`, plus `Style Container…`, `Manage Placement`, `Write Below`, and Collection Undo/Redo when active).
- Safe view deletion prevents deleting the last view (`CollectionViewError.lastView`) and inspects active Docs via `DocsViewReferenceInspector` to warn with exact placement and distinct note counts. Deleted views show missing-view recovery (`Retry` / `Relink`) without auto-retargeting or leaking stale previews; Undo restores the original view ID.
- `DocsCollectionExpanded` provides full-screen expansion sharing the exact same `DocsCollectionTable` / `Gallery` / `Board` surfaces and `DocsCollectionUIState` (active record, search query, collapsed groups) with a top-left Back chevron that returns cleanly without toggling document Focus mode (V35).

### 8L.3b — Inline table, view configuration and summaries (`CL-103`)
- [DocsCollectionTable](../App/Sources/Editor/DocsCollectionTable.swift) renders real browsable `LazyVStack` rows inside one shared horizontal `ScrollView` with column headers, data cells, and the summary footer aligned to the exact same column width math.
- **Note on left gutter pinning:** Keeping `#` / `1..N` / `+` inside the same horizontal `ScrollView` prevents vertical row-number drift during lazy scrolling across 5k–50k rows on iOS 17 without feedback-loop scroll sync. Pinned horizontal left gutter remains a documented polish candidate for `8N.1`.
- [DocsLayoutVisibilityPopover](../App/Sources/Editor/DocsCollectionMenus.swift), `DocsFilterPopover`, `DocsSortPopover`, `DocsGroupByPopover`, `DocsSwitchToKanbanPopover`, and `DocsConfigureCollectionSheet` reuse `CollectionViewDraft` with explicit Cancel/Save and `pendingPopover` chaining in `onDismiss` so sheet transitions never race. Canceling `Switch to Kanban` leaves the previous layout untouched.
- `DocsSummaryFooterCell` displays Craft-aligned nested menus (`None`, `Count >`, `Percent >`, `More >`, plus `Scope: Matching / All`) using `CollectionSummary.Operation.available(for:)` and vocabulary (`Average`, `Range`, `Count all`, `Count empty`, `Count not empty`, `Count unique`, etc.). Hidden fields hide their summaries without deleting the saved rule.
- `TextDocumentEditorView.collectionDisplayHeight(_:)` increases inline heights ONLY for modern Docs (`compact: 196`, `standard: 312`, `large: 420`) across all four layout sites (bottom extent, frame/position, hit region, `anchoredObjectSpecs`) while leaving Canvas & Classic `CollectionPlacement.Size.height` (`132/192/264`) untouched.

### 8L.3c — Gallery and placement styling (`CL-104`)
- [DocsCollectionGallery](../App/Sources/Editor/DocsCollectionGallery.swift) renders an adaptive `LazyVGrid` honoring `docsCardSize` (`small`, `medium`, `large`), `docsPreviewMode` (`none`, `document`, `immersive`), `docsLimitFieldSpace`, visible field ordering, colored choice chips, collapsible groups, and bounded `DocsCoverView` thumbnails (cancelled when offscreen).
- Context menu exposes `Edit Properties`, `Duplicate Item`, and confirmed `Delete Item`. **`Move Out` remains gated** (omitted, never an enabled dead button) until the owner confirms property/body/cover/relation conversion, retain-vs-delete, conflict, and undo rules.
- [DocsPlacementStylePopover](../App/Sources/Editor/DocsCollectionMenus.swift) implements V26's 2×6 color chips, custom tint picker, block style (`Card` / `Tinted` / `Outline`), border style (`None` / `Subtle` / `Accent`), and Reset. Stored exclusively on `CollectionPlacement.docsStyle`, preserved across `VeritasDocument.updateCollectionTextOffsets` and `CollectionPlacementSheet` resize/move edits, and completely isolated across two placements of the same view.

### 8L.3d — Kanban boards (`CL-105`)
- [DocsCollectionBoard](../App/Sources/Editor/DocsCollectionBoard.swift) renders colored lanes (`docsShowColumnColors`), pill headers with counts, `...` lane menu (Add, Move Lane Left/Right, Hide Lane), `+` add buttons, `docsColumnWidth` (`narrow`/`regular`/`wide`), empty lanes, and Unassigned.
- Hidden lanes (`docsHiddenLanes`, `docsHideUnassignedLane`) filter presentation only via `DocsCollectionInlineProjection.visibleGroups`; `matchingCount` and summaries remain authoritative over the full scope, with a visible manage banner when lanes are hidden.
- Own-process identity-only drag (`DocsBoardDrag` using `CollectionCardSource` with `.visibility(.ownProcess)`) shows a lifted card preview and bright cyan horizontal drop target line right below the lane header (V25 30.8 s). Drops validate collection ID, revision, view ID, and destination lane; invalid, foreign, stale, canceled, or same-lane drops make zero edits.
- Accessible non-drag `Move to…` context submenu AND VoiceOver `.accessibilityActions` provide identical semantics, preserving other multi-choice memberships, preventing duplicates, and confirming before clearing multiple choices to Unassigned.

## Known gaps and next steps

1. **Gated decision:** `Move Out` remains excluded pending owner specification of field/page/cover/relation conversion, retain vs delete, conflict, and undo semantics.
2. **Apple & device verification open:** Local Windows host lacks `swift`, `xcodegen`, `xcodebuild`, Apple simulator, and physical iPad. Run `swift test --package-path Packages/VeritasKit` (Debug & Release), `Regression/table_tests.py` (Debug & Release), `python3 Regression/check.py --full`, and physical iPad checks for `CL-102`–`CL-105` (including both Split View panes, portrait/landscape, light/dark, software/hardware keyboard, VoiceOver, Reduce Motion, and 5k/10k/50k Instruments profiling).
3. **Visual polish note for `8N.1`:** Pinned `#` / `1..N` / `+` left gutter during horizontal Table scroll (currently inside the shared horizontal `ScrollView` for guaranteed row alignment) and live animated drag insertion positioning between individual Kanban cards (currently cyan target line under the lane header; persisted card order is not inferred from V25).
4. **Stop point:** Stop after Phase 8L.3. Next planned milestone is **Phase 8M.1** (Page style, layout and Focus) — not started.
