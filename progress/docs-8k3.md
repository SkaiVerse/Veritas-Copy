# 8K.3 · Table popovers, styles and operations

Baseline `9d6c0bc020a41495ace4997cd44b261c742d3cd1` on codex/craft-tables. [K3 scope](docs-8g-work.md#k3) · [Recording index](docs-8g-recordings.md#v16). Only modern Docs opts into the new inspector. Keep Classic, canvas, formulas, conversion and the existing clipboard contract. No 8K.4 child pages.

## Parity and rollback before editing

| Prior path and risk | Preservation and change | Cases |
|---|---|---|
| A single cell offers the ellipsis. Ranges rely on the bottom strip. | Anchor to a visible selected member. Keep keyboard tools, formula exclusion, sparse membership, zoom and pane ownership. | DT-01–05, DT-09–16, TB-04, TB-20–21 |
| Edit Table applies a single move and clears selection. | Reuse model insert, move, delete and reference rewriting. Follow the selection across repeat actions. Guard boundaries, lock, stale callbacks and exact counts. | DT-02, DT-07, DT-10, TB-02–03, TB-08–09, TB-14–16 |
| Three tabs, automatic colors and number options. Missing sparse cells can disappear from mixed state. | Keep a single captured draft, dismissal protection, color pickers, currency, precision, grouping, headers, widths, resets and one chronological undo. Extend font presentation only for Docs. | DT-06, DT-10, TB-10–13, TB-17–19 |
| Directional calculations, source and value copy, Collection conversion | Retain the strip and existing safeguards. Cut must copy before clearing. Never paste rectangular data into sparse gaps. | DT-03, DT-07–08, CL-72–77 |

Roll back this commit alone after a native backup. Older readers ignore new optional Docs presentation fields and can drop them on resave. Keep the 8K.2 formula panel and build 281 repair.

## Recording comparison

| Reference | Interaction and implementation |
|---|---|
| V15 12–31 s, 6613 24–45 s | A cyan selection and vertical ellipsis lead to a rounded menu. Repeated insert and move commands follow the active coordinates. Keep the main card anchored using the visible selection. |
| V16 5–21 s | Format opens alongside the selected tile. Trait and alignment groups highlight in cyan. The font list offers Default Font, System, Mono, Serif and Round. Cell Format offers Plain Text, Number, Percent and Currency. Keep the extra underline, precision, grouping, size and currency search controls. |
| V16 24.75–29 s | Four rows of six color choices, rounded squares for tint and circles for text. At 24.92 s the old palette is visible, at 25.00 both pages overlap and by 25.17 Format has returned. Use a 170 ms scale and fade estimate, separate from measured timestamps. |
| V16 33–49 s, V17 5–20 s, V19 43–51 s | Sort, Header and Actions retain the root menu alongside the active submenu. Show two independent header switches. Separate Cut, Copy, Paste, Copy Values and Copy Formulas. Keep a totals warning and preserve existing Collection conversion. |
| V18 28–41 s, 6737 13–24 s | Keep Edit Table open across repeated edits and reveal the new selection in wide tables. Select Cells offers Cell, Column and Row. A fourth root tile gives explicit Select Range. The selection strip remains available after dismissal. |

The [inspector](../App/Sources/Editor/DocsTableInspector.swift) uses adjacent cards when the pane has at least 708 points and type is below accessibility sizes. Otherwise a submenu replaces the root with Back. The system positions the popover. Motion uses an estimated 180 ms transition and respects Reduce Motion. Extra controls and confirmation steps preserve the requested Veritas behaviors. Exact placement, keyboard shortcuts, animation timing and touch behavior still need iPad comparison.

## Implementation boundaries

- [Grid geometry](../App/Sources/Editor/DocsTableGrid.swift) clips the trigger to visible membership. [DocsTableBar](../App/Sources/Editor/DocsTableBar.swift) keeps the strip and routes modern styling to [DocsTableFormat](../App/Sources/Editor/DocsTableFormat.swift). Preview up to four selected coordinates. Include absent coordinates when detecting mixed values. Color and number edits use the existing model. Explicit Cancel abandons the draft. Outside dismissal of a dirty draft requests confirmation. Validate note, table, revision and exact membership before applying.
- Structure commands reuse the model permutation and reference rewriting logic. Sequential moves proceed from the leading edge. Insert and delete preserve the Docs table width. One history operation includes the structure and cell changes. Cut uses the trusted local clipboard path before clearing. External pasted formulas remain literal. Add Content enters the existing single-cell editor. Pages in cells are reserved for K4.
- Optional docsFont and docsCode fields default to absent. The code toggle uses monospaced type and preserves the chosen family underneath. Alignment 3 means justified in Docs. [Typography](../App/Sources/Editor/DocsTableTypography.swift) is shared by Docs measurement, rendering, editing and the Docs PDF branch. Canvas callers keep their existing typography. Style reset preserves raw content, formula provenance, headers and table appearance.

## Acceptance

1. In a 5 × 5 grid put 14 in B2 and `=B2+1` in E5. Move B2 right and insert above. Expect `=C3+1` at E6 and 15. Delete the referenced row, check the reference error, undo, redo and reopen. Repeat first, last, sole, multi-axis, locked and invalidated operations.
2. Select A1 and D4 only. Confirm that a viewport showing just B2 has no trigger. Switch Format subpages, use mixed font and color, set percent on 0.125 and a blank, then cancel and repeat with Apply. Verify raw 0.125, untouched B2, header precedence, custom band and border, formula caches, currency search and Clear Cell Style. Change selection or table before Apply and verify rejection.
3. Compare compact and regular widths in both pane roles. Test clipboard source versus values, confirmed Cut, cancelled sort, header sorting, nine calculations, conversion, formula entry, typing then style then typing with three undos, Reading, Classic and canvas. Check VoiceOver, Reduce Motion, large type, dark paper and exported appearance. See [hosted tests](../Regression/iOS/DocsTableInspectorTests.swift), [package tests](../Packages/VeritasKit/Tests/VeritasKitTests/TableLayoutTests.swift) and [handover](handover.md).
