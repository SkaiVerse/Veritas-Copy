# Veritas permanent regression catalogue

Read with [agent rules](../AGENTS.md), [execution guide](../Regression/README.md) and [handover](handover.md). Each row is an acceptance test, never evidence of a pass. All cases start **Unverified** for each new candidate. Use a disposable library. For each case record build, environment, steps, expected vs observed and evidence. Keep IDs stable. FL, IN, ER, SH, LS, AR, UN and BK are critical. Treat any data loss, crash or gesture lock as critical.

## Required coverage

- Every code change requires the full automated suite plus relevant device cases. Trace dependencies in both directions. Run all rows for a release or major replacement. If replacing an implementation, list existing capabilities and verify parity one by one.
- Brush edits include IN ER SH GU UN BK. Eraser edits include FL ER IN CH LS UN BK. Shape or guide edits include SH GU CH LS FL IN. Selection edits include LS CH FL EL ER UN. Renderer edits include every canvas row. Navigation edits include NV FL AR LS GU. Arch edits include AR ER IN NV. Editor shell and toolbar edits include AR NV PF FL and all routed commands. Undo edits cover every document mutation. Storage/model edits include BK UN EL and legacy round-trips. New features and changes spanning modules inherit the union of all affected rows.
- Cover new, pre-update and dense notes, annotated PDF, Pages, Single Page and Infinite Canvas. Include text documents for applicable cases. Repeat relevant checks in a single pane and both split panes, in portrait and landscape including Reading Mode spreads. Use light and dark paper, imported PDFs, 12%, 50%, 100%, 217%, 299% and maximum supported zoom. Cover Debug and optimized Release. Exercise finger, Pencil, pressure, tilt, hover, squeeze and barrel double-tap where supported.
- Run brush cases with Pen, Monoline, Fountain, Pencil and Highlighter, at minimum, mid and maximum sizes. Include native, configured response and guided input. Repeat selections on creation, Tap reselection and Lasso reselection. Compare before save, after reopen and after relaunch.
- Never overwrite the only old-format fixture. Keep user content and recordings out of CI. Use known-good references on matching hardware, OS, appearance and zoom.

## FL Flicker and rendering

| ID | Action | Required result |
|---|---|---|
| FL-01 | Write continuously and lift repeatedly | no flash, missing stroke or replacement. |
| FL-02 | Switch each brush to eraser | existing ink stays sharp and stationary. |
| FL-03 | Switch back to writing | no flash or restored deletions. |
| FL-04 | Repeat transitions by toolbar, Arch and barrel | same stable output. |
| FL-05 | Pinch rapidly through overview and detail | ink follows paper continuously. |
| FL-06 | Pan diagonally and reverse | no lag, gaps or floating ink. |
| FL-07 | Rotate a new shape continuously | no blinking outline or fill. |
| FL-08 | Resize a new shape from every grip | smooth continuous preview. |
| FL-09 | Deselect then use Tap and Lasso to repeat both edits | same stability. |
| FL-10 | Rotate and resize handwriting | no frame drops of ink. |
| FL-11 | Repeat on partially erased shapes | no blinking fragments or restored outline. |
| FL-12 | Transform a group | members move together without flashing. |
| FL-13 | Transform images, stickers, text and mixed selections | stable content throughout. |
| FL-14 | Undo and redo writing, erasing and transforms | no stale intermediate frame or duplicate. |
| FL-15 | Hold to Snap | smooth visible transition. |
| FL-16 | Lift eraser | no flash of deleted ink. |
| FL-17 | Repeat on a pre-update note | same stability as fresh notes. |
| FL-18 | Transform through viewport edges | only intentional clipping. |

## IN PencilKit ink

| ID | Action | Required result |
|---|---|---|
| IN-01 | Write at minimum width | visible after lift. |
| IN-02 | Write at maximum width | no thickness jump. |
| IN-03 | Write slowly and fast with speed response on and off | configured response only. |
| IN-04 | Ramp force | width and opacity follow selected response. |
| IN-05 | Set pressure to 0% | no force variation or inflation. |
| IN-06 | Set pressure to 100% | original full response without amplification. |
| IN-07 | Vary stabilization while testing the live mode | smoother path during writing, same nib, opacity and width after lift. |
| IN-08 | Tilt Pencil | graphite grain and shading remain. |
| IN-09 | Switch tools immediately after writing | unchanged appearance. |
| IN-10 | Erase a small section | surviving marks retain original style. |
| IN-11 | Save and reopen | same appearance and placement. |
| IN-12 | Resize eraser | brush sizes unchanged. |
| IN-13 | Adjust one pen and switch away and back | independent settings persist, Pen, Monoline and Fountain stay distinct. |
| IN-14 | Generate thumbnail | proportional ink without thickening. |
| IN-15 | Export image and PDF | correct texture, opacity, width and colour. |
| IN-16 | Change paper and theme | adaptive display, original data preserved, imported PDFs unchanged. |

## ER Eraser

| ID | Action | Required result |
|---|---|---|
| ER-01 | Partially erase each brush | only intersected ink removed. |
| ER-02 | Cut across Monoline | both untouched ends survive. |
| ER-03 | Sweep whole eraser across one of two nearby strokes | only crossed stroke removed. |
| ER-04 | Pause mid-erase in both modes | deletion visible before lift. |
| ER-05 | Tilt while hovering | one appropriately sized preview. |
| ER-06 | Tilt while erasing | preview matches actual footprint. |
| ER-07 | Change size repeatedly | preview and deletion stay synchronized. |
| ER-08 | Erase then immediately pinch and pan | deletion survives. |
| ER-09 | Erase then write | deletion survives. |
| ER-10 | Erase then barrel double-tap | deletion survives. |
| ER-11 | Erase then reopen | deletion survives. |
| ER-12 | Erase through overlapping strokes and marker | untouched neighbours preserved. |
| ER-13 | Sweep quickly between samples | no skipped targets. |
| ER-14 | Switch during rapid input | eraser never writes. |
| ER-15 | Graze a stroke edge | no excessive removal. |
| ER-16 | Undo and redo multiple cuts | exact per-action history. |
| ER-17 | Cut a previously cut stroke again | old gaps stay clear. |
| ER-18 | Transform surviving fragments and reopen | gaps stay aligned. |

## SH Shapes and Hold to Snap

| ID | Action | Required result |
|---|---|---|
| SH-01 | Hold a line before lifting | visible snapped preview. |
| SH-02 | Hold rectangles, circles, ellipses, triangles and supported polygons | correct recognition. |
| SH-03 | Draw arrows in multiple directions including retraced heads | correct shaft and head. |
| SH-04 | Draw tilted shapes | retain intended axes and nib angle. |
| SH-05 | Snap Pencil with different forces including 16 pt | retain graphite, visible pressure-dependent thickness and opacity. |
| SH-06 | Snap Fountain | retain nib and visible width. |
| SH-07 | Snap Monoline | retain literal visible width. |
| SH-08 | Snap Highlighter | retain marker transparency. |
| SH-09 | Snap at both width extremes | no conversion inflation or vanishing. |
| SH-10 | Compare freehand and snapped ink | straightened geometry with same style. |
| SH-11 | Release before hold threshold | original writing remains. |
| SH-12 | Cancel mid-snap | no duplicate or missing stroke. |
| SH-13 | Transform snapped shape | stable appearance. |
| SH-14 | Reopen snapped shape | geometry and ink preserved. |
| SH-15 | Repeat at different zooms | consistent recognition and document dimensions. |

## GU Ruler and Compass

| ID | Action | Required result |
|---|---|---|
| GU-01 | Draw with every brush along ruler | PencilKit appearance preserved. |
| GU-02 | Trace compass with every brush | PencilKit appearance preserved. |
| GU-03 | Sweep orange handle | correct guided ink, consistent intended width and texture. |
| GU-04 | Lift after arc | arc stays visible. |
| GU-05 | Use graphite along both guides | grain remains visible. |
| GU-06 | Pan and pinch with ruler | ruler remains usable. |
| GU-07 | Rotate and reposition ruler | accurate angle and uninterrupted control. |
| GU-08 | Switch cm, mm, inch and pt | correct scale, labels and unit popup. |
| GU-09 | Draw away from active guide | freehand unchanged. |
| GU-10 | Remove guide and write | no lingering constraint or style change. |

## LS Lasso and Tap to Select

| ID | Action | Required result |
|---|---|---|
| LS-01 | Enclose blank canvas | no selection or box. |
| LS-02 | Select erased space | no deleted elements. |
| LS-03 | Pass near visible content without overlap or enclosure | no hit. |
| LS-04 | Intersect or enclose one visible fragment | only that content selected. |
| LS-05 | Select a highlighter gap | parent and other fragments stay unselected. |
| LS-06 | Create a closed shape | eight working resize grips. |
| LS-07 | Reselect by Tap | same eight grips. |
| LS-08 | Reselect by Lasso | same eight grips. |
| LS-09 | Select strokes, fragments, images and mixed groups | consistent applicable handles. |
| LS-10 | Drag every grip separately | opposite anchor fixed, preview matches release. |
| LS-11 | Rotate with knob | bounds track element. |
| LS-12 | Drag inside selected bounds with Pencil | move without drawing. |
| LS-13 | Drag inside selected bounds with finger | move without panning. |
| LS-14 | Tap outside | deselect. |
| LS-15 | Tap inside editable shape | text editing available. |
| LS-16 | Move ink rapidly | tracks gesture without floating. |
| LS-17 | Cancel transform | valid geometry and unlocked gestures. |
| LS-18 | Lasso PDF text and images with curved or triangular path | contour preserved for copy/export inside rectangular controls. |
| LS-19 | Enclose blank PDF area | no empty export box. |
| LS-20 | Select imported picture | selectable and exportable. |

## CH Broken shapes and chains

| ID | Action | Required result |
|---|---|---|
| CH-01 | Cut outline completely across | independent stroke per disconnected run. |
| CH-02 | Compare surviving outlines with original | matching ink outside cut. |
| CH-03 | Select one fragment | siblings unselected. |
| CH-04 | Move, resize and rotate fragment | independent and stable. |
| CH-05 | Select broken shape | no chain or inappropriate shape controls. |
| CH-06 | Use + to extend chain | inherit PencilKit appearance on shape and connector. |
| CH-07 | Create elbow arrow | matching PencilKit style. |
| CH-08 | Drag straight and elbow endpoints across a rotated edge and then off. Draw arrows through bodies | Arbitrary point along touching edge. No attachment from creation, body drag, inside or nearby empty space. |
| CH-09 | Move connected shape | endpoint follows. |
| CH-10 | Rotate and resize | attachment preserved. |
| CH-11 | Erase connected shape | no invalid references. |
| CH-12 | Undo and redo chain edits | exact relationships restored. |
| CH-13 | Split a thin tilted ellipse, shrink one fragment to 1/16 width, release, deselect and zoom from 100% to 1000%. Repeat vertically and reopen | Continuous antialiased contour at resolvable sizes, no intermittent missing bands, stale magnified pixels, cut restoration or change to its sibling. |

## AR Pencil hover and Arch

| ID | Action | Required result |
|---|---|---|
| AR-01 | Switch to eraser and hover | exactly one preview. |
| AR-02 | Leave hover range | cursor clears. |
| AR-03 | Open note without hovering | no ghost cursor. |
| AR-04 | Squeeze at nine positions | follows Pencil with edge clamping. |
| AR-05 | Pause motionless before squeeze | valid location retained. |
| AR-06 | Squeeze immediately after writing | latest valid local Pencil position. |
| AR-07 | Switch from eraser and squeeze elsewhere | no stale eraser point. |
| AR-08 | Squeeze near edges | controls accessible. |
| AR-09 | Squeeze twice | dismiss without jumping to centre. |
| AR-10 | Drag size along Arch | curved control, no popup. |
| AR-11 | Change width | actual and displayed values step by 0.1. |
| AR-12 | Squeeze in each pane | correct local coordinates and focus. |
| AR-13 | Use normal Pencil tools | no unwanted Select All or Insert Space menu. |

## NV Navigation

| ID | Action | Required result |
|---|---|---|
| NV-01 | Activate Pan Canvas | supported input pans. |
| NV-02 | Lock zoom then pan and pinch | pan allowed, zoom fixed. |
| NV-03 | Unlock | zoom resumes. |
| NV-04 | Alternate writing, panning and zooming rapidly | no freeze. |
| NV-05 | Zoom to 12% | ink aligned and clipped to finite pages. |
| NV-06 | Zoom to 217%, 299% and maximum | no drift. |
| NV-07 | Pan and zoom pins | screen size fixed, document position retained. |
| NV-08 | Double-tap placed pin | settings open. |
| NV-09 | Interrupt gesture by switching tool | locks released. |
| NV-10 | Hold two-finger Shift | correct constrained transforms. |
| NV-11 | Close during resize and reopen | gestures responsive. |
| NV-12 | Rotate device | ink and controls aligned. |
| NV-13 | Navigate across pages | no bleed across gaps. |

## UN Undo and redo

| ID | Action | Required result |
|---|---|---|
| UN-01 | Undo writing | immediate removal. |
| UN-02 | Redo | exactly one restored stroke. |
| UN-03 | Undo sequential cuts | chronological restoration. |
| UN-04 | Interleave ink, erase and transforms | correct action order. |
| UN-05 | Resize continuously | one undo entry. |
| UN-06 | Navigate then undo | history unaffected by viewport. |
| UN-07 | Edit after undo | obsolete redo cleared. |
| UN-08 | Exercise 250 steps and memory trimming | no crash or unrelated resurrection. |
| UN-09 | Reopen after undo | matches saved visible state. |
| UN-10 | Undo and redo broken shapes | exact fragments and original geometry. |
| UN-11 | Trigger undo and redo | toast disappears automatically. |
| UN-12 | Alternate panes | history isolated per document. |

## EL Elements

| ID | Action | Required result |
|---|---|---|
| EL-01 | Deselect empty text box | automatically removed. |
| EL-02 | Deselect populated box | text preserved. |
| EL-03 | Edit shape label after transform | accessible and intact. |
| EL-04 | Resize image | intended proportions. |
| EL-05 | Move paper sticker | attached overlapping content follows. |
| EL-06 | Insert Space | correct axis, only intended elements move. |
| EL-07 | Select overlapping elements | correct stacking. |
| EL-08 | Transform tables, media and mind maps | relationships and controls intact. |
| EL-09 | Select near toolbar and edges | handles and controls accessible. |
| EL-10 | Copy, paste and duplicate | independent copies retain appearance and settings. |
| EL-11 | Lock a photo, video or article from More next to Arrange. Repeat after grouping, reopening, undo/redo, zoom and Insert Space in both panes | No selection, playback, resize or movement while locked. Single badge tap hints, double tap unlocks and removes badge. |
| EL-12 | New note setup in narrow Split View, both orientations and sides | Single-line labels, all options reachable, close remains visible. |

## BK Backup and persistence

| ID | Action | Required result |
|---|---|---|
| BK-01 | Change backup folder in Files and tap Open | picker dismisses and connects. |
| BK-02 | Restore from cloud folder | selection initiates restore. |
| BK-03 | Connect local Veritas folder | visible confirmation and usable connection. |
| BK-04 | Restore missing or newer | only eligible items restored. |
| BK-05 | Round-trip portable backup | notes and assets intact. |
| BK-06 | Export folder | valid links and structure. |
| BK-07 | Restore into fresh test installation | original content opens. |
| BK-08 | Open older notes and archives | compatible decode without loss. |
| BK-09 | Export annotated rotated PDF | text, ink, images and links aligned. |
| BK-10 | Generate thumbnails | correct width, colour and placement. |
| BK-11 | Interrupt test backup or save | previous valid data recoverable. A02 A03 A06. Terminate after each provider replacement, retry sync from the same library and check before-images against the last committed bytes. Refuse replay on divergence. |
| BK-12 | Update LiveContainer test installation | documents and assets accessible. |
| BK-13 | Q8-02. Simulate stale history recovery, interruption, missing assets and low storage. | No live overwrite, removal or partial publication. Recovery is a separate copy. Storage needs approval. A14. Intervene after conflict selection with a completed note and catalog save. Abort stale replacement without losing either edit. |
| BK-14 | Audit missing, corrupt and duplicate assets, denied writes, remapped boards, missing external links and interrupted archive output. Reopen an offline copy and re-export. | Compare decoded bytes and graph. No false complete status, partial live note, orphaned private board or replacement of the last good copy. Require separate approval for shared fixes. Reopen against a future or incomplete v2 envelope, denied legacy audio, corrupt existing digest and duplicate local names. Require an unchanged failed owner and a nested board whose literal title survives remapping. F01–06, F16, F21–22. Reject private roots, duplicate board IDs and partial modern inventories. Verify legacy raw digests, file identities, byte-matched provider copies, denied audio write and successful retry. Interrupt note and manifest publication and reopen before any further edit. Interrupt before either note, after each note and after manifest replacement. Reopen, compare exact original bytes, retry once and check the committed library on a second restart. A later unrelated edit must survive recovery. A01 through A06. Keep failed input across restart. Block a mixed library on missing rollback bytes. Reject changed or missing sticker and global asset inventory. Preserve unknown peer data and retry verified writes. A01 A02 A06. Refuse an unavailable catalog or failed encode over readable prior bytes. Preserve a foreign pending transaction and its before-images. |
| BK-15 | Confirm full backup from a partial modern Doc. Change panes, cancel, corrupt a required file, shadow an asset and repeat with equal titles. Reload a board with duplicate nested images offline, edit and export again. | Only a complete checked v2 copy can reach sharing. Preserve prior files and placement identity. No hidden Collection data or standalone board. Keep shared restore failures open under BK-14. Verify current and legacy nested names with a real graph dry run. Withhold an asset on a later folder note. Expect no earlier published note. Reject unknown versions and private standalone records. Repeat through ZIP and folder with same-length changed bytes. Verify no successful open, Inbox cleanup or Collection displacement after a failed note transaction and one Daily owner after Library import. Keep a source summary while removing its note. Require explicit failure for folder, ZIP and single-file output and success after repair. Repeat with denied provider listing and an evicted existing manifest. A13 and F22. Reject missing or surplus board references before delivery. Exercise a missing asset at first, middle and last, same-ID changed JSON, exact failure, unchanged destination and retry. A05 A13. Refuse a missing listed peer before updating the folder. Validate a direct portable board graph against actual nested content. |

## PF Performance and reliability

| ID | Action | Required result |
|---|---|---|
| PF-01 | Switch tools 100 times | no freeze or accumulating gesture failure. |
| PF-02 | Erase 100 times | no stale ink or progressive slowdown. |
| PF-03 | Transform continuously for 30 seconds | no repeated full-document rebuild. |
| PF-04 | Navigate dense note | responsive and aligned. |
| PF-05 | Reopen repeatedly | no sustained uncontrolled memory growth. |
| PF-06 | Use both panes | no cross-talk or runaway updates. |
| PF-07 | Background and resume during edit | valid state and responsive gestures. |
| PF-08 | Read large PDF | lazy rendering without full-document memory spike. |
| PF-09 | Launch optimized Release | no stack overflow or crash. |
| PF-10 | Cancel each gesture | pan, zoom and writing remain enabled. |
| PF-11 | Fail the portable or simulator step on a disposable CI run | Downloaded log contains step name, output and error. Job fails before IPA packaging. |
| PF-12 | Change a subject color after editing and returning to Library. Repeat on relaunch | No abort. If it recurs save the matching IPS and report before clearing logs. |
| PF-13 | In a disposable checkout remove a required team brief, blank it or remove its AGENTS.md link. Restore all five and run the portable checks again | Each omission blocks the check with the affected path. The intact reading list passes. Actual review of the content remains an agent responsibility. |
| PF-14 | Open Settings → About → Native Canvas Test. Try five brushes, both erasers, undo/redo, hover, pan, pinch and paper switch. Repeat with Hold to Snap enabled. Hold a line, rectangle, circle and arrow before lift. Rotate, close, reopen and check library | One native canvas, aligned legible ink, independent history, blank on reopen, saved notes untouched. Check SH-01 and FL-15 on hardware. Record missing recognition as unsupported or failing, never a snap pass. |
| PF-15 | Repeat PF-14 in saved pages, PDF, both panes and negative and distant whiteboard regions. Test native holds and multi-stroke arrows, partial and whole erase, immediate history, lasso cut fragments, guides, stickers, chains, page edges, reopen, export and switch back to editable holds | One visible PencilKit drawing for regular tools. No canvas reset for idle brush or eraser switches. Marker order, pressure, width, tilt, Arch, alignment and cut gaps survive. One undo per gesture. No loss of editor capabilities. |
| PF-16 | Follow [Build 203 iPad checklist](ipad-checklist.md) on saved pages and whiteboards. Compare idle switches with the PF-14 scratchpad. Repeat in each pane. | One persistent document canvas, held-shape selection and Chain, tight fragment grips, no cursor replay, no restored cuts after barrel tap, history or reopen. |
| PF-17 | Interleave cuts and writes, undo and redo via buttons and gestures, then reorder equal-size pages with distinct ink and PDF backgrounds | Controls and visible content match each step before reopen. Reopen confirms order and cuts. |
| PF-18 | Scale text with side and corner grips, including a rotated selection. Repeat with a locked box. | Font changes with the transform, locked text stays fixed and no frame jumps. |
| PF-19 | Select a wide pen, then a narrow shape stroke in another color. Test lines, arrows, clouds and speech bubbles at two zooms, dashed and solid | Preview and lift agree in width and color, with no flash. |
| PF-20 | Use Insert Space on a dense page and both axes of a whiteboard. Reverse, cancel and undo. | Only the intended content moves. Check grouped and sticker children, stationary ink and frame pacing. |
| PF-21 | Drag a pin, lasso it with handwriting, insert space and double tap the pin | Pin stays at its page position, opens settings on double tap and follows its page when reordered. |
| PF-22 | Draw a highlighter away from ink, then over it, with both stacking modes. Undo, redo and erase | No page flash for disjoint additions. Layer order is correct where ink overlaps. |
| PF-23 | Move tables and mind maps, including collapsed children. Rotate and resize photos, PDF media, excerpts and text in both panes | No flickering bounds or content, selection tracks the same pivot and handles cancel cleanly. |
| PF-24 | Compare fine Pencil and Pen on dark paper with vector and native ink in portrait, spread and presentation | Native grain and continuous strokes survive clipping, zoom and page changes. Exports keep their original rendering. |
| PF-25 | Chain and type in held cloud and speech bubble. Stretch a horizontal held line vertically and an arrow transversely, rotate and reopen | Preserve contours and nib transforms. Both new tray shapes support labels, chain, cut and export. |
| PF-26 | Interrupt hover, erase and long press with a finger, then squeeze at a new location, repeat in each pane | No stuck menu, missing eraser ring or stale Arch anchor. |
| PF-27 | Draw free and box lassos across visible strokes, photos, shapes and mixed items. Hover immediately after lift. Repeat add, subtract, cancel and blank areas. | Exactly one completed selection on lift, none on cancellation. Deleted ink stays excluded. |
| PF-28 | Tap and lasso native held short lines and arrows, drag the middle and ends, undo, then add text on a held closed shape. | On-stroke handles before editing. First edit is undoable. Closed shapes show Add text and support Chain. |
| PF-29 | Double tap pins near four edges, expand zoom lock, scroll to Remove in portrait, landscape and narrow panes. | Entire menu is reachable within the active pane without moving the pin. |
| PF-30 | Launch an optimized build and repeatedly open a two-page Doc directly and after canvas notes, in single and split panes. | Text appears without signal 11. Edit, present and dismiss Insert, return to Library and reopen with the same text. Run the assigned and every-tenth-unassigned Collection variants separately. Require unique builds and distinct Collection fixture hashes, identical short and long controls, no shared trace tags, and separate distributions. A11 A12. Profile cancellation latency and visible fragment drawing with malformed links, many short paragraphs and a single wrapped line. Check 65,536 unmatched brackets, long wrapped source and superseded import without using portable timings for acceptance. Build 340. Reopen for the physical main-thread stack guard fault during Collection insertion. Verify repeated insertion with the keyboard up on an optimized device build. |

## Shared table commands

Run on Text Notes and canvas tables unless specified. Use the cell address or range badge. Retest EL-08, UN-07, UN-09, UN-12 and BK-05 including sparse selections, dark paper and each split pane.

| ID | Action | Expected |
|---|---|---|
| TB-01 | In Text Notes select /3x4, /1×1 and /9X9 on fresh lines by tap and keyboard. Try /0x4, /10x2 and /table. | Valid sizes insert anchored rows by columns, remove the command and focus the first cell. Invalid sizes offer no sized table. Plain /table still creates 3 by 3. |
| TB-02 | Enter Pages, 10, 2, 2, blank, book and -1.5 with unique styled adjacent labels. Sort ascending then descending keeping the first row fixed and repeat without that option. | Numeric order, stable ties, blanks last, optional fixed top row. Each complete record keeps its styling and identity. Undo, redo, save and reopen preserve the order. |
| TB-03 | Edit a value then move its row up and column right. Clear formatting on disjoint cells, undo once, paste TSV, resize, export and reopen. Repeat at edges and with a locked table. | No late editor overwrites, duplicates, or geometry changes from commands. Reset affects only selected styling. Invalid moves and locked mutations are unavailable. Undo stays pane-local. |
| TB-04 | Calculate a sparse selection of 12, 18, 30, a blank and text, copy the mean and try all four directions from an interior cell. Include literal =A1 and 2kg. | Three numbers, four populated cells in the initial selection, total 60, mean 20, median 18. Direction excludes origin. Text is never executed. Copy changes the clipboard only, with no document edit or history entry. |
| TB-05 | Open a legacy literal =A1 and enter formulas in a Reading Tracker with 12,18,30. Change 18 to 24 and undo, save, restore. | Literal unchanged. Running totals 12,30,60 become 12,36,66 and mean 22. Undo restores 20. Source and identity survive. |
| TB-06 | Exercise nested functions, quoted text, constants, negatives, blank and sparse ranges, all directions, bad syntax, cycles, huge ranges and zero division. | Correct typed results or bounded visible errors. Editing the cause recovers dependents without changing unrelated sources. |
| TB-07 | Enter and cancel a formula by keyboard and menu. Pick a cell and a range, commit, switch panes, undo and reopen in Text, Pages, Single Page and Infinite. | Draft and preview isolated, source editable, results visible. One undo per commit. No late writes, gesture lock or change to wrapping and ink. |
| TB-08 | Sort, move, insert and delete through a referenced range. Copy down, paste external = text, reset appearance, undo and redo. | Follow original targets, expand or shrink ranges, surface deleted targets, offset relative copies and keep external text inert. Preserve styles and locks. |
| TB-09 | Search a result and source, replace, copy values and formulas, export PDF and Markdown, restore backup. Repeat after zoom, rotation and split pane focus changes. | Results visible in output, derived matches protected, editable sources preserved. No stale pane results or viewport-triggered recalculation. |
| TB-10 | In every layout format 1250 as number and INR with two decimals, 0.875 as percent, negatives, blanks, errors and a formula. Change locale and precision, cancel and apply to disjoint cells. | With en_US see 1,250.00, ₹1,250.00 and 87.50%. Other locales use local separators. Edit raw values. No source or formula changes. Cancel leaves no history. |
| TB-11 | Put numbers in first row and column. Toggle both headers independently with ABOVE, LEFT, BELOW, RIGHT, explicit ranges and selection summaries. Toggle back, sort in both directions and undo. | Leading headers are emphasized and skipped only in corresponding directional scans. Explicit references include them. Sorting fixes an enabled first row. No stale results or empty range crashes. |
| TB-12 | Copy a formatted formula and values, paste plain text, clear contents, clear formatting, move cells, change precision and sort near ties. Try locked cells, undo, redo and reopen. | Sort and formulas use raw numbers. Styles follow cells, clear formatting leaves source and headers, clearing contents leaves style. Locked tables reject changes. History stays pane-local. |
| TB-13 | Find raw and displayed values, replace, export PDF, Markdown, RTF and excerpts. Restore legacy and new archives in disposable libraries. Check narrow panes and dark paper. | Derived search matches are protected. Display matches output and Copy Values. Formulas and metadata round-trip. Existing notes default to original display and no headers. |
| TB-14 | Drag the first and last internal dividers on rotated, zoomed and wrapped tables in each layout. Select across short and wide columns, toggle disjoint cells, search, cancel, pinch and undo. | Only the adjacent pair changes. Stable outer rect, matching highlights, clipping and hit targets. No stale commit, gesture lock or extra history. Locked tables cannot resize. |
| TB-15 | Resize, reset one and all, move a column, insert and remove on either side, scale the table, undo and restore. Include old files, a single column and malformed widths. | Proportions scale with the table and follow content. Uniform fallback, intact identities, formula references and anchors. |
| TB-16 | Use default and custom insertion in each pane on Pages, Single Page and Infinite Canvas. Try 1×1, 4×7, 9×9, cancel and redo at an edge. Repeat in Text with /3x4. | Default 3×3 remains. Correct rows, columns and first cell. Bounded placement on pages, free on Infinite. No history on cancel. One insertion on confirm. |
| TB-17 | Set bands, header tint, borders and disjoint text and fill colors with formulas. Sort, change headers, clear cell formatting, reset table style, export PDF and restore. | Explicit fill wins over header then alternating body rows by visible position. Colors and widths reach PDF. Style changes preserve formulas, formats, locks, geometry, undo and split focus. |
| TB-18 | Import a multi-sheet XLSX through the library and Custom Table with sparse rows, cached and uncached numeric and string formulas, shared strings and literal = text. Edit an input, undo, export and reopen. Try data past row 4000 or column 128. | Preserve coordinates, source and cache independently. Recompute supported expressions in Veritas. Literal external strings stay inert. No silent blank or zero for unsupported formulas. Reject oversized worksheets explicitly. |
| TB-19 | Split a long worksheet across pages. Exercise local, off-page, external and unsupported references with and without caches, repeated headers, copy, clear, restore and sort. | Remap only references contained in a single table. Unsupported formulas stay visibly marked with original source, cache when present and no wrong local dependency. Clearing formatting preserves metadata. |
| TB-20 | Use VoiceOver in both panes and all layouts with blank, formatted, formula, error, header and locked cells. Edit, select a range, inspect its badge, resize and use the reference picker without dragging. | Announce coordinates, headers, displayed value or error and state. Activate only editable cells. Keep normal text entry and provide accessible alternative actions. |
| TB-21 | Resize and cancel, alternate locked and unlocked tables, move and delete while editing, undo, reopen, navigate by keyboard and change panes. Profile a dense import and a sparse grid. | No misplaced edits, accidental history, stuck gestures, stale selections or geometry changes. Bounded formula evaluation and stable cell identity across moves and restore. |

## CL Library Collections

Use synthetic data in disposable libraries. Run model tests in Debug and Release. Repeat file lifecycle checks on Apple storage and test the existing note workflows alongside references.

| ID | Action | Required result |
|---|---|---|
| CL-01 | Round-trip all eight field types, a leap date, blank, empty text, zero and false. | Typed values, calendar day, choice IDs and default Table view survive. No formula inference. |
| CL-02 | Rename and reorder fields, choices, records and views, then save and reopen. | Identity and value associations survive independent of names or positions. |
| CL-03 | Load pre-Collections notes, add references, duplicate and reopen in Text, Pages, Single Page and Infinite. | Missing references default to empty. New placements have independent IDs and share the same targets. Notes never embed records. |
| CL-04 | Save, reopen, interrupt replacement and take a snapshot including trash. Repeat on a device with limited space. | Only complete revisions visible. Failed writes preserve the prior file. Backup inputs retain the original bytes. |
| CL-05 | Duplicate with internal, missing, external and cyclic relations and choice values. | Fresh identities throughout the copy, local targets remapped, external targets and unresolved identities preserved. Original stays independent. |
| CL-06 | Resolve missing records, views and Collections, trash, restore and remove a referencing note. | Distinct unavailable states, no cascade or lost IDs. Restore reconnects by identity. |
| CL-07 | Race two edits from one revision. Retry a stale save after trash and restore. | One winner, explicit conflicts, no stale overwrite or resurrection. |
| CL-08 | Try duplicate IDs, invalid types, options, numbers, dates and URLs, damaged files and future schemas. | Reject invalid writes. Keep unreadable or unsupported files intact and other Collections accessible. |
| CL-09 | Save a reference beside a table with a live formula and literal equals text. Change shared records, undo note changes and reopen. | Table results, source and metadata remain independent. Note history cannot revert shared data. |
| CL-10 | Store thousands of records, enumerate, reopen, update one Collection and inspect unrelated files. Profile launch and dense notes on iPad. | No eager migration or record copies in notes, bounded listing output, intact unrelated files and responsive editing. |
| CL-11 | Back up only Collections, including trash, via Files and ZIP. Repeat with mixed notes, an empty Notes directory and a nested ZIP root. | All committed Collections restore by identity even without notes. Preserve existing note and asset behavior. |
| CL-12 | Round-trip .veritasbackup and load pre-Collections folder and single-file backups into a populated library. Share a single .veritas note. | Older backups preserve local Collections, full snapshots include unreferenced files, single notes contain references only. |
| CL-13 | Restore older, newer and trashed versions with each conflict policy and retry a pending edit. | Keep Local only adds missing IDs. Keep Newer compares modification times including deletion. Explicit overwrite replaces valid data. Applied revisions invalidate stale drafts. |
| CL-14 | Try mismatched identities, malformed files, unknown schemas, unreadable local files, missing payloads and damaged checksums. | Report failures, keep local bytes intact, do not write outside the library or silently claim complete success. |
| CL-15 | Repeat incremental sync, edit one Collection, interrupt publishing, retry, damage one local file and inspect staging and storage counts. | Ignore incomplete snapshots, reuse unchanged files and keep the last good backup through failed publication or a damaged replacement. A separate export retains opaque bytes for recovery. |
| CL-16 | Open Collections from Library. Create, rename, duplicate, trash, restore and relaunch. Exercise disconnected and connected sync. | Stable shared IDs, independent copies, recoverable trash and an auto-sync request after successful commits. |
| CL-17 | Add, rename and remove fields and options, including used choices and populated fields. Cancel or confirm destructive edits. | Stable field IDs and typed values. No silent conversion or orphaned choices. Cancel leaves the original untouched. |
| CL-18 | Add, edit and delete records, including empty, zero, false, date, URL and multiple choices. Try malformed input and cancellation. | Validation preserves the draft. Explicit saves round-trip, literal equals text stays inert and existing links survive. |
| CL-19 | Alternate record and schema edits, undo and redo, branch history, change the file behind a draft and attempt save. | Ordered independent history, bounded storage, stale writes rejected and recoverable. Note undo unaffected. |
| CL-20 | Navigate a large Table with VoiceOver, hardware keyboard, Dynamic Type, dark mode, narrow panes and rotation. | Readable field labels, rows and values. All actions available without dragging. Stable identity and responsive scrolling. |
| CL-21 | Decode unconfigured schema 1, save default and configured views, try future and malformed payloads. | No eager upgrade. Default shows all in stored order. Preserve IDs. Reject unrecognized or invalid data before replacement. |
| CL-22 | Create, switch, rename and duplicate Table views, cancel drafts and reopen. | Independent settings, shared rows, fresh copy ID, no history on switch or cancel. |
| CL-23 | Delete selected and referenced views, try deleting the last, undo and resolve links. | Confirm, retain a usable view, show missing target without retargeting notes, undo reconnects. |
| CL-24 | Alternate two configurations, edit the same record and relaunch. | Last library selection and distinct settings survive. Changes appear in both as applicable. |
| CL-25 | Match text and URLs with case variation, equality, negation, substring and prefix/suffix. | Literal matching, no network, no formula inference and explicit blank handling. |
| CL-26 | Compare negative and fractional numbers, inclusive ranges, leap days and checkboxes. | Raw typed comparisons, stable calendar dates, zero and false remain present. |
| CL-27 | Filter by one, any, all and excluded choices, then rename options. | Membership follows IDs independently of selection order. |
| CL-28 | Switch All/Any, clear criteria, test missing keys, empty text and empty selections. | No conditions shows all. Blank is distinct from empty text and negative comparisons exclude blanks. |
| CL-29 | Reprioritize mixed sorts, change direction, introduce ties and clear. | Typed keys, blanks last either way, ties follow source order, stored records unchanged. |
| CL-30 | Group by each supported kind, reverse group order, collapse and expand all. | Typed headings, counts and unassigned section. Collapse changes no revision. |
| CL-31 | Group by multiple choices, edit one membership and undo. | One row per membership, one underlying record, unique overall count and accurate group counts. |
| CL-32 | Hide and move fields in separate views, add fields, try hiding the last, reset. | Visible order follows view, new fields appear, record editor retains hidden data. |
| CL-33 | Rename and delete dependent fields and options, cancel, confirm and undo. | Explain affected views, protect used options, no dangling rules, exact undo. |
| CL-34 | Duplicate a configured Collection and change both copies. | New owned IDs in every rule and presentation, matching evaluation, unrelated relations preserved. |
| CL-35 | Mix view and data edits with undo, redo, branching, limits, second writer and restore. | One bounded inverse per commit, stale changes rejected, note history unchanged. |
| CL-36 | Restore configured active and trashed views via folder, ZIP and legacy backups under each conflict policy. Interrupt publication and share one note. | Settings and identities survive, prior payload protected, single note includes references only. |
| CL-37 | Use keyboard and VoiceOver through view controls, groups and rows, rotate at large text size and change theme. | Operable without drag, reachable controls, clear counts, labels, focus and filtered-out feedback. |
| CL-38 | Profile 5k, 10k and 50k rows, rapidly change views, cancel and reload. | No stale results or per-cell reads, stable IDs and bounded cached results. Record time, memory and device scrolling evidence separately. |
| CL-39 | Open schema 1 and 2, save Gallery, Kanban or page text, reset and try future or mismatched versions. | Old content and IDs survive. Schema 3 protects new data. Invalid files remain untouched. |
| CL-40 | Create, duplicate, rename and switch layouts, edit a shared record and reopen. | Independent options and layout per view, same record IDs, no record mutations during switches. |
| CL-41 | Filter, group, sort, hide and move Gallery fields. Try blank, page-only, relation, URL and literal values. | Adaptive cards use visible properties only and local previews. Empty and filtered states remain usable. |
| CL-42 | Open a board with empty choices, unassigned and assigned rows. Reverse grouping and filter everything out. | Columns include empty options and Unassigned. Counts match memberships and unique records. |
| CL-43 | Create in each column, cancel, save and move by drag and menu. | Correct draft value, no write on cancel, one undoable typed change, filters and sorting reapplied. |
| CL-44 | Move a multi-choice card to a new and an existing membership, then Unassigned. | Preserve unrelated memberships, no duplicate option, confirm before clearing choices and restore on undo. |
| CL-45 | Try stale, foreign, invalid, same-column and missing moves, change options and delete the grouping field. | No stale overwrite. Preserve a usable view after confirmed deletion and restore the board on undo. |
| CL-46 | Open record pages from all layouts, navigate through filtered, sorted, multi-group rows and boundaries. | Each visible record once in view order. Stable identity, no draft leakage or silent loss. |
| CL-47 | Edit properties and multiline page text, cancel, undo, redo, reopen, delete a field and restore. | Record owns text. One save preserves hidden values and relations. No note history changes. |
| CL-48 | Duplicate and trash configured Collections with page text, round-trip folder, ZIP and legacy archives, share a note. | Copies remap owned IDs, page content and board settings restore, private records stay out of single notes. |
| CL-49 | Exercise Gallery, board and page controls with VoiceOver, keyboard, large type, dark mode, narrow width and rotation. | Reachable alternatives to dragging, readable titles, properties, counts and navigation. |
| CL-50 | Profile dense grouped results and rapid layout changes while saving, backgrounding and restoring. | Bounded projections and lazy rendering, cancelled results ignored, history limits and revision checks preserved. |
| CL-51 | Create and rename a relation, select local, self and external records, deselect one, cancel and save. | No duplicates or implicit inverse edits. Changes commit once. Undo and redo preserve IDs. |
| CL-52 | Navigate self and cyclic links, repeat a target and return to a dirty page. | User-driven navigation stays bounded. The original draft survives. |
| CL-53 | Delete, trash, restore and damage targets with unrelated edits in flight. | Distinguish unavailable states, preserve unresolved links, reject newly invalid targets and stale saves. |
| CL-54 | Duplicate and restore a graph with internal and external links and summaries. | Internal IDs remap and external IDs persist. Restore reconnects without recursive loading. |
| CL-55 | Count records, populated, empty and distinct values for each type. | Absent keys are empty. Empty strings, false and zero remain explicit values. Membership order does not affect uniqueness. |
| CL-56 | Test empty and nonempty percentages, checked and unchecked counts and percentages with blanks. | Document denominators. Empty scopes yield no invalid arithmetic. |
| CL-57 | Calculate sum, mean, median, minimum, maximum and spread on zero, odd and even samples with negatives and extremes. | Correct finite outputs, no coercion or invalid numbers. |
| CL-58 | Compare earliest, latest and day and month spans across leap days, time zones and partial months. | Deterministic Gregorian day arithmetic, no time-of-day shifts. |
| CL-59 | Switch summary scope and layout, filter out every row, group multi-choice records and hide fields. | Each matching ID once or all stored rows. Hidden fields stay hidden. No ordinary formula changes. |
| CL-60 | Remove a summarized field, undo, duplicate, restore and load older and mismatched files. | Summary settings validated, remapped and reversible. Compatible schemas remain readable. |
| CL-61 | Profile dense summaries and relation lists, switch rapidly, use large type, keyboard and VoiceOver. | Only requested statistics and targets loaded. No stale counts, recursive fetches or blocked controls. |
| CL-62 | Insert and reopen multiple placements of one view in the same and different notes. | Independent IDs and geometry, shared data. Old notes with no placements or only target IDs remain readable. |
| CL-63 | Insert in Text Notes by the caret, type above, resize, reanchor, toggle reading and undo. | Existing text flow reserves space. Adjacent previews stay separate. No reading-mode edits or RTF history loss. |
| CL-64 | Insert on Pages and Single Page with different sizes, reorder and remove a page. | Placement follows its page ID and stays inside it. Missing anchors can be relocated or removed without losing the link. |
| CL-65 | Move and resize on Infinite Canvas with zoom, negative positions, rotation and cancellation. | World coordinates survive. One note action per committed change. No writes during drag. |
| CL-66 | Use left, right, single and mixed panes. Switch notes during selection or editing. | Commands and history target only the owner. Late actions cannot affect another note or replaced reference. |
| CL-67 | Display a filtered Table, Gallery and Kanban. Open, edit, undo and restore from a second placement. | Matching saved view and summaries, no duplicated memberships in total, other previews refresh with committed records. |
| CL-68 | Change a saved view on one placement, resize, remove, undo and redo across note and Collection edits. | Independent timelines. Only layout and reference IDs enter note undo. Shared records remain current. |
| CL-69 | Delete a view, trash, damage, restore and replace the underlying target. | Distinct broken states. Reload, choose another view, relink and remove remain available without silent retargeting. |
| CL-70 | Duplicate, delete and restore notes sharing a Collection. Share a note and inspect payloads. | Fresh placement IDs retain geometry and targets. Notes and their exports contain no private record payloads. |
| CL-71 | Check viewport culling, repeated links, rapid writes, low zoom, VoiceOver, keyboard, dark mode and large text. | Bounded previews, no per-cell file reads, management controls reachable without dragging. Stale async work discarded. |
| CL-72 | Convert a whole ordinary table from a cell or range in each editor. Toggle headers, including blank, duplicate and missing labels. | One field per column in order. Unique editable labels, consistent preview, stable data row order and blanks retained. |
| CL-73 | Preview mixed values, leading zeros, long identifiers, leap days, checkboxes, URLs and numeric formats. Override types and names. Map single and multiple choices, repeated labels, empty options and separators. | Conservative suggestions, stable choice IDs and membership order. Invalid edits identify their column or cell. No lossy fallback or accidental formula activation. |
| CL-74 | Convert local, erroneous and imported formulas, unsupported cached results and literal equals text. | Snapshot values stay inert. Preserve the original formula table, cache and spreadsheet metadata. Report errors visibly. |
| CL-75 | Keep or replace the original, cancel, undo and redo. Check placement identity, text anchor, reordered pages and distant canvas locations. | Keeping leaves note history untouched. Replacement requires confirmation and one note undo. The new Collection survives undo. |
| CL-76 | Lock, group, edit, move or remove the source, switch notes or panes, or interrupt storage during conversion. | Stale input cannot overwrite a note. Failed creation leaves the original untouched. Completed library data remains reachable. |
| CL-77 | Reopen, duplicate, trash, recover and share converted data. Check large and sparse tables, both panes, keyboard, dark mode and VoiceOver. | Independent IDs, existing backup and privacy rules, bounded samples, responsive interaction and accessible recovery. |
| CL-78 | Search names, field names, values, choices and page text with mixed case and accents. | A Collection or record appears once per identity, independently of views and placements. |
| CL-79 | Open a hidden or filtered record from global search, edit and undo. | The full record opens by ID with normal revision guards and backup scheduling. No saved filter changes. |
| CL-80 | Edit, trash, restore and remove records while searching. | Results update on durable writes. Missing files and obsolete queries never revive a previous result. |
| CL-81 | Change source categories and search quickly across large or damaged Collections. | Existing note search remains available, partial results report failures and additional matches can be revealed. |
| CL-82 | Export a filtered and grouped Table, Gallery and Kanban with hidden fields and repeated cards. | Use saved field and result order, one row per matching record. Exclude hidden values, page bodies and linked record payloads. |
| CL-83 | Export all fields, long pages, numeric values, Unicode, multiline quotes and formula-like text. | Complete CSV, Markdown, RTF and paginated PDF remain readable. Spreadsheet-like text is inert in CSV. |
| CL-84 | Save complete Collection JSON with page text, choices, links, summaries and views. | The original typed snapshot decodes with unchanged identities. No unrelated records are included. |
| CL-85 | Export a note normally and then include previews from Manage Collections in each layout. | Normal output excludes shared values. Opt-in output uses bounded excerpts at the requested placements without changing the note. |
| CL-86 | Cancel export, select a damaged view, remove its page and repeat in the other pane. | Fail visibly on missing positions. Broken references reveal no old values. Never save an incomplete export or mutate history. |
| CL-87 | Back up converted records with single and multiple choices, filtered views, a board, a gallery and scoped summaries. | Every restored view evaluates against the same identities and typed values. Page text and options survive. |
| CL-88 | Restore a mixed folder, ZIP and legacy library with linked records, notes in different layouts and a trashed target. | Both notes resolve the same view. Restoring the target reconnects its relation. Private records stay out of note payloads. |
| CL-89 | Interrupt publication, truncate or omit one payload and retry each conflict policy. | The published snapshot remains usable. Bad blobs cannot replace local data. A subsequent overwrite invalidates open revisions. |
| CL-90 | Restore an older archive and repeat a current restore after local edits and search. | Legacy gaps leave local Collections intact. Keep Local, Keep Newer and Overwrite preserve their respective semantics and search follows the resulting data. |
| CL-91 | Navigate Library search, record pages, preview cards and export sheets with VoiceOver, keyboard and large text. | Controls provide descriptive labels, cancellation and non-drag alternatives. Protect drafts on search navigation. |
| CL-92 | Use large text on narrow Split View and rotate between orientations in light and dark modes. | Gallery and board columns remain reachable, action labels fit and preview controls stay distinct. |
| CL-93 | Search dense mixed data with a small index budget, cancel and switch queries, inspect memory and repeat after undo. | Bound retained index data and result pages. Cancelled work never supersedes the active query. |
| CL-94 | Keep one Collection open while another editor writes, trashes, restores or removes a saved view. | Offer explicit recovery. Retain unsaved edits until the user dismisses them, then reload current data without stale writes. |
| CL-95 | Run the complete Phase 6 sequence from conversion to scoped sharing and recovery with both note and Collection history. | Typed data, privacy, backups, editor focus and independent undo survive. Record all host and device gaps before release. |
| CL-96 | Use /collection, /gallery, /kanban, + and a blank block in a Doc with no saved Collections. Cancel, then create directly (field naming in setup/Configure), edit, close and reopen. | Direct creation skips the setup form with keyboard down (owner direct-create decision; Classic keeps full setup); right layout and captured boundary, three entries, working first detail, recovery reachable and Write below. Undo and Redo change the placement only. Check both panes and [8L.1](docs-8l1.md). |
| CL-97 | Link a view in two Docs. Make an independent copy. Sort, open, edit, undo, trash, restore, delete a view and relink. | Stable record IDs, live shared refresh, independent remapped copy and clear recovery. Reading stays read-only. No new targets in canvas previews or exports. |
| CL-98 | Interrupt after the Collection write and before note save. Restart, mix damaged and valid reminders, retry or dismiss. Repeat with a changed revision and after a successful note write. | Revalidate both owners. Retry one existing payload at the confirmed boundary. Already placed IDs do not replay. Never delete shared data. |
| CL-99 | Open a record from Table, Kanban, Gallery and a second Doc. Navigate repeated groups, edit all types and body, filter it out and return. | One record identity, one save, visible result or clear feedback, keyboard and discard protection, separate note history. |
| CL-100 | Add, cancel, rename and delete properties with similar names, multiple choices, opaque contacts, missing links, self and cyclic relations. | Stable IDs, guarded deletes, reversible view cleanup and no implicit numeric conversion or reciprocal write. [Build 289](docs-8l2.md#build-289) requires the relation picker to resolve from the active Collection store and edit only the draft. |
| CL-101 | Exercise record presentation across shared edits, duplication, interruption, cleanup, search, scoped export, backup and restore. | Preserve supported record-owned data across writers. Reject stale or incompatible writes. Verify privacy and [8L.2](docs-8l2.md). |
| CL-102 | Use Docs inline Collection header, view selector with >20 saved views, favorites, inline visible-fields search, sliders menu, safe view deletion with linked-note counts, expansion and return without toggling Focus. | All views reachable, hidden fields excluded from search, last view protected, referenced deletion warns and leaves recovery state without retargeting, undo restores ID, expansion preserves state and Focus. See [8L.3](docs-8l3.md). |
| CL-103 | Browse inline Table with aligned header/rows/footer, configure Layout & Visibility, Filter, Sort, Group, cancel Switch to Kanban, and run `12, 13, 14, 15, 16, blank` summary fixture with `>=14` filter, hide/show and None/Undo. | 6 records, 5 populated, 1 empty, sum 70, avg 14, median 14, min 12, max 16, range 4; `>=14` gives Matching 3/45 and All 70. Cancel leaves layout unchanged. Hidden field hides summary without deleting rule. |
| CL-104 | Exercise Gallery `Card Size`, `Preview` (No Preview/Document/Immersive), `Limit space`, visible fields, covers, item actions (`Move Out` gated), and style one of two placements of the same view with `DocsPlacementStyle`. | Adaptive lazy cards, bounded thumbnails, gated Move Out absent as dead button, and container styling strictly isolated per placement across text shifts, resizes, copies and reopen. Check an unstyled inline placement without an outer card, no added framing on tab reorder, cover clipping, first-photo preview and title clearance. |
| CL-105 | Exercise Kanban `Column Width`, `Show column colors`, `First→Last`/`Last→First`/`Manual` lane ordering, hidden/empty/Unassigned lanes, own-process drag with cyan drop line, accessible `Move` actions, multi-choice preservation and clear confirmation. | Hidden lanes preserve totals and exports. Invalid/stale/same-lane drops are inert. Multi-choice moves preserve other memberships without duplicates and confirm clearing to Unassigned. Undo/redo and choice pruning stay consistent. Check colored and neutral headers, count, select button and title clearance after increasing type size. |
| CL-106 | Q7-01. Import, cancel and remove a record cover via slash with concurrent edits. | Consume only a successful command. Preserve draft, validation, search, relations and conflicts. |
| CL-107 | Q7-02. Switch Table, Gallery and Board inline and fullscreen. Resize, search, revise the target. | Keep compact actions, filters, return, pinned footer and checked placement identity. |
| CL-108 | Insert `/collection`, `/gallery`, `/kanban` directly with pending/damaged receipts and cancel/stale checks; open `Manage Collections` to link an existing Collection or recover a receipt; create or duplicate a view when placement switching fails. | Direct insert creates one starter Collection without a setup sheet, routes pending/damaged receipts to recovery, exposes Link Existing + pending recovery in `Manage Collections`, never writes on stale/cancel, and never duplicates an already-saved view when placement switching fails (inline & expanded share placement-local `viewOrder`). Build 338. Verify all three stored starter records and view identity, undo placement only and redo the same reference. Build 340. Exercise keyboard dismissal and placement selection from compact and full controls. Verify no exit through publication and initial render. |
| CL-109 | Round-trip empty, plain, Unicode and duplicate `pageText` records, decode schema `6` and mismatched schema `2`, open a record from Table/Gallery/Kanban with scroll/search/collapsed groups/pane origin, and save after a filter hides the row. | Schemas `1–5` remain intact. A valid rich row requires `6`, unknown `7` throws `.unsupportedSchema(7)`, and a false version or changed plain projection fails closed. Check first-open rich input, media hashes, original data after a failed save, duplicate, restore, undo and the old-client refusal. `DocsRecordOrigin` preserves pane/view/group/row/scroll/search/collapsed state and filtered-out saves surface `returnBanner` without jumping to a wrong row or standalone Library Doc. F11. Remount after a grouped return, change search and selection, and verify old state and scroll requests cannot replay across modes or panes. A08. Consume a return, clear selection, change saved view and remount. Check the next key and no stale row or Gallery scroll. Preserve Add and Duplicate selection once. A08. Gallery selection and the explicit occurrence request must yield a single scroll, even on remount. Build 336. Compile the Collection origin test in both simulator configurations. A selection-only request must not own a saved row scroll and must leave scrollRowID nil after restoration. Build 340. Toggle the row number or card check twice. Keep opening separate, selection local and search intact. Build 342. Stage TableChecks and run Debug and Release with the complete DocumentModel target. Exercise rich body hashes in both packages. |
| CL-110 | Run `12..16, blank` (`70` all / `45` matching `>=14`), search to zero results in Table/Gallery/Board, hide all Kanban lanes, export `Blue`/`Mira`/`BODY6` in preview and Collection exports, scroll a wide Table horizontally, and size `0/1/3/4` items with `Add` tile and hidden lanes. | Footer displays `MATCH`/`ALL` scope next to summary values; zero-search vs filter-empty vs truly-empty vs all-hidden states are distinct with `Clear Search` preserving saved filters; `Blue` survives while `Mira`/`BODY6`/hidden fields stay excluded from previews and `.view` export (separate from `.complete`); `#`/`1..N`/`+` gutter stays pinned horizontally; drag clears on exit; `DocsCollectionSizing` fits empty table, Gallery `Add` tile, preview modes, hidden-lane notice and banner. Force a remount on return to the second membership of a record. Verify the saved search, horizontal offset, group and stable record after sorting. Measure long cards and Add at accessibility size. Build 338. Large table heights for zero and one record are 202 and 182 pt respectively. |
| CL-111 | In a record insert Table, Gallery and Kanban Collections, change a child alone, add a grandchild and links, switch views and reopen. Cancel once, duplicate, restore a backup, damage a reference, test the depth boundary. | Child revisions persist on parent Save without leaking into Library. Cancel preserves originals. Missing children, missing views, false versions and excessive depth cannot replace data. Return to the source row. |
| CL-112 | In a child record insert a board between Above and Below, draw in both handwriting modes, extend beyond bounds, return, type above, rotate, reopen and restore. Repeat with two same titles, missing assets and stale revision. | One native private editor returns to the source block with a fitted preview. Preserve failed drafts, ink, linked media and siblings. No Library or global search publication. |
| CL-113 | Start audio by slash and More, deny permission once, retry, stop, replay, delete, capture in the board, interrupt, fill storage and test Save during capture. Open a second pane and repeat after backup restore. | Recording attaches to the intended page or board with verified content names. Denial creates no track. Failed page import offers retry. Competing capture never takes the microphone. Discard leaves the original unchanged. |

## BL Text Note blocks and navigation

| ID | Action | Expected |
|---|---|---|
| BL-01 | Open a legacy Text Note with repeated paragraphs, empty lines, emoji, dividers, CRLF and a final newline. | The same RTF and plain text remain readable. Each paragraph has its own identity, including the trailing blank. |
| BL-02 | Type, paste, replace all, split at the beginning or middle, join and undo. | Surviving paragraphs retain their links. A removed target becomes unavailable. Undo restores its identity. |
| BL-03 | Wrap adjacent siblings in a section or child page. Nest pages, lift a child and ungroup. | Content remains in order, ownership is acyclic and title text survives ungrouping. |
| BL-04 | Move and duplicate sibling ranges including nested pages and identical paragraphs. | Moves retain stable IDs, copies get fresh IDs. Boundary actions and stale selections leave source unchanged. |
| BL-05 | Move and duplicate anchored images, tables with formulas and Collection placements. | UTF-16 offsets follow their owners. Copies have fresh object and cell IDs, the same assets and shared Collection targets. Floating objects stay independent. |
| BL-06 | Round-trip structure and links in document JSON, editable archive, backup and duplicate note. | IDs are note-scoped. Older notes decode, invalid structure cannot corrupt text or create cycles. |
| BL-07 | Navigate nested pages, return, fold a section and H1–H4 headings in Pages & Blocks. | Fold stops before the next peer. Back returns to the page row. Closing preserves full text, Outline, search and exports. Open a nested page once and type immediately into its visible body. Avoid a hidden card, second open, title overwrite or stealing a newer caret. |
| BL-08 | Copy a link before typing in a legacy note. Add Link in another Text Note, move the target and reopen. | Exact paragraph resolves including repeated text. A removed, invalid or trashed target reports unavailable. |
| BL-09 | Follow block links within and across panes, then to a closed note from each side. | Focus goes to the target. Only the requesting pane switches. Pending text is saved. |
| BL-10 | Mix typing, table changes, grouping, lifting, moves, undo and redo. | Each structure action takes one step, including metadata-only edits. No late callback changes the restored note. |
| BL-11 | Combine links, emoji, styled text and dividers with anchored content. Move, duplicate, reload, undo and replace all. | RTF runs, targets and anchor ownership survive. Boundaries and stale snapshots do not mutate content. |
| BL-12 | Read and navigate pages on light and dark paper, in print layout and Reading. | No edit actions in Reading. Selection, zoom, heading and page navigation work in both orientations. |
| BL-13 | Use /page through three nested levels, repeated titles, Return, Back, breadcrumb, outline, link, undo and reopen. Cancel a blank draft, retry a failed save and remove an ancestor. | No invalid node. Preserve one insertion step, parent scroll and stable IDs. Keep focus in the parent on creation. Focus the child after explicit open per BL-17. Reveal surviving targets and explain unavailable ones. |
| BL-14 | Insert and convert a Page card. Swipe previews, change size, image and background, cancel, apply, reset, duplicate and restore. | Same Page ID on style changes. Copies remap links within the copied subtree only. Previews track current content. Older notes load safely. |
| BL-15 | Fold nested toggles with hidden photos, tables and placements. Move a group inside, select, undo and follow a child link. | Hide descendants and their reserved space together. Preserve RTF and offsets. Avoid hidden edits or drops. Support accessible disclosure, split isolation and Reduce Motion. |
| BL-16 | Open `@` mention twice in a Doc, verify `Recently Used` with page/paragraph icons and ancestor breadcrumb (`→ Parent`). Follow `@Links to This Page` backlink without discarding edits. | Recents deduplicate and cap at 6 per note with zero schema mutation. Backlinks retain ancestor path and reject stale/deleted targets. |
| BL-17 | Create inline `/page` (`Weekly`), `/card`, and table cell page (`Content → Page`). Type `NOW` immediately without tapping, cancel card styling, and open/return via child, card, cell, and record pages. | Creation stays in the parent continuation line (or originating table cell preview) until explicit open; duplicate titles stay distinct by ID. Cancelling card styling leaves document and Undo untouched. Child, cell, and record pages share `DocsPageEntryRoute` return semantics without schema mutation. Reflow above a parent bookmark. Use a valid child return path and stable viewport anchor. Reject moved parent chains. Build 338. Verify the created card and parent continuation IDs independently. Open the intended duplicate by ID before inserting a child break. Build 339. After the first NOW and archive restore, insert the next page on its own blank line. Verify both parent continuations, two page IDs and both NOW runs after redo and restore. |

## TK Templates and tasks

| ID | Action | Expected |
|---|---|---|
| TK-01 | Insert built-ins at the start, middle and end of a paragraph and into a blank note. | Text around the caret survives, including emoji, rich styles, repeated text and a trailing blank. |
| TK-02 | Designate a Text Note as reusable, edit it, reopen it, insert twice and remove the designation. | Each insertion is independent. The source, templates gallery and existing paper settings survive. |
| TK-03 | Insert a nested template with dividers and internal and external links. | Fresh IDs preserve hierarchy. Internal targets follow the copy. Other URLs stay intact. |
| TK-04 | Insert formulas, images and shared Collection references around existing objects. | Fresh object, cell and placement IDs, preserved formula coordinates and shared targets. Existing anchors follow the text. |
| TK-05 | Mix template insertion with typing and table edits, undo, redo and reopen. | One document step per insertion in the requesting pane. No stale saves or resurrected content. |
| TK-06 | Cancel or try a deleted source, missing asset, malformed RTF, stale caret or Reading mode. | Explain failure without replacing existing content. No editing in Reading. |
| TK-07 | Turn a paragraph into a task, add a schedule, priority, due date and reminder. | The paragraph keeps its ID, text formatting and links. Dates are independent and survive an offline reopen. |
| TK-08 | Complete and reopen by checkbox or Details. Remove task status and undo. | The glyph, strike, active list and metadata agree. Undo restores one coherent change. |
| TK-09 | Move, duplicate and group tasks. Remove a marker while typing or paste a checklist. | Dates follow the original. Copies have independent IDs without stale alerts. Removed markers drop scheduling. |
| TK-10 | Open Tasks with old, new, template, trashed, missing and duplicate-title notes. | Active checklist rows appear once. Exclude templates and trash. Report unavailable notes without discarding valid results. |
| TK-11 | Search and filter by completion, schedule, reminder, today and overdue. Change sort and cross midnight. | Calendar boundaries and completed states match the filter and the original note. |
| TK-12 | Open identical task names across notes and nested pages. Edit, undo and redo in the source. | Resolve by note and block ID. Reject stale legacy rows and keep Reading read-only. |
| TK-13 | Set a reminder with device alerts off, deny permission and return to the app. | Offline dates and the Reminders filter work. No permission request until explicit opt-in. |
| TK-14 | Allow alerts, set multiple times and inspect pending requests. | Only future open reminders queue. One generic alert per note and block. No task text or remote delivery. |
| TK-15 | Edit, complete, convert to text, undo, delete, restore or designate as a template. | Reconcile pending alerts. No changes to unrelated requests. Reopening schedules only future dates. |
| TK-16 | Open a task alert, including a stale target, with and without another note open. | No stale note is resurrected. No active editing session is displaced. |
| TK-17 | Test a large queue, interrupted scan, disabled notifications and missing files. | Bound pending alerts, report limitations and keep all task dates visible offline. |
| TK-18 | Verify LiveContainer with local notification support available and unavailable. | Keep scheduling, due dates and completion usable regardless of host authorization. No entitlement dependency. |
| TK-19 | In modern Docs add a task via Quick Composer, rename it in Details, toggle completion from the Tasks sidebar or Daily card, and set distinct Schedule, Deadline and Remind Me dates while alerts are off. | Native `"○ "`/`"☑ "` markers sync immediately with one undo step and unchanged block ID. Blank task lines stay excluded. Offline reminders persist even when device alerts are off or denied. Classic `TextTaskSheet` stays unchanged. |
| TK-20 | In modern Docs search the Template Gallery by title/category, preview a built-in (including table formula) and a user template, and insert twice at the cursor (V52). | Each insertion yields independent block IDs while preserving intentional shared Collection references. Classic `TextTemplateSheet` stays unchanged. |
| TK-21 | Q5-01. Open Quick Entry via keyboard and menu, capture text, link, task or image into a Doc, nested page or day. Cancel, remove a page, switch pane and inject a failed save. | Focused editable draft, explicit destination, no fallback write. Preserve live owners, adjacent anchors, undo and retry. |
| TK-22 | Q5-03 and Q5-04. Schedule Monday, remind Tuesday, set deadline Friday, combine all on one day and complete in source. Fail one read, change ownership mid-scan, retry. | One task per day with appropriate badges. No stale result, duplicate alert or redundant save on open. Partial failures are visible. |
| TK-23 | Complete a task inline, via the Daily Tasks card, and in the Inspector Tasks tab; inspect Calendar (`Completed tasks scheduled for YYYY-MM-DD`, `View All Completed Tasks`, yesterday and empty `0` states), Library `TextTaskList` (`View Completed Tasks (N)` and `Show in Document` vs row tap), and the transient `Completed · <title> · View completed · Undo` banner; reopen once and include an unscheduled completed task. | Open counts match Daily, schedule, due or reminder matches. Completed counts match scheduled civil day only, per owner Test 25. Check DST and mismatched Daily, due and reminder days. Interrupt a move between writes and reject duplicate retries by ID. Allow equal titles with distinct IDs. Completed rows remain at their original source block and are never hidden from recovery. `Undo` fires only while `document.id`, `docUndoTimeline.count`, and body text match; unscheduled completed tasks remain reachable. F17. Reject an attached task before writing either note. Reassign the attachment and retry. Keep the empty destination owner and its media through save, failure and scoped export. |

## AC Advanced Text Note content

| ID | Action | Expected |
|---|---|---|
| AC-01 | Insert code beside emoji, tasks, nested titles and anchors. Edit, copy and remove. | Preserve exact source, whitespace and selected language. One undo step per commit. |
| AC-02 | Highlight comments, strings, numbers and keywords across languages. | Plain text remains literal. Highlighting never executes code or changes source. |
| AC-03 | Enter scripts, Greek names, radicals and nested fractions. Edit and reopen. | Render supported notation. Unsupported or malformed input retains its source with visible feedback. |
| AC-04 | Move, duplicate, reuse as a template and restore a note with content. | Copies have independent identities and preserve source. Links and anchors continue to work. |
| AC-05 | Export a note with code and equations to PDF, Markdown and RTF. | PDF shows formatted content, text formats retain source and fenced code cannot break out early. |
| AC-06 | Test long content in Reading and split panes, rotate and switch paper. | Full source stays reachable. No overlap, edits in Reading or stale commits. |
| AC-07 | Embed an existing or newly created Infinite Whiteboard from a Text Note. | Preview opens the original Veritas canvas. Undoing insertion leaves the Library note safe. |
| AC-08 | Draw, erase, undo and return from each pane. Open the same whiteboard in the opposite pane. | Return to the source block, keep the other pane and avoid a second writer. |
| AC-09 | Move, duplicate, remove and restore a board reference. Trash or lose its target. | All copies share a local ID. A missing board remains identifiable. No orphan recreation or drawing inserted into ordinary exports. |
| AC-10 | Insert page breaks around text and nested pages. Rotate, zoom and change layouts. | Pages reserves the next sheet. Continuous and Reading show a marker. Removing a break preserves surrounding text. |
| AC-11 | Export multiple breaks, formatted code, equations and anchored tables to PDF, Markdown and RTF. | PDF starts a new sheet at each boundary. Text formats preserve explicit break markers and source. |
| AC-12 | Mix block insertions with typing and history, save and restore, compare prior notes. | No new break for plain marker-like text. IDs, undo order and relative anchor positions survive. |
| AC-13 | In modern Docs create, edit, erase, undo, save, reopen and remove a bounded single-page Sketch (`Blank`/`Grid`/`Lined`/`Dark`), and verify native Whiteboard stays separate and unchanged (V40, V41). | Drawing saves deduplicated `.pkdrawing` data via `importDeduplicatedAssetDataOrThrow`, stays strictly one page with clamped dimensions, and preserves backup/restore compatibility. F12. Deny note publication after drawing installation and provide a corrupt digest target. Keep the draft available and publish history only after a successful retry. |
| AC-14 | Q6-04. Save and reopen disposable code and equation samples with unsupported syntax. | Keep editable source and document exact renderer and export limitations. |
| AC-15 | Open a private Doc whiteboard in single pane, primary and secondary Split View (beside a Doc or standalone board). Draw, add a rotated square beyond an oval and unique text/handwriting, tap Back, reopen two same-title private boards plus an explicit link, search the unique string, delete and undo. | Native Veritas toolbar and one single Back chevron appear with zero redundant Return pill. Dirty commits render bounded previews from rotated content bounds (retaining prior preview on failure, clearing only when empty) and refresh `searchableText`. Global/Inspector search routes hits through the parent Doc to the exact `.whiteboard` block with zero Home/Library item or standalone leak. F13. With stale, missing or damaged named preview bytes distinguish the current revision from the retained image. Clear an empty drawing and reject stale asynchronous returns. A07. Reconcile after deletion and Undo of the sole board block with the manifest unchanged. A10. Reopen with only a cached photo plus missing original. Retry after restoring the nested asset. Build 335. Compile the shared overview call in both simulator configurations. A missing photo produces no PNG and remains nonempty. Restoring it yields a decodable PNG. Removing the last object deliberately yields no PNG and an empty board. |
| AC-16 | Insert and reopen code blocks across all 37 languages and 19 themes (including Darcula and Dracula) and unknown custom IDs with spaces, slash, café and wrapped lines; toggle Wrap/Preview; interrupt body installation and tap Retry; edit an equation from `x^2` through `\frac{x^2}{` and cancel or recover; store `graph LR` / `A --> B` offline. | `TextBlockContent.Language` stays at 6 cases for legacy decoders while optional `codeLanguageID`/`codeThemeID` round-trip verbatim through Codable, join, duplicate, template and dynamic sanitized fences. UIKit gutter stays aligned to wrapped logical line starts with active-line band. Retry installs the already-saved block once. Equation keeps incomplete source editable beside the last valid preview, cancels cleanly, and explains verbatim source fallback. No Mermaid engine or inline math renderer is enabled. Queue rapid source and style changes with IME marked text, Undo, dismissal and reinstall. In unwrapped mode verify the final glyph of a 10,000-character line. Check the existing 65,536-unit token limit and source preservation. Scroll a 3,000-line CRLF sample and a long line through wrap, theme and IME changes. Check visible colors, exact logical numbers, caret, offset, cancelled scans and bounded installation. A12. Check live marked input and selection-only unmark on a long wrapped line. Keep line numbers and resume syntax styling without another key. A12. End composition without selection or text change, then verify token and gutter refresh on rotation. |

## WD Writing and Daily Notes

| ID | Action | Required result |
|---|---|---|
| WD-01 | Toggle Focus in Pages and Pageless with a selection and outline open. | Keep the rich editor, selection, layout and zoom. Restore controls on exit. No new undo step. |
| WD-02 | Enter Reading and use Daily Notes. Return to editing. | Reading stays read-only. Focus is available in editable modes. |
| WD-03 | Use Focus in one split pane. Type, undo and redo, play or record audio, rotate and exit. | History and chrome are pane-local. Keep active audio controls and an accessible exit. |
| WD-04 | Create a blank day from the Library and open it again from View. | One ordinary Text Note per chosen day. No automatic creation while browsing. |
| WD-05 | Navigate Today, previous and next existing dates across DST, time zones and leap day. | Local civil date survives renames and travel. Skip gaps without creating notes. |
| WD-06 | Duplicate, trash, recover and restore conflicting dates. | Copies are undated. Hide trash, show all active matches and keep unrelated notes intact. |
| WD-07 | Create a day using built-in and custom content templates. | Independent blocks, formulas, source and shared links survive. Do not schedule source alerts. |
| WD-08 | Cancel loading or use a missing template or stale target. | Do not navigate to another date, overwrite or create an empty replacement. |
| WD-09 | Switch dates in both panes including a day already open. | Flush edits, avoid duplicate writers, preserve each history and restore focus. |
| WD-10 | Reopen a dated note from disk and backup and read older manifests. | Calendar identity survives. Legacy documents stay undated. Verify export and task visibility. |
| WD-11 | In modern Docs open a dated note, use the `< date >` header pill, toggle tasks in the inline Daily Tasks card, and run Move to Daily Note across DST/leap-day dates. | Relative header and civil date survive Page Style edits and reopen. Destination note writes succeed before source removal, keeping Undo on source. No new global Calendar or Tasks UI. |
| WD-12 | Q5-02. Restore two notes for one day, open the header, date link, Calendar, Add Task, Move and Quick Entry. Cancel, choose second and simulate read failure. | No implicit first match, duplicate creation or writing into a stale pane. |
| WD-13 | Q5-05. Insert Today and a picked date, undo, redo, reopen across DST, change zone, export. Create with default, blank and missing template. | Civil day preserved, no relinking prose, explicit creation only. Existing days never receive a template on open. |
| WD-14 | On an empty day with a missing default template configured, open Calendar, tap `Add Task for YYYY-MM-DD`, schedule into an existing non-daily Doc, test explicit opt-in `New Daily Note`, duplicate Daily Notes without default selection, stale removed page in Quick Entry, and Cancel/Retry. | Destination resolves before any template lookup; non-daily Doc scheduling creates zero Daily Notes and performs zero template lookups. Stale page never redirects to root; Retry keeps draft and explicit `Owner:` visible. Inbox, recurrence, descriptions, and dated completion log stay unenabled per `docs-planning-contract.md` with `GAP-10` untouched. |

## IX Text Note integration

| ID | Action | Required result |
|---|---|---|
| IX-01 | Search typed text for code, TeX, a renamed daily date and ordinary rich text. | Use the same local FTS rows and filter. Exclude drawing IDs and synthetic break markers. |
| IX-02 | Update and remove source, undo, rebuild, restart and restore legacy notes. | Refresh existing typed rows without stale matches or duplicate migration rows. |
| IX-03 | Open a search hit after moving a paragraph, including a checklist item. | Jump to the matching saved block when resolved. No task editing or note mutation. |
| IX-04 | Search during a category switch or after a deletion. | Outdated hits never revive or open a trashed note. |
| IX-05 | Paste links to another note across several paragraphs and format them. | Incoming block links lead to each referencing paragraph. No duplicates from styling. |
| IX-06 | Remove a link or its target, trash or lose a source, then scan again. | Report unavailable targets or sources and keep intact results. Ignore external URLs. |
| IX-07 | Follow a backlink across panes with unsaved text, also in Reading. | Keep source edits and pane histories. Focus an already open destination without creating another writer. |
| IX-08 | Open modern Docs 4-tab Inspector Sidebar (Table of Contents, Tasks, Attachments, Find) at wide and narrow widths, toggle disclosure on pages/toggles, check empty task exclusion, search text + attachment names, and open Page Info & Stats. | Docked >= 780 pt, floating dismissible < 780 pt without recreating TextKit. Blank task stubs excluded. Stats match local counts with no paywall. Classic toolbars retain `outlineDockPanel` and `inNoteSearchStrip`. |
| IX-09 | Q1-01. Open a single modern Doc with no cached summaries, then a secondary Doc beside Pages and Whiteboard. Cycle Folders, Documents, Split and return. | All three modes work in either role without changing the open notes, writing, clearing selection or installing a second editor. Classic and canvas controls are unchanged. |
| IX-10 | Q1-02. Reopen via the collapsed icon, invoke the context menu, select a mode by chevron, swipe the sidebar, fold an outline, scroll then switch away and back. | Single collapsed icon, checked menu, retained scroll and disclosure, three accessible buttons, independent panes. No accidental block drag. |
| IX-11 | Q1-03. At pane widths 779, 780 and 781 pt, open Insert and the formula and style controls, rotate and resize in Pages, Reading and Pageless Docs. | The overlay never covers the peer. One 276 pt inset at 780 and above. Docked Insert stays stable. TextKit identity, selection, writing width and zoom remain correct. |
| IX-12 | Q1-04. Exercise Escape in Find and floating navigation, VoiceOver, large text, RTL, pointer, Reduce Motion and Focus. Inject load, flush and save failure and a stale owner. | Dismiss only the active surface. No failed or stale switch publishes. Explicit successful actions use the last edit, preserve histories and keep handwritten tags, tools and Library state intact. |
| IX-13 | Q2-01. Browse nested and duplicate names, empty and missing folders, cycles, Unfiled, duplicate revisions and mixed modes. | Count active root Docs once per ancestor. Show unresolved locations safely. No manifest, global preference or handwriting writes. |
| IX-14 | Q2-02. Cancel New Tab and New Document, confirm in an empty subsubject on either side, close, reopen, rename, move, trash, restore and relaunch. Inject failed load, draft, save and missing child. | Create only on confirmation. Restore available tab IDs and child anchors. No stale preview, duplicate writer, orphaned split, lost draft or tab on failure. |
| IX-15 | Q2-03. Reorder, hide and reset sidebar sections. Pin a tag shared with ink, open Tasks and Calendar, then switch modes and panes. | Pins search Docs only. Preserve Library order, filters, tags, favorites, dividers, Classic and handwritten tools. Keep Tabs and folders reachable. |
| IX-16 | Q3-01. Fold two branches, search text and attachment names, open a task or cell page, change modes and reopen the Doc. Use Back after a rename or deletion. | Keep inspector tabs, search, highlights, limits, scroll, caret and Back history per root. Reveal only relevant ancestors. Deleted pages resolve safely with notice. |
| IX-17 | Q3-02. Open two Docs, jump by backlink, focus, explicitly swap, resize, close the drawer and then close Split. Repeat in Reading. | No duplicate writers or crossed histories. The correct page and inspector follow each Doc. Only explicit pane actions affect layout. |
| IX-18 | Q3-03. Fail read, draft flush and each save. Replay a prior operation after role, focus, route or revision changes, including A to B to A. | Keep both bindings on failure. No double flush, late publication, stale save or history overwrite. The next valid attempt works. |
| IX-19 | Q3-04. Put a Doc beside Pages or Whiteboard on each side. Switch sidebar modes and Doc tabs, rotate, draw, undo and relaunch. | Only explicit Split commands can replace a canvas. No ink, tool, tag, focus, keyboard or gesture leakage. Original drawer and Library still work. |
| IX-20 | Q4-01. Stagger four fingertips, lift unevenly, repeat with Pencil, other pane, drift, pinch, long hold, interruption and VoiceOver. Exercise two and three fingers separately with preferences on and off. | One eligible Quick Open, no history action. Preserve Undo, Redo, native selection and system gestures. Never install on canvas. |
| IX-21 | Q4-02. Use Cmd+O and menu. Search duplicate names, nested paths, dates, folders and views. Use arrows, Return, Escape and a stale target. | Open in initiating pane or focus live owner. Cancel restores focus and selection. No file creation or stale result opening. |
| IX-22 | Q4-03. Type a shared tag in two Docs, Pages and Whiteboard. Pin, open, swap one of two occurrences and undo and redo. | Only that occurrence changes. Preserve rich formatting, saved anchors, tag counts and global search. Reading never mutates. |
| IX-23 | Q4-04. Use Unicode, headings, punctuation, links, fenced and inline code, equations and paste. Move tagged blocks, select through badges, export, back up and reopen. | Rebuild exact Doc and block hits from readable text. No false tags in excluded content, orphan badges, global tag edits or custom RTF dependencies. |
| IX-24 | Q6-02. Search page and whole Doc for literal punctuation, case, accents and word boundaries in paragraphs and tables. Replace, undo and switch pages. | Highlights and edits agree. Exclude siblings in page scope, protected cells and stale matches. |
| IX-25 | Q6-02. Find identical child names, moved and folded hits, attachments, record titles and backlinks. Try missing targets and Back. | Resolve owners by identity, show paths and failure, keep Library search separate and read-only. |
| IX-26 | Rename `Middle`, reorder `Two` before `One` (with `Deep` under `One`), jump to `End123` from Find and Outline, close the rail twice (with an image loaded above, rotation, Split, and Reading), and search two `#orchid` hits on one line plus a nested child hit. | Outline and jump resolve by committed block ID with active-route highlighting and `"Empty Toggle"` fallback. Closing the rail keeps the pinned occurrence visible instead of snapping to top (`12-A`/`12-B`), while user scroll and Back clear the pin. Find separates Body & Attachments from Collection Records, labels `Match 1 of 2` / `Match 2 of 2` with distinct snippets, and selects the exact clicked range. Delete the selected heading before delivery. Require a safe refusal. Load an image at unchanged width above a wrapped result and keep the occurrence visible. F14 F15 F23. Search a parent-only title, two boards sharing text, a table sharing a token, a typo and a saved new revision after forced termination. Board jumps require content, ID and revision. Protect standalone title results. A09. Check a single heading destination per logical paragraph with soft line breaks. A07. Retry both index families on missing payload, altered membership and failed OCR, including a restored block with an unchanged board revision. A07. Interrupt between typed and ink refresh and restore old membership before restart. Reconcile both source families and preserve the peer. |

[Build 327](docs-q9.md#build-327) reopened IX-16 and IX-18 at app compilation. Verify the smaller editor expressions in both configurations. Clear seeded navigation before checkpointing and verify a retired pane cannot repopulate the cache in either role.

## IT Task and storage integration

| ID | Action | Required result |
|---|---|---|
| IT-01 | Select a day in Tasks and rename its Daily Note. Include matching deadlines, schedules and reminders. | Each open match appears once. Use the civil date for Daily Notes and local instants for explicit task dates. |
| IT-02 | Complete, undo, trash, restore or designate a source as a template. | Tasks, dates and eligible alerts follow current content. The Today filter retains its prior semantics. |
| IT-03 | Restore folder, ZIP and single-file backups containing a structured daily note. | Reopen blocks, tasks, board references, dates, source and breaks. Preserve archived content and active summaries. |
| IT-04 | Open an old checklist with no identities and import an undated copy. | Read task text, resolve an unchanged legacy row safely and never create extra daily entries. |
| IT-05 | Export Collection previews beside emoji, dividers, code, equations, page breaks and anchors. | Markdown and RTF keep source. PDF preserves sheet boundaries. Preview does not modify the original. |
| IT-06 | Share standard exports and compare with the explicit preview option. | Private board content and unrequested Collection records stay out of exports. Check original owners and links after restore. |
| IT-07 | In modern Docs open `Export & Preview…`, switch scope (`Selection`/`Current Page`/`Whole Doc`) and format (`PDF`/`PNG`/`Markdown`/`HTML`/`RTF`/`Plain Text`), toggle `US Letter`/`A4`, `Portrait`/`Landscape`, `Frontmatter` and `Dark Appearance`, inspect disclosures, test `Print`, and cancel before exporting (V28, V29, V43). | Scoped output excludes private unselected siblings. Live preview matches output; `includeCollectionPreviews` defaults off; `.docx` writer unavailability is honestly disclosed; Cancel writes zero temp files. |
| IT-08 | Q8-01. Export root only, whole Doc, child with and without descendants, selection and a stale child. | Exclude forbidden sibling, hidden selection and ancestor. Never fall back on scope loss. Preserve hard breaks, links and returns. |
| IT-09 | Q8-01. Opt into saved Collection previews. Change scope during load, retry missing views and compare shared placements, filters and hidden fields. | No default reads, stale rows, private body, relationship target, hidden field or ID placeholder. Preview matches shared output. |
| IT-10 | Q8-01. Check rich runs, paired photos, files, drawings, captions and links across formats, print and TextBundle. | Preserve order and in-scope assets, disclose flattening, reject missing assets and unsafe paths. Cancel before sharing writes nothing. |
| IT-11 | Select RED1 and BLUE3 around OMIT2. Filter to Blue with Mira and BODY6 present. Change scope, format, page or pane before completion and revoke consent. | Only approved bytes, never OMIT2, Mira or BODY6. Late and mismatched projections cannot deliver. Full archive requires separate consent in preview. |
| IT-12 | Import `.md` and `.markdown` (mixed case) through the isolated modern Docs `Import Markdown…` flow with UTF-8 BOM, CRLF, Unicode, headings, nested lists, tasks, safe/relative/unsafe links, fenced code (including unknown ID), `$$` equations, GFM tables, unclosed fences, raw HTML, and a missing image. Cancel once, then insert and reopen. Verify TXT, CSV, RTF, DOCX, PDF and Library picker remain unchanged. | Parser is pure Foundation and never reads relative paths, fetches remote URLs or executes unsafe schemes; unsupported syntax stays visible with warnings. Cancel leaves the Doc untouched with zero Undo steps; confirmed insert commits fresh editable structures in one Undo step. Protected `LibraryRootView` picker and `TextAndEbookImportManager` remain untouched. Reopen D04.4 with the selection changed, pane swapped, or route left and reentered while picking or reviewing. Reject stale callbacks. Verify the last of 10,000 cells and a row with extra values. Exercise 20,000 total cells including blanks, a further ragged row, 2,000 × 2,000 expansion, an oversized file and cancellation during staging. Refusals must leave the source and document intact with a useful message. A11. Cancel inside malformed inline input. Check excess raw cells, source lines, blocks and runs before review. Require no destination edit. Build 333. Reject 41 00 42 43, reversed or mixed ambiguous padding and decoded NUL. Accept marked UTF-16 and unmarked AB in either byte order. For LF, CRLF and CR preserve spaces and intentional blank lines in closed and unclosed code. A final separator alone adds no line. |
| IT-13 | Open every modern export shortcut from a narrow selection or child. Hide the title. Toggle a saved view, change it in the other pane, switch format away and back, then replay old rows. | Only the current review may leave. Missing views stop delivery. Hidden titles stay out of filenames, print jobs and bundle names. Require a positive visible marker and no sibling, private field or record body. Replace a reviewed attachment by equal-length different bytes and repeat for a sketch, photo and markup. Require a fresh review before TextBundle output. |
| IT-14 | Decode every reviewed format. Exercise repeated and final breaks, a wide table and an oversized cell, marked images, captions, PNG overflow and duplicate bundle names. | Preserve the final line, repeat fitting headers and disclose cropped images. Reuse reviewed bytes, verify relative paths and refuse mismatched or missing sidecars. Print three same-anchor images, captions and page breaks. Check each appears once. Never group across a block or anchor. Build 338. Print consecutive and trailing empty breaks on two pages and labeled breaks on three. Preserve both labels and the last line. |

IT-10 reopened for [Build 325](docs-q9.md#build-325). The renderer annotation alone did not isolate its nested PDF helpers. Exercise scoped text, photos and sketches together in DocsScopedExportTests on Debug and Release. Portable checks cannot verify actor isolation or rendered output.

## KA Keyboard, accessibility and split history

| ID | Action | Required result |
|---|---|---|
| KA-01 | Focus the body in each pane and use Control-Command shortcuts for blocks, dates, backlinks, task details and Focus. | Only the first responder acts. Use the existing sheet and document checks. Cache each shortcut, Escape, slash navigation, Undo and Redo on A. Transfer focus to B, explicitly deliver to A and require no action. Return to A, repeat and type K once. Check both directions and marked text. |
| KA-02 | Press Escape during slash selection, composition and in Focus mode. | Give the slash menu and text input priority. Exit Focus when safe. |
| KA-03 | Use Reading with hardware undo, gesture redo, Replace and Insert. | Keep navigation, selection, Find and Copy. Do not mutate the note. |
| KA-04 | Use VoiceOver and accessibility text sizes in Pages and Blocks and the toolbar. | Identify break, code and equation cards, paragraph actions, view controls and history by name. |
| KA-05 | Undo typing, insert a block or edit a table, and retry redo. Repeat in reverse order. | Discard both abandoned redo stacks. A new branch never brings old block or text snapshots back. |
| KA-06 | Switch, swap or close split documents during edits. Return and undo. | Document histories follow note IDs. Ignore late edits from a replaced pane. |
| KA-07 | Interleave text, task, table and advanced block history around a switch. | Preserve identities, live UTF-16 offsets and chronological undo, redo and trimming. |
| KA-08 | Q8-03. Audit Docs touch, keyboard, pointer, resizing, inbound and outbound transfers, shortcuts, calendar and reminders offline. | Preserve protected editors. Unsupported integrations stay inactive. No new permissions, targets or external services. |
| KA-09 | Escape and reopen slash, cell, Find, style and preview. Type K, then alternate paste, row move, image and Bold7. Immediately undo and redo each edit, branch and reopen. | No reopened canceled token or stolen focus. Respect marked text and hidden keyboard. Ranges, stored emphasis and both history buttons track actual changes within depth and memory limits. Peer remains unchanged. Replay the chooser Escape after responder transfer. The obsolete field must ignore it. Build 338. Replay the first storage edit without delegate preflight after load and after Undo in both roles. Expect one snapshot, correct branch redo and saved IDs. Repeat with focus restored after blur. |

## ST Large Text Notes and regression review

| ID | Action | Required result |
|---|---|---|
| ST-01 | Create 20000 paragraphs with composed characters, nested groups, code and repeated tasks. Edit near the start and end. | Keep stable block identities, UTF-16 boundaries and task counts after edits, rendering and a round trip. |
| ST-02 | Filter large task and reminder sets and search for repeated code. | Return the same eligible rows and a deterministic bounded queue. Omit template and deleted sources. |
| ST-03 | Resolve dense image and table anchors alongside unrelated cards. | Only anchored objects move. Repeated identical positions do not republish the document. |
| ST-04 | Trim large rich and structured undo stacks and retry after a pane switch. | Account for source bytes, honor depth and memory limits and keep at least the latest entry. |
| ST-05 | Export a long attributed body with inline styles, breaks, code, dividers and emoji. | Preserve source order, run styling, sheet identity and explicit selection scope. |
| ST-06 | Open and scroll dense notes in both orientations with search, outline and split panes. | Measure memory, responsiveness and typing with Instruments and compare with the baseline. No stale layout callbacks. |
| ST-07 | Review every catalogue group, run all automated suites and record device gaps. | Keep failures visible, publish exact commit evidence and distinguish automated results from device sign-off. |

## DS Docs shell and page styling

| ID | Action | Expected |
|---|---|---|
| DS-01 | Open legacy Text Notes alone, beside canvas and in each split role. Resize and rotate, toggle the toolbar and return. | Back or Swap and Close, switcher, title, outline, history, Find, export and More stay reachable. Only Docs changes. Check the grouped controls, floating strip, central Insert, separate Separator and title statistics in Page Info. |
| DS-02 | Use Insert, Aa, selection formatting, links, lists, fonts, colors, photos, table, tasks, audio and the calculator with keyboard shown and hidden. | Single contextual bar, correct insertion point, reachable last line, no lost caret, duplicate action or mutation in the wrong pane. |
| DS-03 | Try Reading, Focus, Pages, Pageless, zoom and a recording during mode changes. | Reading keeps navigation and selection, disallows edits. Exit Focus, recording stop and correct history remain available. |
| DS-04 | Open Page Style, preview a paper, cover, crop, description, title, width, type and spacing. Cancel, retry, apply, undo and redo. | Cancel and unchanged drafts are inert. One chronological document action per change, no text or anchor loss and no write after switching notes. |
| DS-05 | Mix styles, headings, links, blank paragraphs, dividers, emoji and wrapped objects. Change body defaults and undo after typing. | Preserve explicit formatting, anchors and block IDs. New body defaults persist. A cover-only edit retains legacy line spacing. Print layout retains its margins. |
| DS-06 | Use a large photo as a header. Duplicate, clean assets, restore all backup formats and import a single note. Try missing photos. | Bounded shared image survives remapping and cleanup, independent Library cover, recoverable missing state. Legacy notes still decode. |
| DS-07 | Export visible and hidden titles with cover, breaks, code, equations and tables. Compare PDF, RTF, Markdown and editable backup. | PDF header and title respect display controls. Text exports preserve the body. Native copies retain editable settings. |
| DS-08 | Use large text, VoiceOver, hardware keys, dark paper, marked text and rapid note changes while editing. | Built-in highlights track light and dark ink across paper changes and PDF export. Other fills remain intact. Labelled controls, readable selections, composition and keyboard routing stay isolated in portrait and landscape. No stale apply or history loss. |
| DS-09 | In both keyboard modes move from caret to a partial text range, then block selection. Open the color popover, Style, fonts, nested actions and Back. Rotate and change panes. | One contextual strip. Preserve native handles and editing menu. Selection stays in the right pane. Keep recording stop accessible. Delete is separate. Stale sheets cannot edit another target. |
| DS-10 | Number three linked lines, indent the middle, press Return, then Return on an empty nested item twice. Try bullets, a checked task, a heading, Page and Toggle. Repeat with marked input. | Numbering follows the level. Return continues a list, exits one level or resets a heading to body. Links, IDs, task schedules and anchors survive compatible edits and chronological undo. |
| DS-11 | Set Focus and Block, mix faces, role, alignment and color. Copy Format to other words and try custom foreground and background. Use Mention and Formula on a selection. | Keep text and destination links when transferring style. Show mixed state and contrast. No copied task alerts. A block link resolves in this Doc. Formula previews source before insertion. Undo and reopen. |
| DS-12 | Insert all five separator weights or patterns next to a Collection, then a Page Break. Copy a known range as plain text, Markdown, HTML and RTF. Compare native reopen, formatted export and legacy dividers. | Keep the five rule variants distinct in the editor. Apply a wavy page default, change paper, resize just one pane, undo and reopen. Only regular rules inherit the page default. Preserve explicit styles, peer widths and saved markers. Only a Page Break paginates. No internal tokens in clipboard or export. Text representations contain only the selected runs. |
| DS-13 | In modern Docs open the floating Page Style Bento Dock (V07). Preview Text Color, Backdrop (Solid, Gradient, Photo + Blur + Immersive/Faded), Cover, Font (System, Serif, Mono, Round), Separators (all 8 styles), Style Gallery search (V51), Document Color and Layout. Cancel once, then reopen, pick a preset and Apply. Export PDF and reopen note. | Cancel leaves document, undo stack and disk untouched. Apply commits one undo step with SHA-256 deduplicated cover/backdrop assets. Custom paper/text colors reflect live, show WCAG contrast warning under 4.5:1 and persist in PDF export. Classic toolbars keep `DocsPageInspector`. |
| DS-14 | From modern Docs Outline context menu or View menu enable Focus Mode (V35). Verify transient `Focus Mode On` banner, minimal top-left Exit Focus chevron, compact Undo/Redo capsule, Escape exit, audio control visibility while recording/playing, and craft `...` overflow menu (`Page Style`, `Text Size`, `Wide Page`, `Find in Page`, `Table of Contents`, `View >`). Repeat in Reading mode. | Focus hides top chrome and sidebar without losing selection or creating undo steps. Exit restores controls cleanly. Reduce Motion suppresses banner slide/dock scale. Reading disallows Focus and mutations while keeping selection. |
| DS-15 | In modern Docs toggle image `Fit`/`Fill` and `Auto`/`Large`, add a caption, and draw/save/clear PencilKit photo markup (V37, V38). | Original `assetFilename` remains immutable while markup saves separately as deduplicated `markupFilename`. Classic `photoActions` and canvas images stay unchanged. |
| DS-16 | In modern Docs enter titles under 50, 50–100 and over 100 characters, and horizontally scroll a wide inline Collection table (Craft 3.7.3 `default.css`, V21, V23, V27). | Title steps down across Craft's three tiers without affecting Classic. `#`/`1..N`/`+` left gutter stays pinned with zero vertical or horizontal drift against data columns and summary footer. |
| DS-17 | Q6-03. Name, reuse, rename, default, reset and delete a style. Inspect a child and template, photo crop, dark and large type at 49/50/51/99/100/101. | Opt-in defaults only on new blank Docs. Preserve existing notes and photos. Title thresholds stay inclusive at 50 and 100. |
| DS-18 | In editable Pages resize the three-photo bridge and paired captions at exact fit and one point past. Add an oversized table. Tap margins and gaps, zoom and rotate. | Whole rows move together. No text, caret, photo, control or table crosses the gutter. Tall content remains reachable. Pageless and stored geometry remain independent. During width changes keep a visible typing caret anchored. After a deliberate pan keep the viewport instead. |
| DS-19 | Insert Page Break directly, by slash and by typing === on its own line at an edge, twice and beside a table. Verify a failed write keeps === intact. Test paste, suffixes, stale routes and marked input. Type NEXT immediately. Interrupt with pan, rotation, Reduce Motion, Undo, Redo, removal and reopen. | One durable boundary per accepted request. First letter and focus survive. Motion settles once or stops with no phantom sheet or stale jump. Build 340. Verify a distinct animated gap in Pageless, control at the actual sheet cut in Pages and immediate final state under Reduce Motion. Remove via scissors. Type and resize an object above the cut, then continue below. Check separate rounded paper surfaces and a moving gutter across the column. Page view and PDF start the lower text on the following sheet. Build 343. Compile the Pages backdrop in Debug and Release. Require the full modified stack as the helper result and no unused offset diagnostic. |
| DS-20 | Paste plain and rich text with a link, highlight, color, emoji and CRLF below an object on light, dark and custom paper. Match style, Undo, Redo and reopen. | Automatic text is legible. Explicit runs and links survive ordinary paste. Matching stays local. Stale and marked ranges stay untouched. |
| DS-21 | Flick a long Doc, stop near a photo or table, type X, float and dock keyboard, rotate, resize and switch panes. Repeat on short text. | Keep a visible line stable. Reveal only obscured editing positions. A later pan, route or selection supersedes old requests. Verify authored gray survives ordinary rich paste and mixed heading Return follows the prevailing run, including a large unbolded body. |
| DS-22 | Drag Style, use Back and Close. Check eight roles, a partial linked selection, heading Return, emoji and twice outdented empty numbered child below a bullet. Undo and retype. | Every control remains reachable. Style Page and Card continue below the closed child. Active style follows actual typing, range formatting stays local and exit returns to body. No focus theft. C01. Check the Style surface in narrow panes, Reduce Transparency, Increase Contrast, Differentiate Without Color and large type. Keep command targets reachable while dragging without moving text. Move the Page Style grip, switch faces, narrow the pane, rotate and reset. Drag alone never applies the preview or writes history. Cancel preserves the original paper and cover. |
| DS-23 | Insert an inline blank toggle, name or leave blank, check empty/collapsed/expanded disclosure and depth guides, toggle off with a single blank child, press Return/Backspace on a folded toggle and Return on an empty trailing child. Fold `Apple`, fold `Fruits` with caret at `Tomato`, reopen `Fruits`, reverse mid-flight, toggle Reduce Motion and search collapsed text. | Blank inline toggle persists no placeholder while pages/cards/groups still reject blank titles. Double-toggle-off removes only the blank placeholder atomically. Nested `Apple` stays closed, `Tomato` focus/caret survives, `sectionFold` reverses cleanly or stops under Reduce Motion, and search keeps full-text counts without suppressed highlight rects. Interrupt a fold at its midpoint. Verify the measured sibling offset, nested disclosures, title caret and final hit region, including reduced motion. Interrupt mid-flight with immediate typing, route change, pane removal and Reduce Motion. Require no residual glyph translation or stale display link. Compare settled geometry and focus with the nonanimated path. F08. Measure a long suffix during an interrupted tall fold, checking translated glyphs entering and leaving each visible tile. Check stable terminal branches and identical text. |
| DS-24 | Preview a cover, backdrop, and style on a Doc then cancel, swap documents with an open style draft, reset a legacy Doc to default, switch into Reading, and enter then exit Focus Mode and type once. | Cancel and `restoreInitial` leave `document`, disk, and Undo untouched; `resetForDocumentChange` clears stale `pageDraft`; resetting a legacy Doc preserves `.tight` spacing; Reading keeps read-only selection; Focus exit preserves caret and active typing with zero Undo step. |

## Incident history

KA-01, KA-02 — [Job 250](https://app.circleci.com/workflow/298613ed-c657-4e32-933d-121d10d232f8/job/f71573c2-6635-4740-830d-34edd8af8b80) on 14019c8 passed package and focused suites. Hosted tests did not run because UIKeyCommand.action is optional. TextKeyboardHistoryTests lines 18, 27 and 41 now require a selector with XCTUnwrap before dispatch. The [cumulative 7E build](handover.md) passed all four keyboard and history tests with the original assertions. Check real keyboards and assistive input on iPad.

AC-06 — Job 243 on 5f3257b passed the package and focused suites. The hosted simulator build stopped before tests because Swift could not type-check the TextDocumentEditorView sheet chain at line 698. Split stage, table hosts, content sheets, export sheets and lifecycle into smaller view expressions while retaining all presentations and their existing state.


TK-01 — On 72e8a0f, CircleCI job 239, TextBlockTemplateTests.swift line 24 accepted UTF-16 offset 1 inside an emoji. Converting an empty NSRange to a Swift Range was insufficient on macOS. Check the composed character sequence boundary before inserting, retain the surrogate assertion and also test a combining mark. Verify with an iPad keyboard and pasted mixed-script content.


PF-17 simulator follow-up on 0234e43. At 15% zoom compare exact document displacement and screen placement separately using an independent UIKit scroll offset. The old expectation ignored display rounding. Keep the 0.01 pt checks and the physical drawer test.

PF-17 reopened after bf08b05 on Build 213. Saving the remapped snapshot and following the destination did not guarantee live ink placement. Run testPageSwapPublishesInkWithoutZoomOrReopen. On iPad swap two equal pages with distinct writing four times at fixed zoom, once with both visible and once with just one visible. Include blank destinations, partial cuts, different page heights, PDF, both panes, undo and redo. Check actual ink before touching the viewport, then verify after reopen. Inspect Page move installed counts if stale.

After 1d7dcfa reopen PF-17, PF-20, PF-23 and PF-24. Move a short page before a tall one without touching zoom, repeat with the same uncached PDF open in two panes. Verify both redraw and the drawer follows the moved page. Drag a rail across long selections and newly created page boundaries with a photo, grouped sticker, connector and handwriting. Reverse, release, undo, rotate and reopen. Record dropped or blank frames at normal speed and frame by frame. Compare thin nested held Pencil shapes before and after Chain or Add Text in portrait, spread and Presentation. Include a cut, a rotated label and a shape crossing the raster tile boundary. Verify PDF export separately.

Build 211 on 873ccd5 reopens LS-04, LS-08, LS-09, PF-16, PF-17 and PF-20 through PF-25. Earlier changes missed the native PDF reader path and gesture completion during hover. Retest with PF-27 through PF-29. Also write rapid strokes between marker and eraser switches, then compare before and after reopen. One reported disappearance has no identifying event in the report.

Build 210 on c61cc3e reopened PF-16, UN-03, UN-04, EL-04, EL-06, EL-08, AR-01, LS-02, SH-01 and CH-01. The previous persistent surface alone did not stabilize object overlays or reader output. Run PF-17 through PF-26 with the original cases. All hardware results pending.

Build 203, df13032. Reopen PF-15, FL-02–FL-04, FL-16, ER-08–ER-11, ER-14, LS-02, CH-01, AR-01 and SH-01. The scratchpad omitted document synchronization and tool routing. A native hold had no selection identity, one surviving mask kept hidden geometry, the hover filter missed repeated samples and switching tools invalidated late erase results. Follow PF-16. Require a device recording through first snap, first cut and immediate barrel switch. No visual acceptance from simulated events alone.

Build 200 recurrence. Reopen AR-01, AR-04, ER-05, LS-01, FL-15, SH-01 and SH-05. On a blank note snap a Pencil rectangle, line and arrow as the first mark in separate runs. Compare a populated note. Record at 60 fps through hold, lift and handle appearance. Require one continuous outline, correct grain and width and no stale shape after immediate undo. Repeat initial cut and redo (FL-16). For lasso and tilted partial and whole eraser, drag from A to B, lift and hover at B. No frame at A on lift. Check tap, closed loop ending at A, cancellation, intentional return to A, hover exit, squeeze at B and next gesture. Compare any drag-origin log against the recording. Run testCursorResumeAfterDragTapAndClosedLoop and testFirstPencilSnapCompletesWithoutPriorInk. Prior cut-only checks missed initial creation and pre-drag hover replay.

Build 199 first-cut recurrence. Reopen FL-11, FL-14, FL-16, ER-04, ER-05, ER-06, ER-08, ER-16, CH-02, AR-01, AR-02, AR-04, UN-03 and PF-02. Earlier pixel checks only saw native ink after conversion. They could miss simultaneous SwiftUI shape and UIKit stroke frames. Run testShapeInkWaitsForMatchingPaneUpdate and testHoverRequiresContactRelease along with the existing exact pixel suite.

1. On dark paper near 201% zoom, snap a 5 pt white Pencil rectangle, lift and switch to tilted partial erase. Move away from the closing corner, hold still and change altitude. Touch empty space, squeeze, dismiss and repeat without reopening. One ring follows current hover and clears on exit. No stuck ring at the closing corner or synthetic cut.
2. Sweep across both vertical sides without touching the top. Record at 60 fps and compare the same untouched edge frame by frame through lift, undo and redo. No one-frame brightening, disappearance or double outline. Repeat with blue Pen, a toolbar shape, a second cut through a surviving piece and mixed handwriting plus shape. Test rapid undo before view update and immediate second erase. Only intentional undo restores deleted pixels. Verify two independent fragments, lasso, connectors, save and reopen.
3. Repeat the combined navigation sequence below. Compare total gesture time and the separate shape presentation cost. A shorter refreshMs alone cannot demonstrate improved latency.

Build 196 recurrence. Reopen FL-05, FL-06, FL-14, FL-16, ER-05, ER-08, ER-16, UN-03, CH-02, AR-01, AR-04, AR-05 and PF-02 together. Earlier isolated ink tests missed the transition from a shape to appended guided Pencil fragments. Run testAppendedPencilFragmentPreservesStationaryInk and testArchUsesLatestLocalEvidence alongside the exact stationary-grid and masked-selection tests.

- In a fresh and a dense existing note draw a Pencil rectangle before adding distant fine ink and highlighter. Capture the same gestures before and after cutting two sides with partial erase. Repeat with whole erase and misses. Lift into stationary tilted hover for over 0.35 seconds, move, undo/redo twice, pinch past 2× then reverse pan across cell boundaries. No stale ring, gaps, flashes, grain change outside the cut, selection of deleted ink or extra undo step. Repeat 100 sweeps and compare cutMs, shapeMs, refreshMs and frame recordings across runs. Verify connectors, lasso and both guides.
- Move the Pencil between squeeze begin and release at nine locations. Pause, leave hover, double-tap tools, interrupt with backgrounding, rotate and change pane focus. Require one live cursor on return, none away from the screen, and the Arch clamped at the latest valid position in the correct pane. Cover single and both split panes in both orientations. Record exact build and device. CPU timings alone cannot establish visible stability.

FL-14, FL-16, ER-08, UN-03 reopened on CircleCI 195 at 79f254d. All source raster checks passed. Only the displayed alpha changed at line 377. Changing the filter alone did not stabilize the variable-size image. Keep all seven frames and both exact comparison stages. After the last edit replace the entire drawing with an unrelated top-left mark at unchanged zoom, then remove everything. Verify the control disappears and the final screen has no ink. On device inspect strokes crossing display cell boundaries during fractional pan, zoom, erase and history replay, including both split panes.

FL-14, FL-16, ER-08 and UN-03 reopened at 63616fe. Whole-point alignment produced the same 40/80 changed samples. Compare the untouched region twice, at backing resolution before display and at the original 480 layer samples. Both must match frame zero exactly. Check selection minification, pan start and release, zoom out and erase history on device for sampling changes. Do not infer the cause from layer samples alone.

FL-14, FL-16, ER-08, UN-03 remain open after e5d1ffc. The seven-frame hosted test reached all localized updates but 40 stationary alpha samples changed after masking and 80 after the second expansion. Check complete view-point alignment and integral backing offsets with a fractional pan at both sample densities. Repeat exact hosted pixel comparisons, deletion probes and device checks. PF-11 confirmed the six assertion messages survived the build footer.

FL-14, FL-16, ER-08, UN-03 and PF-11 after 8d8ed83. Dec 23 at 06:02 UTC, CanvasRenderingTests.swift:328 had no localized damage at step 1 (first masked edit). Stored identities alone were insufficient. Check same-grid crop growth with added top-left ink then removal, preserving all previous checks. Require exact stationary samples, localized damage excluding the control and correct visibility at all three probes. Inspect the reason in any new failure. Replay a long XCTest failure and verify that CI repeats the assertion after the footer and retains exit 65.

FL-14, FL-16, ER-08, UN-03 still open after 778ba84. The supplied Xcode log confirms step 2 failed after partial erase then removal. Fresh archive comparisons did not exercise editor identity tracking. Run the same sequence with stored entries and assert that the damaged rectangle excludes the stationary control. Keep exact pixel equality and both deletion probes. If pixels differ despite localized damage, inspect backing image compositing before changing the test.

FL-14, FL-16, ER-08, UN-03 reopened after 0f664d0. The hosted stationary grid test reported two exact-comparison failures, each on 40 of 480 samples (alpha 130 to 132). Aligning the crop and using a constant sampling density still rerasterized untouched strokes. Preserve verified unchanged pixels outside the old and new edit bounds only on identical grids. Compare all control bytes, check both halves of the erased mark at every step and test overlapping marks on device.

Build 189 recurrence on iPad17,1, OS 27.0.1. FL-02, FL-05, FL-14, FL-16, GU-01, GU-02 and CH-02 remain open. Prior grip fixes and hover animation changes did not test complete-page transitions. Record a stationary fine line near each corner on a mixed Pencil, marker and pen page. Erase another mark, add a guided stroke, zoom both ways and cycle undo/redo. Check every frame for disappearing controls and restored marks. Compare a clipped ellipse and multi-path arrow before and after lift. Verify original brush, seed and mask outside the sweep. Check CH-08 on rotated photos and shapes with both endpoint types. EL-11 and EL-12 cover new locks and narrow pane labels. PF-12 came from a one-off subject color crash, currently unreproduced after restart.


IN-11, IN-13, BK-08, PF-11 — Simulator output following 5323502 showed six Monoline failures at CanvasRenderingTests.swift line 52. A raw PKDrawing round trip returned pen while the original brush was monoline. Comparing a raw carrier to the displayed tool conflated two different checks. Compare the archive with an independent PencilKit round trip, require Veritas tool identity and native data after JSON reload, and verify the restored brush, width and opacity against the original on both papers. Check for duplicate DocumentModel classes in hosted tests. Confirm on CI and by reopening real Pen and Monoline marks.

Build 182 reopens FL-10, FL-11 and CH-04 alongside CH-13. One cut ellipse became two strokes. Selecting one and compressing it revealed a faint arc and broken-looking edges at high zoom. The affine wrapper in e9e16da alone did not prevent undersampling. Test the axis-filtered selection and masked zoom refresh against the same recording, including the 34–46 s sequence. Physical confirmation outstanding.

Keep evidence distinct from hypotheses. Detailed earlier investigations remain in the [handover](handover.md). Earlier fixes are historical, not proof on this build.

| Cases | Historical evidence and approaches to avoid repeating | Next verification |
|---|---|---|
| FL-02 to FL-06, ER-08 to ER-11 | 9d21b03 improved fresh notes only. The later reverted attempt did not resolve older notes. Delayed drawing adoption, stale eraser callbacks and alignment changes require separate checks. | Compare fresh and pre-update notes frame by frame and after relaunch. |
| FL-07 to FL-13, LS-06 to LS-11 | Matching grip appearance alone did not cure per-frame stroke mutation. e9e16da uses a selection transform with a final commit. | Verify live and reselected paths, groups and erased fragments on hardware. |
| AR-01 to AR-09 | Short cursor expiry could also discard Arch position. e9e16da separates sample lifetime. | Record ARCH source and positions after a pause in each pane. |
| SH-01 to SH-10, GU-01 to GU-05 | Earlier recognition replacement lost snapping. Rebuilding generated outlines altered graphite and width. | Check real recognition, grain and nib continuity separately. |
| CH-01 to CH-05, LS-01 to LS-05 | Rebuilding fragments changed appearance and old hit regions could select erased content. | Compare untouched pixels and select the new gap. |
| BK-01 to BK-05 | Files sometimes stayed open after Open. Portable restore was separately reported working. Cause unconfirmed. | Test real providers independently on a fresh installation. |

For every recurrence append build, case ID, reproduction, evidence, established cause or unknown, previous unsuccessful fixes, change, test added, remaining risk and rollback reference. Preserve prior failures.

## BM — Docs block manipulation

| ID | Exercise | Expected result |
|---|---|---|
| BM-01 | Move a sibling range with a nested page, emoji, CRLF and final blank before, after and inside other groups. Try the source and its children. | Preserve order, depth, runs, stable IDs, tasks and anchors. Reject stale destinations, cycles, no-ops and mixed parents. |
| BM-02 | Confirm deletion of a subtree with an anchored table, image, shared placement and page break. Repeat with locked objects and the only paragraph. | Remove only owned objects and placements. Retain floating objects, shared source and other anchors. Block locked deletion. Keep an editable empty paragraph. Undo restores everything. |
| BM-03 | Swipe inactive text or use Select Block. Try vertical scrolling, edge swipes, marked text, a native selection, links and object gestures. | Only eligible input enters block selection in this pane. Keep the organizer available. Keep native text handling, Reading and Focus safe. B02. Compare a slow pull and fast flick with the same travel in both directions before and during selection. Test a zero or partial first pan translation. Use the original touch for edge and row checks. B02.3. Release just after a small return, then reverse to origin immediately on lift. Repeat both signs and in selection mode. Drift after activation must not toggle again. |
| BM-04 | Tap circles and sweep up and down the gutter. Change parents, select a folded section and use keyboard or VoiceOver actions. | Count contiguous siblings. Include descendants. Explain invalid choices. Cancel restores the previous selection. Hold an unselected row during sparse selection. Cancel and send a late release. The new row joins only on an uninterrupted release in the original pane. |
| BM-05 | Drag a selected range by its handle. Cancel, drop outside, onto itself, above and below other rows. Repeat via Move To. | One insertion line, one change on a valid drop. No intermediate writes. Reject old snapshots and off-note commands. |
| BM-06 | Fold headings and sections around a table, a page break and a child page. Enter a child, go Back, search and follow a block link. | Show hidden count, restore parent context and reveal targets. Full text, export, print, search and offsets are unchanged. F07. Compare both inventories with Return for 1/9, 9/1 and 5/5 mixed runs, CRLF and large nonbold body text. A09. Reverse mixed fonts across a soft break and CRLF. Require the same block and heading decision for Return and Outline. |
| BM-07 | Use group, child, lift, indent, duplicate, copy link, ungroup and delete. Mix typing, table changes, undo and redo. | One chronological history step per structure change. Reopen with rich text, metadata, references and placement ownership intact. |
| BM-08 | Repeat in both split roles, orientations, light and dark, large text, Reading, recording, Classic and Pages. Swap notes mid-action. | Isolate pane state. Keep recording stop reachable. Preserve the prior browser and keyboard shortcuts. No late mutation or interference with native canvas. B03. Resize one Split pane with the middle row omitted. Keep IDs on stable reflow, remeasure paint and reject old releases or stale drops. The peer selection stays unchanged. |
| BM-09 | Drag native handles from mid-word in the first of three paragraphs to mid-word in the third and back. Include a link, RTL and emoji. Copy, format, cut, undo and reopen. Repeat across a page, folded section, attachment and anchored table. | Keep the native menu, UTF-16 range, surviving rich runs, IDs and undo order. Warn before destructive edits to protected content. Cancel and stale confirmation leave the body intact. |
| BM-10 | Double tap a Pageless gap before a child, between siblings and after a subtree. Try a word, wrap, single tap, interrupted pair, scroll, marked input, print separator and object. Repeat with Insert Below and New Cell Block, then Escape. | Only a genuine pair in one eligible gap adds one focused blank there. VoiceOver provides insertion and the chooser without timing. Keep a dismissed slot ready to type. Undo typing and insertion separately. |
| BM-11 | Drag and resize a floating and an anchored photo in Docs. Try locked, interrupted, disappearing and stale targets. Repeat with table grips, divider and range dot. | One live preview from displayed geometry. Only a valid release creates a history step. Cancel leaves the document unchanged and releases gesture ownership. |
| BM-12 | In Docs swipe a paragraph, tap separated rows and sweep the circles in both directions. Include parent and child. Lift and cancel. | Cyan selection stays in the document. Count each selected root once. Restore the original selection on cancellation. Keep keyboard and accessible organizer paths. B02. Check the first visible pull sample, fast release, direction reversal, interruption and Reduce Motion. No residual edge or paint above or below the row. |
| BM-13 | Lift a mixed selection near both edges, across page breaks and onto Page, Section, self, locked and outside targets. Try both panes, zoom, rotation and interruption. | One local preview and count. Show a rule or container highlight only at legal targets. Edge scroll tracks the finger. No stale writes or stuck gesture lock. B03.2. With the peer pane selecting table cells, cancel a direct lift or close its pane. Repeated cleanup releases only the departing gesture. Ending the final drag restores pan and zoom. |
| BM-14 | Move independent anchored media, a table and a Collection from populated text, and move five mixed blocks inside a page. Group, duplicate, cancel then confirm deletion, undo and reopen. | Preserve unselected text, order, rich attributes, IDs and assets. Copies get new identities. Each successful command uses one history step. Check native PDF cards when M4 provides them. |
| BM-15 | Q6-01. Wrap styled text across ordinary paragraphs using paired brackets in each pane. Try composing IME, empty selection and structural markers. | Keep text selected, formatting and IDs intact, undo once. Preserve gap insertion, list depth and chooser dismissal. |
| BM-16 | Q7-04. Pair, swap and split photos. Resize, edit captions, replace, undo and reopen. | One exclusion per wide pair. Stack in narrow panes. Preserve IDs, links, markup safeguards and select before drag. |
| BM-17 | Q7-04. Move drawings, files and links between paragraphs. Fold, enter sibling, remove owner and recover at root. | One measured slot per visible item. No duplicate, hidden leak, stale drawing or board change. |
| BM-18 | Enter block selection via continuous horizontal swipe across ordinary text and stationary hold on objects or page tiles. Sweep across `12 pt` gaps, remove only `OMIT2`, reverse back to empty, tap last dot and retest edge/IME/scroll/active-row guards. | Both entries share one selection state, fade in smoothly, bridge inter-row gaps, keep sparse `{RED1, BLUE3}`, exit cleanly on empty selection, select page tiles without opening them, and keep all R3 guards intact. Build 340. Continue after the first SwiftUI selection update. A stale swipe cannot clear a newer layout. Test edge taps on the circles. Repeat both left and right on unselected and selected rows. A pull follows the finger and returns without lifting. Short or cancelled pulls leave the starting set intact. B01 recurrence. Select wide, compact and final blank page tiles at 42 pt indent in a 600 pt column and a narrower pane. The band and pickup match the tile including the centered gap. Wide right edge is 600, never 642. Pull from any wrapped line, then reverse. Preview and final band must cover the same paragraph, excluding the following blank and inter-row gap. |
| BM-19 | Lift a mixed group or single unlocked ungrouped anchored photo over indented rows, outer 22% photo edges, page tiles, folded toggles, original slot, locked targets and edge-scroll bands. Change route/zoom/mode, resign active and disappear mid-lift. | Horizontal guides match destination inset with hollow anchor ring; photo-beside shows distinct vertical bar and reuses `DocsPhotoRows.pair` in one undo step. Moving inside a page or folded toggle keeps it closed. No-op drops stay silent; stale routes fail closed; clamped `dt`, `willResignActive`, `deinit` and disappear release `directLift` and resize locks. Build 334. Compile both simulator configurations. Overlap two Docs drags, retire the first twice and finish the second. Confirm only the last owner unlocks. A repeated stale release must leave a new gesture untouched. |
| BM-20 | Pick 5+ photos in modern Docs (delaying and failing item 2), arrange a 2+3 row (Clip-11), swap, separate one, resize, open/close the full-screen viewer, add a caption and return to writing. Repeat with a legacy non-Docs caller. | Non-Docs picker retains its 4-image limit. Docs uses unlimited ordered selection (`maxConcurrentLoads = 2`), downsamples immediately to 2048 px, preserves selection index order, surfaces 1-based failed positions with Retry / Insert Valid / Cancel, supports 2- and 3-photo aspect-proportioned rows capped within column width (separating 1 leaves 2 paired), and restores selected item/orientation/bytes after full-screen viewer dismissal. Reopen D01.1–2. Include extreme three-photo permutations at 300 points, low disk, cancellation and peak resident memory with delayed failures. Separate the middle of an anchored trio. The outer pair must match editor, PDF and Print after swap, Undo and reopen. Check captions and that different anchors or page breaks prevent regrouping. A10. Compare an intentionally empty board, a failed photo decode and a current image in the same placement. |
| BM-21 | With the caret visible, swipe right then left away from the caret on plain text, a wrapped list and an empty paragraph. Try depth 0 and 8, reverse, cancel, change pane, route or focus. Repeat on a link, IME, native selection, attachment, inactive row, Classic and Reading. | One valid lift changes indentation by one level through the editing command. Keep caret, keyboard, numbering and undo. No edits or history at bounds or on cancellation. Inactive rows still select. Compare directions and feel with Craft. |

[Phase R7.11](docs-r7.11.md) audits `R7.11-A`–`E` (`KA-01..08`, `IX-11/12/19`, `DS-01/08`, `DT-09`, `BM-08`, `ST-01..06`, `CL-38/50/61`) and gates `DocsDailyTasksCard` on `accessibilityReduceMotion`. Requires 3 hosted tests in `DocsAccessibilityAndSplitR711Tests` (**399** hosted / **285** package / **35** portable total). Apple compilation, live perf profiles, and physical iPad verification remain unverified.

[Phase R7.10](docs-r7.10.md) audits `R7.10-A`–`D` (`IT-04..10`, `DS-07`, `DS-12`, `AC-10`, `AC-11`, `CL-82..86`, `BK-13`) and adds the missing `160 characters per value` disclosure in `DocsExportSheet`. Requires 3 hosted tests in `DocsExportR710Tests` (**396** hosted / **285** package / **34** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.9](docs-r7.9.md) audits `R7.9-A`–`C` (`AC-01..06`, `AC-11`, `AC-12`, `AC-14`, `IX-01`), resets stale `copied` state in `DocsCodeEditorSheet`, and updates `DocsExportPayload` Markdown output to reuse `TextBlockContent.code`/`equation` `.markdown`. Requires 3 hosted tests in `DocsSourceAndMathR79Tests` (**393** hosted / **285** package / **33** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.8](docs-r7.8.md) audits `R7.8-A`–`E` (`TK-02`, `TK-07..22`, `WD-04..13`, `DI-03`, `DI-11`, `IT-01..04`) and fixes stale `DocsQuickEntry` errors, deterministic `DocsPlannedTask.ordered` sorting in `DocsCalendarView`, and blank-title saves in `DocsTaskDetailsSheet`. Requires 3 hosted tests in `DocsPlanningR78Tests` (**390** hosted / **285** package / **32** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.7](docs-r7.7.md) audits `R7.7-A`–`D` (`BM-11/14/16/17`, `DS-15`, `DI-03/07/12`, `AC-07..09/13`, `BL-05`, `IX-19`) and adds a `Task.isCancelled` guard in `DocsTemplateGallerySheet`. Requires 3 hosted tests in `DocsMediaR77Tests` (**387** hosted / **285** package / **31** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.6](docs-r7.6.md) audits `R7.6-A`–`E` (`CL-38..107`, `DI-05`, `DT-08`, `DS-16`) and aligns `DocsCollectionSizing.height` with single-column accessibility Dynamic Type Gallery layout. Requires 3 hosted tests in `DocsCollectionsR76Tests` (**384** hosted / **285** package / **30** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.5](docs-r7.5.md) audits `R7.5-A`–`F` (`DT-01..24`, `DI-04`), fixes sparse-selection mixed-state detection (`DocsCellTraits`) and case/bounds safety in `DocsFormulaBuffer.insert`. Requires 4 hosted tests in `DocsTablesR75Tests` (**381** hosted / **285** package / **29** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.4](docs-r7.4.md) audits `R7.4-A`–`D` (`DS-01/03..06/08/13/14/16/17`, `TK-01..06/20`, `WD-01..03/07/08`) and releases stale cover image state in `DocsCover` on removal. Requires 3 hosted tests in `DocsStylesR74Tests` (**377** hosted / **285** package / **28** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.3](docs-r7.3.md) audits `R7.3-A`–`D` (`BL-01..15`, `BM-01/02/05..08/13/14`, `DS-14`, `AC-10`, `IX-16`) and adds zero-height/invalid-zoom drop guards in `DocsDirectLayout.drop`. Requires 3 hosted tests in `DocsStructureR73Tests` (**374** hosted / **285** package / **27** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.2](docs-r7.2.md) audits `R7.2-A`–`E` (`DI-01..11`, `DI-13`, `DT-11`, `BM-03/04/07/09/10/12/13/15`, `DS-02/05/09..12`) and fixes mixed-selection Outdent/Indent disabling, stale contrast warning on Text/Background toggle, and extended-sRGB `NaN` clamping in `DocsFormat.contrast`. Requires 4 hosted tests in `DocsWritingR72Tests` (**371** hosted / **285** package / **26** portable total). Apple and physical iPad verification remain unverified.

[Phase R7.1](docs-r7.1.md) audits `R7.1-A`–`E` (`IX-01..25`, `BL-08/09/16`) and fixes deterministic `railNotes` sorting, empty-title VoiceOver labels, blank-query `find.match` reset, `findBodyLimit` reset on query change, `DocsFindRecords` / `TextBlockBacklinks` title/link/whitespace guards, and `inlineTagBar` Unicode ordering. Requires 5 hosted tests in `DocsNavigationR71Tests` (**367** hosted / **285** package / **25** portable total). Apple and physical iPad verification remain unverified.

[Phase R6](docs-r6.md) repairs `.pageBreak` sheet-snapping in Pages (print layout) mode (`DocsPageBreakLayout`), coalesces leading/consecutive/trailing empty breaks in `TextContentRenderer.pdfSections` (matching `DocsExportSheet.swift:345`), aligns HTML `.break` print CSS and Markdown `"<!-- pagebreak -->"` markers in `DocsExportPayload`, and adds accessibility labels/`minHeight: 32` on `TextBreakCard` (`DS-12`, `DI-06`, `BM-02`, `BM-06`, `BM-13`, `IT-08–10`). Requires 4 hosted tests in `DocsBreakR6Tests` (**362** hosted / **285** package / **24** portable total). Apple and physical iPad verification remain unverified.

[Phase R5](docs-r5.md) refines inline Docs Collection presentation for `CL-96–98` and `CL-102–107` strictly via placement-local `DocsPlacementStyle` options (`viewOrder`, `showCalculationRow`, `showViewTabs`), compact `DocsNewViewPanel`, `DocsReorderViewsSheet`, and adaptive Gallery column sizing without altering shared Library Collections or existing starter-height / summary rules. Requires 6 hosted tests in `DocsCollectionR5Tests` (**358** hosted / **285** package total). Apple and physical iPad verification remain unverified.

[Phase R4](docs-r4.md) applies the owner's private-board decision to `AC-07`–`AC-09`, `DI-03`, `DI-06`, and `BM-17`: new Whiteboards created inside Docs are stored exclusively under `VeritasDocument.docsPrivateBoards` as immutable SHA-256 `Assets/` payloads (`isPrivateDocBoard = true`), never written to `Notes/` or indexed in global FTS5. Legacy `.whiteboard(UUID)` references and deliberate standalone Library links stay unchanged. Requires 5 package tests (`DocsPrivateBoardTests`) and 7 hosted tests (`DocsPrivateBoardHostedTests`, **352** hosted / **285** package total). Apple and physical iPad verification remain unverified.

[Phase R3](docs-r3.md) applies the owner correction (`IMG_0714.jpg`, `RPReplay_Final1798305381_still.jpeg`, `R5381 2.683s`): the active `Select Block` grip moves INSIDE the trailing edge of the highlighted active row (replacing the obsolete negative-X left-gutter placement in `DocsParityTests.testSelectBlockGutterHandleNeverClipsAcrossZoomAndSidebar` while strengthening zoom, sidebar, narrow-pane, and `44 pt` target checks). Selection and movement are separate deliberate actions (hold selects first on `Host` and `Surface`; unselected table/image drags are guarded). Six methods in `DocsBlockOrganizerTests` and four `@MainActor` mounted methods in `DocsInsertionWorkflowTests` require individual Apple results (345 hosted total). Apple execution and physical iPad verification remain unverified.

[Build 326](docs-q9.md#build-326) reopened BM-09 at hosted compilation. The BM-15 insertion displaced the earlier test's @MainActor annotation. Require actor isolation for both tests, retain every live selection and undo assertion and verify both names in each Apple result bundle.

Build 278 reopened BM-09 and BM-10. The Debug hosted run selected one extra UTF-16 unit after RTF installation and found no eligible Pageless gap. Keep exact selection and deletion assertions using live offsets. Verify real fragment spacing and both line centers before gap insertion. The [8J.2 evidence and retest steps](docs-8j2.md) describe the failed approaches, changes and pending Apple rerun.

Build 279 passed BM-09 in Debug. Reopen BM-10 and DI-03, DI-06, DI-09, BL-13. The new paragraph padding alone still allowed overlapping carets. Verify both the distance between fragments and caret bounds, line centers, insertion and undo. Cancel dismissed the inline title without restoring the slash menu. Require the receiving title to relinquish focus, test Escape, retry, Return, stale completion and cancellation with the other pane focused. [Build 279 follow-up](docs-8j2.md#build-279-follow-up).

## DI — Docs insertion

| ID | Exercise | Expected result |
|---|---|---|
| DI-01 | Compare +, All, slash and Classic. Filter labels and aliases including code, mono, task, todo, page, toggle and page break. | Same ordered choices, correct first match and no lost legacy commands. |
| DI-02 | Use arrows, Return, Escape, unknown commands, empty results and Clear. Repeat with marked input, emoji, pasted links, Focus and hardware shortcuts. | Wrap and reveal the highlight. Native composition wins. Dismissal leaves text intact. [Build 290](docs-8i1.md#build-290) requires actual search focus before arrows, Return or Escape. Build 338. Replacing a dismissed slash at the same offset opens a fresh token. Navigate Insert through its focused search field. |
| DI-03 | Cancel and retry link, image, Files, scan, task, template, equation, code and whiteboard. Change note, selection or revision before completion. | Only a current successful choice consumes the exact prefix. Keep caret, selection, UTF-16 anchors and undo on cancellation. |
| DI-04 | Try /table, /3x4, 1×9, invalid sizes, grid, steppers, Cancel and XLSX. | Preview rows first and insert once at the captured caret. Preserve imported cells and formula safeguards. No canvas changes. |
| DI-05 | Pick Collection, Gallery and Kanban. Try missing or incompatible views and retry. Open Manage from +. | Create from zero or place compatible active views. Preserve management and retry. Include CL-96 through CL-98. Build 338. Check abbreviated Return and the stored view and offset below a grid. Keep Classic empty and populated picker checks. |
| DI-06 | Insert page, toggle, break, template, source, task and board beside links, dividers and anchored objects. Undo then redo across text and table edits. | Stable original IDs and surviving runs. One document step per compound insertion. Reopen and export retain all content. |
| DI-07 | Mix recording, calculator, linked excerpt, photo and multi-page scan. Reject permissions or cancel. | Only successful actions consume the prefix. Keep assets and the existing recording controls. |
| DI-08 | Repeat with two panes, rotation, keyboard, large type, VoiceOver, dark paper, Reading and the organizer. | One pane owns the picker and insertion. No mutation in Reading, no stale or competing panel. |
| DI-09 | Open slash near all edges, scroll, drill into a category, go Back, filter, use arrows and Escape. Repeat with docked and floating keyboards in narrow panes. | The menu stays in the receiving pane, avoids the keyboard when there is room and returns to the same query, row and scroll. Unknown input, paths, ordinary prose and IME text remain intact. Build 339. NOW/page stays literal. On a fresh blank line /page opens the menu. |
| DI-10 | Choose Block Commands, apply a style or group the selected block. Use New Cell Block after a folded subtree, cancel or choose a type. Undo and reopen. | The selected text survives. The empty sibling stays focused after cancellation. Filling it preserves its identity without an additional placeholder or changed neighbor IDs. |
| DI-11 | Check every stable action ID, date cancellation and insertion, Today, Focus, Block and Callout, font, decoration and color. Repeat near emoji and links. | The expected route handles each leaf, disabled capabilities explain how to proceed, and committed edits preserve adjacent rich text and undo in order. |
| DI-12 | In modern Docs attach an immutable file (within and above the 250 MB safety cap), preview via QuickLook, convert a tapped URL to a rich card, switch `Small`/`Regular`/`Card`, and trigger explicit `Reload Link Info` online, offline and after deleting the card (V12, V44, V45). | Validated attachments deduplicate via `importDeduplicatedAssetDataOrThrow`, index in Inspector/Find and return from QuickLook. Link cards work offline with no silent auto-fetch; stale metadata arriving after deletion or note switch is discarded. |
| DI-13 | Launch /calc and dismiss unused. Retry and insert once, undo, then change owner or query before insertion. | Unused query survives. A committed result replaces only the captured query and stale work fails safely. |
| DI-14 | Open File by slash and toolbar. Select twice, deny access, swipe away, switch panes or pages and retry. Type Hello. | Each ticket finishes once. Only a current successful pick inserts. Focus returns to the original editable selection only when appropriate. Prior text survives reopen. |
| DI-15 | Compare page, page b, page w, page c, unknown and cancelled commands. Try code, formula, edge and middle cells, ranges, a reserved blank below a grid, tab switch and picker retry. | Stable exact and prefix ranking. Disabled reasons remain. Code and formulas stay literal. Only the current editor may consume one reservation. No extra blank or lost first key. Reconcile all 55 text commands, 13 cell commands and 27 formula names across 18 contexts. Compare actual availability, owner and next key separately from static routing. |
| DI-16 | Attach a valid synthetic video/text/WAV, missing asset, zero-byte unreadable file, pending download, and unsupported media. Trigger Retry, Rename (Cancel and Save without/with extension), QuickLook while audio is playing, then return and type `Hello`. | Distinct availability badges keep original `assetFilename` intact on failure. Rename preserves file extension without renaming disk assets (cancel leaves no Undo step). QuickLook snapshots and restores active audio playback and invoking caret/line when dismissing back to the same note. Reopen D01.3 and D02.1–3. Retry after provider changes. Reject unreadable or replaced finite drawings. Check two private boards with the same text, ink hits, stale revisions, deletion, source filters and offline restart. |
| DI-17 | Type matching stars or underscores in runs of one through three, double tildes, double equals, double colons and backticks around styled text and emoji. Close one marker at a time. Try escapes, links, newlines, attachments, paste, IME and Classic. | Apply the inline style at the final keystroke only. Keep other attributes and original typing style, anchors, ID, caret and undo. Protected content and unmatched markers stay literal. Reopen in both panes and verify dark appearance. |
| DI-18 | Type one to four hashes, a dash, star, x, empty or checked square brackets, greater-than or vertical bar at the start of a fresh line then Space. Test numbered starts, existing suffixes, pasted markers, IME, anchored and scheduled rows. | Apply four matching heading styles, bullets, open and completed tasks or a quote rule. Retain literal nonmatches and original number. Verify first typed character, Return, undo, adjacent IDs and saved rich runs in nested and split editors. |
| DI-19 | Type ---, =--, .-- and ..- on separate lines, including before a child. Try paste, suffixes, links, marked text and anchored rows. Type after each, undo, restore from RTF and export. | The last dash produces a regular, strong or dotted attachment or a centered three-dot rich row. Keep the following text and allow typing below. No page break, raw tokens or changed adjacent IDs. Check ornament edit behavior separately. |

### DI-01, DI-02, DI-04, DI-05, DI-09, DI-10 and DT-11 · R2 object boundaries

Repeat [the R2 matrix](docs-r2.md) alongside the R0 raw position and R1 installation replays. At a single text offset, type above a table, below it and between equal-offset objects. Check the exact text, target IDs, offsets, selection, column position, Undo and fresh mount. A tap or cancelled picker must leave the original blocks intact. Verify Write Below, Done, keyboard travel, explicit double-tap, New Cell Block and an occupied or folded neighbor. At every prefix of /collection, compare the leading command with the item Return actually activates. Keep /collapse, /page c, grid presets, cell-only actions, permission errors, visible symbols and the original checks.

### DI-03, DI-04, DI-05, DI-06 and DI-08 · Build 328 recurrence

Keep the original rows and [R0 workflow](docs-r0.md). On a title-only Doc type /tabl, create a 3 × 3 grid, finish A1 and tap the first blank below. Type /ga and choose Gallery. Repeat with /coll among styled emoji and repeated blanks in the right pane. Both query and choice must stay at the intended boundary. Require one visible result, exact token removal, live text, RTF, IDs, anchor order, one Undo and Redo, next input, blur, fresh store and reopen. Cancel and retry /white in a disposable Doc. Test /brea in the correct one of two identically titled pages. Preserve the peer. Compare each result before leaving the editor.

Build 328 at 78321ec showed a query above a grid and a new placement below. Reopening could change visibility. Earlier isolated picker and store tests could miss this sequence. R0 adds four checks and trace points. The first causal divergence and matching repair trace are unverified. Keep BM-12, BM-13, AC-07, DS-12 and CL-96 open separately.

### DI-03, DI-04, DI-05, DI-06, DI-07, DI-08 and DI-13 · R1 repair candidate

Repeat the [R1 cases](docs-r1.md) with the four original R0 workflows. Previously, a rejected render could consume the requested revision. Inject the stale binding before installation. Require the same view, one saved candidate, one acknowledged install and one Undo. Check a late media callback, an empty RTF fallback, a literal slash beside a page break, the continuation and the next edit, width plus query history, keyboard clearance and exported text. Keep unused calculator input and recoverable recordings. Preserve cancellation, failed-save and opposite-pane controls. The owner-reported Build 328 symptoms and real touch results remain open pending Apple evidence.

### DI-09 · Build 275 Page results

The original category return test saw Page card in Structure for `pag`. Removing the Page keyword alone left the title substring match active. Keep the exact assertion. Repeat `/PaG`, `/page`, `/card` and `/Page Card` and check Back restores the prior highlight and scroll. The [8I.2 implementation and verification](docs-8i2.md) cover the search repair and BM-09 through BM-11. Apple rerun pending.

### DI-03, DI-04, DI-05 and DI-06 · recurrence after 8F

Run [the live workflow](docs-8h1.md) in addition to the original rows. In a blank Doc and between duplicate paragraphs beside emoji, submit /page twice, /toggle, /code and /formula. Verify the exact token disappears, the target resolves, the first child accepts typing and native reopen retains the intended structure. Also submit /table and /3x4. A visible table with a retained query fails DI-04. For DI-05 distinguish no available saved view from an attempted placement that failed. Check the saved-view path on a populated store. Compare the candidate, binding, live storage and a fresh disk read before assigning a cause. Helper-only tests and synthetic model round trips previously missed these reports. H1 adds evidence collection. [8H.2 repairs and rerun instructions](docs-8h2.md) await Apple and physical confirmation.

### DI-06 and KA-07 · Child typing after Page insertion

Build 273 Debug observed a queued document save and reload while waiting for a text save. The previous shortcut repair passed its checks but did not establish mixed history order. [Repeat the Page workflows](docs-8h2.md#build-273-follow-up) with ordinary input and a storage mutation without preflight. Require one text entry. First Undo removes only the child input and keeps Page IDs. Second Undo restores the exact query. Redo Page and typing separately, then restore the archive and repeat. Keep the opposite pane unchanged. Physical and hosted confirmation remain open.

### DI-02, DI-04 and DI-08 · Insert shortcut loses target

The 8H.1 Debug run failed in testInsertShortcutUsesCapturedCaretWithoutSlash before picker presentation. A clean end-edit save and reload intervened. Preserve that workflow and repeat using the search field as responder. Rapid arrows then Return must open Table at the captured caret without a clean-body write. Check cancellation and retry after a failed note write, a late callback, a changed binding and an incompatible Gallery view. Verify undo and redo across child typing and insertion, then repeat after native archive restore. A visible menu alone previously missed this failure.

## DT Docs tables and cards

| ID | Action | Expected |
|---|---|---|
| DT-01 | Use /3x4, tap and navigate a cell, drag a range, select a row or column, resize and append. | Address and count track the exact scope. Bar remains reachable above the keyboard. No move on tap. C01.6. At default, very large and accessibility text sizes confirm all inspector commands remain reachable including Delete Table, distinct from Clear Cell Contents. |
| DT-02 | Select A1 and C3. Toggle membership, style, copy, clear or delete their rows and undo. | B2 is untouched. Show exact count before destructive edits. No rectangular paste into gaps. |
| DT-03 | Calculate a range and From Here, copy results and sort with a header and total. | Nine summaries distinguish zero and unavailable. Clipboard feedback, no history. Warn before moving totals. |
| DT-04 | Open a formula, complete at caret, pick single and range references by touch and accessible actions, rotate, cancel and save. | Distinct destination and references. Current formatted result or precise error, single commit. C01.2. At large text and narrow Split widths reach each suggestion, operator and pick mode. Confirm draft, cursor, keyboard and colored references survive movement. C01.3. Open near top and bottom cells in both panes. Scroll, drag manually, rotate and reset. Avoid the destination when space permits. Preserve the active draft and its keyboard. With a tall keyboard and large type, scroll command rows without remounting the formula field. Keep cancel and apply reachable during suggestion changes. |
| DT-05 | Edit an imported expression, cancel replacement, then change target revision, lock or undo. | Source and cache survive cancellation. Stale drafts are copyable without overwrite. |
| DT-06 | Switch Cell, Table and Format on mixed styles. Change colors, headers, widths and currency, percent and grouping. Cancel, apply and undo. | One local draft, localized values and mixed states. Independent resets preserve source, headers and geometry. |
| DT-07 | Select the grip. Switch placement and wrap, duplicate, lock, unlock, convert or remove. | Distinct table and cell IDs, correct anchor, confirmed removal, no locked writes or changes to unrelated objects. Build 340. Check the fixed trash action in narrow panes and Delete Table in the cell inspector. Cancel, confirm and Undo. |
| DT-08 | Place each Collection view, lose the target, retry and relink. Open a board, code, math, image and page break. | Bounded shared preview, explicit recovery, editable source, correct return and original export rules. |
| DT-09 | Repeat in both panes, Reading, Classic, large type, dark mode and canvas. | Pane ownership, focus, accessibility, undo, anchored layout and canvas controls preserved. |
| DT-10 | Type, use quick bold without leaving the cell, type again and undo three times. Undo an appended row with its cell selected. Toggle the last member off. Format a never-written coordinate. | Undo separates typing from style without replacing the editor. No retired or empty selection can target the table. Sparse styling materializes only selected cells. |
| DT-11 | Use /ta presets, /1x1, /3x4, /9x9, invalid sizes, Cancel and XLSX. Choose Write Below, type, undo and reopen. | One anchored table at the captured boundary. No leftover command, phantom cells or writing over a neighbor. |
| DT-12 | Pan 22 and 28 columns through Z9 and AA10. Resize first and last dividers, wrap text, toggle headers and navigate with docked and floating keyboards. | Rails, actual cells, hit targets and search stay aligned across zoom and split panes. Only the receiving grid scrolls horizontally. Tab and Return extend the correct edge once. |
| DT-13 | Select C3 to A1 by tap and drag. Cancel near an edge. Switch modes and pick A1 and C3 only. Try paste, style, clear and undo. | Cancel restores prior membership. No widening on mode change. Exact counts and highlights, sparse paste refused. Editing, three-dot menu, grip and divider drags remain distinct. |
| DT-14 | Enter =SUM(, tap A1 and extend to C1. Reverse, cancel mid-drag, pan and repeat. Enter a manual close or accept the validated completion. | A single A1:C1 token, 44 on the K2 fixture. Preserve the original text on cancellation, operator boundaries, UTF-16 selection, trailing tokens and existing absolute addresses. |
| DT-15 | Use Select Cells inside SUM. Choose A1, B1, D1, V1. Toggle B1 twice. Empty a picked interior span. Try inside quotes, ROUND and outside a function. | Ordered unique members, 36 then 22 then 36. Restore the replaced argument on empty. No stray commas or implicit operator. |
| DT-16 | Use the live grid and separate picker with a bad dependency, cycle, lock, stale revision and imported cache. Repair and save. Undo, redo, reopen, copy, insert a row and sort. | No preview writes. Errors and stale targets cannot apply. One history entry and correct remapped source and value after reopen. |
| DT-17 | Open the ellipsis on one cell, a rectangle and A1 plus D4. Scroll through the empty gap, zoom and switch compact and regular panes. Open Actions, Header, Format, Select Cells and Back. | The trigger follows a visible member and stays off the gap. Adjacent panels fit wide panes. Compact navigation returns to the original selection. Formula editing owns its controls. Build 340. Select from an empty cell, grip and range. Confirm the first tap visibly selects and scrolling does not move an unselected table. |
| DT-18 | Use Edit Table repeatedly on first, middle, last, sole and disjoint axes. Insert on each side, move, delete, sort with a header, cut, copy and paste. Repeat locked and with pending changes. | Counts and boundaries are correct. Keep cell identity, column proportions, anchors and reference rewrites. Invalid references are explicit. One undo per operation, no stale writes. |
| DT-19 | Format sparse mixed cells including a blank, an imported formula and a literal. Set font, code, justification, percent, currency, colors, headers and border. Cancel, apply, reset style, export and reopen. | Preview only captured members. Changes preserve raw inputs and caches. One undo per Apply. Reject stale drafts. Verify Docs PDF, dark paper, VoiceOver, Reduce Motion and unchanged canvas behavior. |
| DT-20 | Add Content → Page on blank, multiline and occupied text cells. Type, Back, reopen and change pane size. | Preserve title and body. Stay in the originating cell until explicit open, then focus the child per BL-17. Show a clipped preview and restore the same cell, horizontal offset and parent scroll in the receiving pane. Compare V15 with and without Reduce Motion. |
| DT-21 | Sort, move, reset style, clear, remove row and delete a table containing page targets. Undo, redo and reopen an archive. | References follow cell IDs. The last unlink leaves the page accessible in Outline. No stale text field, formula or search replacement can change a page cell directly. |
| DT-22 | Copy, Cut, Paste twice, Duplicate Table and Link to Page. Try occupied, stale and cross-note destinations. Edit the clone and link separately. | Clones receive fresh targets and internal links. Cut moves once. Link shares. Only confirmed occupied replacements commit. Undo restores the displaced target. External text stays literal. Build 337. Compile page creation, copy and replacement against the public model interface. Replace an imported formula with a page titled =1+1. Keep the title literal and the cell ID stable, drop cached formula metadata and verify dependent calculations after reopen. |
| DT-23 | Use numeric, blank and formula-looking page titles, edit and search body text, recalculate and export Markdown, RTF, PDF and native backup. | SUM ignores titles. COUNTA counts them. Title and excerpt survive flattened export within available space. Native restore retains editable content. Unmarked legacy cells and canvas remain unchanged. |
| DT-24 | Q7-03. Execute C01 through C13. Cancel C05, edit under a stale menu and move a summarized column. | Reject invalid choices. Preserve source on cancel and summary identity outside data dimensions. |
| DT-25 | Scroll a tall Docs table behind its sticky header on light, dark and custom paper, pan horizontally and return from a cell page, then leave a cell with slash open and change Column Summary Footer via `DocsTableBar`. Open `DocsTableInspector` on row 0 / sole row / sparse range. | Adaptive selection tint and rules stay legible; ellipsis stays on visible un-occluded cells; horizontal scroll marker re-registers; leaving clears `cellSlashSession`; disabled inspector controls dim visibly; `applyGrid` retains `docsColumnIDs` and `docsColumnSummaries`; toolbar axis moves preserve selection identity. Untitled linked cells must still fit a preview. Check light rails, active range, custom grid styles and a distinct whole-table outline. |
| DT-26 | With `A1:D1 = [10, 20, 30, 14]`, evaluate `=SUM(A1:C1)` and `=SUM(A1,B1,D1)`, drag the floating `DocsFormulaBar` grip across the pane, enter and cancel malformed `=SUM(A1,`, move row 1 down/back and an unrelated column, undo and reopen. | Panel drag clamps within the pane without document reflow, losing draft/selection/token colors or touching grid cells; `60` and `44` survive moves and reopen; malformed cancel leaves prior cell untouched; pick highlight stays bounds-checked. Transfer focus between command discovery and delivery for formula arrows, Tab, Escape and marked input. The former cell must remain unchanged. F09 F10. Reject detached formula Return before changing the draft. Clip a mixed cut with the page fitting and trailing literal or formula outside. Require intact retry and copy after one valid move. |
| DT-27 | Toggle `Code` ON on a cell then choose `Default Font` or `Serif` and navigate Back. Format `10` as INR with 2 decimals and fill, copy/paste to a blank, clear formatting, reset column width separately. Type `/page Test` in a plain cell, a formula cell and a page cell; confirm, cancel, copy/paste twice and link explicitly. | `docsCode` clears when a font face is chosen and checkmarks agree across Back; numeric `10` and `columnWidths` survive `clearFormatting`; copy stays independent. All 13 `C01–C13` codes remain exact; `/page` strips token cleanly, stays on the originating cell until explicit tap, rejects formula/existing-page cells, and clears formula/cache flags when assigning `docsPageID`. Reject a page range pasted beyond the last column before touching values, history or the move flag. Retry where all page links fit. |

Build 284 reopened DT-04 and DT-16 after the mounted secondary-pane workflow timed out on a text field. Require the equals trigger to leave A1 blank, a focused formula source with its caret after the equals sign, a real result of 44, then Return, undo, redo and reopen. [Repair evidence](docs-8k2.md#build-284).

[Build 286](docs-8k2.md#build-286) reached 44 and queued Return. For DT-04 and DT-16 require a fresh document save request after each Return, Undo and Redo, then flush and reopen the exact grid. The body-only saved checkpoint cannot observe table commits. Keep the preview write-free and the other pane unchanged.

Reopened DT-04 after a repeated address in a device recording. The old helper could append a second reference after the first collapsed the selection. Track the provisional span in modern Docs. [8K.2 evidence and remaining checks](docs-8k2.md).

Build 281 reopened DT-09. The Classic helper lost view-builder inference after extraction. Require an Apple compile and mounted Classic and modern insertion/reopen tests. [Cause and correction](docs-8k1.md#build-281--dt-09-and-di-04).

## DA Docs acceptance

| ID | Action | Expected |
|---|---|---|
| DA-01 | Compare all hosted XCTest names and results for Debug and optimized Release. Interleave console output, remove a bundle result or simulate skipped, duplicated or failed evidence. | Reject incomplete runs before packaging. Retain both bundles and actionable diagnostics. Build 338. Compare 491 hosted methods per configuration. Check the 22 previous failures and 13 teardown errors separately. |
| DA-02 | Mount two Docs with different contents. Exercise Classic, the new shell, Reading, Pages, large text and dark paper. Resize and switch focus. | Each pane keeps one correct selectable writing view and its own text, selection and permitted shortcuts. Pages has symmetric sheet margins. Check the next line clears the resolved table. Reading stays immutable and does not invite table movement. Build 338. Observe the live table frame in Pages and Reading. Pages must preserve stored geometry. |
| DA-03 | Insert beside emoji and linked objects, move a section, style the formula grid and round-trip the note. Compare ordinary exports. | Text, metadata, IDs, live positions and results survive. No unintended shared data or expression disclosure. |
| DA-04 | Open a dense Doc in Release and check the first and last paragraphs. Measure load, edit, navigation, scroll, memory and export separately on device. | Full text and stable identity. Report repeatable fixture sizes and separate simulator samples from physical performance. |
| DA-05 | Start marked input after caching hardware shortcuts. Try undo, redo, Return, Tab, Escape, formula suggestions and single-character paste. Finish composition and retry. | Composition owns the keys. Literal paste stays inert. Normal shortcuts return after composition. No cross-pane action or canvas change. Build 338. Mount the cell in the key window and confirm the cached Tab advances once only after unmarking. |
| DA-06 | Q9-01. Capture a tagged task before a same-named sibling. Restart offline, follow the tag and three event dates, edit a shared record, restart and export only the child. Repeat tag navigation from both sides beside Docs, Pages and Whiteboard with a stale target first. | One task and one correct owner. No stale save, crossed history or peer replacement. Verify separate Undo, current visible record exactly once, no private body or sibling leak. Compare protected controls and Release profiles with the same viewport. |

DA-01 and IX-25 reopened during [Q9](docs-q9.md). Inline @MainActor tests escaped the hosted name inventory. IX-25 appeared in the catalogue but fell outside the required range. Require both named Q7 cases and reject missing and unregistered IDs. Simulator execution remains open.
