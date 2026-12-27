# Phase R5 · Docs Collections compact presentation, naming, reordering and summaries

Baseline [R4](docs-r4.md) at `c01a0316596993428cd86ebac688474bb2c58fac` on `codex/craft-tables`. Local commit only (do not push). Covers **CL-96, CL-97, CL-98, CL-102, CL-103, CL-104, CL-105, CL-106, CL-107** (`A08`–`A10`, `U2`, `F28`, `F29`, `F33`).

## Evidence and source findings

- **`RPReplay_Final1798305880.mov` (`18.00 s` vs `79.70 s` / `91.00 s` / `105.50 s`):**
  - `DocsCollectionCard` (both inline and expanded) routed `.newView` to the tall blank-name `CollectionViewOptionsSheet`, forcing users to type a name and triggering duplicate-name errors on collision.
  - `DocsViewTabs.fits` showed both horizontal tabs and the dropdown selector simultaneously whenever `count > 1 && width >= 500`.
  - `CollectionEditing` had no view-reorder mutation; per `A09`, mutating shared Library view order would affect protected `CL-102..105` and the existing Library, so view order is kept **placement-local** inside `DocsPlacementStyle`.
  - `DocsCollectionTable` always displayed the `34 pt` calculation footer row with no independent visibility toggle (`A10`).
  - `DocsCollectionSizing.height` hardcoded `/ 2.0` columns for Gallery even on wide panes fitting 3 cards across (`F33`).

## Changes implemented

### `Packages/VeritasKit/Sources/DocumentModel/CollectionPlacement.swift`
- Added three optional, synthesized-`Codable` backwards-compatible properties to `DocsPlacementStyle` (all default to `nil` so existing JSON decodes cleanly with prior behavior):
  - `viewOrder: [UUID]?` — placement-local saved-view permutation (validated for duplicate UUIDs in `isValid`).
  - `showCalculationRow: Bool?` — independent Table calculation-row visibility (`nil` → `true`, preserving `CL-103` `254 pt` starter height and keeping saved summary rules intact when hidden).
  - `showViewTabs: Bool?` — opt-in wide horizontal view-tab strip (`nil` → `false`, making the single named selector the compact iPad default matching `R5880`).
- Updated `isDefault` to account for all three properties.

### `App/Sources/Editor/DocsCollectionViewSetup.swift` (new)
- `DocsCollectionViewNaming`:
  - `suggestedName(for:existingNames:)` seeds `"New Table"` / `"New Gallery"` / `"New Kanban"`, then `"2"`, `"3"`, ... avoiding case-insensitive collisions.
  - `duplicateConflict(_:existingViews:excluding:)` reports inline blank/duplicate errors without clearing the field.
  - `ordered(_:placementOrder:)` applies placement-local order, dropping deleted IDs and appending newly added views cleanly.
  - `normalizedOrder(_:matching:)` deduplicates and returns `nil` when matching default order.
  - `showsCalculationRow(_:)` (`true` default) and `showsViewTabs(_:)` (`false` default).
- `DocsNewViewPanel`: compact Docs-only view setup sheet (`Table`/`Gallery`/`Kanban` selector, pre-seeded free name that updates on layout switch only while untouched, live duplicate warning, inline Kanban choice-field picker and lane order, Cancel with zero writes, single `.addView` commit on Create).
- `DocsReorderViewsSheet`: placement-local reorder list with drag handles (`.onMove`), accessible **Move Up / Move Down** buttons, **Reset to Default Order**, Cancel (zero writes), and Save (commits ONLY `DocsPlacementStyle.viewOrder` — zero mutation to shared Library Collections).

### `App/Sources/Editor/DocsCollectionPlacement.swift`
- Extended `DocsCollectionSizing.height(...)` with optional `columnWidth: CGFloat? = nil`, `cardSize: CollectionViewConfiguration.DocsCardSize = .medium`, and `showFooter: Bool = true` (defaulting to prior behavior so existing callers and tests stay identical).
- Wide Gallery cards compute actual adaptive columns (`floor((width + 10) / (minCardWidth + 10))`) instead of hardcoding 2 columns. Table height omits `tableFooterHeight` (`34 pt`) when `showFooter == false`.

### `App/Sources/Editor/DocsCollectionMenus.swift`, `DocsCollectionTable.swift`, `DocsCollectionCard.swift`
- Added `.reorderViews` to `DocsCollectionPopover` and optional `showCalculationRow` / `showViewTabs` / `onToggleCalculationRow` / `onToggleViewTabs` on `DocsCollectionSlidersMenu`.
- Added `var showFooter: Bool = true` on `DocsCollectionTable` (hides footer row without deleting any saved summary rules).
- Wired `DocsCollectionCard` (both inline and expanded):
  - Single compact named view selector by default (`showViewTabs == true && DocsViewTabs.fits(...)` for opt-in wide tabs).
  - Applies placement-local `viewOrder` to selector and tabs.
  - Routes `.newView` to compact `DocsNewViewPanel` and `.reorderViews` to `DocsReorderViewsSheet`.
  - Adds **Reorder Views…**, **Show Calculation Row** (table only), and **Show View Tabs** to the view selector, sliders, and compact overflow menus.
  - Feeds measured `cardWidth`, `cardSize`, and `showFooter` into `DocsCollectionSizing.height(...)`.

## Protected features unchanged

- Library Collection editor, shared `CollectionViewDraft`, shared `CollectionViewOptionsSheet`, `CollectionEditing`, `VeritasCollection.views` ordering, `DocsViewTabs.fits`, `DocsCollectionSummary` calculation semantics (`CL-103`), Handwritten Notes, Standalone Whiteboards, Library, Backup/Restore, and R0–R4 repairs.

## Regression coverage added

- **`Regression/iOS/DocsCollectionR5Tests.swift` (6 `@MainActor` methods):**
  - `testR5SuggestedViewNamesAvoidCaseInsensitiveCollisions`
  - `testR5DuplicateConflictChecksTrimmedCaseInsensitiveNames`
  - `testR5PlacementLocalViewOrderDropsDeletedAndAppendsNewViews`
  - `testR5PlacementStyleRoundTripsViewOrderCalculationVisibilityAndTabs`
  - `testR5GallerySizingUsesActualAdaptiveColumnsAndTableHidesFooter`
  - `testR5PlacementStyleRejectsDuplicateViewOrderIDs`
- **`Regression/test_portable.py`:** Added `test_r5_collections_presentation_requires_individual_results`.

## Unverified / remaining risks

- **Apple compilation & execution unverified:** Windows lacks Swift, XcodeGen, `xcrun`, and Xcode. All 7 R5 Swift files parsed with **0 syntax errors** via `@ast-grep/lang-swift`. Run on Mac: `python3 Regression/check.py --full`, `python3 Regression/table_tests.py -c debug`, `python3 Regression/table_tests.py -c release -Xswiftc -enable-testing` (**358** hosted methods including **6** `DocsCollectionR5Tests`, **285** package methods).
- **Physical iPad verification unverified:** Verify compact `DocsNewViewPanel` popover sizing, keyboard focus, `DocsReorderViewsSheet` drag + Move Up/Down, single selector vs opt-in tabs at narrow/wide widths, 3-across Gallery height & bottom caret reachability, hiding/showing Calculation Row preserving `12, 13, 14, 15, 16, blank` summaries, and Library order staying untouched.

## Minimal consolidated iPad smoke test (R5)

1. Open a disposable Doc with a Collection containing a Table (`12, 13, 14, 15, 16, blank` summaries) and multiple views.
2. Confirm the header shows ONE compact named selector (no duplicate tab strip by default). Toggle **Show View Tabs** on and back off.
3. Choose **New View** → switch between Table, Gallery, and Kanban (verify free suggested names update until edited), try a duplicate name (inline error, text kept), create Kanban with grouping & order, cancel once (zero writes), then create once.
4. Choose **Reorder Views…**, move a view with drag or Move Up/Down, save, reopen offline: verify order persists on this Doc placement while Library order stays unchanged.
5. Toggle **Show Calculation Row** off and back on: verify the footer hides/shows cleanly, card height adjusts by `34 pt`, and all summary rules return intact. Check a 3-card Gallery across a wide pane fits 1 row without wasted space.

## Rollback

Revert the single local `[Phase: R5]` commit on `codex/craft-tables` to return cleanly to R4 (`c01a0316596993428cd86ebac688474bb2c58fac`). Optional `DocsPlacementStyle` fields default to `nil` with no migration needed.
