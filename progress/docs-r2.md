# Phase R2 · Writing around objects and finding commands

Baseline [R1](docs-r1.md) at `f4a5730402e61ec9dd85bcc6831780c92ba2ea57`. [R0](docs-r0.md) records the owner-identified Build 328 failure and the original replay. R2 covers DI-01, DI-02, DI-04, DI-05, DI-09 and DI-10 with retests for DI-03, DI-06 through DI-08, DI-11 through DI-13, BM-10, BM-14, CL-96, DT-11, DT-12, KA-07, DA-01, DA-03 and PF-30. Keep issue status open until Apple and device results exist.

## What failed and what to compare

The annotated example puts `/ga` above the table while Gallery is below. The recording also shows a Collection search. The old catalogue grouped nonexact results in declaration order. Toggle's `collapse` keyword matched `coll` ahead of Collection. The old editor shifted an anchor at the insertion point by the full UTF-16 length. That is correct when text belongs above a table. An empty document has just one text position even when its table has two visible sides. Without the hit position the same transform could move the table below a query intended to follow it. This is a reproducible source ambiguity. Only a runtime trace can identify which event occurred on the recorded device. A stale installed body is a separate [R1 check](docs-r1.md).

| Surface | Preserve | R2 contract and failure signal |
|---|---|---|
| Ordinary caret and selection | Native text selection, links, list editing, marked input, shared edit transform | Text before an object moves its offset once. A three-unit insertion at 8 moves 8 to 11. An ordinary selection change, new hit, undo, reload, route change or stale revision must never reuse a prior gap. |
| Below or between objects | Same mounted editor, paragraph identities, visible ordering, photo rows | [Writing boundary](../App/Sources/Editor/DocsWritingBoundary.swift) records the owner, parent, left and right IDs, offsets and subtree end. The [editor](../App/Sources/Editor/TextDocumentEditorView.swift) resolves the hit from the current pane's live frames. A native text line keeps its own hit. The first eligible empty sibling at the same depth wins. Reject tasks, occupied rows, cards, hidden content and other parents. An object on an open page heading targets its first child position. Never search ahead through blanks. |
| No reusable sibling | No document write or undo step from focus | Show a temporary caret and keep the original selection in storage until input. The first edit adds the separator and text together. Earlier anchors stay fixed. A stack sharing the owner gets a separate trailing row for the displaced IDs. Later offsets move once. Preserve emoji, RTL, CRLF neighbors, links and block IDs. Reject stale work. |
| Write Below, Done and keys | Grid Tab and Return continue to extend edges. Escape from a cell retains the existing grid selection. Classic keeps its earlier writing path. | Modern Write Below for tables and Collections uses the same destination. Done ends cell editing first, then closing the selected unlocked anchored table enters writing. Down at an anchor enters the gap. Up or Backspace leaves a virtual gap without deleting the previous row. Test software input, hardware navigation, marked input and paste separately. |
| Explicit insertion | Existing focused blank and separate Undo for intentional creation | A valid Pageless double-tap uses the right row’s depth. A tight seam inside a stack requires the same two object IDs on both taps. New Cell Block after a subtree uses the selected root's depth. An independent object in a stack uses its own position. Dismissing the chooser keeps the intentionally created blank. Single focus, interruptions and word taps must create none. |
| Insert and cancellation | [R1](docs-r1.md) capture checks, original rich text, one history step per compound command | [Insert ticket](../App/Sources/Editor/DocsInsert.swift) prepares the blank in the candidate only. Repeated preparation uses the same IDs. Validate again before publishing. A delayed file or sketch belongs to the reserved block. Document-wide actions do not create a paragraph. An unused /calc keeps the query. Verify Escape, failure, retry, another pane and a changed destination. |

## Command matrix

These are Veritas rules to test. The earlier comparison identified lookup candidates, without proving Craft's exact ordering in every context. Compact + offers Table, Image, To-do, Page, Link, Task, Code, Collection and Audio when available. All opens the full list. Nonempty search crosses categories. Clearing returns to the branch. A slash is recognized at a line start after optional whitespace, with a collapsed caret and no composition. Prose, URLs, file paths and a selection do not trigger detection. A slash menu and Insert use the same eligible body catalogue. Inspect category, label, hint, symbol, selection tint and Return indicator at iPadOS 17 and large text sizes.

| Context | Default surface | Search and restriction | Target and cancellation |
|---|---|---|---|
| Empty body | Compact + or full slash | All eligible body entries, including Collection creation with no saved views | Current caret. Dismiss leaves typed text or the untouched empty Doc. |
| Prose or link | Native typing and + | Inline prose slash stays literal. Start a line or search from +. | Preserve surrounding attributed runs, URL and selection. |
| Text selection | Native editing and formatting menu | No slash while the range is nonempty. + uses the captured range for eligible operations. | Formatting acts on the selected runs. Cancellation leaves them intact. |
| Multiple blocks | Selection bar and organizer | Body search unavailable during block operations. Finish selection or choose New Cell Block. | Explicit blank follows the selection. Escape keeps it focused. |
| List item | List controls and + | A visible list marker counts as text before slash. Use + or an empty line. | Preserve marker, depth and list Return semantics. |
| Task | Checklist and task controls | Task and reminder aliases use the task route. No slash inside an existing nonempty marker. | Keep task metadata and dates on cancel. |
| Page or folded outline | Active visible page | Same body search. Hidden descendants and preview rows cannot receive body edits. | Maintain parent and route. Changing the route invalidates a captured result. |
| Object gap | Virtual caret or eligible empty sibling | Body search follows the first slash on its own line. + may be opened before typing. | Cancel before input leaves the original IDs. A typed query remains on its own line when dismissed. |
| Table cell | [Cell command list](../App/Sources/Editor/DocsCellSlash.swift) | C01–C13 cover row and column insert, move and delete, formula, clear content and clear style. Invalid edges have a reason. Body choices stay outside the cell. | Verify table, cell and revision. Escape preserves cell input. |
| Formula | Formula draft and reference controls | Leading equals suppresses cell slash search. Division is literal. | Preserve the source cell on cancellation. |
| Collection record | [Record editor](../App/Sources/Editor/DocsRecordPage.swift) | A final line matching a prefix of /cover offers cover actions. The record uses its own controls. | Consume only the matching token on success. Cancellation keeps draft text. |
| Reading, title, composition | Native owner | No body insertion in Reading, title focus or marked text. | Keep text selection and composition. Resume normal editing only when eligible. |
| Missing capabilities | Filter before ranking | Scan needs a supported scanner and handler. Excerpt requires a copied linked excerpt. Manage requires + and an existing placement. An unavailable query with no results has a reason. | Camera, microphone and file picker denial must preserve the query. Test denial separately from hardware absence. |
| Classic and Split | Existing Classic entry and independent pane controls | Same catalogue ordering. Modern writing boundaries stay in modern Docs. | Check receiving responder, note, revision, route and peer sentinel before and after cancellation. |

### Search order and Return

The [catalogue](../App/Sources/Editor/DocsInsert.swift) keeps declaration order inside each tier. Exact command or title wins, followed by exact alias, command or title prefix, layout phrase, word prefix and substring. Explicit dimensions take priority. Short `co` is a Veritas alias chosen for Collection. Use `/code` and `/collapse` for the other leaves. The expanded Collection rows expose the layout label, subtitle, selection and a symbol fallback. Do not infer correct rendering from the presence of an SF Symbol name.

| Input | First action on touch or Return | Also check |
|---|---|---|
| `/co`, `/col`, `/coll` through `/collection` | Collection table picker | At `/coll`, Collection, Gallery, Kanban precede Toggle. Type one character at a time. |
| `/ga`, `/collection g`, `/gallery collection` | Gallery picker | Create, place a compatible saved view or cancel. |
| `/kan`, `/kanban c` | Kanban picker | Check columns and icon. |
| `/ta`, `/tab`, `/tabl`, `/table` | Table chooser | Eight square presets 2 through 9 follow the chooser. Preserve custom size and worksheet import. |
| `/3x4` | Insert three rows and four columns once | Try 1×1, 9×9 and invalid bounds. |
| `/page`, `/page c` | Page, Page card respectively | Keep Page Break and Wide Page searchable. Check the inline title and child. |
| `/brea` | Insert Page Break | Check first subsequent character and two Undo steps. Print pagination remains R6. |
| `/collapse`, `/code`, `/content` | Toggle, Code Snippet, Content Templates | Confirm search, arrows, Return, Escape and Back with the correct field focused. |

## Verification and handoff

Run [the regression guide](../Regression/README.md). The [four catalogue and boundary tests](../Regression/iOS/DocsInsertTests.swift) and [four mounted tests](../Regression/iOS/DocsInsertionWorkflowTests.swift) require separate Apple results. The portable inventory test rejects missing results. It does not run UIKit. The R0 probe deliberately uses the raw nearest position. The R2 workflow invokes the same gap handler as a tap and submits the top match without an arrow. Compare `boundaryHit` point, native position, line fragment, preceding and following object IDs, scroll, original and pending offsets against the captured token, candidate, live body and fresh disk read. Separate a changed viewport from a changed anchor. Keep traces synthetic.

1. On a disposable blank Doc insert `/tab`, finish A1, tap just below and type `/ga`. Confirm with Return. Require the grid above the query throughout, then a single Gallery below, no token, immediate next key, Undo, Redo and offline reopen. Repeat `/coll` by touch in the opposite pane. Check PDF order.
2. Repeat with equal-offset objects, repeated blank rows, folded and nested pages. Type above, between and below. Check paste including styled text, emoji, Arabic, dictation, Pencil Scribble, marked text, replacement and deletion across the boundary. Try mouse, tap, Write Below, Done, Up, Down, explicit blank, + cancellation, picker failure and retry. Watch for caret overlap or duplicate Undo.
3. Check both orientations, docked and floating keyboards, zoom, VoiceOver, dark and light, Classic, Reading and an unchanged handwritten peer. Compare Library counts, Subjects, Dividers, tags, normal Whiteboards and handwritten Pages before and after. Follow the [permanent cases](regression-tests.md) for full acceptance.

Retain device results as open until observed. No shared helper, storage migration, handwritten editor or Library change. Revert only the local R2 commit to restore R1. Continue separately with R3 gestures when authorized.
