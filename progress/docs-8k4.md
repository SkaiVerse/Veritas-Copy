# 8K.4 · Pages in ordinary Docs cells

Base `f2017c98d043f1428e770d39da6fb1cfedecfc54`. [K4 scope](docs-8g-work.md#k4) · [V15](docs-8g-recordings.md#v15) · [V17](docs-8g-recordings.md#v17).

## Ownership and parity before editing

| Existing capability or risk | Design and acceptance | Cases |
|---|---|---|
| One editable rich text body, stable paragraph IDs, existing page routes, RTF links, images and native backups | Keep an actual page subtree in the same body. A page created for a cell has an optional block marker. Suppress its standalone row in the modern parent view and keep an outline route even after its last cell disappears. The page owns content. The cell never owns or deletes the subtree. | BL-05–10, DT-20 |
| Coordinates change on sort and structural edits. Existing formula copy shifts coordinates. | Store an optional page UUID on the stable cell. Resolve the table ID and cell ID on return. An ordinary cell has no page identifier. Never infer one from pasted text. Keep links note-local. | TB-03, TB-08–13, DT-01, DT-07, DT-21 |
| Existing block copy already remaps inner block URLs and anchored objects | Independent paste creates new page and descendant IDs. Retain external links and immutable asset references. Cut and move retain identity. Link to Page explicitly shares the target. | BL-05–09, DT-22 |
| Formula entry and style changes share one chronological undo history | Preserve the build 284 input handoff, avoid overwriting stale destinations and keep cell style changes independent of the page. Check search, conversion, flattened exports and native recovery. | DT-04–07, DT-10, DT-16, DT-19, DT-23 |

V15 at 29–35 s shows the existing cell text becoming a title and a page arriving from the right. At 38–55 s the body gets focus and accepts text. At 58–61 s the table shows a miniature page, title and first line before reopening. V17 at 6–27 s shows Cut removing the visible cell reference, Paste restoring it and Copy creating another outline entry. At 33–54 s changing width clips the preview without changing the page. Compare in both panes with Reduce Motion and VoiceOver. Motion timing is an estimate.

Roll back the K4 change alone after a native backup. Older readers can drop optional associations on resave. The page text remains part of the normal document body.

## Decisions and interaction contract

The [Craft table guide](https://support.craft.do/en/write-and-edit/tables) lists Open on the selected-cell bar. It recommends Collections for rich records and does not specify an occupied-cell overwrite rule. Use the recordings for ordinary cell pages and the owner's explicit conflict policy here.

1. Select a cell, tap its ellipsis and choose **Add Content → Page**. Existing text becomes the title. Further lines become body paragraphs. A blank cell starts with Page Title and a focused empty child. Clear an executable formula first. Neither a leading equals sign nor a pasted title enables a formula.
2. The Add Content panel uses the existing inspector's material, leading-edge scale and fade (0.18 s, compact replacement or wide secondary panel). The page uses the Docs push from the right and Back reverses it (0.24 s). Reduce Motion suppresses the transitions. These timings reuse Docs conventions. Physical comparison to V15 and V17 is open.
3. Back restores the previous route, cell selection and viewport using pane-local state. The 58 pt minimum row shows a small document mark, single-line title and truncated first nonblank line. A second tap, the Open toolbar icon or **Open Page** opens the selected page. Range and individual selection modes still pick cells. Use Outline for recovery even if the last reference was cleared, replaced or removed with a row or table.
4. **Actions → Copy → Paste** in the same note clones the current source subtree on paste. Descendants, anchored objects and internal links receive fresh identities. External links and immutable assets stay shared. Table duplication also clones page targets. **Add Content → Link to Page** creates a live reference. **Cut** retains identity on the first successful paste and subsequent pastes clone. Copy Values, other notes and external apps receive literal titles. No page UUID is exported to the system clipboard.
5. Paste and Link over occupied content require confirmation. Cancel leaves everything intact. Reject stale table, selection, note, undo revision or missing page. The captured replacement is one document undo step. Page deletion through the normal page organizer is distinct from unlinking a cell. A broken reference shows its last known title and an unavailable message.
6. The cached title participates as literal text, including numeric titles. SUM skips it and COUNTA counts it. The full page body is searchable. Replace edits the original body, never the derived title cache. Converting to a Collection can copy the text but cannot automatically replace a page-bearing table.
7. Native documents and archives preserve the references and the full body. Markdown, RTF and Docs PDF use the title plus the first nonblank line (up to 120 characters) in the cell. PDF cell width may clip it. The body is retained separately. This export choice is a Veritas fallback.

## Verification and continuation

Run [TableCellPageTests](../Packages/VeritasKit/Tests/VeritasKitTests/TableCellPageTests.swift) and [DocsCellPageTests](../Regression/iOS/DocsCellPageTests.swift) within the [full regression procedure](../Regression/README.md). See [handover](handover.md) for results. Syntax and inventory do not establish a working iPad build.

- DT-20 / DT-21. Put Budget in a horizontally scrolled grid. Create its page, type April, go Back, narrow the column, reopen and verify the same page, selection and offsets. Move, sort and delete the row. Verify Outline, Undo and reopen.
- DT-22 / DT-23. Copy Budget, link a third cell to the original, rename the copy and edit the original. Cancel an occupied paste and confirm a second one. Undo, cut and paste twice. Check numeric and formula-looking titles, SUM and COUNTA, find, native backup and flattened exports.

Repeat in both panes, single pane, Classic, Reading, dark paper, VoiceOver and Reduce Motion. Confirm the other pane and canvas modes are unchanged. Exercise a failed write, stale menu, undo while a page is open, rotation and keyboard dismissal. Preserve the build 284 formula test. The next planned unit is 8L.1, outside this change.
