# Docs 8J.2 · Pages, cards and toggles

Base `a3ffe681171b05c7ef4bf9b4e0b57a713502de1e` on codex/craft-tables. Reopen BM-09 and BM-10 for build 278. Preserve BL-01 through BL-12, BM-03 through BM-08, BM-12 through BM-14, DI-06, DI-09, DI-10, DS-09, TK-09, KA-07, DA-05 and PF-30. Add BL-13 through BL-15.

## Before changing the editor

| Baseline | Parity requirement |
|---|---|
| One mounted TextKit body and full RTF | Keep indices, text selection, anchors, search, exports and backups in full-document coordinates. Project visible rows locally to each pane. |
| Page or Toggle title sheet and checked insertion | Keep validation, cancellation, retry, compound history and original Classic form. Modern Docs get inline drafts. Preserve the build 273 first-edit and build 275 Page search fixes. |
| Organizer page tree and folds | Keep the organizer and keyboard routes. Add inline disclosure, breadcrumbs and return context without replacing the live text view. Preserve sibling moves and reject hidden targets. |
| Named Page card previously inserted a plain page | Keep a single page identity and store optional presentation. Duplicate only on request, rebinding copied local links. |

Back up native notes before reverting this unit. Earlier builds can read page text and hierarchy but can drop new card settings when saving. Preserve the WIP branch and keep the 8J.1 organizer alternative.

## Build 278 · keep BM-09 and BM-10 open

The supplied Debug report lists 154 hosted tests and three failed assertions in DocsInsertionWorkflowTests. No build SHA is inferred. The direct manipulation tests passed in this report.

- BM-09 · testThreeParagraphRangeMenuDeleteUndoAndReopen picked through “Thi” and left “Fird”. Its UTF-16 end was computed before RTF installation. Composition of e plus an acute accent can shorten the installed text by one unit. Measure the installed string, assert equivalent content and identical block IDs, and retain the exact “Th”, “Fiird”, link, undo and reopen expectations.
- BM-10 · testPagelessGapAndAccessibleInsertBelowKeepSeparateUndo could not resolve a point between the heading and next paragraph. The report has no fragment coordinates. Relying on paragraph spacing and a newline caret proved insufficient. Reserve 12 points below used ink on terminal lines in modern Pageless Docs. Bound the hit region with the upper line caret and the next used fragment. Reject both line centers, exclusion paths, previews and hidden neighbors. Verify real measured space, accessible insertion, chooser dismissal and separate undo on Apple.

## What to inspect

| Recording and sample | Implementation and expected behavior |
|---|---|
| V30 11–26s and 50–65s | [Insert picker](../App/Sources/Editor/DocsInsertPicker.swift) shows Page Title or Toggle Title at the caret. Blank names cannot commit. Cancel leaves the command recoverable. Return or the checkmark commits once and advances to the first child. Page opens with breadcrumbs. Back restores parent scroll and both selection endpoints by block ID and UTF-16 distance. |
| V05 17–23s, V09 53–60s, V32 31–40s | [Editor](../App/Sources/Editor/TextDocumentEditorView.swift) and [direct controls](../App/Sources/Editor/DocsDirectBlocks.swift) keep one editable body. Group siblings into a page, ungroup, move into a container, and find renamed pages in the outline. Page changes slide horizontally. Reconcile a missing path at its nearest surviving page and notify the reader. |
| V06 57–63s, V34 42–67s | [Page flow](../App/Sources/Editor/DocsPageFlow.swift) maps each pane's visible paragraphs to the original body. Toggle triangles rotate in place, nested rows indent, reserved heights and anchored placements disappear together. Hide glyphs and backgrounds of closed subtrees. Preserve offsets and skip invisible drop targets. Respect Reduce Motion. |
| V31 7–28s and V02 15–37s | Select a page, then Style → Page or Card. Long-press Style also reaches [Configure Card](../App/Sources/Editor/DocsPageCard.swift). Swipe five sizes with page dots. Try text, emoji, image and text, photo, image stack or none. Adjust the count, pick a local backdrop, reset or cancel. Apply Style commits one presentation change. Preview images come from up to six anchored descendants. |
| V33 12–25s | [Links to This Page](../App/Sources/Editor/TextBlockBacklinks.swift) checks local and other Docs links to the current page and shows nested source paths. Revalidate on open. [Duplicate](../Packages/VeritasKit/Sources/DocumentModel/TextBlockPlan.swift) assigns fresh IDs and rewrites only references within the copied subtree. |

[Recording index](docs-8g-recordings.md) · [Queue](docs-8g-work.md) · [Permanent tests](regression-tests.md)

## Data and limits

Optional TextBlock.card preserves old notes. [TextPageStyle](../Packages/VeritasKit/Sources/DocumentModel/TextPageStyle.swift) defines sizes and preview settings and remaps filenames. Apply uses the existing image preparation and deduplicated asset store. [Native archives](../App/Sources/DocumentIO/PDFAndExportManager.swift) collect Docs card backgrounds. Flat PDF and RTF exports retain the full body without reproducing interactive tiles. Local color presets and Photo Library supply backgrounds. No remote image catalog or subscription controls. Existing print breaks, Classic forms, other canvas modes and CI configuration stay unchanged.

Visual measurements and easing are implementation estimates. Compare the title row, selection popover, preview layout, transitions, scroll position, dynamic text and focus against the clips on iPad. Native PDF file cards remain in M4. Carry remaining differences into the N1 review.

## Verification

- Run [the regression guide](../Regression/README.md). Start with TextBlockTemplateTests, DocsBlockOrganizerTests and DocsInsertionWorkflowTests. The new fixtures cover copied internal and external links, older notes, archive asset bytes after cleanup, three same-named pages, missing ancestors, selection after a child grows, folded anchors, drop targets and scoped backlinks. Follow with the complete package and hosted suites. See [handover](handover.md) for status.
- **iPad journey 1** · In Pageless Docs, double-tap a gap, try Cancel then create three nested pages named Same. Type into the deepest page, add a photo and a table, follow a link back, rename a page and use Back and the outline. Check the parent selection and scroll, affected preview, three-paragraph text selection, undo and reopen.
- **iPad journey 2** · Group two siblings, use Style → Card, swipe to wide, try a photo stack, cancel then apply a background. Duplicate, edit the copy, toggle a containing section, move a child and undo. Reopen and restore a native archive. Check that only the copy changed, anchors reappear once and the other Split pane stayed put. Repeat key transitions with Reduce Motion and confirm Reading has no editing actions.

## Build 279 follow-up

Work plan on `7b4393054984421db80c7cb7e245fea768874c76`. The supplied log has no confirmed checkout SHA. It shows BM-09 passing, along with nested creation and card archive coverage. Reopen BM-10, DI-03, DI-06, DI-09 and BL-13. Preserve DI-02 and DI-10, native selection, the existing one-step insertion, body revision and pane guards. No K1 changes.

| Baseline and evidence | Preservation and repair |
|---|---|
| The inline title disappears but the slash menu does not return. The test times out and reports a container transition failure during cleanup. | Keep the title draft, Return, Escape, validation, placeholder and retry. Reuse the pane-local Insert input so Cancel can release just this request's responder. Preserve the other pane's focus. |
| Paragraph spacing alone failed in 278. A terminal line reservation in 279 still left the upper caret ending at 47.5 and the next starting at 45.5. | Keep 12 points of actual space. Exclude that space from terminal caret geometry in modern Pageless Docs only. Keep the native caret elsewhere, block IDs, content, RTF and all existing gap assertions. |

Rollback this follow-up together to the 8J.2 base. No storage migration. Retain the open cancellation and gap cases if rolled back.

The 160-test Debug run had four failures across two tests. The log records the symptoms, without a responder trace or used-rectangle measurement. The repair addresses both mechanisms and leaves the cases open for Apple verification.

- [DocsInsert](../App/Sources/Editor/DocsInsert.swift) shares the UIKit search input with [inline titles](../App/Sources/Editor/DocsInsertPicker.swift). Each request has a weak reference to its own field. Explicit cancellation releases that field and attempts validated restoration before disappearance. A successful save releases the field before the child jump. Other responders keep focus. Search keeps arrows and composition handling.
- [DocsTextBoundaries](../App/Sources/Editor/DocsTextBoundaries.swift) and [WordUndoTextView](../App/Sources/Editor/TextDocumentEditorView.swift) share a terminal-line check. Add trailing space after the taller of the proposed and used line heights. Clamp only a caret reaching into the reserved band. Preserve existing projection and exclusion checks. No document writes or saved paragraph formatting changes.
- [DocsInsertionWorkflowTests](../Regression/iOS/DocsInsertionWorkflowTests.swift) now records both caret and fragment rectangles on gap assertion failures. Check the distance against the actual installed font and verify both line centers remain ineligible. Test the receiving title and body responders, Escape, retry, other-pane focus and Return through the real input delegate. End editing before detaching the test host. Repeat the full suite per the [guide](../Regression/README.md).

After a green build, one short device check is enough for this follow-up. In a disposable Pageless Doc type /page and cancel. Check that the same menu and caret return. Dismiss the menu and double-tap the gap below a heading. Type in the new blank and undo twice. Confirm the original paragraphs and caret.
