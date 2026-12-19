# Veritas engineering handover

## Resume here

**Branch `Pencil-Kit-switch`**. The latest iPad report is against the native retention build. The user is starting fresh and wants PencilKit for freehand pens, calligraphy, pencil, marker and ink erasing. Keep Veritas lasso, objects, text, Insert Space and guides. There is no Classic comparison or freehand engine switch. The optional document fields and geometry shared by current tools remain. No library migration, reset or backup changes.

### Current work — build 145 lift flicker, missing marks, eraser radius and stalls

Local `Pencil-Kit-switch` after `43bfc38`. Commits `a5a6c73` (pressure math and tests), `6781993` (erase recovery), `d7a4262` (slider isolation), `462b739` (ink and eraser integration). No push or device build in this session.

**Evidence.** Veritas-Diagnostics-Report (4) from iPad build 145 reported recovered=true on 18 of 20 erase transactions. This includes tilt extension and does not mean 18 native failures. At 04:43:04 UTC the editor, primary pane and toolbar each logged 75 renders/s. Unmatched native pieces appeared at 04:43:41. No stall trace identified a single freeze cause. Treat responsiveness and disappearing strokes as unverified until retested.

**Pressure and settings.** BrushResponse decodes prior settings above 100% at 100%. Pressure scales the difference between the configured brush width and sampled native width. Zero fixes the finished width and clears point force, including for short marks. Full leaves native pressure alone. Speed compensation and stabilization remain separate options. Default settings skip path edits. The live stroke still follows PencilKit until adjustments settle. Width, pressure and stabilization show draft numbers during a drag and update the editor on release. Toolbar and squeeze controls have distinct tool identities and non-pen tools no longer fall through to the Pen binding. PracticeCanvas gets separate width and radius values.

**Ink lifecycle.** PencilKitWritingSurface retains pending input in order across rapid tool-down callbacks. If navigating or switching before publication, hold the retired drawing for up to 600 ms, checking every 30 ms. Convert using the captured style and viewport only while this surface still owns its host. Check CANVAS logs for PencilKit unpublished paths. A never-published path or a detached document cannot be recovered by this approach. Verify history order during very fast tool changes. Adopt the committed stroke's color metadata. Store adjusted geometry immediately but coalesce visual replacements until a 220 ms writing pause. Match by index and path creation date and cover tile replacement until rendering finishes, the next input or a 180 ms timeout. Watch for a delayed visible width change at reduced pressure.

**Erasing.** Radius now uses screen points, 3–80 pt. The v2 preference starts at 24 pt or a larger previous radius. PencilKit gets a clamped diameter. Radius beyond native limits and tilt use sampled geometry to extend the cut on release, so the preview ring can exceed the live native cut. Shapes and guides receive the same sampled radius. SpatialStrokeIndex.replayErase bins sweeps against original IDs and cuts each stroke in one pass, avoiding repeated fragment insertion and removal. Processing still runs synchronously. Check ERASE processingMs and prior PERF switch logs on heavy notes.

**Verification.** Static syntax checks passed on ten Swift files and diff whitespace checks passed. No Swift toolchain or iPad on this Windows host. Run CI and the package tests, especially NativeInkTests for migration, 0/50/100% widths and dots, and InkPhysicsTests for large erases preserving width. On iPad try rapidly writing dots, words and marker overlaps at defaults and reduced pressure. Immediately switch, pinch, pan, undo, redo and reopen. Drag eraser from min to max with the horizontal and vertical toolbar, squeeze menu and practice pad. Check all five tool widths before/after. Compare upright and tilted erases on dense whiteboards and paged notes, verify single and both split panes, and inspect saved ink in portrait and landscape Reading Mode. No prior document data was rewritten.

### Previous work — measured brush response, tilt, snapped outlines and switching

Local branch `Pencil-Kit-switch`, based on `076c6ae`. Code commits are `5153c1b` for response math, shape metadata and tests, `2e64b8c` for controls, `3e06fe2` for shape rendering and `2d6b463` for canvas integration. No push, device run or CI build from this session.

**Controls and defaults.** The latest request explicitly permits controls derived from PencilKit samples. Tap an active brush again or use the zigzag button with Solid selected. All five brushes keep independent settings. FloatingToolbarView uses the PencilKit width range and default per ink. The first load of pre-response preferences resets brush widths to Apple's defaults, leaving colors, tool and saved drawings alone. Subsequent loads restore widths and brushResponses. Reset is per tool. The horizontal toolbar shows a numbered width slider. On a vertical dock tap the displayed value. Squeeze sizes opens a slider. Partial erase uses a radius in points. Tape and pointer keep their own existing controls.

**How it works.** PencilKitWritingSurface snapshots BrushResponse on contact. Pen, Ballpoint, Fountain, Pencil and marker all default to Width follows speed on, Pressure 100%, Stabilization 0%. This bypasses path replacement. With changes, PencilKitStrokeBridge uses native path samples once at lift, before building editable geometry and archiving the native stroke. BrushResponse estimates how log width varies with force and speed, subtracting the part of speed associated with force first. Pressure 0–200% adjusts the measured positive force contribution. Disabling speed removes the estimated independent speed contribution. Width multipliers are bounded to 0.5–2. Constant widths, uniform force or absent timing can limit the effect. Stabilization 0–100% smooths interior points with an angle weight, capped at two input points. It leaves endpoints and right-angle turns intact. Changes may be visible at lift. These are app controls derived from samples, not private API settings. Dashed/dotted lines and drawing guides stay on their geometry path. Try PencilKit loads the persisted response settings.

**Eraser.** The partial eraser reads Pencil altitude for the contact ring and captured radii. The existing tilt curve reaches 3× at a shallow angle. Upright erasing follows the prior native transaction. For tilted strokes the spatial replay extends the cut on surviving geometry only, preserving native deletions and one undo step. The ring updates during the swipe. The extended geometry lands on commit. Watch for latency on long tilted swipes, and compare cuts on wide translucent ink. Whole-stroke erasing remains independent of tilt.

**Shapes.** New held shapes carry optional ShapeObject.SnappedInk with force, altitude and azimuth from the held Pencil or the finished path midpoint. Normal shape objects remain editable. PaperTemplateRenderer uses SnappedInkRenderer for solid outlines, with a translation-independent texture cache limited to 48 entries and 24 MB. It samples the recognized geometry using the selected PKInk, base width and a representative Pencil pose. This cannot reproduce every pressure change in a freehand line. Older objects, very large paths and dashed styles retain the earlier drawing path. PDF vector export is unchanged.

**Tool switching.** At a stationary viewport the editable projection survives eraser ↔ pen changes, including barrel double-tap. The presentation enum's erasing case now describes the projected layer and can also host pen input. The erasing flag selects the actual tool. Navigation still retires projected tiles. The initial projection uses a noninteractive cover cleared by render completion, contact, viewport change or 180 ms timeout. Removed the animated barrel-toggle toast, redundant selection resets and synchronous erase logging. Check PERF entries containing Tool switch to for work exceeding 50 ms inside setInputEnabled. Hardware confirmation of flicker and freezes is outstanding.

**Verification and next steps.** All 15 Swift files passed syntax parsing and whitespace checks. NativeInkTests covers neutral settings, pressure, speed, corner preservation, repeated timestamps, serialization and optional snap metadata. Windows cannot type-check the app or run Swift tests. Run the package tests and iPad build on CI. Test each tool at slow and fast speeds with light and firm pressure, compare at lift and after reopening, confirm per-brush reset and vertical/horizontal sliders. Test snapped lines, arrows, circles and polygons in light and dark modes and on PDFs. Repeat partial and whole erases followed immediately by double-tap, pan, pinch and undo/redo on dense notes. Check both split panes, single pane and reading spreads in both orientations. Verify no stale image when switching from lasso or holding to snap immediately after an eraser switch.

### Previous work — delayed PencilKit erases and undo chronology

Local changes on `Pencil-Kit-switch` starting at `7e81844`. Recovery math and test changes are in `0f0bf90`. App changes are in `1a257c8`. No push or device build from this session.

**New evidence.** Veritas-Diagnostics-Report (3), build 143, shows the earlier fix was insufficient. All recorded PencilKit removal batches are marked late=true. At 03:44:08.734 UTC the erase gesture ended, then at 03:44:09.131 a batch removed one stroke and added three fragments. At 03:47:55.284 the gesture ended with 54 strokes, then at 03:47:55.449 a second end reported 43. Previously an early end closed history and the late callback started a separate gesture. A tool switch or navigation could discard the snapshot first. This explains a failure path, not proof of every reported symptom.

**New behavior.** PencilKitWritingSurface leaves the original transaction open until the native edit arrives. A 600 ms deadline covers the observed delays. The existing Pencil observer also collects a spaced trail in original document coordinates, including tap endpoints. Pan, pinch, Pencil double-tap, next gesture, teardown, tool changes and pane-local undo/redo finish a pending transaction before proceeding. The deadline checks canvas identity and gesture number. Once committed, later callbacks cannot start a second undo step. A weak PaneInkHistoryLink keeps history scoped to the canvas that owns it.

**Recovery tradeoff.** If no native change has arrived when forced to finish, SpatialStrokeIndex.replayErase uses only unchanged captured originals in a scratch index and returns the final deletion and fragment list. PencilKitStrokeBridge archives recovered fragments as native strokes. This fallback approximates eraser edges with sampled geometry and base radius. Tilt, shallow cuts, texture and dense-page latency need hardware checks. An available native edit takes precedence. Cancellation bypasses replay. Inspect ERASE messages with transaction, removed, fragments, recovered and cancelled. A mixed shape/ink swipe should push only one snapshot. Separately, redo now retains the forward CanvasInkDelta because performUndo already inverts it.

**Settings question.** No new brush UI changes in this pass. The previous pass removed custom post-lift smoothing and pressure adjustment to honor the PencilKit-only request. Width is a separate native brush setting. It does not control pressure sensitivity or stabilization. No native slider for either is exposed by the selected PKInkingTool brushes.

**Verification.** Eight Swift files passed syntax parsing and diff whitespace checks. Windows cannot run Swift XCTest or Xcode. Run package tests including testQuadTreePartialEraserSplitsStroke and an iPad build. Test a partial swipe followed immediately by double-tap, zoom, pan, undo and tool changes in separate trials. Repeat after a one-second pause. Check Undo → Redo → Undo for ink and erasures, successive fast strokes, no-hit taps, both eraser modes, mixed shape/ink, cancellation, save/reopen, left and right split panes and single pane. Expect one transaction and one undo step per mutating swipe. Check that old unrelated ink stays absent. Confirm Reading Mode in both orientations. No repair of prior saved data or history was attempted.

### Previous work — erasing before navigation and native brush behavior

Branch `Pencil-Kit-switch`, starting at `2ab223c`. Local code commits `e8d5ddb` and `73c5ca5`. This section supersedes the post-lift controls below. No push or device build from this Windows session.

**Evidence.** The 12.83 s recording ending 08-50-48 shows multiple lines erased from a whiteboard before zooming brings them back near 10 s. Veritas-AppLog (3) has partial erase endings at 03:20:25, 03:20:41 and 03:20:58 UTC with 80 strokes and subsequent navigation still at undo depth 134. No per-piece trace in that build. A failed model update is consistent with the evidence. The exact callback sequence needs device verification.

**Erase handling.** PencilKitWritingSurface now records the projected drawing before installation, skips stale index entries independently, and checks the outgoing eraser canvas for late changes before viewport replacement and the next gesture. Fully masked paths with empty render bounds no longer count as survivors. Re-keyed pieces use brush, projected bounds, seed and path evidence. NativeEraseMatches in InkEngineMath groups pieces by original and isolates ambiguity instead of abandoning the entire batch. Possible parents are retained when identity is uncertain, so overlapping copies still need testing. Inspect ERASE messages for PencilKit removed, fragments, late, unmatched and protected counts. Removals and replacements go through the spatial index and existing pane undo and save callbacks.

**Writing.** Extra pressure, stabilization, force interpolation and post-lift path adjustment were removed. Old nativeAdjustments settings are ignored. Solid freehand strokes use PKInkingTool directly. Ink geometry reads PencilKit point widths for all five brushes and preserves secondaryScale on width edits. Pen is the fresh default. Ballpoint remains Monoline. Fountain, Pencil and Highlighter use fountainPen, pencil and marker. The native brush controls pressure response. No public pressure gain or stabilization property is available on these tools. Dashed and dotted lines and ruler or compass geometry retain Veritas behavior. Color controls stay in the existing toolbar.

**Where to look.** FloatingToolbarView derives width choices from validWidthRange, exposes Default width and keeps independent widths for all five tools. A previously shared pen width seeds new fields for existing users. PencilSqueezeArchMenu and VeritasCanvasPaneView use the same values. Try PencilKit now reports the last stroke's sampled force and width range. This measures the saved brush output, not hardware capabilities. A flat reading alone cannot diagnose the Pencil.

**Verification.** Static syntax parse passed for all 12 changed Swift files still present. Diff whitespace checks passed. NativeInkTests covers ambiguous and spatially unmatched survivors. Swift tests, app type checking, iPad behavior and reference-app comparisons remain unverified. Run macOS CI and test on a pressure-capable Pencil.

1. Repeat the video on whiteboard, then a paged note in both split panes. Erase many lines in one partial swipe and immediately pinch or pan. Repeat with whole erase, rapid successive strokes, copied overlaps, dots, edge bites and a line split in several places. Check undo once, redo, close and reopen. Confirm no unrelated strokes disappear. Compare log counts with the visible edit.
2. Try a light-to-heavy line on each brush at default width in Try PencilKit, then a note at several zoom levels. Compare lift, zoom, lasso, reopening, PDF and portrait and landscape reading views. Check width restoration in the toolbar and squeeze menu. Verify ruler, shapes, highlighter transparency and gestures separately. Do not promise pressure-driven width on Monoline or identical behavior to ProDraft.

### Previous work — separate pens and PencilKit controls

Local commits on `Pencil-Kit-switch` after `5e821ae` are `6395f35` (math and XCTest coverage) and `4d5b1c5` (app integration). No push or device validation in this pass. The earlier calligraphy request above was superseded. The three visible pens are now Pen, Ballpoint and Fountain.

**What changed**

- `FloatingToolbarView` and `PencilSqueezeArchMenu` expose all three directly. Pen keeps ToolPenIcon. `ToolbarVectorIcons` draws the clip and ball for Ballpoint and split nib for Fountain with template tint. Model mappings are applePen → PencilKit pen, pen → monoline, fountain → fountainPen. Keep these raw values distinct. The pens continue sharing color and base width. The last selected pen still uses penStyle.
- Tap the active pen again in the toolbar or use the zigzag style button. In the squeeze menu a second tap still opens sizes. Retired Nib Style and InkCalibrationHUD, including menu callbacks in NoteEditorView and VeritasCanvasPaneView. Keep calibration data used by guides and patterned ink. Dashed and dotted styles prompt for Solid to use the new controls.
- ToolbarToolStyleState decodes missing nativeAdjustments as an empty dictionary, keyed by tool raw value. Each pen, Pencil and marker has its own stabilization and extra pressure from 0 to 100%. Reset restores zero for the active tool. Existing notes are untouched. Both panes pass the settings via CanvasEditorSharedHelpers to InkCanvasView. The practice canvas reads persisted settings.

**Stroke behavior and limits**

- Apple's PKInkingTool handles live ink. These sliders refine new solid PKStroke paths on lift. Both zero bypass reconstruction. Raising either slider can visibly change a just-finished stroke. Extra pressure needs a pressure-sensitive Pencil and positive force samples. Native brush pressure still works at zero extra pressure.
- PencilKitWritingSurface snapshots the settings on tool down and records timestamped coalesced Pencil forces through the existing observer when enabled. PencilKitStrokeBridge interpolates by time and scales point sizes. NativeInkAdjustment limits width factors to 0.45–1.75 and smooths interior points with a displacement cap of 2.5 input points at full strength. Preserve point attributes, seed, mask and transform. Archive and editable geometry derive from the refined path. Only replace a changed batch when fully consumed and no refresh is pending. Watch for latency in long batches.
- PDFAndExportManager allows variable-width Ballpoint segments. Highlighter vector export still uses a continuous path to avoid dark overlap seams, so pressure variation may differ there.

**Verification remaining**

1. Windows static checks found zero syntax errors across 13 edited or added Swift files and no stale HUD references. Run macOS CI, including `swift test --package-path Packages/VeritasKit` and the iPad build. NativeInkTests adds persistence, zero defaults, force bounds, repeated points, corner and jitter checks. Syntax checks do not type-check UIKit.
2. On iPad check all three buttons, contrast, active underline, size re-tap in squeeze, and reachability at both dock orientations and narrow split widths. Check focus in left and right panes, plus single pane. Set different slider values, relaunch, verify persistence, then reset one tool independently.
3. Compare zero vs high settings on quick strokes, light-to-heavy lines, dots and sharp turns. Check no unexpected lift change at zero. Test no-force input, dashed and dotted styles, hold-to-snap, quick eraser changes, lasso movement, undo/redo, pinch and pan, reopen and PDF export. Check Reading Mode portrait and landscape. Keep the earlier intermittent gesture issue open until hardware testing confirms recovery.

### Previous follow-up to 31abdf4 — Apple Pen, live holds and intermittent gesture freezes

**State** Local commits `548b3c8` (model, brush mapping, live path geometry and tests), `fafa001` (pen controls, snap timing, input lifecycle) and `c256c04` (projection cache and logging). Build a revision containing all three. The user's new request supersedes the earlier Calligraphy request. Keep Ballpoint and Fountain, replace the duplicate Calligraphy choice with Apple's Pen, recognize held shapes before lift and investigate intermittent unresponsive gestures.

**Evidence from Veritas-AppLog (2).txt** The supplied file is external to Git. It spans multiple launches on iPad17,1 with OS 27.0.1 and includes builds 137, 138, 140 and 141. Across the whole file there were 209 PERF render-frequency warnings with a peak of 61 body evaluations per second, including the primary pane with Fountain selected. These counts measure view evaluations, not frame duration. There were also toolbar and split-pane updates, background PDF indexing and successful shape creation. No crash report, watchdog trace or blocked-thread sample identified a single cause. Do not infer a confirmed cause from update frequency or OCR volume alone.

**Tool behavior**

- The nib picker and practice pad now offer Pen in place of Calligraphy. InkToolKind.applePen maps to PKInkingTool.InkType.pen. The old pen identifier still means Ballpoint and maps to monoline. Fountain continues to use fountainPen. The app preserves native width samples for the new brush. Existing Calligraphy stroke data remains readable and keeps its prior appearance. A saved Calligraphy preference becomes Pen. The nib angle slider is gone. Toolbar, squeeze selection and newly opened editors resolve the saved pen style consistently. Fresh settings still default to Fountain. Patterned and guide strokes retain the Veritas geometry path.
- PencilKitWritingSurface observes actual Pencil samples with the existing noncompeting observer, using drawing recognizer positions for finger input. A 0.56-second timer checks stillness with a 4.5-point movement threshold. The bounded sample history is used only for recognition. HoldToSnapRecognizer.liveCandidate applies page bounds and the 30-unit length minimum. Successful recognition consumes the pending stroke, disconnects the old input view before cancelling the gesture, refreshes previously saved ink and routes one shape or line through the pane's existing commit handler. The shape is committed while down. A new drag on the same contact does not stretch the committed line. A missed timer can still use the old lift-time recognition fallback. Practice mode does not create document shapes. Non-line snaps now release the OCR activity flag too.
- Gesture termination gets a deferred fallback if UIKit reports termination but the PencilKit delegate misses it. The gesture number protects a subsequent stroke. Before rejecting another navigation attempt the surface checks for a completed gesture with no remaining contacts. The shared resize guard also clears on final window touch release or detach. Keep genuine resize and two-finger modifier protections in place. Avoid assigning identical tool configurations and pan touch counts on repeated updates. Motion preview projections are cached and invalidated on new ink, size, scale, translation, navigation state or viewport changes.
- View evaluation diagnostics and snapped shape log writes use the asynchronous file queue. Look for CANVAS messages containing "Released stale PencilKit gesture" and PERF messages containing "PencilKit image took" for raster operations lasting at least 100 ms. Rasterization itself is still synchronous. If stalls continue, correlate those messages with the exact activity, build and a main-thread trace. A lock recovery and a main-thread stall are distinct issues.

**Checks still needed** All 15 changed Swift files passed local syntax parsing and git diff --check. No Swift compiler, Xcode or iPad is available on this host. NativeInkTests now checks the distinct brush identifier, line clipping, circle recognition and short-mark rejection. Tests have not run. No push or CI dispatch was performed.

1. Run swift test --package-path Packages/VeritasKit and the iPad build on macOS. Record the exact SHA and build number.
2. Compare all three pen styles in the picker and practice pad. Change colors, adjust thickness, reopen, use the squeeze menu and swap eraser → previous tool. Verify restored Calligraphy strokes still display correctly.
3. Hold a line, circle, rectangle, arrow and triangle still for about 0.6 seconds. Keep the Pencil down for another second. Verify one shape appears before lift and one undo removes it. Repeat a short mark, ordinary writing, moving before timeout, a page edge and a system interruption. No ghost freehand stroke or lost preceding ink should remain.
4. Test quick pen/eraser changes, cancelled lasso resize, pan and pinch after a snap, hover, two-finger Shift, split-pane focus in both panes, whiteboard, PDF, ruler, compass, portrait and landscape Reading Mode. Repeat during indexing. Retest pinch release from the preceding section and check diagnostics if gestures stall.

### Previous follow-up to fee4a7e — ink snaps back when fingers lift

**State** Local commits `ae675db` (presentation policy and regression tests) and `8f1ba85` (document layer and pen input). The handover is a separate commit. This supersedes the callback-based handoff described below. The branch was at `fee4a7e` when the recording arrived. The exact running iPad SHA was not independently identified. No push, CI run or iPad test by this agent.

**Evidence** The supplied 13.13-second `ScreenRecording_12-19-2026 08-01-37_1.mp4` is external to Git. The pen is selected. Compare the circle and cyan boxes with the handwritten word and yellow highlighted signature at 9.8–12.3 seconds. The shapes and ink shrink together, then ink alone returns to its previous screen size and location. The pattern repeats on the next gesture. This differs from a constant offset during a drag. The previous implementation hid the correctly positioned document preview and revealed the reused interactive drawing when PencilKit reported rendering complete or the user started another stroke. That handoff could restore old pixels. The recording does not expose delegate timing.

**Implementation**

1. NativeInkPresentation in InkEngineMath/NativeInkPreviewLayout.swift distinguishes document navigation, writing and erasing. Both navigation and writing keep the same document layer visible. PencilKitWritingSurface no longer uses canvasViewDidFinishRendering to reveal ink. The only call that loads stored paths into the interactive drawing is the eraser path.
2. The transparent pen canvas is above PencilKitMotionPreview. It can retain a batch of recent native strokes at a fixed viewport to prevent a redraw on every lift. Pending pen input captures renderer.viewport at tool-down. Document-space images use identity projection before the layout applies the current viewport. Never use the image projection to interpret new screen-space touch samples.
3. Before the viewport changes or writing yields to another tool, drain pending input and fold the batch into the document rendering. Disconnect and hide the old input canvas. Leave its view attached until navigation ends to preserve parent gestures. A new empty writing canvas then accepts input. Undo, recolor, clipping or reordering can also cause a batch refresh. Delayed callbacks check canvas identity. At rest the eraser alone receives projected targets for PencilKit editing. Leaving eraser mode or moving the viewport invalidates those targets.
4. PencilKitMotionPreview uses the available pixel budget for visible ink when stationary and adds margin during movement. Crops are presentation-only. No change to document archives, backup, lasso geometry, ruler projection, shape or text logic. Check possible image softness, marker stacking and allocation pauses on dense pages, especially immediately after zooming or undoing.

**Verification** All four Swift files passed the local syntax parser and git diff --check. Source inspection confirmed the interactive layer has a single saved-drawing assignment path and the old render-completion switch is gone. These checks do not exercise the Apple SDK. The Windows host cannot run Swift, Xcode or PencilKit. NativeInkTests adds testPenPinchReleaseKeepsDocumentInkAndDiscardsOldScreenPixels and testEraserOnlyReceivesEditableTargetsAtRest. Run the package tests and iPad build on macOS. A successful compile alone cannot confirm this bug is gone.

**Next device check** Use a build containing `8f1ba85`. With the pen selected, write by a circle, highlight it, then alternate short pans and large pinches. Pause for two seconds after each lift. Check alignment while moving, after release, after the first new stroke, after an eraser pass and after reopening. Repeat with a freshly opened note and with just-written ink, using both split panes, rotation, whiteboard and a paged PDF. Check eraser partial and whole modes, hover, a long lasso drag, undo and redo. Confirm both reading orientations separately. If alignment fails, capture the active tool, presentation, inputViewport, renderer.viewport, bufferedArea, retiredCanvas, consumed count and whether the error affects saved or newly written ink.

### Prior build follow-up — CircleCI on 2b03514

- The supplied CircleCI log covers `Pencil-Kit-switch` at `2b035141446670fa7b44bbc81a0faed0ad594048` on macOS arm64, Xcode 26.6 and Swift 6.3.3. The package build stopped during `swift test` before tests or the app build ran. The footage below therefore cannot validate this motion preview revision.
- All reported source errors came from NativeInkPreviewLayout.swift. Swift could not resolve CGRect width and height in the Foundation-only import context. It also reported a Duration conversion and timed out type-checking the visible rectangle and frame expressions.
- Local fix `33dd2a7` imports CoreGraphics explicitly in InkEngineMath and NativeInkTests, splits rectangle construction into points and sizes and uses typed CGFloat values for the raster limits. The public API, coordinate formulas, four-million-pixel budget and 3072-pixel edge cap are unchanged. The test checks both edges.
- Both Swift files passed syntax parsing and git diff --check. A separate calculation checked the old and new scale limits for 63 zoom, pane and display-scale combinations. Swift type checking and XCTest are still unverified on Windows. No push or CI run was performed by the agent.
- Next verification requires a macOS build including `33dd2a7`. Confirm the package builds, NativeInkTests runs and the iPad target compiles before repeating the two recording scenarios below. Record the build SHA and actual outcome here.

### Previous follow-up to 6bf2bc6 — motion preview for lasso and navigation

**Local commits** `bff68b1` adds NativeInkPreviewLayout and regression cases in NativeInkTests. `ee490a8` changes PencilKitWritingSurface and PencilKitDisplay and adds PencilKitMotionPreview. The handover follows in its own commit. No remote push or CI run performed by this agent. Build a revision containing both commits. The code below supersedes the movable stage, quarter-pane selection reset and second PKCanvasView described in the previous milestone.

**What the user saw** Both recordings are external files in the user's Downloads directory and are not stored in Git. The branch was at 6bf2bc6 during inspection. The exact iPad build SHA is unknown.

- `ScreenRecording_12-19-2026 07-44-38_1.mp4` lasts 13.2 s. At roughly 2.7–4.4 s the handwritten word follows the lasso briefly, then appears back near its start while the empty blue box stays farther right. Deselecting reveals the word at the destination. The rest shows navigation among handwriting and connected shapes.
- `ScreenRecording_12-19-2026 07-45-25_1.mp4` lasts 9.78 s. During the large pinch out to a distant overview, shapes shrink but the word stays large, then ink catches up. Watch the return zoom too. The prior implementation reset the selection transform at one quarter of the pane and reset the stage as its margin ran out. A view could move to the new origin before the new PencilKit pixels became visible. This diagnosis is inferred from the frames and code, without an instrumented run.

**Current display contract**

1. Interactive pen, marker, pencil and eraser still use PKCanvasView. When navigating or when a Veritas tool owns input, hide that view's pixels and project archived strokes in document coordinates into two noninteractive image views. PencilKit renders the images with PKDrawing.image. The document, masks, undo history, lasso model and native stroke archives are unchanged. No image is written to the library.
2. Each temporary image carries its own document crop. Keep that crop until a replacement image exists. Compute the screen frame from the crop, viewport offset, zoom and optional selection delta. Keep selected ink separate so the entire drag can change position without resetting the delta. Both the SwiftUI Move handle and the UIKit drag use the same update. At drop use the spatial index rebuilt by commitLassoTranslation.
3. Buffer nearby content and crop around the visible region. A margin crossing can replace image pixels but does not reset the camera or the lasso offset. Raster scale targets at most four million pixels and 3072 pixels per side per image before rounding. Dense notes and very large selections still need profiling. All selected paths can be decoded, and synchronous rasterization may pause on a crop miss. Pinch enlargement may temporarily soften the preview.
4. Switching back to input keeps the preview until canvasViewDidFinishRendering, an empty drawing or the next tool-down. Check the first stroke, eraser and hover right after a fast pinch. If the problem recurs, inspect previewing, awaitingCanvas, bufferedArea, preview crop and final frame, renderer viewport, selectedStrokeTranslation and delegate order. The old stage positions no longer apply.

**Verification and handoff** All five updated Swift files passed a local syntax parse. git diff --check passed. A separate JavaScript exercise checked 63,021 drop and scale combinations with no measured drop displacement and the expected pixel budgets within floating-point tolerance. This only checks calculations. The Windows host has no Swift compiler, Apple SDK or device. The new XCTest cases and real interaction remain unverified.

1. Run the macOS CI build and swift test --package-path Packages/VeritasKit. Record the revision and device details.
2. Repeat both recordings. Drag beyond 25%, pause with the box still selected, reverse, release, deselect, undo and reopen. Check a word crossing a grid mark throughout the pinch, including at minimum zoom. Repeat with active pen, eraser, lasso and compass in single and split panes. Test both orientations, a PDF, dark paper, whiteboard and Reading Mode.
3. Verify rapid tool switching, erase persistence, highlighter order, mixed selections, long strokes at the edge, lasso resize and rotation, one hover icon, Veritas menus and memory while panning a dense page. Report any discrepancy between the displayed position, actual eraser hit and persisted location separately.

### Previous revision 315e302 — ink position, lasso and hover

The user retested after 3cec974 and reported floating ink during pan and resize until closing and reopening the note, delayed lasso movement, and two simultaneous hover icons. The previous scroll-offset approach did not solve the device problem. This revision replaces it. No new recording accompanied the retest. Local implementation complete, awaiting a macOS build and iPad check. No push or CI dispatch by this agent.

- **PencilKitWritingSurface.swift** owns a pane-sized clipping view and a movable child containing the writing canvas. PencilKit stays at a fixed scroll origin. Stage scale equals current zoom divided by drawing zoom. Stage origin equals the current viewport offset minus the drawing offset multiplied by that scale. Pan and pinch changes move the entire child without implicit animation. A quarter-pane margin per side buffers the visible ink. Reproject on margin crossing, size change or settled zoom. The gesture and layout hooks apply to single and both split panes. Do not apply a second scroll offset.
- **PencilKitDisplay.swift** separates native lasso selection from stationary ink. A noninteractive PencilKit view follows the selection above the base drawing. During translation the movement in drawing points is the drag delta minus the baked selection offset, multiplied by the drawing zoom. A long drag recenters the source query to include previously clipped strokes. When the drag ends, the editor's existing document commit and spatial index rebuild take over. A changed selection can redraw without replacing a matching base. Erasing uses the unified drawing. No change to the saved format, lasso hit tests or undo.
- **InkCanvasView.swift** calls the selection update directly for UIKit drags. The SwiftUI drag path goes through the shared pane configuration. Native input cancels the pending Veritas hover timer, hides the old preview and guards all four reveal paths. Keep hover tracking for palm rejection and Veritas previews for tools outside PencilKit.
- **Verification** The three changed Swift files parsed with the local Swift grammar and git diff --check passed. An independent JavaScript exercise ran 120,000 one-axis cases with both movement directions, five base pane widths, size changes, zoom 0.1–10, long lasso drags, resets and coordinate inversion. Maximum absolute error was below 1.2e-10. It does not exercise UIKit, the GPU or PencilKit. No Swift compiler or iPad on this Windows host.
- **Device priorities** Build a revision containing 315e302. Mark a grid intersection, pan several screen lengths in both directions, pinch around an off-center point, rotate, resize a split pane and erase at the same intersection without reopening. Repeat for both split panes, PDF and whiteboard. Drag a large selection slowly and quickly with Pencil and finger, cross a margin, resize and rotate, drop, cancel, undo, redo and reopen. Include marker behind another stroke, shapes and text. Check selection stacking since the separate view sits above the base, frame pacing and memory on dense pages. Confirm one hover icon on all five freehand tools and the eraser, including delayed hover after switching tools. Check ruler and lasso previews, editing menus, both Reading Mode orientations and the prior eraser checklist below.
- **If floating persists** Determine whether the mark moves with the lasso outline and whether an eraser hits its displayed or original position. Capture viewport, stage center, stage scale, drawing viewport, active input state and selected IDs in the affected pane at gesture begin, end and immediately before reopening. Compare against the saved document before changing persistence.

### Previous erasing and page movement follow-up after 246c12d

- `9b5a8aa` adds an exclusion set to SpatialStrokeIndex.erasePartial and covers coincident geometry and native strokes in InkPhysicsTests. Whole erase filters the same IDs at the call site.
- `0f4b68e` changes InkCanvasView, PencilKitWritingSurface, PencilKitDisplay, PencilKitStrokeBridge and the Settings practice pad. Both commits and this handover are local. No push or CI run from this host.
- The supplied recording `ScreenRecording_12-19-2026 06-17-42_1.MP4` shows erased white ink returning on dark paper around 18–21 seconds. The user also reported pen input while eraser was selected, needing to reopen a note, floating ink while panning and an unwanted Select All / Insert Space menu. The recording covers the prior build only.
- Previously hit testing rebuilt temporary targets, a pending pen could prevent reconfiguration, and a tool-up callback could discard the erase before the drawing change arrived. The new surface flushes on tool transitions, handles cancellation and checks the actual drawing on tool-up. The native overlay stays visible. Metal stays available for other geometry. The same SwiftUI representable configures single, primary and secondary panes.
- PencilKitDisplay assigns distinct dates when installing a visible eraser drawing so pasted paths can be distinguished. The surface records paths and mask copies before touch, then pairs their ordered IDs with the spatial index at gesture start. Do not change stroke order without updating this mapping. An unchanged result leaves the snapshot available for a delayed notification until replacement or another interaction. Ambiguous unknown path identities are ignored to avoid deleting the wrong ink. A late edit after object erasure can use a separate undo step. Check both on device.
- The previous five-pane scroll area and content offset implementation was superseded in 315e302 after the user reported that ink still floated.
- PaneInkCanvas suppresses system edit and context menu interactions plus secondary tap and long-press recognizers only inside the native drawing view. Check this on the actual iPadOS version. Veritas parent gestures, text views, lasso and Insert Space remain separate. Settings → Note Editor → Try PencilKit is scratch-only.
- Static verification covered all eight modified Swift files with the local Swift grammar, call sites and git diff --check. An independent JavaScript calculation checked 30,000 pan, zoom and inverse coordinate samples across widths 320, 768, 1366 and zoom 0.1 through 10. Maximum absolute error was below 3e-11. This does not verify UIKit scrolling or delegate order. Windows has no Swift compiler, Apple SDK or device. The new regression test has not run.

**Next build and acceptance checks**

1. Build a revision containing `0f4b68e` with the macOS workflow and run `swift test --package-path Packages/VeritasKit`. Record the exact SHA, iPadOS release and device.
2. On fresh black paper write fast dots, loops and shading. Immediately swap pen → partial eraser → whole eraser → pen repeatedly with the toolbar and Pencil shortcut. Include a blank eraser tap, a cancelled drag, pasted duplicates, shallow mask cuts and several rapid cuts. Check the first touch after each swap, lift, undo, redo and reopen.
3. Pan while the eraser is selected, cross several page lengths and zoom back. Check a mark stays on a known grid intersection and can still be erased there. Repeat on whiteboard, PDF, both split panes, after rotation and in the practice pad.
4. Hold and tap on ink and blank paper. The system handwriting menu should stay absent. Check Veritas Insert Space, text selection menus, lasso, ruler projection, compass, patterned lines, mixed shape/tape erasure and portrait/landscape Reading Mode. Record any additional undo step or changes in mask texture.

### Native retention milestone through 246c12d

| Commit | Changes |
| --- | --- |
| `94ca4ff` | DocumentModel optional NativeInkPayload, InkEngineMath NativeInkPlacement, package tests and ink delta byte accounting. |
| `5a27825` | PencilKitStrokeBridge serializes a single stroke normalized to canvas coordinates. PencilKitDisplay caches decoded strokes and projects them into each pane. |
| `ef6af13` | Persistent pane drawing and input routing, marker and pen tools, eraser with shape/tape forwarding, settings cleanup and scratch pad integration. |

### Why the lift changed the ink

The comparison build erased its PKDrawing on completion and rendered only the converted segments with Metal. Those segments cannot fully describe opacity, graphite texture, seed, mask or nib behavior. The new surface registers completed strokes with PencilKitDisplay and keeps the drawing on screen. It stays visible with input disabled for lasso, shapes, text and other tools. The same Metal visibility query supplies native entries and returns only the remaining strokes to Metal. Do not draw native strokes twice or clear the native canvas on every commit.

### Current contracts

- The editor uses PencilKit for solid freehand pens, calligraphy, pencil, marker and eraser. Calligraphy shares Apple's fountainPen brush. Ruler, compass and dashed/dotted tools retain Veritas projection and pattern behavior.
- InkStroke.nativeInk contains opaque Data from a one-stroke PKDrawing plus width and landmarks. Existing curve geometry drives spatial queries and edits. No up-front migration. Missing, corrupt or unsupported native data falls back to Metal. Strokes from older builds have no original native archive. They cannot regain their original live PencilKit appearance. Older binaries may discard the optional payload when saving, so keep a separate backup before downgrading.
- NativeInkPlacement uses the starting point, farthest endpoint and largest triangle to reconstruct the lasso transform. A line uses direction and scale, a dot uses translation. Invalid placements fall back to geometry. New visible entries apply the viewport, selection preview, theme, PDF exception, playback opacity and highlighter ordering. The native overlay sits above legacy Metal ink. Mixed legacy and native stacking needs a device check.
- Native ink uses the PencilKit eraser. ObjectEraseObserver forwards coalesced samples and tilt for geometry, shapes and tape. A clipped stroke or a mask with multiple surviving intervals can require a reconstructed path to prevent disconnected ink from reappearing. Check texture after repeated cuts.
- Reading Mode, vector PDF generation, thumbnails and OCR continue to use existing geometry. Texture and opacity can differ from the editing canvas. No changes to export, backup infrastructure or lasso algorithms. Additional archived data increases storage and backup sizes. Measure large-note memory, cold decode and pan/zoom frame pacing.

### Verification and next actions

All eleven changed Swift files parsed with the local Swift grammar. git diff --check passed. An independent JavaScript calculation checked 12,000 transformed positions, maximum absolute distance below 1e-12. NativeInkTests.swift covers JSON round-trip, malformed payload fallback, placement, lines and dots. The tests were written but not executed. No Swift compiler, Apple SDK or iPad is available on this host. No push or CI dispatch performed for this milestone.

1. Build the current branch in macOS CI and run swift test --package-path Packages/VeritasKit. Check the precise revision tested.
2. On a disposable note, compare fast writing and pencil shading before lift, after lift, after switching to text/shape/lasso and after closing and reopening. Pan far enough to evict the stroke and return. Confirm no flash, double ink or missing marks. Repeat on both split panes and a zoomed whiteboard.
3. Lasso a mixed selection, move, rotate, resize, recolor, copy, undo, redo and reopen. Test old and new stroke erasing alongside tape and shapes. Check ruler and compass projection, text editing, audio, OCR, backup/restore and Reading Mode in both orientations.
4. Rollback is now a build decision. Preserve new notes before using the old build. The previous prototype is `3805cf4`. The old settings switches cannot disable the current editor's native writing. Do not reset the shared branch or delete user notes.

## Historical record through 3805cf4

The following sections describe the opt-in comparison prototype. Its default, settings, fallback matrix and next steps were superseded by the native retention milestone above.

Local commits in order are `2f12cf8` (math and tests), `1472823` (native pane integration), and `e29ccfe` (preferences and comparison). This handover and AGENTS.md follow in a documentation commit. No remote push or CI dispatch was performed. Transfer the full branch including the documentation commit when moving machines.

Branch `Pencil-Kit-switch` (exact local spelling). Starting commit `46feb2b` ("File picker fix"). The user explicitly chose this branch for all PencilKit work. Do not switch to Best-Build or Split-Screen-Fixes for this work. Check git status and read AGENTS.md, this file and the current diff before continuing.

The user authorized implementation after the read-only planning review. Scope includes ballpoint, fountain, pencil, calligraphy, highlighter AND eraser. Preserve the Veritas lasso, mixed object editing, existing documents, offline backups, Split View and custom fallbacks. No destructive conversion of old notes. Keep Classic available until the iPad comparison succeeds.

## Status at kickoff

Clean working tree at start. No native writing surface in the inspected canvas. Current ink path is InkCanvasView → LiveInkStrokeBuilder → MetalInkRenderer → canvasDidCommitStroke → VeritasCanvasPaneView.onCommitStroke. Existing commit handles focus, sticker overlap, paper polarity, page growth, compact undo, spatial indexing, OCR and saving. Reuse it.

Windows host has no Swift or Xcode toolchain. XcodeGen uses project.yml, iPadOS 17+, Swift 5, Release -O. Run VeritasKit tests and build via macOS CI. Physical iPad testing inside LiveContainer is required. No build or device success claimed.

## Previous work

The previous backup issue was Files staying open after Open. Portable backups worked. Folder selection, drag and drop and local recovery changes are in the starting commit. Device verification is outstanding. Keep backup work separate from handwriting changes.

## Maintenance

Update this file at every milestone and before handoff. Record branch, base, changed files, decisions, failures, actual verification, remaining risks, rollback and concrete next steps. Never record a proposed feature or untested behavior as verified.

## Implementation checkpoint

Added PencilKitStrokeBridge.swift and PencilKitWritingSurface.swift in App/Sources/InkEngine. Hooked pane-specific configuration in CanvasEditorSharedHelpers and routing in InkCanvasView. Kept the original document schema. Subsequent work extracted pure curve mathematics into InkEngineMath, added tests and integrated Settings.

## User priorities and decision history

The reported problem is handwriting feel. There is no measured latency baseline and no specific device model or stroke sample yet. Prioritize a natural tip response, fine writing, predictable pressure, shading and no visible change on lift. Do not assume PencilKit is faster until measured. Classic already filters input, predicts a tip, resamples, reconstructs curves, collapses short marks and finalizes taper. Inspect InkPhysics.swift and InkCanvasView.makeSamples if Classic needs tuning. The old pencil and calligraphy tools use separate fixed smoothing settings. No tuning was performed.

The initial proposal kept calligraphy, highlighter and eraser custom. The user superseded that part and requested PencilKit for all three while approving the automatic Classic fallback. Full document replacement was rejected because it would disrupt mixed-object lasso, editing, graph geometry, the spatial index, OCR, PDF export, notes and backups. Do not silently migrate the library or store duplicate native drawings. Apple PencilKit is used for live input. Veritas remains the owner of persisted geometry.

## Try it

1. Open Settings → Note Editor → Compare handwriting. The two columns are scratch canvases. They have separate in-memory SpatialStrokeIndex instances and no document or store. Use an Apple Pencil. Switch among all five brushes, try both eraser modes and Clear Both. Samples are discarded on dismissal. The right column shows the converted Metal result after lift. It is not a permanent native drawing.
2. Only after scratch testing, enable Use Apple PencilKit (Experimental) and open a disposable note. The local preference is `veritas.pencilKit.enabled`. Its default is false. Toggle Classic adjustable calligraphy nib or Classic eraser independently if needed (`veritas.pencilKit.classicNib`, `veritas.pencilKit.classicEraser`). These controls do not edit a note. The scratch comparison overrides them to compare the two routes.
3. Turn the main switch off to roll back input. Reopen the editor if needed. Already committed ink remains editable. Changing engines cannot undo an erasure or restore the native appearance that was discarded during conversion. Use Undo for an edit and keep a separate backup before device trials.

## Implementation map

| File | Responsibility |
| --- | --- |
| App/Sources/Library/SettingsSheetView.swift | Local switches, comparison sheet, About pipeline label. |
| App/Sources/InkEngine/HandwritingComparison.swift | Two scratch views with common width, tool, partial/whole eraser and clearing. No persistence. |
| App/Sources/Editor/CanvasEditorSharedHelpers.swift | Applies routing after each pane's viewport, tool and document settings are assigned. Flushes on teardown. |
| App/Sources/InkEngine/InkCanvasView.swift | Owns at most one native surface per pane. Retains Metal, finger navigation, Pencil interactions and Classic gestures. Routes finished ink to practice or the editor. |
| App/Sources/InkEngine/PencilKitWritingSurface.swift | Temporary transparent PKCanvasView, input policy, pending stroke contexts, callback ordering, hold detection and temporary eraser targets. |
| App/Sources/InkEngine/PencilKitStrokeBridge.swift | Ink mapping, native path to CubicInkSegment, sampled Veritas strokes to eraser targets. UIKit and PencilKit stay in the app. |
| Packages/VeritasKit/Sources/InkEngineMath/CubicSpanFit.swift | Reconstructs cubic control points from four equally spaced parameter samples. Constrains controls to the permitted drawing bounds. |
| Packages/VeritasKit/Tests/VeritasKitTests/CubicSpanFitTests.swift | Tests full and fractional spans, a tiny interval, a dot and clipping. |
| AGENTS.md | Adds the handover workflow and the branch exception specifically for this work. |

### Tool routing

- Ballpoint uses monoline. Fountain and calligraphy both use fountainPen, with distinct Veritas tool identities. The custom angle requires Classic. Pencil uses pencil. Highlighter uses marker. Native widths are constrained to the system range. Veritas uses uniform stored thickness for ballpoint and highlighter and samples widths for expressive brushes.
- Ruler, compass, dashed and dotted writing, text documents, lasso, shapes, connectors, tape, pointer and Insert Space stay with Veritas. Native input follows fingerPansOnly. Navigation and tool ownership remain pane-local.
- Whole ink erasing uses PKEraserTool.vector. Partial uses bitmap or fixedWidthBitmap according to the tilt setting. The presence of ANY shapes or tape anywhere in a note routes erasing to Classic, including when they are on another page. This is a conservative fallback for the existing mixed eraser.
- Native hold recognition uses motion timing and the finished stroke at lift. The original live, adjustable line interaction remains in Classic. The comparison pad excludes hold recognition.

### Write path and data contracts

Each surface snapshots its viewport, tool, width, color, nib angle and audio offset at tool start. The native path's transformed start identifies its page. Use the pane's viewport exactly once when converting to document coordinates. The bridge samples each spline span at both endpoints and at one and two thirds, including fractional eraser boundaries. Do not run the result through LiveInkStrokeBuilder again. The converted stroke receives a UUID and recomputed bounds, and must pass isRenderableInk. Normal commits go through canvasDidCommitStroke and VeritasCanvasPaneView.onCommitStroke. Keep the existing 250-step and 128 MB undo budget. No new Codable fields, asset files, entitlements or cloud services.

PencilKit can finish pressure updates after tool-up. The implementation pairs pending contexts with available strokes in order, drains changes after tool-up and guards programmatic resets. A detached surface drops its reference to the old host. Rapid switches, interrupted touches and app suspension still need physical testing. Check missing or duplicated dots before changing callback order. See [Apple's tool lifecycle discussion](https://developer.apple.com/videos/play/wwdc2019/221/).

### Erase path and data contracts

On a touch with the native eraser, the surface queries visible strokes and creates temporary PKStroke paths in view coordinates. A synthetic creation date identifies each original during one erase pass. Metal is hidden during native erasing and restored afterward. Surviving masked ranges are converted to editable fragments with fresh IDs and inherited metadata. A shallow bite with no representable centerline retains the original. Unknown path identities abort the batch. The index and Metal caches are updated alongside canvasDidFlushStrokeEraseBatch, bracketed by the existing begin/end delegates. Keep Veritas as the sole document undo owner.

This is an approximation. Masks can preserve texture or edge fragments that centerline geometry cannot express. Rebuilding a sampled proxy can change the curve. Verify masked pieces retain their synthetic path dates across supported OS versions. Profile dense pages because visible target construction currently runs on the main thread during hit testing. See [Apple's stroke and mask explanation](https://developer.apple.com/videos/play/wwdc2020/10148/).

## Verification and remaining risks

Local checks on Windows included git diff --check and parsing all eight changed Swift files with the Swift grammar from @ast-grep/lang-swift installed outside the repository. An independent JavaScript calculation evaluated 21,000 positions on 1,000 reconstructed full or partial cubic spans. Maximum absolute error was approximately 7.28e-12. These checks do not verify Apple SDK signatures, actor isolation, bridging, build success, rendering or device behavior. No CI run was started. Both .github/workflows/build-ipa.yml and .circleci/config.yml contain the package test command.

| Priority | Unverified test | Pass condition |
| --- | --- | --- |
| P0 | macOS CI on the exact branch and commit | swift test --package-path Packages/VeritasKit passes, XcodeGen includes new Swift files and Release IPA builds. |
| P0 | Scratch comparison and 100 fast strokes | No disappearing or duplicate marks. Dots survive. Record visible changes on lift by tool, zoom, pressure and tilt. |
| P0 | Both eraser modes, repeated partial cuts, undo and redo | Unrelated strokes survive. No ghost selections. One undo per erase gesture. Verify old strokes and new strokes, including groups, audio and sticker attachments. |
| P0 | Rapid pen → eraser → lasso, pane change, close, background and reopen | No stranded native overlay, lost final stroke, double commit, locked pan, hidden Metal view or cross-document edits. |
| P1 | Single pane, both split panes, whiteboard, seamless and single-page layouts | Independent zoom and focus. Test page gaps, edges, negative coordinates, first and last pages, rotation and rapid navigation. |
| P1 | Mixed selections, ruler, compass, custom nib, patterned ink, shape and tape erasing | Classic paths retain their original tools and reset gesture locks. Check hover, squeeze, double-tap, Shift, two-finger undo and three-finger redo. |
| P1 | PDFs, dark paper, marker overlaps, pencil texture, audio, OCR, thumbnails | Compare live, committed, reopened, exported and restored results. Check portrait and landscape Reading Mode. |
| P1 | Large existing notes and long writing sessions | Record memory, frame pacing and eraser preparation time. Check GPU/CPU usage, thermal behavior, zoom 0.1–10 and device model. |

Native graphite texture, per-point opacity, custom nib angle and marker layering are not guaranteed to match Metal or vector PDF output. If the change at lift is distracting, first compare widths, colors and coordinates. Consider optional native appearance data only after measuring a real need and designing compatible partial erase, transforms, backups and exports.

## Next handoff

Run git status -sb and git log -1. Include new untracked files when transferring work. Record the exact tested revision, CI link, device model, Pencil model, iPadOS and LiveContainer versions, and the user's preferred brushes. Keep Classic as default until the P0 checks pass and the user approves a change. Do not declare the experimental eraser or handwriting feel production-ready based on the parser or curve tests.
