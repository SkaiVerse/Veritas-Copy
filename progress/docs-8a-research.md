# Docs table extensions · Research for review

[Return to the design](docs-8a.md) · [Open the concept screens](docs-8a.html#20)

The six ideas below are candidates for separate development. None is required to adopt the Docs interface. The order favors useful results with limited risk to old notes. Each proposal keeps ordinary tables independent of Collections. Reusing a shared engine would still require compatibility review for every note type, even if only Docs exposes a new button.

## What the Craft evidence supports

[Craft’s table guide](https://support.craft.do/en/write-and-edit/tables) documents conventional cell formatting, spreadsheet functions and local addresses. [Its drawing guide](https://support.craft.do/en/write-and-edit/drawings) distinguishes sketch blocks from Scribble text input. Those features do not establish cell-bound ink. In Craft 3.7.3 build 2834 I checked the English table commands, iOS tips, candidate feature names and packaged formula registration against the [earlier analysis](craft-text-tables-review.md#optional-veritas-extensions). No positive evidence established these six complete workflows in Craft’s ordinary tables. Desktop, later versions, translations and alternate names may differ. Treat the following as Veritas proposals informed by established spreadsheet interactions.

| Suggested order | Screen | Value | Main dependency |
|---|---|---|---|
| 1 · Scientific functions | 20 | Keep calculations beside lab notes | Function registry, bounded evaluation and import compatibility |
| 2 · Conditional formatting | 20 | Identify exceptions without changing the data | Shared display rules across document, Reading and PDF |
| 3 · Charts | 20 | Explain selected values visually | Stable range references and anchored rendering |
| 4 · Cross-table formulas | 21 | Reuse totals without manual copying | Document-level dependencies, undo and deletion semantics |
| 5 · Handwriting inside cells | 21 | Keep original marks alongside confirmed numbers | Per-cell drawing ownership, Pencil input and backups |
| 6 · Merged cells | 21 | Improve labels spanning multiple columns | Selection, rendering, sort and structural invariants |

## 1 · Scientific functions

**Evidence.** The archived formula registry contains constants such as PI, LN2 and SQRT2. Exact uppercase SIN, SQRT and LOG names were absent from the inspected formula script. The [Veritas formula engine](../Packages/VeritasKit/Sources/DocumentModel/TableFormula.swift) also distinguishes constants from functions. Apple’s [function catalogue](https://support.apple.com/guide/functions/list-of-functions-by-category-ffa148e9cd0/web) provides a reference for roots, logarithms and angle conversions.

**Interaction.** Add a Math group to the existing ƒx suggestions. Start with SQRT, LN, LOG with an explicit base, SIN, COS, TAN, RADIANS and DEGREES. Display argument count, units and a small example. Keep radians as the formula convention. Write conversions into the expression so copying never changes meaning with device preferences.

**Acceptance.** ROUND(SQRT(2), 3) yields 1.414. SIN(RADIANS(30)) is approximately 0.5. Negative roots, nonpositive logarithm inputs, a base of one, invalid arity and nonfinite results produce explicit errors. Keep the language allowlisted and bounded. Preserve old unsupported imports and original cached data until the user explicitly replaces or converts them. Keep the existing calculator separate.

## 2 · Conditional formatting

**Reference.** [Numbers cell conditions](https://support.apple.com/guide/numbers-ipad/highlight-cells-tan93f5de5c3/ipados) use ordered rules and a winning match. Craft’s alternating band and manual tint commands alone do not establish value-based rules.

**Interaction.** Select cells → Style → Rules → New rule. Initially offer numeric comparisons, text contains, blank and error. Show the target, a condition, a text or fill change, optional symbol and live match count. Allow reordering, disabling and removing a rule. A matching rule temporarily overrides only its chosen properties. The first matching rule wins. Underlying direct formatting, header and band colors return when it stops matching.

**Acceptance.** In D2:D4, greater than 200 marks only the $360 cabin. Editing its source to 180 clears the highlight. Compare evaluated, unrounded values. Recalculate changed dependents, never on every scroll. Keep rule targets aligned after sort, insertion, copy and undo. Provide a spoken description and a noncolor cue. PDF should retain the resolved appearance. Plain exports keep values.

## 3 · Charts

**Reference.** [Numbers chart selection](https://support.apple.com/en-ca/guide/numbers-ipad/tan1c3c6123b/ipados) links a chart to table data. For Docs, a chart should remain readable alongside the paragraph it supports.

**Interaction.** Select labels A2:A4 and amounts D2:D4 → Insert Chart. Preview a horizontal bar, column or line chart. Label the series, choose header treatment, review skipped cells and add a caption and accessible summary. Insert an anchored object with Edit Source, Change Type, Show Data and Remove. A detached image should require an explicit snapshot action.

**Acceptance.** Graph 140, 360 and 140 with a zero baseline for bars. Exclude the total. Preserve label/value pairings through sorting and moving. Blank is a gap, zero is plotted, and errors are counted. A missing source offers Relink and Remove. Never silently substitute cached values. Use bounded rendering, export accessible labels and a PDF graphic, and provide a text summary for plain export. Reopening or undoing a deletion restores the original link.

## 4 · Cross-table formulas

**Reference.** [Numbers formula references](https://support.apple.com/en-is/guide/numbers-ipad/tan727173a8/ipados) can qualify a cell with its table. Veritas currently resolves ordinary references within one grid.

**Interaction.** Add Choose Table in the reference picker. Restrict the first version to another ordinary table in the same Text Note. Show a named source chip, address and Jump to Source. Differentiate duplicate table names. The screen’s chip is a visual proposal, with serialization still to design. Resolve by stable table and cell identity, including after a rename.

**Acceptance.** Budget D5 divided by four returns 160. Editing the source updates the dependent table. Detect cycles across tables, enforce a whole-document calculation budget and reject stale results. A deleted source produces #REF! with a repair action. Test duplicate table versus duplicate whole note, moved cells, relative paste and undo. Cross-note references need separate privacy, sharing and recovery decisions. Single-note exports must never pull unrelated records into a file.

## 5 · Handwriting inside cells

**Reference.** [Craft drawings and Scribble](https://support.craft.do/en/write-and-edit/drawings) and [Numbers drawing support](https://support.apple.com/guide/numbers-ipad/add-and-edit-drawings-tanfd0ff84ac/ipados) demonstrate drawing and text entry. A recoverable mark attached to a particular cell is the extension.

**Interaction.** Offer Write in Cell on a single unlocked cell. Open an expanded PencilKit pad with Undo, Erase, Cancel and Keep Ink. Leave typing and system Scribble available separately. Optional offline recognition displays the original mark beside an editable candidate. Offer Use 360 only after confirmation. Preserve the mark and ask before replacing any value. Protect formulas. Ink-only cells contain no inferred numeric value.

**Acceptance.** Recognition failure leaves ink available. A later ink edit flags a previously accepted number for review and never silently changes arithmetic. Preserve strokes and tool data after resize, erase, sort, duplication, reopen, undo and restore. Avoid a live canvas per grid cell. Test pressure, hover, stale callbacks, dark paper, scrolling and both panes on a real iPad. Include an accessible description, visible PDF ink and explicit export handling when the format can carry only text. Retain original ink in native backups.

## 6 · Merged cells

**Reference.** [Numbers merge behavior](https://support.apple.com/guide/numbers-ipad/merge-or-unmerge-cells-tan834b645e7/ipados) illustrates how a merge can change value types. For Veritas, prioritize reversible geometry and exact source retention.

**Interaction.** Show Merge for one rectangular selection inside a consistent header or body region. Preview the resulting span. For the first version require all covered cells except the leading cell to be empty, free of incoming references, attachments and formulas. Reject overlapping spans, disjoint selection and locked tables. Explain which cells block the command. Offer Unmerge from the same menu.

**Acceptance.** B2 and C2 in the sample hold 4 and $35.00. The merge is blocked without mutation. Store span metadata over original identities. Preserve widths, styles and covered cells. Define Tab order, selection expansion, accessibility coordinates and PDF geometry. Block partial sort, paste, insert, delete or conversion across a span until each operation supports it. Preserve unsupported workbook data. Require full round trips and an older-reader guard before enabling writes.

## Shared decision gates

Prototype with synthetic fixtures first. Specify missing-source behavior, cancellation, compatibility, undo, performance limits, indexing, backup, accessible alternatives and export degradation for each feature. Add new permanent regression cases before implementation. Reuse TB-05–21, BL-01–12, BK-01–12, UN-01–12, ST-01–07 and applicable input, eraser, flicker, accessibility, search and layout rows. A new presentation must not silently reinterpret existing spreadsheet content. The six ideas are independent of Phase 8B approval.
