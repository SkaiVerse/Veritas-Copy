# Q3 Documents and Split

Baseline codex/craft-tables at 8436dcb488966148765c1b4fd272a9bba7e7301b. Cover IX-16 through IX-19 with IX-03, IX-07 through IX-15, KA-05, KA-06, WD-09, NV-09, NV-12, BK-01 and PF-30. Follow FL, AR, LS, GU and protected controls for indirect shell effects.

| Existing capability | Q3 preservation requirement |
|---|---|
| Contents, Tasks, Attachments, Find, Replace and Info | Keep the same projections, filters, task actions, eligibility and one live body. Preserve transient state beyond pane replacement. |
| Nested pages, cell origins and tab paths | Restore a valid ancestor, position and query. Keep Q2 scene storage free of text. |
| Active, Split, Opened, swap, close, resize and focus | Keep existing semantics and original non-Docs drawer. No second unchecked flush after preflight. |
| Undo and save | Use the registered editor and live binding, preserve timeline ordering, reject stale operations. |
| Library and handwriting | No editor, model, gesture, preference or Library changes. Cover all seven pane combinations. |

Rollback by reverting the isolated Q3 commit. Q2 scene paths and document data remain compatible.

## Documents

The [inspector](../App/Sources/Editor/DocsInspectorSidebar.swift) keeps the root title and modified time. The body shows the child and exposes its full ancestor path to VoiceOver. Select Contents, Tasks, Attachments or Find. Page Info & Stats remains in the header menu. Blank tasks stay excluded and Reading retains its existing edit restrictions. The [outline](../App/Sources/Editor/DocsInspectorModel.swift) now lists normal and table pages once each. Collection references resolve to their paragraph. Find and Attachments share activation for links and audio. Audio opens the existing audio controls.

The [navigation cache](../App/Sources/Editor/DocsNavigationState.swift) stores one transient snapshot per root for the last 12 Docs in an editor window. This matches the existing undo cache size. It holds the active tab, sidebar scroll targets, disclosure, Replace, Find query and result limit, body folds, cell origins, parent positions and up to 32 cross-page inspector returns. No editor, file, query or replacement text is persisted by this cache. Q2 scene storage still keeps only IDs and page paths. A cold relaunch or discarded editor window need not restore sensitive search text.

[TextDocumentEditorView](../App/Sources/Editor/TextDocumentEditorView.swift) reconciles pages by block ID. A moved child follows its new ancestry. A missing child falls back with notice. Back after an inspector jump to another page restores the source route, query, scroll and valid selection. Incoming explicit jumps take priority. Selection restoration checks the live owner, edit generation, route, marked text and current range. Rebuilding results after restoration paints highlights without automatically jumping to another page.

## Split and checked navigation

The [Docs bridge](../App/Sources/Editor/DocsSplitBridge.swift) checks a unique operation in its editor window against the initiating role, mount, note, focus, page path and text and undo revisions. A sheet has an additional presentation ID. Switching to a closed destination stages the read before flushing. A link into an existing Doc validates the live paragraph and focuses that pane without loading a stale copy. A failed second save can leave the first Doc safely saved. Neither pane changes ownership on that failure. This is not a two-file atomic disk transaction.

The [host](../App/Sources/Editor/NoteEditorView.swift) checkpoints retiring Docs and their undo timelines before replacing bindings. Late callbacks on retired mounts cannot save or overwrite another pane's history. The checked Docs path reuses swap and close publication without re-entering the old unchecked flush. Existing summary callbacks, indexing and task notifications remain. Original non-Docs commands retain their own preflight. The original canvas flush handler returns no error value, so internal canvas failures still require integrated evidence.

In [Split](../App/Sources/Editor/DocsNavigationRail.swift), a title opens on the left, the right title swaps, and Opened focuses the right side. A right-hand Doc asks before replacing a handwritten primary by title. Cancel keeps the layout intact. The Split button, explicit Swap panes and Close Split remain available. Only the sidebar closes on outside dismissal. No changes to ratio storage, divider hit areas, ink tools, original drawer or Library.

## Grouped checks after all phases

1. IX-16. On two different Docs use a long nested path, folded toggle, cell page, Find with multiple matches and Replace text. Open an attachment and a task. Switch, swap and return. Check exact highlights, path, Back, selection, position, empty task exclusion, Info, deleted targets and VoiceOver. Repeat with Reading, Reduce Motion and narrow and wide panes.
2. IX-17 and IX-18. Test one and two Docs, a link to the other side, explicit swap, close, resize, background, cold restart and Undo. Inject a failed read, marked text, draft, both write failures, and a delayed old operation after returning to the same ID. Confirm current bindings, last edits, task alerts and undo ownership. Check that a failed switch allows retry.
3. IX-19. Use Pages and Whiteboard on each side beside Docs, then a handwritten-only pair. Check cancel and explicit left replacement, drawer dismissal, split ratio, focus, keyboard, rotation during ink, erasing, undo, relaunch, tags, Library and Classic. Retain the existing protected catalogue and large-note performance gates.

Run [DocsNavigationStateTests](../Regression/iOS/DocsNavigationStateTests.swift), DocsInsertionWorkflowTests, DocsNavigationRailTests, DocsFoldersTests, DocsInspectorTests, DocsBlockOrganizerTests, DocsCellPageTests and the complete Apple suites on the matched build. No Apple or visual acceptance is claimed here.
