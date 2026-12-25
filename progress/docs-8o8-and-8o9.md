# Phase 8O.8 & 8O.9 — Visual Comparison, Integration & Final Regression Review

**Branch:** `codex/craft-tables`  
**Audited baseline:** `ccf13e859e92aa67c1fe429b7c6ee6b00650d848`  
**Scope:** Modern Docs (`!classicToolbars`) only. Classic toolbars, Whiteboard, Infinite Canvas, Pages Notes, Single Page Notes, PDF reader, PencilKit/Metal ink, canvas tables, mind maps, Library, and standalone Collections remain untouched. **Stopping after Phase 8O.9 as requested (do not start Phase 9).**

## Phase 8O commit ledger (all pushed & verified on `origin/codex/craft-tables`)

| Phase | Commit SHA | Findings | Summary |
|---|---|---|---|
| `8O.1` | `8b0abd48818980d7fb2439f22f7faa8bf6e4c79b` | `G1`, `G2`, `G26`, `G3`, `G4`, `G25` | Portable archive asset inventory (`markupFilename`, `docsFiles`, `docsSketches`, `docsLinkCards.thumbnailFilename`), fail-closed scoped export, children-only `activePageBody`, line-by-line PDF pagination + table grids, honest `includeCollectionPreviews`, Craft V29 PNG aspect/font/cover controls. |
| `8O.2` | `94abced539e5383ab35cb68dcb7506ea4452322d` | `G5`, `G6` | Margin-bound modern Docs images & tables (no free X drag, wrap/front/float controls moved strictly to Classic), `blockID` capture + `DocsBlockSession` indexing + unified `DocsMediaFlowOrder` interleaved section with undoable `Move Up`/`Move Down` and `Reveal Block`. |
| `8O.3` | `b50260a87f2588cd45084944fcc2a75fe62d935a` | `G8`, `G9`, `G10` | True `/file` (generic importer) and `/sketch` (bounded single-page `DocsSketchSheet`) separated from `/imageFile` and `/whiteboard`; modern `DocsInsertPicker` unified on `DocsCodeEditorSheet`, `DocsEquationEditorSheet`, and `DocsTemplateGallerySheet`; direct `Copy As` & `Export Selection…` in `DocsDirectBar` passing ordered `selectedBlockLines`. |
| `8O.4` | `b55ad50e2e8c5d627a508b213276529e7e6e140a` | `G7`, `G11`, `G18` | Undoable `Turn into Text Link` preserving `UIPasteboard.general`; canonical `markupCanvasWidth`/`markupCanvasHeight` persisted and matched in overlay + PDF (`isFill` aware, legacy fallback intact); `.sketch` indexed in Inspector + `findWithLimit` `"Show more"` truncation banner. |
| `8O.5` | `39ee6ba03b5c26ce1fd5b707507338968a61c9f0` | `G15`, `G16`, `G17`, `G14` | Single-pass async `DocsViewReferenceInspector.inspect` with unreadable-note warning; eliminated duplicate `matchingRows` filtering in `DocsCollectionTable`; drag handles alongside accessible reorder buttons + `"Matching (saved filters)"` scope & live-search note. |
| `8O.6` | `bb4e6408e5d3a184c8e2441db0f8c88814c9a01b` | `G12`, `G21` | `Move to Daily` preserves rich attributed runs, rejects same-day move, verifies destination `modifiedAt` against concurrent edits, and reconciles alerts on both source and destination. |
| `8O.7` | `4cb8d47ebcf38916b243620432c744f036dd0ea6` | `G13`, `G20` | Real structured fixtures (`Meeting Notes`, `Weekly Review`, `Reading Log`) with `.section` headings, nested children, `TextBlockTask` metadata & fresh UUIDs per insert; pure-Foundation `DocsTextBundleManifest` (TextBundle v2 + collision-safe relative `assets/`). |

## 8O.8 Visual & interaction audit (`G19`)

- **Dynamic title scaling (`DocsPageStyle.swift:64-81`):**
  - Regular width: `≤ 50` chars → `40 pt` `.bold`; `51–100` chars → `30 pt` `.semibold`; `> 100` chars → `24 pt` `.medium`.
  - Compact width: `≤ 50` chars → `32 pt` `.bold`; `51–100` chars → `26 pt` `.semibold`; `> 100` chars → `21 pt` `.medium`.
  - **Honest gap:** Direct side-by-side iPad scale comparison against Craft CSS (`24/20/18 px`, `700/600/500`) across `49`/`50`/`51`/`100`/`101` characters, emoji, long words, sidebar widths, dark theme, and cover transitions cannot be measured on Windows without iPad/Simulator rendering. Do not tune numeric font constants blind before capturing real iPad frames.
- **No silent visual regressions claimed:** All visual, spring-curve, keyboard-clearance, and animation checks remain `Unverified` until CircleCI + physical iPad walkthrough (`V01`–`V52` & `E*`).

## Explicit scope decisions awaiting owner input (NOT implemented)

- **`G14`:** Rich block record bodies inside Collection records & editable reciprocal cross-Collection links (requires storage/migration & conflict spec).
- **`G20` (`.docx` writer):** Pure-Foundation TextBundle v2 manifest is implemented; `.docx` writing remains gated (`DOCXParser` read-only import untouched).
- **`G21`:** Task recurrence rules & global Library Inbox/Today/Upcoming/Calendar workspace.
- **`G22`:** `Move Out` extraction mapping, populated Mermaid diagram example, and local comments/reactions authorship/privacy model.
- **`G23`:** Online workspace services (cloud sync, sharing, publishing, presence, AI, stock photos).
- **`G24`:** Optional table research (charts, conditional formatting, merged cells, cross-table formulas, extended functions, handwriting inside ordinary cells).

## Honest architectural limits retained

- **`G6` inline hosting:** `docsMediaSection` renders sketches, files, and link cards in a unified block-ordered interleaved section beneath the single body `UITextView` (preserving native cross-paragraph text selection and undo stability). Per-block inline hosting between live `UITextView` paragraphs remains a future architecture option.
- **`G12` block UUID identity:** `DocumentModel.TextBlock.id` is immutable (`let`), so a block moved to a Daily Note preserves rich attributed styling and task metadata but receives a new UUID on the destination note.
- **`G16` cross-card cache & profiling:** Duplicate filtering inside `DocsCollectionTable` is eliminated; physical iPad `5k`/`10k`/`50k` frame/memory profiling and cross-card snapshot coalescing remain pending device evidence.

## Verification status

| Check | Status | Evidence / blocker |
|---|---|---|
| Portable checks (`python3 Regression/check.py`) | Passed | 10/10 portable tests, `487` catalogue entries, `git diff --check HEAD` clean after every commit (`8O.1`–`8O.7`). |
| Static Swift audit (imports, access modifiers, API signatures, delimiter balance) | Passed | Caught and fixed `VeritasTableObject.cell(row:col:)`, `import DocumentModel` in `DocsParityTests`, `DocsInsertTests` catalogue/route updates, `CollectionViewResult.Group`/`Row`, `TextBlock.id` immutability, and `reloadStructuredText()` before commit. |
| Apple `swift test`, `table_tests.py`, Debug/Release simulator builds | Unverified | Windows lacks Swift, XcodeGen, Xcode, and Simulator. Owner checks CircleCI directly. |
| Physical iPad acceptance (`PF-30`, `DA-01–05`, `KA-01–07`, `ST-01–07`, `V01`–`V52`) | Unverified | No attached device. Do not declare Phase 8O release-ready until Apple CI and iPad walkthrough pass. |

## Minimal owner iPad walkthrough (after CircleCI succeeds)

1. Run optimized `-O` launch (`PF-30`) first; stop immediately on any crash. On a disposable test note, insert a nested page twice, add a photo, file, sketch, and wide table, verify modern Docs shows **no** `Anchored`/`Floating`/`Wrap Text`/`In Front`/`Float Table` controls, reorder media items, rotate, switch Split View panes, undo, save, and reopen.
2. Test `/file`, `/sketch`, `/code`, `/equation`, `/template` (insert `Meeting Notes` twice and verify independent IDs & checkboxes). Convert a link card via `Turn into Text Link` and confirm clipboard contents are untouched. Mark 4 corners on a portrait photo, resize/toggle `Fit`/`Fill`, and inspect PDF export.
3. Add a filtered Collection and grouped board, open View Settings (drag handle reorder + delete confirmation), change a summary while searching (verify saved-filter scope note), move a rich-styled task to a Daily Note, export a scoped selection and a full `.veritas` backup, and restore the backup into an empty offline library verifying private marker exclusion and all media/sketch/markup bytes.

## Regression IDs

`PF-30`, `DA-01`, `KA-01`, `ST-01`, `BK-01`, `IT-07`, `BM-03`, `DT-01`, `DI-02`, `DS-15`, `DS-16`, `IX-08`, `CL-23`, `TK-07`, `AC-13`, `WD-01`

## Rollback

Each `8O.1`–`8O.7` milestone is an independent commit and can be reverted individually on `codex/craft-tables`. All model additions (`markupCanvasWidth`, `markupCanvasHeight`) are optional `decodeIfPresent` fields with zero destructive migration.
