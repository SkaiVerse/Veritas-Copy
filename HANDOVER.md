# Veritas Performance/Stability Handover

Branch: **`LastBranch`**
Base commit when this work started: `4ef927c` ("Eraser Imperfections")
App builds referenced in testing: **1.81 → 1.88** (sideloaded via GitHub Actions → SideStore/LiveContainer)
Author of the changes in this file: agent-driven (owner is a non-coder)

---

## 1. The original request

Diagnostics log `V 81.txt` showed four problems plus a list of quick wins.

| # | Priority | Requirement |
|---|----------|-------------|
| 1 | **P1** | Throttle background OCR/indexing while writing. Pause while a stroke is in progress, resume after ~2–3 s idle, one PDF page at a time, cap the queue rate, release `PDFDocument`/`PDFView` immediately after each page. Don't touch handwriting search, audio sync, PDF export or the `.veritas` format. |
| 2 | **P2** | Coalesce `VeritasCanvasPaneView` re-entry to ≤1 per frame; ensure no CADisplayLink/timer runs continuously when no stroke is active; verify the render loop goes fully idle when untouched. |
| 3 | **P3** | Fix `touchesCancelled` ghost shapes: discard predicted-touch geometry before committing, mark the bounding box dirty, redraw from committed stroke data. Don't change the `.veritas` stroke model. |
| 4 | **P4** | Move EPUB import (container/OPF/spine parsing + ZIP extraction) off the main thread. |
| 5 | **P5** | Functional quick wins (separate commit, after 1–4): dedupe selection-menu items (Rotate, Convert to mind map, Delete); rotate handle for group selections; fix text-formatting bar when editing text on a shape; sticker resize propagates to attached elements; insert-space treats sticker/group as atomic; shape "break apart" clears attachment flag; coalesce shape-move transforms to stop flicker; fix PDF double-tap/long-press gesture priority on infinite canvas. |

**Rules given:** one commit per priority; reversible, behind toggles where possible; do **not** rewrite the ink engine; do **not** switch to PencilKit; **stop and ask for an iPad test after P1 + P2**.

---

## 2. Commits made in this session (all on `LastBranch`)

| Commit | Title | Status |
|--------|-------|--------|
| `10a7839` | P1: throttle OCR/indexing during active writing | ✅ verified on iPad |
| `3386214` | P1 follow-up: stop the OCR rate cap starving indexing | ✅ verified on iPad |
| `636ae83` | P2: coalesce canvas re-entry and guarantee an idle render loop | ⚠️ did **not** fix the storm |
| `a17bab2` | P2 follow-up: per-pane breadcrumb throttle + storm detector | ⚠️ detector worked; throttle had a bug (later fixed) |
| `75e43dc` | P2 diagnostics: report the true peak pane re-render rate | ✅ diagnostics |
| `f4c5611` | P3: discard predicted-touch geometry on cancellation | ⏳ not yet verified |
| `378de2b` | P2: localize the re-render storm + harden toolbar hover-hint | ⚠️ hover-hint change did **not** fix the storm; localization worked |
| `ce3f72b` | Diagnostics: capture a real backtrace in the crash handler | ✅ worked (gave us the crash stack) |
| `df77d17` | P2 diagnostics: pinpoint the storm driver (`modMs` / `bus`) | ✅ worked (found the driver) |
| `b441ef0` | Diagnostics: attribute shape-erase ghost fragments (`[ERASE]`) | ✅ worked (found the ghost cause) |
| `83f5ed0` | Fix build: pass computed property to `@autoclosure` without parens | ✅ build fix |
| `2a63270` | Fix stack-overflow crash + toolbar layout storm: type-erase tool buttons | ⏳ not yet verified |

**Files touched:** `VisionOCRIndexer.swift`, `VeritasCanvasPaneView.swift`, `VeritasCanvasPaneActions.swift`, `SplitPaneCommandBus.swift`, `InkCanvasView.swift`, `MetalInkRenderer.swift`, `NoteEditorView.swift`, `FloatingToolbarView.swift`, `AppLogManager.swift`.

---

## 3. What worked (verified by iPad logs)

### P1 — OCR/indexing throttle ✅
* Added a writing gate to `VisionOCRIndexer`: `noteWritingActivity()` / `endWritingActivity()` / `waitForIndexableWindow()`.
  * Pauses the serial OCR queue while a stroke/shape/erase gesture is in flight; resumes after `idleResumeSeconds` (2.5 s) of no writing; self-heals after `maxActiveHoldSeconds` (20 s) if an end is ever missed.
  * Hooked from `VeritasCanvasPaneView`: `onStartDrawingInteraction`, `onCommitStroke`, `onCommitHoldSnappedLine`, `onBeginEraseGesture`, `onEndEraseGesture`.
* Per-page `autoreleasepool` around the PDFKit + Vision work, so each page's `PDFDocument`/Vision buffers are released immediately (addresses the "~2.7 threads / 20 MB per rendered page" leak).
* **Verified:** in the 1.83/1.88 logs, no `[OCR] Indexed PDF page …` lines appear during writing bursts; OCR resumes afterwards; device stays cool.

### P1 follow-up — indexing no longer starved ✅
* **Bug found:** the first version charged the 0.12 s inter-page rate cap to *every* page, including cheap already-indexed ones. A full pass over a 583-page note therefore held the single serial OCR queue for ~70 s of artificial throttling and **starved every other note's indexing** — this is why a newly written handwritten note never appeared in search.
* **Fix:** the rate cap now only advances after a page that actually ran Vision/PDF work (`performedExpensiveWork`).
* Added an explicit `[OCR] Indexed handwriting page N of '<note>': M snippets from K strokes` breadcrumb (that pipeline previously logged nothing at all).
* **Verified:** log now shows handwriting pages being indexed, and search finds freshly written notes.

### Full-document pass no longer re-OCRs everything ✅
* `indexEntireDocument` used to `ftsIndex.removeNote(...)` first, which reset every page's "already indexed" flag — so **every pane appear/disappear re-ran Vision OCR on all 300+ pages** (the original "OCR runs continuously" symptom).
* Now it keeps existing rows, skips already-indexed PDF pages, and prunes only pages past the new end (`removePages(from:startingAt:)`). Toggle: `VisionOCRIndexer.skipsRedundantFullReindex`.
* **Verified:** `Everybody Writes` resumed at page 214 instead of re-doing page 1.

### Idle render loop ✅
* Verified there is **no `CADisplayLink` and no repeating timer** in the ink engine; `MTKView` is `isPaused = true` + `enableSetNeedsDisplay = true` (draw-on-demand). The only `Timer` is the audio meter, which stops when idle.
* Added `pauseRenderLoopIfIdle()` in `InkCanvasView` (called from `touchesEnded`/`touchesCancelled` `defer`) and a `pendingDirtyCanvasRect` accumulator in `MetalInkRenderer`.
* **Verified:** device stays cool with no interaction; no repeating log entries when untouched.

### P3 — predicted-touch discard on cancellation (implemented, unverified)
* `InkCanvasView.discardPredictedGeometryAndInvalidate()` runs at the top of `commitPartialOnCancelOrClear()`: drops every predicted segment (`builder.setPredicted([])`), unions the predicted/committed bounds, marks them dirty on the renderer, clears `activeStrokeSnapshot`, forces a redraw from committed data.
* `MetalInkRenderer.noteDirtyCanvasRect(_:)` accumulates the rect and clears it after a frame draws.
* `.veritas` stroke model untouched.

### Crash backtrace capture ✅ (this is what cracked the crash)
* `AppLogManager`'s signal handler now appends a best-effort backtrace to `Veritas-Crash-Last.txt` using `backtrace` / `backtrace_symbols_fd` resolved via `dlsym` at install time (same pattern as the existing `sigaction` lookup), with a pre-allocated frame buffer so the handler performs no allocation.
* Result appears automatically in the next session's diagnostics report under `=== PREVIOUS SESSION CRASH REPORT ===`.
* **Verified:** the very next test produced a real stack that identified the SIGSEGV.

---

## 4. What FAILED / did not work (important)

| Attempt | Outcome |
|---------|---------|
| P2 v1 — coalesced `scheduleToolbarPublish()` + idle guard | **Did not stop the storm.** The command-bus publish path was not the driver. Kept anyway (it is correct and cheap), but it was not the fix. |
| Breadcrumb throttle v1 — single shared `lastKey` | **Broken.** In Split View the `primary`/`secondary` keys alternate, so the throttle never engaged and every body evaluation still logged + did a synchronous main-thread file append. Fixed by keying per pane. |
| Storm detector v1 — log at first threshold crossing | **Misleading.** Always printed exactly `4/s` because it reported the count at the moment it crossed the threshold. Fixed to report the *finished* window so the number is the true per-second peak. |
| Hover-hint hardening (removed `withAnimation` on `onPreferenceChange`, quantized the published frame to whole points) | **Did not stop the storm.** Plausible feedback loop, but not the driver. Kept (harmless, still an improvement). |
| Build | **Failed once**: `cannot call value of non-function type 'String'` — passing `editorRenderDiagnostics()` to an `@autoclosure` parameter must be `editorRenderDiagnostics` (no parens). Fixed in `83f5ed0`. |
| Rate-cap-every-page | **Caused a regression**: starved indexing (see P1 follow-up). |
| `skipsRedundantFullReindex` | Fixed the PDF re-OCR storm, but **handwriting is still re-OCR'd on every full pass** — there is no `hasIndexedSourceType("handwriting")` skip. Residual cost. |

---

## 5. Root causes found (with evidence)

### A. Pane re-render storm — ROOT CAUSE FOUND, fix committed, unverified
**Symptom:** `VeritasCanvasPaneView.body` re-evaluated **33–89×/second**, sustained for seconds, with *no* change in any pane state.

**Evidence (after the localization diagnostics were added):**
```
storm 46/s region=noteEditor
storm 46/s region=pane:primary   … off=(283,-1654) page=2 undo=14  (identical every second)
storm 46/s region=toolbar
```
then, after `modMs`/`bus` were added:
```
storm 32/s … off=(283,-376)  page=0 … bus=177
storm 17/s … off=(283,-69)   page=0 … bus=181
storm 67/s … off=(283,-576)  page=1 … bus=192
storm 32/s … off=(283,-1041) page=1 … bus=163
```
`bus` (command-bus publish counter) climbs ~6 per 17 ms and the **viewport offset keeps moving between pages**.

**Conclusion:** the driver is the shared chrome, not the panes. The toolbar's layout graph re-invalidates every frame → the chrome re-measures → the pane re-clamps its viewport → `toolbarSyncSignature` changes → command-bus publish → re-render → repeat.

### B. SIGSEGV crash — ROOT CAUSE FOUND, fix committed, unverified
**Evidence (from the backtrace we added):**
```
22  Veritas       __swift_instantiateConcreteTypeFromMangledNameV2
23  Veritas       FloatingToolbarView.primaryToolButtons + 100
...
81  SwiftUICore   _PaddingLayout.sizeThatFits
105 SwiftUICore   _ZStackLayout.sizeThatFits
110 SwiftUICore   _FrameLayout.placement      ← repeats for ~100 frames
```
`FloatingToolbarView.primaryToolButtons` built ~20 tool buttons (each a `Button`, some with `.popover`, plus a `Menu`, a `Divider` and nested `frame`/`padding`/`overlay`) as **one deeply nested generic type**. Instantiating that type's metadata recursed until it exhausted the 1 MB main-thread stack in Release `-O`.

**Fix (`2a63270`):** split into three groups, each wrapped in `LazyTypeErasedNode` (the remedy `AGENTS.md` already prescribes for the pane layers). Same layout graph caused A, so the fix targets both.

### C. "Ghost" shapes — ROOT CAUSE FOUND, NOT fixed
**Owner's description:** *"It's at the exact place I made the shape. It is not visible, but tapping around gives me the selection bound box — and it gives the Add Text prompt, which only shapes do. It survives pan/zoom, undo/redo, close & reopen, and switching notes. Deleting the shapes removes it."*

So it is a **persisted, invisible, hit-testable `ShapeObject`**.

**Evidence (from the `[ERASE]` diagnostics):**
```
[ERASE] Shape erase finalized: cut=1 split=false unresolved(mask kept)=1 shapes=8  masks=18
[ERASE] Shape erase finalized: cut=3 split=false unresolved(mask kept)=3 shapes=10 masks=51
[ERASE] Shape erase finalized: cut=2 split=false unresolved(mask kept)=2 shapes=7  masks=29
```
`ShapeEraseSplitter.split` returns **nil for every partial shape erase**, so the live erase mask is kept instead of being baked into geometry, and masks accumulate (**18 → 51**). A shape whose masks fully cover its outline still exists and is selectable but paints nothing → the invisible ghost. Persisted because masks are saved in the note.

**Prime suspect:** `ShapeEraseSplitter` — specifically `bandCutPath` / `subtractBand` (the probe guard `for p in probes where pointInPolygon(p, piece) { return nil }` would reject the whole split if the band subtraction leaves any gap). Note the last commit before this session, `4ef927c` ("Eraser Imperfections"), rewrote that file (+370 lines).

**Secondary issue:** masks accumulate with **no cap** (18 → 51), so even the legitimate fallback degrades the shape toward fully invisible.

### D. Cancelled strokes — partly addressed
Across sessions, `[INK] touchesCancelled recovered` outnumbers committed `[INK] Stroke` by roughly **5:1 to 13:1**. Every cancellation commits a partial stroke. Median spacing between cancels is ~500 ms, which matches a SwiftUI `LongPressGesture(minimumDuration: 0.48)` present on several overlays (also one of the P5 quick wins). P3 reduces the *visual* fallout; the cancel frequency itself is not yet explained.

### E. Anomaly still unexplained
`[SHAPE] Hold-to-Snap created rectangle on page 4 strokes=265 shapes=8` where `shapes` was already `8` — creating a shape should increment it. Needs chasing alongside the splitter fix.

---

## 6. Toggles / knobs added

```swift
// VisionOCRIndexer
VisionOCRIndexer.throttlesDuringActiveWriting = true   // master switch for the writing pause
VisionOCRIndexer.idleResumeSeconds = 2.5               // writing-idle window before OCR resumes
VisionOCRIndexer.minimumInterPageSeconds = 0.12        // rate cap between expensive pages
VisionOCRIndexer.skipsRedundantFullReindex = true      // keep rows instead of wiping on a full pass
```

---

## 7. Diagnostic log reference (what to grep for)

| Log line | Meaning |
|----------|---------|
| `re-render storm N/s region=noteEditor\|toolbar\|pane:primary\|pane:secondary` | True per-second peak body evaluations for that region. `>10/s` = storm. |
| …`modMs=` | `document.modifiedAt` in epoch ms — advances ⇒ something re-stamps the document each frame. |
| …`bus=` | `SplitPaneCommandBus.publishCount` — advances ⇒ command-bus publish loop. |
| `[ERASE] Shape erase finalized: cut=… split=… unresolved(mask kept)=… shapes=… masks=…` | `unresolved>0` ⇒ the splitter failed and a live mask was kept (ghost cause). |
| `[ERASE] Erase gesture end mode=… shapes=… masks=… strokes=…` | Per-gesture totals; watch `masks` grow. |
| `[SHAPE] … strokes=N shapes=M` | `N` must not change when a shape is created; `M` should +1. |
| `[OCR] Indexed handwriting page N of '<note>': …` | Handwriting indexing proof. |
| `[OCR] Indexed PDF page N of '<note>': …` | Must be **absent** while drawing. |
| `[INK] touchesCancelled recovered …` | Cancelled stroke committed as a partial (ghost source). |
| `=== BACKTRACE (best effort) ===` in `Veritas-Crash-Last.txt` | Crash stack. `(backtrace unavailable…)` = best-effort failed. |

**Log files (inside the app container, reachable the same way as the diagnostics export):**
`Documents/Logs/Veritas-AppLog.txt`, `Veritas-Crash-Last.txt`, `Veritas-Crash-History.txt`, `Veritas-Diagnostics-Report.txt`.
The diagnostics report embeds the whole session log, so exporting it after testing is usually enough.

**Crash logs in iOS Settings:** Analytics Data names crash reports after the **process** — under LiveContainer that is **`LiveContainer-*.ips`**, not "Veritas".

---

## 8. What is LEFT

### Priority 3 (partially done)
- [ ] **Shape-erase ghost** — fix `ShapeEraseSplitter` (or make a fully-masked shape not remain selectable). Then remove the `[ERASE]` diagnostics if desired. **This is the owner's main visible bug.**
- [ ] Cap / compact accumulated erase masks (18 → 51 is unbounded).
- [ ] Verify the P3 predicted-touch discard actually removes cancelled-stroke ghosts.
- [ ] Chase the `[SHAPE] Hold-to-Snap … shapes=` not incrementing anomaly.

### Priority 4 — NOT STARTED
- [ ] EPUB import off the main thread (container/OPF/spine parsing + ZIP extraction on a background queue). Books: `TextAndEbookImportManager` / `EPUBParser`.

### Priority 5 — NOT STARTED (all 8)
- [ ] Remove duplicate selection-menu items (Rotate, Convert to mind map, Delete).
- [ ] Rotate handle for group selections.
- [ ] Fix text-formatting bar when editing text on a shape.
- [ ] Sticker resize propagates transform to attached elements.
- [ ] Insert-space treats sticker/group as atomic units.
- [ ] Shape "break apart" clears the attachment flag.
- [ ] Coalesce shape-move transform updates to stop flicker.
- [ ] Fix PDF double-tap/long-press gesture priority on the infinite canvas.

### Verification outstanding
- [ ] `2a63270` (toolbar type-erase) — confirm the storm is gone (`re-render storm` absent or ≤10/s) and the crash is gone.
- [ ] `f4c5611` (P3) — confirm cancelled strokes leave no ghost.

### Known residuals / accepted trade-offs
- Handwriting is still re-OCR'd on every full-document pass (no `hasIndexedSourceType("handwriting")` skip).
- `skipsRedundantFullReindex` keeps existing rows, so if a page's PDF asset is *swapped* (different file, same page index) stale text rows can persist. `reconcileWithLibrary` still prunes missing assets at startup.
- The OCR gate blocks the single serial OCR queue while waiting for idle, so note-deletion/image-sync jobs queued behind it can be delayed by up to `maxWait` (90 s). Not observed as a problem, but worth knowing.
- The crash backtrace is best-effort; a corrupted stack can still yield nothing.

---

## 9. Test checklist for the current build

Clear logs first (**Settings → clear logs**), then export the diagnostics report **after** testing.

1. **Storm** — write, create a shape, Hold-to-Snap, sit idle ~10 s.
   *Pass:* no `re-render storm` lines, or ≤10/s; `bus=` stops climbing.
2. **Crash** — hammer the toolbar: switch tools, open the pen popover, the settings Menu, dock to all four edges, draw, create shapes, erase shapes.
   *Pass:* no crash. If it crashes, send the new `Veritas-Crash-Last.txt`.
3. **Ghost** — shapes tool + Hold-to-Snap, then partial-erase a shape.
   *Pass:* nothing remains. Capture the `[ERASE] …` line.
4. **OCR while writing** — on a big PDF note, write 60–90 s. *Pass:* no `[OCR] Indexed PDF page` during writing; no stutter; cool device.
5. **Handwriting indexing/search** — write words, wait 10 s, search for one. *Pass:* found + `[OCR] Indexed handwriting page …` line.
6. **Ink eraser / cancelled strokes** — draw, erase part, undo, redo; also draw with a finger resting on the screen (forces `touchesCancelled`). *Pass:* no leftover fragments.
7. **Idle** — untouched 2 minutes. *Pass:* cool, no repeating log lines.
8. **Split view** — write in both panes, switch focus, drag the divider, close the split.
9. **Regression sweep** — search (PDF + handwriting), audio record/playback, export one page to PDF, save/close/reopen a `.veritas` note, ~10 undos.

**What to send back:** the diagnostics report (or `Veritas-AppLog.txt`), plus pass/fail on 1–3 especially.

---

## 10. Environment notes

- **No local Swift/Xcode toolchain on the Windows host** used for this work. Compilation, `swift test --package-path Packages/VeritasKit`, XcodeGen and unsigned `.ipa` packaging run via GitHub Actions (`.github/workflows/build-ipa.yml`) and CircleCI (`.circleci/config.yml`).
- Because of that, every change was statically reviewed (imports, access control, optionals, brace balance) before commit. One build error still slipped through (`83f5ed0`, the `@autoclosure` parens) — a reminder to keep changes small and mechanical.
- `ffmpeg` is now installed locally at
  `C:\Users\MSI\AppData\Local\Temp\opencode\ffmpeg\ffmpeg-9.1-essentials_build\bin\ffmpeg.exe`
  (path also cached in `C:\Users\MSI\AppData\Local\Temp\opencode\ffmpeg-path.txt`). It can decode the owner's screen recordings (`mp4`, HEVC) into frames, which is how the "ghost" video was analysed.
- Owner tests inside **LiveContainer**, so the guest app runs inside LiveContainer's process.
