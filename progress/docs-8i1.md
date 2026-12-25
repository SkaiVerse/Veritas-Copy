# Docs 8I.1 · Command catalogue and entry points

[Scope](docs-8g-work.md#i1) · [References](docs-8g-recordings.md) · [Insertion lifecycle](docs-8h2.md) · [Permanent cases](regression-tests.md#di--docs-insertion) · [Execution guide](../Regression/README.md)

Base `2a13642392aaf70ad31a956f4a7c856c99932415` on `codex/craft-tables`. The owner requested starting during the 8H.2 rerun. Its build 273 history repair remains unverified here. Preserve the original keyboard, Page and mixed undo tests.

## Entry points and parity

The original [catalogue](../App/Sources/Editor/DocsInsert.swift) contained 31 entries. All retain their order, IDs and search terms. The 21 additions follow them. The compact + strip still exposes frequent choices. All, Classic Insert and Control–Command–I open the same searchable catalogue. Slash uses the body as its search field. Known title prefixes such as /page b are allowed. Paths, ordinary prose and unsupported phrases stay literal. Read-only and marked input guards remain in force.

| IDs | Result and focus |
|---|---|
| text, h1, h2, h3, h4, mono, todo, bullet, number, divider | Existing TextKit paragraph and list operations. A single numbered line changes its prefix without reconstructing the remainder. |
| table, customTable | Pick or import a size. A valid dimension such as /3×4 carries its own grid parameters. Dedicated quick Table remains 3×3. Both use the captured target and activate the first editable cell. |
| image, file, scan, excerpt | Existing photo, image-file, scan and linked excerpt payloads. An unavailable scan or empty clipboard gives a reason when searched. Keep original provider and permission behavior. |
| link, audio, calc | Link prompt at the captured selection, recording start or stop, or calculator. |
| page, toggle, task, template, code, equation, pageBreak, whiteboard | Native title and child, task details including reminders, content templates, source or math editor, print break and the existing embedded board. |
| collection, gallery, kanban, manage | Compatible saved views and management of existing placements. Manage requires + and an existing placement. |
| bold, italic, underline, strike, callout, clear | Text selection or typing traits. Block and Callout resolve to one shaded paragraph. Body removes the matching shade. |
| yellow, mint, unmark, blue, red, green, serif, sans, larger, smaller | Highlight, remove highlight, text color, font family or size. |
| focus, date, today | Toggle writing focus or insert a localized inline date. Date opens a calendar. Today inserts directly. |
| card, group | Page and section structures with a named child area. From Block Commands they wrap the selected subtree. Full visual card treatments and nested navigation belong to J2. |

The [editor](../App/Sources/Editor/TextDocumentEditorView.swift) uses the stage caret anchor and receiving scroll viewport. The existing keyboard guide also reports a floating obstruction. The menu chooses an available side when one fits. Category Back restores the previous highlighted row and scroll ID. A changed query resets invalid positions. Escape backs out of a category, then dismisses. An unrecognized slash command is never consumed on dismissal.

In the [organizer](../App/Sources/Editor/DocsBlockOrganizer.swift), select one block and open the ellipsis for Block Commands. The plus-square button in the selection bar is New Cell Block. A [block plan](../Packages/VeritasKit/Sources/DocumentModel/TextBlockPlan.swift) inserts one blank sibling after the selected subtree or sibling range. This is an undoable edit before the chooser opens. Dismissal keeps the blank. [Structural insertion](../Packages/VeritasKit/Sources/DocumentModel/TextBlockTemplate.swift) fills that specific empty ID. Ordinary insertion retains the previous template behavior. Existing document encoding, shared assets and all other canvas modes are unchanged.

## Verification

1. Run `python3 Regression/check.py --full` on macOS. Include [catalogue and geometry](../Regression/iOS/DocsInsertTests.swift), [hosted workflows](../Regression/iOS/DocsInsertionWorkflowTests.swift), [block selection](../Regression/iOS/DocsBlockOrganizerTests.swift) and [template ownership](../Packages/VeritasKit/Tests/VeritasKitTests/TextBlockTemplateTests.swift).
2. The catalogue test resolves all 52 IDs and a parameterized table. The hosted loop invokes formatting and focus, checks text and Undo after reopening the store, and adds calendar cancellation, page card and group journeys. Confirm the primary and secondary sentinel notes remain isolated. Compare the first divergent lifecycle event if a Page or keyboard case fails.
3. On iPad use DI-01 through DI-11, DS-02, DA-05, TB-01, BM-07, KA-07 and AC-12. Include docked and floating keyboards, scrolling with long filters, software and hardware Return, composition, dictation, VoiceOver and high text sizes. Check continuation, list exit, exact style, selection and anchor ownership. Exercise photo, Files, scan, microphone refusal and recording stop with disposable data. No visual, provider or complete per-leaf acceptance claim follows from catalogue resolution.

## Remaining boundaries

Inspect the owner's Apple result before calling this verified. I2 covers direct gap gestures, native cross-block selection and full in-place chooser behavior. I3 adds styling depth. J2 handles card appearance and page navigation. [L1](docs-8g-work.md#l1) owns empty-library Collection creation and interrupted-write recovery. Dedicated sketches and broader file support remain in M6 and M4. Avoid switching on unsupported actions without real handlers.

Rollback this slice as one reviewed revert including the editor, picker, guide, organizer and two Docs model helpers. Retain prior regression evidence and preserve any content already inserted. There is no migration.

## Build 290

DI-02, DI-08, DI-09 and BM-10. The supplied Debug run passed 195 tests. Release failed only testInsertSearchReturnUsesLatestArrowAndCapturedCaret at the immediate field lookup. The body emits the menu checkpoint during updateUIView. The search control requests focus separately in didMoveToWindow. The old observation did not establish that the control had mounted or taken focus.

Both keyboard workflows in [DocsInsertionWorkflowTests](../Regression/iOS/DocsInsertionWorkflowTests.swift) now wait for the labelled field in the same window to own first responder. They yield between checks, fail with focus diagnostics at the deadline and never request focus on behalf of the app. Keep the menu checkpoint, arrow dispatch, Return, captured offset, Escape, reserved blank, save and sibling assertions. Repeat Debug and Release and check hardware keyboard focus in both panes. No app or data change. Reverting restores the premature lookup.
