# ProDrafts 5.2.8 and Veritas handwriting

## Decision

Keep Apple's native input path whenever the requested settings equal Apple's defaults. Keep custom live controls available for deliberate adjustments. Use PencilKit to render both. There is evidence that ProDrafts tunes ink behavior through dynamic property access, but the package cannot establish a stable public contract for those settings. Veritas should avoid relying on them. Do not assume that switching to a Metal brush would reproduce the same handwriting.

## Evidence and confidence

Local evidence IDs below refer to the supplied package. This was a static review. The IPA was neither installed nor executed. The REA server and CLI were unavailable. PowerShell ZIP streams and local Node readers inspected the property lists, Mach-O load commands, symbol table, Objective-C class and method lists, selected ARM64 branch targets and constant references. No proprietary code, media, or packaged documents were imported into Veritas.

| ID | Observation | What it establishes |
|---|---|---|
| E1 | The ZIP has 907 entries. Payload/Prodrafts.app/Info.plist reports version 5.2.8, build 973 and minimum OS 17.0. The main executable is arm64. | Identifies this particular sample. |
| E2 | The main executable links PencilKit and imports PKCanvasView, PKInkingTool, PKEraserTool, PKStrokePoint, PKStrokePath, PKStroke, PKDrawing and drawing-to-image APIs. The symbol search found no MTKView, CAMetalLayer or MTLCreateSystemDefaultDevice import. No separate metallib file was found in the archive. | Strong evidence for native ink and programmatically constructed strokes. The imports alone cannot assign those strokes to freehand writing, shape generation or other tools. Swift Metal overlay libraries are linked. Other uses of Metal remain possible. |
| E3 | English localization and DDPencilToolSetController agree on distinct pressure, stabilization and width-by-speed controls. The stabilization description mentions four levels and a scope by pen type. The pressure and stabilization action handlers read a selected index and write numeric settings. The speed handler reads a switch. | Strong evidence of separate controls. Four choices do not establish equal numerical spacing, the exact curve or a particular filter. |
| E4 | Constant references around executable offsets 1,266,920 through 1,270,392 associate ink behavior, velocity, force, stylus and touch smoothing descriptors with dynamic property reads and writes. Static call neighborhoods include key-value access and copying. | Consistent with tuning underlying ink settings. The precise receiver types, branch conditions, defaults and OS-dependent results are unresolved. No evidence here establishes an exact algorithm or permission to depend on undocumented properties. |
| E5 | CanvasView has separate stroke prediction and prediction limit methods. English settings describe the tip-distance and pullback tradeoff. | Prediction and stabilization are different controls. Testing one while changing the other makes lift behavior hard to interpret. |
| E6 | PDLiveShapeAdjustment keeps original and edited shapes and exposes preview update, commit and cancellation methods. PDShapeInkPreviewRenderer has a stroke-rendering method. PDStrokeMovePreview prepares stroke images at a scale, checks cancellation and finishes through a transform and transient preview completion. | Supports separating temporary previews from final document edits. This does not identify an exact snap algorithm or prove how frames are scheduled. |
| E7 | The executable references a vector eraser and the localization offers tilt-dependent sizing. CanvasView has PencilKit undo and stroke-identifier methods. | Insufficient to determine how tilt radius is computed, how partial erasure is stored, or how ProDrafts resolves late callbacks. No new eraser workaround follows from this evidence. |

Archive SHA-256 `00fb73071edc4bfff9638528e37415055592970a83cc66ec195645e734122161`. Main executable SHA-256 `b6bf4944dc9494f077c7a754892de36658293a9a8f58233ff12adfd14c19d520`.

## Veritas changes

1. Neutral settings previously intercepted Apple Pencil even when there was nothing to adjust. BrushResponse.usesLiveInput now makes the visible controls independent of the active input path. Pressure 100%, speed enabled and stabilization 0 use native input. Ballpoint ignores pressure and speed settings. The popover and diagnostic live flag report the actual route.
2. The snap renderer distributes nib samples by distance along the output shape. The source previously used control-point index. A slow corner or pause could therefore occupy too much of the snapped shape. StrokeDistanceMap now samples the source by cumulative distance as well, including the diameter estimate. Published strokes use up to 512 spline intervals. The live fallback measures five strips near distance-based positions. This is an independent correction based on Veritas source review.

## Device comparison

Use a blank page at 100% zoom. Keep the same brush, color, paper and width for each comparison. Record the screen and inspect the last moving frame, lift, the first settled frame, and the reopened note.

- Write the same word with Live controls off and then on at neutral settings. Both should log live=false. Set stabilization to Low and expect live=true. Compare corners, tip lag and the width of long downstrokes. Repeat for Fountain, Pen and Ballpoint.
- Draw a line slowly in its first quarter and quickly in the rest. Place a pressure accent at the halfway mark. Reverse the speed pattern and repeat. The accent should remain near the same physical location after snapping. Repeat on a closed loop and check the seam. The shape recognizer may reverse direction or change the start point.
- Erase across a group, start writing immediately in the cut and reopen. Track stroke identifiers, gesture number and document revision if a deleted mark returns. Distinguish a one-frame visual reappearance from a persisted deletion failure before changing history logic.
- Measure input-to-display latency and screen flashes on a dense page. LivePencilInput currently republishes the active batch per coalesced event. If profiling shows that dominates, isolate the active stroke from the committed batch, preserve the same PKStroke and seed, and remove the preview only after the committed layer has rendered. Do not add speculative prediction during this comparison.

No device measurements, Swift builds or package test executions were possible on this Windows host.
