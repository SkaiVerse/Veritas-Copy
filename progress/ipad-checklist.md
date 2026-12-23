# Veritas iPad acceptance checklist

Use the last build of PencilKit-Native-Canvas after phase 6. Record the commit, app build number, iPad, iPadOS, Pencil model, paper color, zoom and pane. For each box mark Pass, Fail, or Unverified. Keep a screen recording and the matching diagnostic report private. An unchecked item still needs verification.

## Set up

- [ ] In Library → Settings → About → Experiments enable **Native PencilKit canvas in notes** and **PencilKit Hold to Snap**. Reopen the editor. Use new strokes for these tests. Earlier holds lack the new recognition metadata.
- [ ] In Native Canvas Test write a word, hold a rectangle, erase and undo. Keep this disposable result as your comparison. Close it and do the remaining checks in saved notes.
- [ ] Prepare a light page, a dark page, an infinite whiteboard and a disposable PDF with text, a picture and a rotated page. Leave unrelated handwriting and a highlighter stripe visible at the edge of the screen to spot page-wide flashes.
- [ ] Use a separate test library for restore and update tests. Never restore over the only copy of your work.

## Seven reported failures

### 1. Select held shapes

- [ ] Draw a rectangle with Pencil. Pause before lifting and confirm it straightens while held. Tap the border with a finger, deselect, then tap inside. Expect one selection, eight grips, rotation and available orange plus buttons.
- [ ] Repeat for a circle and triangle. Draw a line and an arrow. Tap the line or arrow itself and confirm that all parts of the same snap select together. Open connectors should not offer a new closed shape.
- [ ] After saving and reopening, repeat tap and lasso selection. Resize, rotate and drag inside the bounds with finger and Pencil. A drag must not write or open the keyboard. Tap outside to deselect.
- [ ] Draw a similar freehand loop without holding. Confirm it stays handwriting. Check the Shapes tool still selects and edits as before.

### 2. Partial cuts and bounds

- [ ] Erase most of one side of a held shape, leaving one connected piece. Lasso the remainder. The frame must hug surviving ink without handles at the erased edge.
- [ ] Cut all the way through a rectangle twice. Select, move, rotate and shrink each independent piece. The other piece stays still and the original gap remains clear.
- [ ] Lasso the missing area, including through a highlighter gap. No selection or empty box should appear. Repeat after saving, reopening and zooming to 299%.

### 3. Chain and text

- [ ] Hold a large rectangle near the center of the whiteboard. Select it and use each available orange plus in separate attempts. Compare child and arrow ink with the parent, including Pencil grain and highlighter opacity.
- [ ] Move and resize each node. The connector should stay attached. Slide an endpoint along an edge, then drag it away. Only endpoint contact should snap. Check the elbow route.
- [ ] Undo the chain once. Check the original snap is back without duplicates. Redo and reopen. Cut the original shape and confirm the remaining strokes have no Chain controls.
- [ ] On a new intact held shape, tap to select, then tap inside to type. Test editing, deselecting and reopening the label. Check a drag inside the selection still moves it.

### 4. Hover and Arch

- [ ] With the eraser start at A, drag to a distant B, lift and hover over B. Record at 60 fps if available. Review frame by frame for a flash at A, duplicate ring, frozen cursor or missing ring. Repeat with Lasso.
- [ ] Repeat a tap, a closed lasso ending at A, a fast reverse and a deliberate return to A. Leave hover range and come back. Switch tools mid-hover. Check Arch opens at the tip near each screen corner and after a pause.
- [ ] Compare upright and tilted partial erasing, fixed size with tilt off, and whole erasing. Check one preview, accurate coverage and immediate deletion while paused before lift. Test Pencil hover settings off and on.

### 5. Erase visibility

- [ ] Write two adjacent lines. Erase just one using whole erase. Wait, draw again, pinch and pan. The erased line must disappear immediately and stay gone. Its neighbor should keep the same width and position.
- [ ] Repeat with partial eraser on each brush, overlapping marker, a snap, an editable shape and a mixed shape/ink swipe. Verify the cut before and after lift, during zoom and after reopening.
- [ ] Undo once and redo once. Compare the visible result with the saved note, thumbnail and PDF export. No deleted ink should return except through undo.

### 6. Rapid tool changes

- [ ] Erase and immediately double-tap the barrel while lifting. Write a short line. Repeat ten times with partial and whole erasers. Repeat with toolbar and Arch.
- [ ] Switch to Lasso or Shapes directly after erasing. Undo and redo. Confirm one action per gesture, correct order and no stale ink.
- [ ] Erase empty space, switch to Pen, tap a dot and draw. The miss must not consume the dot or create an undo step. Repeat with immediate undo, page navigation, backgrounding and closing the note.

### 7. Tool-switch flicker

- [ ] Keep the reference stripe and handwriting visible. Cycle Pen → Lasso → Shapes → Text → Tape → Pointer → Insert Space → Pan → Eraser → Pen. Repeat with selection, deselection and a cut between switches.
- [ ] Toggle Ruler and Compass. Draw on and off each guide, then rotate or move the guide and pinch. Existing ink and paper must stay in place without a blank frame, dark flash or temporary thickening.
- [ ] Repeat after 100 switches, 100 erases and 30 seconds of continuous resize and rotation. Compare with the scratchpad. Report any regression even if it lasts one frame.

## Remaining feature coverage

- [ ] **Writing** — Try Pen, Monoline, Fountain, Pencil and Highlighter at minimum, middle and maximum width. Check fine 0.1 steps, colors, opacity, presets, pressure, speed, stabilization, tilt, grain and dotted/dashed styles. Compare before and after lift. Check marker ordering and dark paper.
- [ ] **Guides** — Try cm, mm, inch and pt, length readout, angle reset, both ruler edges, compass pivot, radius, orange sweep, full circle and partial arc. Check every brush at different zoom levels. Freehand away from guides should stay freehand.
- [ ] **Selection** — Check rectangle and freeform lasso, add/subtract, groups, alignment, duplication, clipboard, recoloring, resize and rotation. Test PDF text and irregular picture excerpts with preserved crop and rectangular handles.
- [ ] **Navigation** — Test Pan Canvas, zoom lock, unlock, 12%, 100%, 217%, 299% and maximum. Check page edges, page gaps, page creation, negative and distant whiteboard positions, Shift, interruptions and two-finger undo/three-finger redo.
- [ ] **Objects** — Add and remove text, tables, photos, video, web content, stickers, pins, tape and mind maps. Check empty text cleanup, table navigation, sticker attachments, Arrange, media lock and double-tap unlock, fixed pin size and double-tap settings.
- [ ] **Layout** — Test Insert Space by row on pages and both axes on whiteboard. Check page manager, templates, ruled paper, image backgrounds, reading mode, presentation and regular text documents with outlines and print layout.
- [ ] **Split View** — Repeat the seven tests in both panes and orientations. Use separate notes, then two views of the same note if available. Check pane focus, independent undo, Arch placement, zoom, toolbar overflow and page turning.
- [ ] **Library and search** — Create and rename subjects, change colors, tag notes, search ink and PDF text, follow links, move and restore a test note from trash. Check thumbnails and audio recording, playback and ink seeking.
- [ ] **Files and export** — Import sample PDF, image, book, text and Office files. Check links, page rotation, export and print. Verify Files folder choice, local and cloud connection, missing/newer restore, portable round-trip and folder export in a test library.
- [ ] **History and recovery** — Alternate write, erase, transform, undo and redo. Edit after undo to clear redo. Save and relaunch. Test a dense note, a large PDF, a prior-format note and an update using copies. Confirm no freeze or lingering history controls.
- [ ] **Fallback** — Disable native Hold to Snap, reopen, check ordinary writing, then re-enable. Disable native canvas and verify the previous editable hold workflow. Re-enable both options and reopen before comparing results.

## Full regression record

For release verification complete **every row** in the [permanent catalogue](regression-tests.md), including developer-only CI and recovery cases. Use the [execution guide](../Regression/README.md) for automated tests and frame comparisons.

For a failure record the section, exact action, expected and observed result, frequency, whether reopening changes the result, and the matching recording timestamp. Include tool, tilt, width, zoom, page mode and pane. A successful build alone cannot confirm cursor timing or frame stability.
