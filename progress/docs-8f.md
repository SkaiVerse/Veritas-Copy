# Docs acceptance review · Phase 8F

**Device acceptance remains open.** Start with the two-page launch check below. Build 261 twice stopped with signal 11 immediately after opening a Doc. The 8E mitigation limits nested SwiftUI types. The report lacked a failing application frame and a simulator cannot confirm the cause or recovery on the affected iPad.

[Docs guide](craft-text-tables-review.md#phase-8e-docs-tables-and-cards) · [8A specification](docs-8a.md) · [Interactive reference screens](docs-8a.html) · [Permanent cases](regression-tests.md) · [Run procedures](../Regression/README.md#phase-8f-docs-acceptance) · [Build evidence](handover.md)

## Automated results and visual review

[CircleCI 267](https://app.circleci.com/workflow/beaa19e2-e0d8-4f0f-a101-a6514adb9ead/job/6908be90-191a-4633-8081-5791d69d4034) ran at `7904f2b8870aba5a28cee77f6d7faeacbe7695cc` with Xcode 26.6 (17F113). Nine portable tests passed. In each of Debug and Release, 236 package tests passed, the focused run repeated 136 of them and all 118 hosted tests passed on an iPadOS 26.5 simulator. CI built the unsigned device package. Release simulator tests enable testability. The device build and simulator test build are separate.

- **Composition.** Cached history shortcuts could interrupt the body during marked input. Cell navigation and formula completion could also consume input prematurely. Docs now defers those actions during composition. Synthetic marked ranges exercise the body and cell paths. Verify real candidate selection, formula entry, literal paste and hardware keys separately.
- **Persistence.** A connected test prepares a slash insertion, moves a section next to emoji, saves and reloads a styled formula table, a block link and a Collection placement. It checks that PDF, RTF and Markdown contain the formatted total and omit the test expression, slash prefix and Collection identifier. This does not exercise system pickers.
- **Dense note.** A single optimized simulator sample took 2.63 seconds to mount 20,000 paragraphs in 200 groups (308,889 UTF-16 units) and 0.46 seconds to check the body and resize. The same writing view retained both ends of the text. These timings include the test host. There is no hardware baseline or frame-rate measurement here.
- **First visual pass.** The paired 780 × 740 fixture uses two editor roles and Accessibility 1. In Pages, the left sheet edge was clipped because the scroll stack reserved the text width while the backdrop extended into both margins. Reading advertised movement on an inactive table. Both captures showed part of the following line under the table at its stored position. The separate dark Formula capture showed a pending calculation. These observations prompted the follow-up below.

[CircleCI 268](https://app.circleci.com/workflow/5feeea05-4de3-4b8c-ac0a-3eff05dddafd/job/2a6d2a6d-0265-40c1-b42c-1a0272d88ce6) tested the corrected page alignment and Reading label. The geometry and preview checks passed. Release XCTest reported 118 passes but the runner stopped before packaging. Concurrent output split a canvas test's pass line. The corrected runner requires a passing test node for every source method in each Xcode result bundle as well as a clean summary. A tenth portable test reproduces the interleaved output and rejects invalid results.

[CircleCI 269](https://app.circleci.com/workflow/9f748548-a3e6-4eec-813c-2d684d50a79c/job/b716965b-7f2e-4bff-ab24-fe1bdf49696f) at `f5626814c05a44a60f1fd41ba0fc371c29ac8acf` passed all ten portable tests, both package and focused runs, both 118-method simulator checks, device compilation and unsigned packaging. The optimized dense sample took 2.63 seconds to mount and 0.43 seconds to check and resize. The four synthetic Release captures in the job's attachments show the following.

| Fixture | Observed after layout | Still to verify |
|---|---|---|
| Pages | Both sheet edges and margins are visible at 100%. The two writing views are centered in their own panes. “Check receipts” clears the table. | Zoom, rotation, actual split divider and the first frame with a stale saved position. |
| Reading | The table strip says Table. Both panes offer Edit. The line below the budget and the 640.00 total are visible. | Attempt keyboard and accessibility edits. Confirm that selecting and copying still work. |
| Formula | B5 shows `=SUM(B2:B4)` and 640.00. The reference chips correspond to three outlined cells. | At 370 points wide, the suggestion and range strips scroll horizontally. Check reachability with an open keyboard. |
| Cell | The style sheet shows A5:B5, two selected cells, bold in the preview, Cell, Table and Format tabs, and inactive Apply on the unchanged draft. | Scroll to the remaining colors, change the draft, cancel, repeat and apply once. |

The paired views use synthetic data, different themes and a shared host. Dates truncate at this text size. The captures do not establish voice output, gesture accuracy or the absence of transient overlap. See [device run order](#device-run-order).

## Review of the 8A screens

The comparison covers the Docs path only. Screens are design references. A checked command or model does not establish screen parity. Classic switches the toolbars. It does not roll back the table inspector, slash catalogue, stored content or history.

| Screens | Earlier behavior and current implementation | Evidence and limits |
|---|---|---|
| 01, 02, 18, 19 | The two Classic strips remain available. The default has one header with compact More actions and a contextual bar. The title opens Pages & Blocks. Pages, Pageless, Reading, Focus, outline, zoom and audio retain their existing handlers. | DS-01–03, KA-01–07, DA-02. The two-editor fixture checks mounted text, selection and command availability. It does not drive the full split container, recording or switcher. |
| 03, 22, 23 | The block browser remains. The organizer adds same-parent selection, drop destinations, folds and navigation. Descendants and owned objects move together. Use Move To for a distant target. | BM-01–08, BL-01–12, DA-03. Folds and child navigation live in the pane organizer. The body stays fully laid out. The mockup’s persistent ancestor trail and cross-note moves are outside this implementation. |
| 04, 05 | Aa changes selection or typing attributes. Page Style drafts title visibility, cover and cropping, paper, type, spacing and width. Local formatting survives updating matching runs. | DS-04–08. Verify custom colors and darker paper visually. No automatic contrast warning for arbitrary author colors was established. An imported color close to a built-in highlighter can be adapted with the ink. |
| 06, 07 | +, Classic and slash share the catalogue. Picker cancellation preserves the prefix. A typed size uses rows first. The standard table picker retains default sizing and Excel import. | DI-01–08, TB-01, TB-16. Test real provider denial and first-cell focus. Existing block link paste, backlinks and URL editing are available. The proposed @ search and broken-link recovery panel are not covered by these routes. |
| 08, 14, 24 | The pane bar replaces the floating range pills in Docs. The address menu handles dense grids. Custom selection retains exact members. Summary copy, directional calculations, sorting, insertion, movement, placement, locking and duplication have distinct actions. | DT-01–03, DT-07, DT-10. Exercise destructive counts, a totals row, disjoint membership, keyboard focus and chronology on hardware. |
| 09, 10, 15, 25, 26 | The formula sheet retains its own reference grid. The source, formatted result, dependency markers, errors, original Excel metadata and stale-draft protection share one destination. | DT-04–05, TB-05–09, TB-18–20. The dedicated grid avoids stealing editor gestures. Confirm live picking, outside dismissal, IME candidates and keyboard occlusion. |
| 11–13 | The previous separate appearance and format forms share a single draft under Cell, Table and Format in Docs. Apply commits once. Clear formatting, clear contents, reset appearance and equalize widths have different scopes. | DT-06, TB-10–17. Verify swatch contrast, mixed states, keyboard return and currency search on iPad. |
| 16, 17, 27 | Tasks use the existing details editor. Shared Collection previews use saved views, separate record history and placement management. Boards open the original drawing. Code, math, images and breaks retain source and export rules. | DT-08–09, TK, CL, AC and IT. Real board return, permission prompts, missing targets and interrupted provider recovery remain open. |
| 20, 21 | The [six optional extensions](docs-8a-research.md) remain research. | No feature acceptance or Phase 9 implementation in this review. |

## Regression scope

The 8E baseline has 431 permanent rows. DA-01–05 add five, for 436 rows across 28 groups. This is an inventory of procedures. Some cases share one automated fixture and others require a person using the app. The [execution guide](../Regression/README.md#what-is-actually-exercised) identifies the scope of shared suites.

| Cases reviewed | Automated evidence to inspect | Physical checks still open |
|---|---|---|
| FL-01–18, IN-01–16, ER-01–18 | NativeInk, InkPhysics, CanvasRendering, NativeCanvasBaseline | Pencil strokes, pressure, tilt, transitions, erasure, persistence and single-frame flicker next to Docs. |
| SH-01–15, GU-01–10, LS-01–20, CH-01–13 | CanvasRegression, CubicSpanFit, CanvasRendering | Held shapes, rulers, linked fragments, lasso, transform cancellation and gesture locks. |
| AR-01–13, NV-01–13, EL-01–12 | VeritasPageLayout, CanvasRendering, hosted Docs views | Squeeze, hover, local coordinates, image resizing, orientation, page swipes and reader spreads. |
| UN-01–12, BK-01–12 | TextKeyboardHistory, TextStress, TextStorageIntegration, CollectionBackupIntegration, LibraryCollectionBackupMatrix | Interleave typing and object history, 250 steps, memory trimming, interrupted backups, old installs and restore. |
| PF-01–30 | Portable runner checks, DocsOpening, DocsAcceptance and native baselines | Cold and warm optimized launch, responsiveness and prior incidents including PF-12, PF-16 and PF-30. See the [hardware checklist](ipad-checklist.md). |
| TB-01–21, CL-01–95 | Table and Collection packages, focused tests, TableEditor, CollectionPresentation, placement and export tests | Clipboard, Files, conversion, saved-view changes, offscreen placements, accessibility, large grids and XLSX. |
| BL-01–12, TK-01–18 | TextBlock, TextBlockMove, templates, tasks, reminders, TextTaskEditor and TextTaskAlert | Drag and sweep, dictation, task navigation, permission denial and alert delivery. |
| AC-01–12, WD-01–10, IX-01–07 | AdvancedText, TextBreak, DailyNote, TextNoteSearch, TextBacklink | Card legibility, print boundaries, linked returns, date routing and current results across panes. |
| IT-01–06, KA-01–07, ST-01–07 | TextStorageIntegration, TextKeyboardHistory, TextStress, TextBlockStress | Shared-data privacy, VoiceOver, marked input, external keyboard and Instruments profiles. |
| DS-01–08, BM-01–08, DI-01–08, DT-01–10 | DocsPage, DocsBlockOrganizer, DocsInsert, DocsTable and DocsOpening | Follow the 8B–8E procedures with touch, Pencil, real services and both toolbars. |
| DA-01–05 | Portable negative tests and [DocsAcceptanceTests](../Regression/iOS/DocsAcceptanceTests.swift) | Repeat the connected workflows in the app. Inspect the actual device result before sign-off. |

## Device run order

Use a disposable library and a separate copy of any older note. Record the build, full revision, iPad model, OS, orientation, pane, appearance, input, observed result and private evidence per case. Start in airplane mode. Restore only to an isolated destination.

1. **Launch first.** Follow [PF-30](../Regression/README.md#docs-startup-on-device). Open a two-page Doc cold, then after whiteboard and Pages navigation. Repeat in each pane and with the affected document privately. If it fails, preserve the matching IPS and build before clearing anything. A crash, lost data, cross-pane mutation or stuck gesture blocks acceptance.
2. **Write and navigate.** Compare a legacy RTF note and a new note in Classic and the new shell. Try regular and accessibility text sizes, light and dark paper, both orientations, docked and floating keyboards, composition, VoiceOver and Pencil. Keep recording active through Focus. In Reading, select, copy, find and export. Attempt mutations and compare the saved content.
3. **Move and undo.** Insert a section, child page, formula table, linked Collection and image beside emoji. Cancel a picker, move the parent, undo and redo around typing and quick style changes, switch panes during a draft, close and reopen. Check IDs, source, placement and links. Repeat beside a canvas without moving its viewport.
4. **Calculate and style.** Follow the [table fixture](../Regression/README.md#phase-8e-docs-tables-and-cards). Confirm the total, error recovery, unchanged raw precision, selection counts and draft cancellation. Repeat on an imported workbook with an unsupported formula. Open, dismiss and reopen each inspector above the keyboard.
5. **Recover and compare.** Test local and unavailable Files providers, scanner and microphone denial, board return, unavailable targets and restore. Compare standard PDF, Markdown and RTF with explicit shared previews and a native editable backup. Verify the source library before and after cleanup.
6. **Measure.** Use the [ST-06 fixture](../Regression/README.md#regression-review-for-phase-7e) and the same device and OS for both builds. Record launch, peak memory, edit, scroll, search, jump and export measurements individually. Follow the full catalogue before release.

| Case and build | Hardware and state | Expected | Observed and evidence | Status |
|---|---|---|---|---|
| PF-30 | Affected iPad, optimized LiveContainer installation | Repeat opening, editing and reopening without termination | No device attached to the review host | Unverified |

Keep personal reports, private notes, recordings and provider details out of version control. Record sanitized outcomes in the [handover](handover.md).
