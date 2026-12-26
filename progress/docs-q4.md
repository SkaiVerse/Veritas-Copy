# Q4 Quick Open and inline tags

Baseline codex/craft-tables at b27b260ab5c65d00a85f4de0088c4125e192b795. Cover IX-20 through IX-23 plus IX-01 through IX-19, KA-01 through KA-07, WD-09, DS-15, DS-16, BK-01, PF-30 and protected FL, NV, GU, AR and LS controls. Q3 Apple and device gates remain open.

| Existing capability | Q4 contract |
|---|---|
| Two-finger Undo, three-finger Redo and native selection | Preserve preferences, Reading restrictions and selection. Reject accidental lower finger counts and interrupted gestures. |
| Find, sidebar, tabs, Daily Notes and Split | Add destination search and reuse checked routing. Preserve independent pane owners and explicit creation. |
| Literal saved-text pins | Upgrade to semantic Docs occurrences. Keep plain #text, existing pins and exact spelling. |
| Library, handwritten tags, Classic and ink | No shared tag or search changes, gesture registration on a window or changes to handwriting. |

Revert only the Q4 commit to roll back. Saved tags remain ordinary text and the Q2 pins continue to exist.

## Using Q4

From an active modern Doc body, tap once with four fingertips, press Command-O with the body focused or choose Quick Open from More or Folders. Type a title, a parent path, a Subject, a view name, a date or #tag. Use arrows and Return, or tap a result. Cancel or Escape should restore the originating selection and keyboard while that owner is current. Dates include existing Daily Notes only. Empty results never create a note. Find still searches the current body. Quick Entry belongs to Q5.

Type # and a name to create an inline tag. Suggestions include local and saved Docs and existing pins. Tap a highlighted word for Go to Tag or Swap Tag. Swap targets one occurrence. Reading allows navigation only. Use the native long press to select across text. Pins remain shortcuts in Folders. Pinning and unpinning leave text unchanged. Pins outside the tag grammar keep Q2 literal saved-text lookup and do not appear as editable tag suggestions.

## Maintenance map

- [DocsQuickTap](../App/Sources/Editor/DocsQuickTap.swift) tracks overlapping direct touches on the body. Initial tuning allows 180 ms between arrivals, 350 ms total and 12 points of movement. The two history recognizers wait for the chord to finish. Classic disables the added recognizer. The VoiceOver and OS paths need hardware evidence.
- [DocsQuickOpen](../App/Sources/Editor/DocsQuickOpen.swift) merges mounted snapshots with a cancelable scan of the remaining active Docs. [DocsQuickIndex](../App/Sources/Editor/DocsQuickIndex.swift) derives paths, dates and occurrences on demand. Partial failures offer retry. The palette displays up to 12 valid recent destinations with recently modified roots as fallback. Recent targets live in the scene session. Matching titles and paths get an identity suffix.
- [DocsSplitBridge](../App/Sources/Editor/DocsSplitBridge.swift) validates saved hits before flushing. [NoteEditorView](../App/Sources/Editor/NoteEditorView.swift) publishes the pending Docs tag alongside checked document switching. [TextDocumentEditorView](../App/Sources/Editor/TextDocumentEditorView.swift) checks the live owner and resolves again after mounting. Live peers receive focus in their own pane. Q3 origin checks prevent an obsolete sheet restoring into another editor.
- [DocsInlineTags](../App/Sources/Editor/DocsInlineTags.swift) derives UTF-16 ranges from body text, excluding structured content, links, common URL fragments, code and formulas. Names support Unicode letters, marks after a base character, numbers, underscores and internal hyphen, slash and plus separators. Case and canonical normalization affect matching only. Decorations never enter RTF. Swaps recheck owner, revision, edit number and token before using existing text history.
- A hit uses Doc ID, block ID, normalized name and occurrence number within the block. Legacy bodies without stable IDs require the same paragraph number and line text. Repeated identical tags have no permanent per-character metadata. Rebuild results after changing their order. No global index, archive schema or tag mutator changes. Suggestion names are cached for the mounted Doc. Reopening Quick Open reconstructs results.

## Integrated verification after the remaining phases

Run the [regression guide](../Regression/README.md) including [DocsQuickOpenTests](../Regression/iOS/DocsQuickOpenTests.swift) and [mounted workflows](../Regression/iOS/DocsInsertionWorkflowTests.swift). Apple compilation and the tests below remain open. Do not infer rendering, keyboard behavior or iPad gesture arbitration from the portable checks.

1. IX-20 and IX-21. Use both roles, single, both mixed directions, Classic and canvas-only controls. Type unsaved text, place the caret, open and cancel with each route. Confirm the same focus and keyboard. Check staggered lift, pinch, long press, drift, drag, Pencil, cross-pane touches, VoiceOver, backgrounding, composition, slash, popover and cell editing. Toggle history preferences and exercise exactly two and three fingers. Count Undo and Redo effects after each attempt. Leave system gestures enabled.
2. IX-21. Search identical titles in different and identical paths, a nested page, cell page, both live panes, Subject, view and each day alias. Exercise empty dates, missing files, changed tags, trash, retry, keyboard arrows and Return, Escape, Back, partial load and interrupted navigation. Compare document count and saved text before and after browsing. Profile long tagged bodies, large libraries, rotation and reduced motion.
3. IX-22 and IX-23. Use the same spelling on a Doc, Pages, image, sticker and board. Type and paste tags with Unicode, headings, URLs, code and formulas. Swap the second occurrence, undo, redo, move its block, navigate from a pin, select across the badge and reopen. Compare RTF, visible exports, backup and restored hits. Verify unchanged Library counts, ink results, page contents and other pane. Check no editable action in Reading.

Keep older Apple and device gates open. Q5 starts only when authorized. Check capture, Daily templates and N4 through N8 against the private plan before any storage work.
