# Phase R3 · Docs block interaction, trailing grip and direct manipulation

Baseline [R2](docs-r2.md) at `8e5ae5526bf6b1283f63736916ada61b45df4926` on `codex/craft-tables`. Local commit only (do not push). Covers **BM-03, BM-04, BM-05, BM-09, BM-10, BM-11, BM-12, BM-13, BM-14, BM-15, BM-16, BM-17, DI-08, DI-10, IX-19** with retests for **BL-01..16, DI-01..13, DT-11..12, DS-12, CL-96, DA-01, PF-30**.

## Evidence and owner corrections

- **`IMG_0714.jpg` & `RPReplay_Final1798305381_still.jpeg`:** Owner explicitly rejected the detached left-side three-line grip hanging outside the writing column. The reference still and `RPReplay_Final1798305381.mov` (`2.683 s`) place **one** subtle active-row highlight band across the writing column with **one** subtle trailing three-line grip inside its right edge.
- **`RPReplay_Final1798305381.mov` (`14.550–15.833 s`, `17.167–18.217 s`, `19.150–20.333 s`):** Active band transitions to the cyan rounded selection band with a solid cyan trailing circle and floating bottom action bar. Measured interior colour entry intervals (~167–183 ms) and exit intervals (~117–133 ms) are visual comparison notes only, never hardcoded gesture thresholds.
- **`V05` (`15.0 s`, `17.0 s`):** Multi-block lift preview with blue count badge, cyan insertion line between targets, and cyan container outline when nesting inside a card/page.
- **`N00` (`3.2 s`):** Object preview selection keeps content legible with outline/mark/action strip.
- **`IMG_0718.jpg`:** Protected R1/R2 table placement and slash cleanup repairs remain untouched.

## Diagnosis and confirmed source restrictions (at R2 HEAD)

1. `DocsBlockGutterLayout.selectBlockHandle` (`DocsBlockOrganizer.swift:109`) placed the grip at negative `centerX` outside the left edge of the text column and returned `nil` when the single-side gutter was `< 48 pt`.
2. `TextDocumentEditorView.swift` rendered only that detached left-side button at `y: max(10, activeCursorY - 10)` with no active-row highlight band, no hold-to-select on the grip, and no reserved trailing text space.
3. `Coordinator.gestureRecognizerShouldBegin` for `blockSwipe` rejected touches outside `caretRect` (which `DocsTextBoundaries.caret` shortens by `12 pt` spacing), checked `.link`/`.attachment` only by character offset instead of glyph bounds, used `tv.bounds.width` instead of window edges for back-navigation protection, and lacked `shouldBeRequiredToFailBy` coordination with `UIScrollView.panGestureRecognizer`.
4. `pickupTarget` rejected `!bodyFocused`, blocking deliberate hold-to-select on object chrome while the keyboard was open.
5. `DocsDirectSurface.Host.liftObject` immediately forwarded an unselected object hold into `surface?.drag(gesture)` and unconditionally called `cancelPickup()` (`closeDirect()`) on `.ended` — closing the selection on release instead of keeping it selected!
6. `DocsDirectSurface.Surface.drag` immediately lifted an unselected row on `hold` instead of selecting it first, and `stop()` repainted `base` before committing a sweep.
7. `tableGesture` (`gridGrip`) allowed dragging an unselected table in modern Docs without requiring prior selection (`imageGesture` already guarded this).

## Changes implemented

### `App/Sources/Editor/DocsBlockOrganizer.swift`
- Added pure, UIKit-free `DocsActiveRowGeometry` as the shared row-geometry model for:
  - `trailingReserve(columnWidth:zoom:enabled:)` (`32 pt` unzoomed right-edge reserve inside editable modern Docs columns, omitted in narrow `< 152 pt` columns, Classic, and Reading).
  - `band(for:paneWidth:columnWidth:zoom:sidebarInset:)` clamping the active highlight band and trailing grip strictly inside `[0, columnWidth]`.
  - `circleCenter(in:zoom:)` & `hitsCircle(_:in:zoom:)` shared by both active editing grip, selection-mode painting, and circle sweep hit-testing (fixes paired photo lane / indented row targeting).
  - `swipeBand(for:spacing:isLastLineOfParagraph:nextParagraphMinY:)` covering wrapped lines and modest paragraph padding without crossing into the next paragraph.
- Replaced obsolete negative-X `DocsBlockGutterLayout.selectBlockHandle` math with trailing in-row placement inside `[0, min(columnWidth, (paneWidth - sidebarInset) / zoom)]`, preserving a `44 pt` on-screen touch target whenever column width permits (`>= 120 pt` visible) and returning `nil` only on extremely cramped widths so VoiceOver/menu alternatives remain available.
- Added lightweight `DocsActiveRowGripButton` (and `DocsActiveRowOverlay`) supporting both tap and stationary `0.30 s` hold to select the active block, with `accessibilityLabel("Select Block")`, `accessibilityHint`, and Reduce Motion support.

### `App/Sources/Editor/DocsDirectBlocks.swift`
- Separated **selection** from **movement**:
  - `Host.pickup` now implements `shouldRecognizeSimultaneouslyWith` for `UIScrollView` (never stalling scroll) and selects the object on `.began` without forwarding into an immediate drag or calling `closeDirect()` on `.ended`.
  - `Surface.drag` selects an unselected row on `hold` without calling `lift(...)` or setting `isActivelyResizingElement = true`. Lifting/moving requires an already selected origin.
- `Surface.paint` and `Surface.gestureRecognizerShouldBegin` share `DocsActiveRowGeometry.circleCenter` and `hitsCircle`.
- Added `animateSelectionFade(exiting:)` (`0.16 s` entry / `0.12 s` exit visual fade, separate from gesture timing, disabled under Reduce Motion).
- `Surface.stop(restoreBase:)` avoids a one-frame flash when committing sweeps or valid drops, while unconditionally restoring `base`, clearing previews/markers, and resetting `VeritasFingerModifierTracker.shared.isActivelyResizingElement = false` on cancellation, interruption, or window loss.

### `App/Sources/Editor/TextDocumentEditorView.swift`
- Added `@State private var activeRowRect: CGRect = .zero` and `TextDocRichTextView.@Binding var activeRowRect`.
- Rendered ONE subtle active-row highlight band **behind** `TextDocRichTextView` and ONE trailing `DocsActiveRowGripButton` **above** it (same `DocsActiveRowGeometry.Band`), strictly hidden when `!bodyFocused`, `directLayout != nil`, `!selectedTextForLink.isEmpty`, `classicToolbars`, `docViewMode.isReadOnly`, `!canSelectBlock`, or `writingFocus`.
- Reserved trailing space (`textContainerInset.right = 32 pt`) in editable modern Docs only, subtracting `tv.textContainerInset.right` in both `tc.size =` assignments (`syncAnchoredObjects` and `recomputeMeasuredHeightOnly`). Classic and Reading remain at `0 pt`.
- Computed `Coordinator.computeActiveRowRect(in:)` from laid-out line fragments (`boundingRect(forGlyphRange:)` / `caretRect` / `extraLineFragmentRect`), refreshed in `updateCursorAndSlashMenu` and `recomputeMeasuredHeightOnly`, cleared on blur, `selectInline`, and `closeDirect`.
- Upgraded `Coordinator.gestureRecognizerShouldBegin` for `blockSwipe`:
  - Uses actual laid-out line fragment + `DocsActiveRowGeometry.swipeBand`.
  - Excludes anchored object exclusion paths (protecting table horizontal scroll and images).
  - Checks window-coordinate edges when mounted so narrow Split View columns remain swipeable while preserving iPadOS screen-edge back navigation.
  - Checks link/attachment glyph bounding rects before rejecting so trailing blank whitespace stays swipeable while real links/attachments stay protected.
  - Preserves `maySwipeBlock` active-row rejection (`touchedRow == caretRow`) so editing/indentation on the focused paragraph stays safe.
- Added `shouldBeRequiredToFailBy` for `UIScrollView.panGestureRecognizer` when `gestureRecognizer === blockSwipe` (fails immediately for vertical scroll or ineligible starts).
- Allowed `pickupTarget` to accept noninteractive object chrome holds while `bodyFocused == true` (still rejecting VoiceOver, outline/formula/calculator modals, locked objects, and nonempty text selections).
- Guarded `tableGesture` on modern Docs so dragging an unselected table does not move it before deliberate selection (matching `imageGesture`).

## Protected features unchanged

- Handwritten Notes, Handwritten Pages Notes, Standalone Whiteboards, Infinite Canvas, PencilKit, `InkEngine/*`, `VeritasCanvasPaneView`, `VeritasCanvasPaneActions`, `CanvasSelectionTransforms`, `ShapeEraseSplitter`, `PaperTemplateRenderer`, `PagesReaderOverlay`.
- Library, Subjects, Dividers, Tags, Home, Backup/Restore, `DocumentModel` persistence schemas, `VeritasLibraryStore`, `FilesFolderBackupManager`.
- R0 observer probes, R1 live insertion delivery (`DocsInsertionOrigin`, `DocsBodyInstallation`, `DocsInsertionReveal`, `DocsMediaTicket`), R2 writing boundaries and slash ranking (`DocsWritingBoundary`, `DocsInsert`).
- R4 (Doc-private embedded Whiteboards), R5 (Collections compact views), and R6 (page breaks/print) were NOT started.

## Regression coverage added / updated

- Updated `DocsParityTests.testSelectBlockGutterHandleNeverClipsAcrossZoomAndSidebar` for the owner-corrected **trailing in-row** placement (retaining and strengthening zoom `0.5–2.0`, sidebar `0 / 276`, narrow-pane omission, non-positive zoom guard, and `44 pt` hit target assertions).
- Added 6 methods in `Regression/iOS/DocsBlockOrganizerTests.swift`:
  - `testR3ActiveRowGeometryTrailingReserveAndBandClamping`
  - `testR3SwipeBandCoversWrappedLinesAndPaddingWithoutCrossingParagraphs`
  - `testR3TrailingCircleHitZoneMatchesPaintedCenterAcrossZoomAndPairs`
  - `testR3DirectMultiSelectParentChildDedupSweepReversalAndCancel`
  - `testR3DirectInvalidDropTargetsAndSingleUndoGroupMove`
  - `testR3SwipeEligibilityProtectsActiveRowEdgesSelectionAndIME`
- Added 4 `@MainActor` mounted methods in `Regression/iOS/DocsInsertionWorkflowTests.swift`:
  - `testR3ActiveRowTrailingReserveAndReadOnlyClassicStayIsolated`
  - `testR3SwipeRecognizerAcceptsInactiveRowWhileAnotherRowIsFocused`
  - `testR3SelectionModeMountAndCancelRestoreCleanBodyInBothRoles`
  - `testR3TrailingGripAndEditMenuActionsWorkWithKeyboardOpen`
- Added `test_r3_block_interactions_require_individual_results` in `Regression/test_portable.py`.

## Unverified / remaining risks

- **Apple compilation & hosted XCTest execution unverified:** Windows lacks Swift, XcodeGen, `xcrun`, and Xcode. Syntax parsing with `@ast-grep/lang-swift` passed with **0 errors** across all 6 modified Swift files, but syntax parsing is not Swift compilation or type checking.
- **Physical iPad interaction & visual parity unverified:** Real touch arbitration (`blockSwipe` vs `UIScrollView` vs `UITextView` selection handles vs Scribble/Pencil), trailing grip visibility across light/dark paper and Dynamic Type, hold-to-select with software/floating/hardware keyboard, drag auto-scroll speed, visual animation timing vs `R5381`, VoiceOver navigation, and mixed Docs + Handwritten Split View isolation must be verified on an iPad.
- **Mac commands needed:** `python3 Regression/check.py --full`, `python3 Regression/table_tests.py -c debug`, `python3 Regression/table_tests.py -c release -Xswiftc -enable-testing` (expecting **345** individual hosted methods per simulator configuration including **59** insertion workflows, **22** organizer tests, and **14** parity tests).

## Minimal consolidated iPad smoke test (R3)

1. Open a disposable Doc with a heading, a long wrapped paragraph, a link, an image, and a 3×3 table (repeat in left and right Split View panes beside a handwritten note).
2. Tap into a paragraph: confirm ONE subtle active-row highlight band and ONE subtle trailing `≡` grip inside the right edge (no detached left grip, no text overlap). Type, wrap onto a second line, zoom in/out, toggle sidebar, and rotate.
3. While editing paragraph A, swipe an inactive paragraph B horizontally left and right: confirm B selects in cyan with trailing circles and bottom bar. Verify vertical scrolling and word selection handles still work cleanly.
4. Tap and hold an unselected image and an unselected table header: confirm each selects first without immediately moving. Hold/drag once selected to lift, verify single preview + count badge + cyan drop line / container outline, cancel once (initial selection restored, scroll still live), then drop and Undo once.
5. Select a block, tap New Cell Block, dismiss the chooser: confirm the empty row stays focused and editable. Confirm Undo restores, Classic/Reading stay clean, and the neighboring handwritten note is completely unaffected.

## Rollback

Revert the single local `[Phase: R3]` commit on `codex/craft-tables` to return cleanly to R2 (`8e5ae5526bf6b1283f63736916ada61b45df4926`). No document schema changes, migrations, or asset cleanups required.
