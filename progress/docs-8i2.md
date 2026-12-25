# Docs 8I.2 · Selection, gaps and the type chooser

[Queue and references](docs-8g-work.md#i2) · [8I.1 catalogue](docs-8i1.md) · [Permanent cases](regression-tests.md) · [Runner](../Regression/README.md)

Base `07bdcf4b7cb314cb0db0745ec3314dba066fae6f` on `codex/craft-tables`. Scope is Docs. The library format, other canvas modes and CI configuration are unchanged.

## Build 275

The supplied Debug simulator log shows 136 of 137 hosted tests passed. It contains no commit SHA. Both Page history journeys and the named Card and Group routes passed. The single failure was DocsInsertTests.testCategoryReturnAndCaretPlacement at line 98 in that version. Structure returned page, pageBreak and card for `pag`. The general substring search still used the Page card title after the keyword was narrowed. [DocsInsert](../App/Sources/Editor/DocsInsert.swift) now uses Card for single-word search and retains the displayed title for multiword input. Multiword aliases must begin at a keyword boundary so “subpage child” cannot capture “page c”. Preserve the existing expected results, Back, scroll and caret checks. Run testPagePrefixAndCardAliasStayDistinct as well.

## Ownership and parity

| Input | Before | 8I.2 |
|---|---|---|
| Text handles | One native attributed body with link and excerpt actions | Preserve native selection, suggested actions, links and the existing keyboard bar. Add Blocks actions and compact selection formatting. A stale selection publication cannot overwrite the current pane. |
| Paragraph gap | Multi-tap fallback could select nearby text | Editable modern Pageless uses a 12 pt minimum paragraph spacing in layout only. Retain larger authored spacing. UIKit times the pair. Check both contacts against the same live UTF-16 boundary, stable neighbors, revision, edit generation and pane width. Exclude wraps, page breaks, reserved object regions and active selections. Avoid centering an already visible gap. |
| Exact location | Empty sibling follows the selected subtree | Insert before the right neighbor at its depth for a gap. Preserve the existing sibling action for Insert Below and New Cell Block. Reuse RTF validation, anchor remapping, save, history and focus. A failed save must leave the old body installed. |
| Type choice | Organizer can reserve an editable sibling | Keep the same slot for block commands. Expose Select Block, Insert Below and New Cell Block – Choose Type in the edit menu and VoiceOver. Cancel or Escape leaves the slot ready for typing. The organizer retains circles, gutter, grip, drop preview and sibling selection. |
| Protected edits | Body uses full storage. Pages and folds project rows only in the organizer | Check the selection against the block index, projected rows when folded, live anchor offsets and inline attachments. Native replacement preflight offers Cancel or Continue. Recheck the body, owner, revision, selected range, block identities and offsets before applying. Inline attachments can be removed. Anchored objects follow the edited text. |
| Objects | Photo move and resize wrote model geometry per tick and lacked cancellation cleanup | A local draft starts at the resolved Y. Keep wrapping previews and aspect ratio. Check the original photo and owner on release. One history step on valid release. Clean up on cancellation, disappearance, background, mode or revision change. Reuse existing table and divider guides. |

[Coordinator and pane](../App/Sources/Editor/TextDocumentEditorView.swift) · [Gesture and boundary checks](../App/Sources/Editor/DocsTextBoundaries.swift) · [Plan](../Packages/VeritasKit/Sources/DocumentModel/TextBlockPlan.swift)

## Verification

- Run the portable and full commands in the execution guide. [TextBlockTemplateTests](../Packages/VeritasKit/Tests/VeritasKitTests/TextBlockTemplateTests.swift) cover child and outer positions, CRLF, a linked emoji, RTL, a floating photo and an anchored table.
- Run [DocsInsertTests](../Regression/iOS/DocsInsertTests.swift), [DocsBlockOrganizerTests](../Regression/iOS/DocsBlockOrganizerTests.swift) and [DocsInsertionWorkflowTests](../Regression/iOS/DocsInsertionWorkflowTests.swift) in Debug and Release. The mounted journeys use two disposable panes, TextKit layout, accessibility command dispatch, Escape, text history and fresh store reads. Programmatic ranges and hit tests cannot establish gesture behavior.
- **Short owner check after a green build.** In one disposable Pageless Doc with three paragraphs, select a word, extend into paragraph three and back. Double tap the gap between one and two, type and undo twice. Expect one new editable blank, then the original three paragraphs.
- **Device review for acceptance.** Repeat BM-03 through BM-05 and BM-09 through BM-11 on both sides, rotated and single pane. Include a multiline wrap, links, emoji, RTL, dividers, IME, floating photo, anchored table, Collection and an expanded page with a folded ancestor in the organizer. Copy, format, cut, undo and reopen. Cancel a warning, change panes and confirm no stale action. Check accepted replacement and undo. Exercise VoiceOver, docked and floating keyboards, search dismissal, background and scroll stability. Check DI-10 with Page and Table. Keep Reading selectable and read-only, print separators inert and Classic layout unchanged.
- The warning applies to edits sent through the native replacement delegate. Verify rich paste, dictation, composition and cut on device, including edits delivered directly to storage. The delegate supplies a string for a confirmed replacement. Rich clipboard formatting on that path is unverified. No physical touch or Apple pass is claimed.

## Handoff

Review the build result for the published SHA with the owner. Keep the first failing ID open. The next planned scope is [8I.3](docs-8g-work.md#i3). Roll back the 8I.2 commit as a unit if required, retaining 8I.1 and 8H.2. The search change and regression can be retained independently. Existing documents need no conversion.
