# Docs 8J.1 · Direct block selection and movement

## Scope and rollback

Starting at `c15b111cc28e1b3ddf220873eca894619a6d48c5` on codex/craft-tables. Reopen BM-03 through BM-05 for inline selection. Add BM-12 through BM-14. Preserve BM-01 through BM-11, BL-03 through BL-06, BL-10, DT-07, DT-08, CL-63, DS-09, DI-10, DA-05 and PF-30.

| Starting capability | Preserve during the change |
|---|---|
| Swipe or Select Block opens the organizer | Modern editable Docs use inline selection. Preserve the organizer, native editing safeguards, keyboard route, page navigation, precise movement, folding and accessibility. |
| Organizer operates on adjacent siblings | Keep that contract. Extend the direct path to disjoint roots, descendants, placement ownership and one ordered edit. |
| TextKit, exclusion paths and pane-local zoom | Keep the same live text view, native selection and object resize paths. Avoid per-frame saves, duplicate editors and deeply nested SwiftUI bodies. |
| RTF, references, tasks, placements and undo | Use the current renderer, persistence checks and chronological history. Keep the earlier gap and command repairs. |

Roll back the 8J.1 unit together to the starting behavior after preserving current notes. No migration. Do not change the WIP branch.

## Reference comparison

Sampled the owner’s [recordings](docs-8g-recordings.md) as frames. Keep source media private. Values for native springs, hold duration and edge speed are implementation choices pending side-by-side device comparison.

| Clip and time | Visible behavior | Implementation and checks |
|---|---|---|
| V05 13–17s, V06 53–56s | Right-side circles, separate cyan rows, checkmark, floating tools. The bar slides out as a counted stack lifts. | Select by swipe or Select Block, tap circles or sweep them. Drag a highlight. Look for compact stacked previews, source shading, top-right badge and a returning bar on cancel. |
| V13 27–30s, V36 21–24s | Horizontal cyan line between media or separators | Verify one legal rule, no marker on a cycle or outside a pane. No side columns. |
| V20 3–10s and 12–19s | Table lifts individually. Selected table has an outline. Six items yield Cancel and Delete. | Hold the table header, or choose Select Block. Select six independent roots, cancel the alert and confirm separately. |
| V24 8–10s, V28 9–12s | Narrow separator after a Collection, lifted Collection over a line | Move the placement independently. Preserve the view and records. Hold the preview outside its action button. |
| V32 18–22s | Five-item badge, scrolling, insertion line then highlighted Page | Hold near either edge, move to the center of a Page or Section title and release. Check child depth and order in Organize Blocks. |

## Implementation

- [DocsDirectBlocks.swift](../App/Sources/Editor/DocsDirectBlocks.swift) measures the pane's live TextKit rectangles, including inset, exclusions, final blank and anchored tops. The layout retains the index and object values. A selectable object sharing a populated line can travel independently. An empty paragraph with one placement moves as one unit. Selecting an owner includes its descendants and anchors once. Counts refer to normalized roots. The organizer's folds stay local to that presentation. The writing stage shows the expanded body.
- [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift) retains the existing editor, selection guard, keyboard and organizer paths. [DocsTableBar.swift](../App/Sources/Editor/DocsTableBar.swift) offers Select Block for an unlocked anchored table outside cell editing. A stationary hold on an inactive anchored photo, table header or Collection starts a lift. A normal drag still uses the existing geometry tools. The selection layer converts window touches into stage points during edge scroll. Cancellation clears ownership and discards the preview.
- [TextBlockPlan.swift](../Packages/VeritasKit/Sources/DocumentModel/TextBlockPlan.swift) resolves disjoint subtrees in source order. Before or after positions account for removed indices. A rule immediately below an expanded parent targets the first child. Center drops append inside. Independent placements get an empty anchor paragraph on move or copy. Reuse of the existing block serializer preserves the rich runs, linked IDs, moves, copy identity rules and unscheduled task copies. Validate the note, revision, body, anchors and locks before release. Use the existing prepared RTF, persistence, projection refresh and single undo path. New Cell Block follows the last selected subtree and retains the existing type chooser.
- [TextBlockMoveTests](../Packages/VeritasKit/Tests/VeritasKitTests/TextBlockMoveTests.swift) covers source normalization, rebasing, rich attributes, detached anchors, stale and locked objects, duplication and removal. [DocsBlockOrganizerTests](../Regression/iOS/DocsBlockOrganizerTests.swift) covers both sweep directions, hit targets, table and link survival through RTF, live line geometry and the final blank.

## Minimal device walkthrough after the build passes

1. Use a disposable Doc. Swipe inactive text. Select five separate roots including a divider, photo and Collection. Reverse a sweep, drag near the bottom, cancel once outside the pane, then drop inside a Page. Check the badge, line, container highlight, order, one undo and redo. Open Organize Blocks, fold the Page, duplicate it, delete the copy, undo and reopen. Verify stable source IDs, new copy IDs and matching asset names and view IDs using the saved fixture.
2. Hold an anchored table header, drop between two paragraphs and undo. Repeat with a locked table, rotation and the other split role. Verify no stale write, missing text, stuck scroll or extra copy. Compare the six-item confirmation with V20. Check ordinary cell edits and floating photos.

For full acceptance repeat in both orientations, Pageless and Pages at different zooms, touch and pointer, Reduce Motion, light and dark, VoiceOver and hardware keyboard. Check Reading, Focus, Classic, both panes and neighboring canvas. Verify exact clipping, scroll speed, gesture priority, cancellation, reflow and large-note responsiveness on hardware. Preserve the earlier BM and BL cases.

## Open dependencies

Docs currently offers Choose Image File. Native PDF file cards, asset retention and opening belong to [M4](docs-8g-work.md#m4). Repeat the exact five-block PDF journey then. A photo or linked excerpt cannot establish that result. Page card presentation and navigation remain [J2](docs-8g-work.md#j2). Cross-note movement, persistent side-by-side layout and unsupported service actions are outside this unit. Use the [final comparison](docs-8g-work.md#n1) for earlier UI and animation gaps.
