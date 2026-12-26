# Q6 · Writing, appearance and retrieval

## Before editing

Base 67d82e3 on codex/craft-tables. Docs only. Preserve Q1–Q5 pane ownership, navigation, inline tags, calendar and the uncommitted calculator query. No Library, shared schema, Pages or White Board changes. Apple build and device rows remain open at the owner's request.

| Case | Existing capability and risk | Q6 work and preservation |
|---|---|---|
| BM-15 | Native selection spans paragraphs. A typed bracket can replace selected text. | Wrap ordinary selections in one history step. Preserve rich runs, marked text, gap insertion, chooser cancellation, list continuation and keyboard undo. |
| IX-24 | Inspector, body and tables use different matching paths. | Share literal rules across scopes and replacement. Retain Classic, table locks and formula protection. |
| IX-25 | Body offsets can move. Q4 navigation, backlinks and record routing already exist. | Resolve live owners, show paths and explicit search destinations. Keep history and read-only protection. |
| DS-17 | Presets and document drafts exist. Title comment conflicts with the tested 50 boundary. | Named local styles, opt-in defaults, page inheritance and title boundary tests. Preserve existing notes and templates. |
| AC-14 | Six code languages and block equations. | Check source preservation. Record separate proposals without assuming rendering. |

Indirect checks include BM-10, DI-01, DI-09, DI-10, DI-13, TK-07, WD-01 through WD-03, IX-03 through IX-08, IX-16 through IX-23, DS-13 through DS-16, AC-01 through AC-06, KA-05, ST-06, PF-30 and BK-01. Avoid timestamp delays, stale offset jumps and global search writes. Roll back only the Q6 commit and ignore its device preferences. Retain the prior five commits and all user documents.

## Handoff and acceptance

Use the [execution guide](../Regression/README.md), [case catalogue](regression-tests.md) and [Q5 notes](docs-q5.md). Run [DocsWritingRetrievalTests](../Regression/iOS/DocsWritingRetrievalTests.swift) and [DocsInsertionWorkflowTests](../Regression/iOS/DocsInsertionWorkflowTests.swift) with the full Apple suite. The Windows inventory counts cases. It does not execute Swift, simulate input or establish visual parity.

### Q6-01 | Selection and writing

In [the editor](../App/Sources/Editor/TextDocumentEditorView.swift) ordinary selected paragraphs use two descending insertions for opening parenthesis, square bracket or brace. Retain original runs, link spans, paragraph IDs, attachment offset tracking, inner selection and one text snapshot. Keep system behavior for a caret and active composition. Reject surrounding a list prefix, structural content or attachment. Native range selection and the block menu stay separate.

1. In both panes wrap part of three paragraphs containing a link, emoji, Hebrew and decomposed accents. Copy, undo once, redo and reopen. Confirm selection and the original link. Repeat with a collapsed section, a divider and a page card. Check marked Japanese input, spelling menu, symbol keyboard and shortcuts. No replacement of hidden content.
2. Double tap a visible gap, then select a block and use New Cell Block. Cancel the chooser. Confirm an empty focused paragraph directly below and one Undo per insertion. Check slash suggestions and cancellation, including unused calculator, keyboard Escape and Return.
3. Check [writing rules](../App/Sources/Editor/DocsWriting.swift) for Markdown, bullets, tasks, numbering, empty Return, continuation after toggles, Tab and Shift-Tab. Confirm 24 pt paragraph steps, depth 0 through 8, independent page hierarchy and unaffected neighbors.

### Q6-02 | Find and recovery

[Find options](../App/Sources/Editor/DocsFind.swift) feed [Inspector results](../App/Sources/Editor/DocsInspectorModel.swift), body highlights, stepping and table edits. This Page includes the current title, ordinary rows and sections, including folded ones, up to each descendant page boundary. Whole Doc includes nested pages. The root title and technical source are navigation results. The count and arrows refer to body and table matches. Calculated output can be located. Locked cells, page cells and formulas cannot be replaced. Body and table changes retain separate undo steps. Literal matching trims outer whitespace. Case and accents are insensitive initially. Whole Words treats adjacent letters, digits and underscores as part of a word. Arbitrary regex remains outside scope.

[The inspector](../App/Sources/Editor/DocsInspectorSidebar.swift) groups hits by Doc and ancestors. Row numbers disambiguate repeated names. Resolve activation by UUID. [Placed records](../App/Sources/Editor/DocsFindRecords.swift) search saved title, page text, text fields and URLs by placement, with cancellation, revision-aware opening, change notifications and read retry. Reading reveals the owning block. Records, filenames and technical source are outside bulk replacement. Use the filter menu to seed [Backlinks](../App/Sources/Editor/TextBlockBacklinks.swift) or [Library Quick Open](../App/Sources/Editor/DocsQuickOpen.swift). Quick Open keeps Q4 destination and tag search. It is not a full-text search of every Library note. Library Home search is unchanged.

1. Make duplicate nested pages, folded sections, a tagged paragraph, named file, code block, record and table. Find cafe and a literal dot-star. Toggle accent, case and word options. Step between matches, choose a specific hit, use Back, move and rename a page, delete a target and undo. Confirm path, highlight and options after history return. Test more than 250 hits and Show more.
2. Replace a repeated query with literal dollar signs in this page. Confirm sibling pages, formulas, page cells, locked tables and records remain intact. Undo each affected history surface. Verify tables and anchors after edits before them. Open a record, change it in the other pane, test unreadable storage and retry. Follow and remove incoming links. Repeat Quick Open with the same query, change tags and switch panes.

### Q6-03 | Reusable styles

[Style Gallery](../App/Sources/Editor/DocsStyleGallery.swift) and [local preferences](../App/Sources/Editor/DocsSavedStyles.swift) use docs.savedStyles.v1 on this device. Saving a named style is immediate. Choosing a style or Reset Design only previews a draft until Apply. Reset returns to standard style and original paper, including removal of cover and backdrop on Apply. Applied documents retain their own settings after style deletion. No photos, filenames, captions or focal positions travel in a style. An existing target photo takes precedence. [Folders creation](../App/Sources/Editor/DocsSplitBridge.swift) is the only default consumer. Existing documents, explicit templates, Daily and Library note creation keep their paths.

Child path menu > Page Width & Backdrop uses the nearest local ancestor override. Inherit Parent removes the local choice. Child overrides intentionally exclude shared RTF typography, ink, paper and separators. They do not export, sync or travel in backup. Deleting a style clears its default and child references. Independent per-page typography and portable overrides would require a separate storage and export decision.

1. Save, reject duplicate names, rename, reapply over a photo with a long caption, cancel and Apply. Check crop and separator. Set a default and create blank, template and Daily Docs. Try nested inheritance, local override and reset. Delete and reopen. Verify no old note or global theme changed.
2. Check [title tiers](../App/Sources/Editor/DocsPageStyle.swift) at 49, 50, 51, 99, 100 and 101 graphemes. Existing [8O evidence](docs-8o8-and-8o9.md) and [boundary tests](../Regression/iOS/DocsParityTests.swift) take precedence over a conflicting comment. Through 50 use bold 40/32 pt, through 100 semibold 30/26 pt, then medium 24/21 pt. Measure actual rendered weights and clipping on iPad.
3. In Content, Focus, Reading and Classic, portrait and landscape, single, slide-over, both Split roles and mixed handwriting Split, check 779/780 pt rail behavior, header, selection handles, pointer, one primary action group, slash categories and search, hints, popovers, keyboard clearance, dark appearance, VoiceOver, large type and Reduce Motion. Confirm unchanged Library, handwriting tags, drawing and both Reading spreads.

### Q6-04 | Technical writing audit

[Current model](../Packages/VeritasKit/Sources/DocumentModel/TextBlockContent.swift) supports plain text, Swift, Python, JavaScript, JSON and SQL. Verify highlighting and contrast in both appearances. Block equation preview supports a bounded subset including scripts. Unsupported commands retain their source. The disposable test checks JSON reconstruction, Markdown fences longer than embedded backticks and equation delimiters. Markdown emission alone does not prove import round-trip.

| Separate proposal | Acceptance before enabling |
|---|---|
| More languages and selectable themes | Compare tokens, contrast, accessible labels, large files and unknown-language fallback. |
| Inline math and scripts | Preserve editable text through caret movement, IME, selection, undo, copy and export. Keep block math compatibility. |
| Markdown reimport | Round-trip code containing fences, multiline equations, unsupported syntax and nested ownership on a disposable Doc. |
| Mermaid preview | Keep literal diagram source. Require offline rendering, bounded resources, cancellation and a readable failure state before enabling preview. |

No new renderer, format migration or shared model. Q7 records, tables and media await authorization. Keep OQ-05 and Q5 Home gaps open. Require a separate decision before changing shared record storage.
