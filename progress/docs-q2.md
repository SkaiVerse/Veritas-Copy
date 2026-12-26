# Q2 Folders and tabs

Baseline codex/craft-tables at 93ab625c979ef58a885065b259e895759d4eebc9. Scope IX-13 to IX-15. Repeat IX-03, IX-04, IX-08 through IX-12, WD-03, WD-09, KA-06, BK-01, DS-15, DS-16, PF-30 and protected navigation, Library and mixed Split checks. Build 323 verification stays separate.

| Q1 capability | Q2 contract |
|---|---|
| Starred and All Docs | Keep both in Folders and honor existing Starred visibility. Add a read-only hierarchy and hideable shortcuts. |
| Checked switching and per-pane focus | Preserve the load, owner, draft, flush and save guards. Close an active tab only after a successful replacement. |
| Documents and Split | Keep existing inspector, modes, gestures, dock width, Split candidate types and explicit commands. |
| Library and canvas | No startup loader for browsing, tag mutations, storage schema or preference changes to Library, Classic or handwriting. |

Rollback by reverting only the Q2 commit. Existing notes including explicitly created Docs remain ordinary Docs.

## Using Folders

Open the modern sidebar in either Docs pane. Tabs stays at the top. Tap a root to return to its remembered page or focus its existing pane. New Tab, All Docs and Recently Closed open searchable local lists with breadcrumbs. Cancel leaves no file. Closing an inactive tab only changes scene history. Closing the current one requires another valid tab outside the visible panes. Manage a peer tab from its own side. Back and Close Split remain explicit.

Folder disclosures are local. Counts include active root Docs in subfolders once per ID. A folder lists its direct Docs below its row. Unfiled is a virtual view. The existing Library startup process assigns a fallback subject to unfiled summaries, so New Document always shows and requires a real subject. Tap a subject or use its context menu, confirm the path and title, or change the subject before creating. Empty subjects work. Unknown and cyclic branches remain browseable but cannot receive a new Doc.

Long press the sidebar control or open its chevron in Folders and choose Customize. Use Edit to reorder sections. Hide optional sections or individual shortcuts. Reset Sidebar restores defaults and clears pins. Pinned Tags currently searches literal #tags in saved Docs on demand. Q4 will handle semantic occurrences, code and URL exclusions, inline suggestions and block navigation.

Tasks opens this Doc's Tasks inspector. Its plus opens the existing child-aware composer when writable. Sidebar Calendar is deliberately browse-only. It opens existing daily notes and task source Docs, targeting saved task block IDs when present. Home retains its own creation and task flows. Legacy tasks without saved IDs open the source Doc. Q5 still owns duplicate-day capture, partial scans, date projection and Home quick actions.

## Implementation and safety

- [DocsFolders](../App/Sources/Editor/DocsFolders.swift) projects value snapshots supplied at the editor boundary. It visits each subject ID once and aggregates counts from leaves. No second hierarchy is stored. [Browser](../App/Sources/Editor/DocsFolderBrowser.swift) and [sheets](../App/Sources/Editor/DocsFolderSheets.swift) own the presentation.
- [DocsSplitBridge](../App/Sources/Editor/DocsSplitBridge.swift) validates the destination and pane before a switch. Creation constructs a new local Doc only on confirmation, saves the outgoing Doc after a checked flush, then saves the new Doc and uses the existing summary callback for either side. Manifest updates still use the app's debounced path. Verify interrupted writes separately.
- [NoteEditorView](../App/Sources/Editor/NoteEditorView.swift) supplies scene storage shared by its roles. [TextDocumentEditorView](../App/Sources/Editor/TextDocumentEditorView.swift) stores only open IDs, up to 12 recently closed IDs and child UUID paths. Resolve names and locations from active summaries. Reconcile missing children to the closest live ancestor. A missing file drops its tab, a transient read failure leaves it available to retry. Relaunch depends on iPadOS restoring the scene. Full inspector state is Q3.
- Sidebar preferences use a Docs-specific defaults key with the Q1 Starred setting as a first-run fallback. App startup, Home, Classic, handwritten editors, tag mutations and package models retain their existing behavior.

## Deferred combined walkthrough

1. IX-13 / Q2-01. Use nested and empty subjects, repeated titles, missing IDs, a cycle, updated and trashed revisions, one board and one Pages note. Compare active root counts and path labels. Browse, switch modes and reopen. Compare membership, divider collapse, preferences and note content before and after.
2. IX-14 / Q2-02. On both sides cancel each chooser, create in an empty subsubject, enter a child, open another Doc, close and reopen the original tab. Repeat across background, relaunch, rename, move, trash, restore, missing file, deleted child, failed save, pending edit and last tab. Confirm the saved note and manifest after a cold restart.
3. IX-15 / Q2-03. Reorder, hide, reset and pin a tag shared with handwriting. Check activation, source errors and cancellation. Open Tasks, plus and Calendar. Check large text, RTL, keyboard, pointer, VoiceOver, narrow Split, both mixed orientations, Classic, protected ink, undo and Library. Measure 5k, 10k and 50k cold opening and filtering before acceptance.

Run DocsFoldersTests, DocsNavigationRailTests and DocsInsertionWorkflowTests in the full Apple suite. Source and portable checks alone cannot confirm native behavior.
