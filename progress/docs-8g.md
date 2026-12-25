# Veritas Docs · restart here after 8F

**Planning checkpoint 8G.** [8H.1 workflows and trace guide](docs-8h1.md) are now available. [8H.2](docs-8h2.md) addresses the reported simulator shortcut failure. Apple rerun and device confirmation remain open. [8I.1 command routing and open cases](docs-8i1.md) follow the build 273 repair. Branch `codex/craft-tables`, reviewed base `260741aa74c8808d45461e37b1cb288a52dfcdd4` (reviewed alongside build 270 device evidence). Check Git before resuming. Preserve newer work and the separate WIP checkpoint. The lettered slices are proposals. Phase 9 remains on hold.

| Need | Open |
|---|---|
| Identify the recorded behavior, timestamp and proof to collect | [Recording index](docs-8g-recordings.md) |
| Find a unit, dependencies, source files and exit criteria | [Implementation queue](docs-8g-work.md) |
| Check existing verification and incidents | [Handover](handover.md) · [8F findings](docs-8f.md) · [Known issues](known-issues.md) |
| Run tests and record evidence | [Permanent cases](regression-tests.md) · [Execution guide](../Regression/README.md) |

## Product boundary

The user wants Craft’s **working interactions** for Docs, including where controls appear, what stays selected, where typing resumes and how an action survives reopening. A menu label, successful compilation or a static mockup cannot establish that. Use the recordings as behavior references. Build with native controls and original Veritas assets. Use the user's explicit exceptions below even where a recording differs.

Only the receiving `.textDocument` pane may opt into new behavior. Keep Pages and Single Page canvas notes, Infinite Canvas, PDF reading, ink, PencilKit, canvas tables, mind maps, Library, global search and standalone Collection screens functioning as before. **Pages print layout inside a Doc is in scope.** An external board, Library or calendar visible in a recording establishes entry and return behavior for Docs only. Preserve existing shared data semantics when a user intentionally edits a linked record. Never change another mode’s defaults or intercept its gestures. No new network dependency, account, entitlements, background sync or unrequested AI service. No credentials or private recordings in the repository.

## What must change first

The earlier [acceptance report](docs-8f.md) measured mounts, isolated calculations and synthetic transformations. Physical use showed failures during a real edit. Reopen the relevant cases for the next candidate. Do not erase their previous results.

| Earlier evidence · recording suffix and elapsed time | What it establishes | First test to write |
|---|---|---|
| 6195 at 0:10–0:13 and 0:21–0:23 paired with 6267 at 0:06–0:37 | Veritas leaves `/page` after entering a title twice. Craft creates a page inline, adds a navigation entry and shows the child preview on return. | DI-06, BL-07, BM-06. Run both attempts through the keyboard, picker, live body and persisted copy. |
| 6896 at 0:20–0:22 and 7040 at 0:22–0:24 | Toggle and Code return to literal prefixes with a missing-paragraph toast. 7849 at 0:59–1:10 previews math but no visible equation follows. | DI-03, DI-06, AC-01, AC-03. Trace each boundary before deciding whether content was lost, overwritten or hidden. |
| 6476 at 0:08–0:14, 6329 at 0:12–0:17 and 0:44–0:47, 6522 at 0:02–0:17 | A visible table can coexist with the leftover slash query. The separate organizer interrupts reordering. Craft gives a drop line, moves the table between paragraphs and closes the gap on deletion. | DI-04, BM-03–05, DT-01 and DT-07. Check insertion above and below real words, then drag, delete and undo. |
| 6613 at 0:18–0:54 and 6737 at 0:15–0:32 | Preset grids, cell menu, selection modes, contextual submenus, expansion and horizontal movement. | DT-01–03 and TB-14–17. Inspect compact and overflowing grids. |
| 7169 at 1:09–1:28 and 7421 at 0:21, 0:34, 1:12–1:14 and 2:42 | Veritas produced `=SUM(A1A1:C1)` and then 44 after correction. Craft used the real grid and completed a trailing bracket. The annotation values the speed of Veritas and the cleaner Craft approach on large tables. | DT-04, TB-05–09. Reproduce the malformed draft, test reference replacement, then profile the same large grid. |
| 7936 at 0:04–0:07, 0:13–0:17 and 0:41 | Gallery stops at an empty saved-view picker in Veritas. Craft can create from zero and add fields including block link, email and phone. | DI-05, CL-16–18 and CL-62–71. Empty store, existing store, failed write and recovery. |

PF-30 remains open for physical launch verification. Earlier diagnostics associate two signal 11 recoveries with build 261. The later 270 session entered Docs and logged editor redraw warnings. Neither the cause of those crashes nor a causal connection between redraws and insertion has been proven. Use a private copy, retain symbolicated reports privately and keep startup and interaction investigations separate.

## Six binding interaction requirements

1. **Double-tap a gap.** Hit-test the visible space between two adjacent block frames in the active pane. Put an empty writing block at that exact boundary and focus it. One gesture gives one insertion, one undo. Preserve native word selection inside text. Ignore hits on links, grips, table dividers, hidden descendants and padding outside the Doc. Test wrapped lines, zoom, keyboard inset, RTL, empty neighbors and a page break. In Reading there is no insertion.
2. **Text selection across blocks.** Drag either native handle across the end of one paragraph into the next and back, in both directions. Extend with Shift and auto-scroll through the viewport edge. Copy, cut, format, replace, delete and undo across styled runs, emoji, composed text, empty paragraphs and links. Preserve the selected characters and surviving block IDs. Do not silently delete an anchored object or invisible folded text. Test text selection in Reading with all mutations disabled. [Craft’s setting](https://support.craft.do/en/write-and-edit/blocks-and-pages) is optional there. Veritas must make this available by default.
3. **New Cell Block.** Include this exact action in the bottom selected-block menu. Insert an empty sibling below the selected block and present the type menu immediately. This is a document block. Use the shared block-type chooser. Do not automatically insert a table. Selecting a type fills the same slot once. Keep focus in this pane. For a selected parent, place after its subtree. **Dismissal leaves the empty text block in place and focuses it** per owner confirmation. This is distinct from cancelling a typed slash query. Confirm placement for multiple selected blocks before enabling that additional route.
4. **Table touch modes.** Show distinct Select Range and Select Cells controls in the table selection UI and formula picker. A rectangle has inclusive endpoints. Independent taps toggle exact membership. Never silently fill the gaps. A formula argument uses `A1:C1` for the first and `A1,B1,D1,V1` for the second in an aggregate. The [existing parser](../Packages/VeritasKit/Sources/DocumentModel/TableFormula.swift) accepts both inside a function. Keep single-cell editing, hardware shortcuts and pointer input.
5. **Excel-style coordinates.** Display A, B, … Z, AA, AB across the top and 1, 2, … down the side in the Docs grid. Separate address chrome from authored header data. Keep labels aligned through scrolled columns and resized rows. Use them as accessible selection targets. They never shift stored references, alter header calculations or appear in output as data.
6. **Page in an ordinary table cell.** The owner confirmed that Copy and Paste create an **independent page**. Offer a separate **Link to Page** action for intentional sharing. Changes to one copy must leave the other untouched. This differs from opening the same Collection record in multiple views.

## Work order and dependencies

Jump to [H1](docs-8g-work.md#h1) · [H2](docs-8g-work.md#h2) · [I1](docs-8g-work.md#i1) · [I2](docs-8g-work.md#i2) · [I3](docs-8g-work.md#i3) · [J1](docs-8g-work.md#j1) · [J2](docs-8g-work.md#j2) · [K1](docs-8g-work.md#k1) · [K2](docs-8g-work.md#k2) · [K3](docs-8g-work.md#k3) · [K4](docs-8g-work.md#k4) · [L1](docs-8g-work.md#l1) · [L2](docs-8g-work.md#l2) · [L3](docs-8g-work.md#l3) · [M1](docs-8g-work.md#m1) · [M2](docs-8g-work.md#m2) · [M3](docs-8g-work.md#m3) · [M4](docs-8g-work.md#m4) · [M5](docs-8g-work.md#m5) · [M6](docs-8g-work.md#m6) · [M7](docs-8g-work.md#m7) · [N1](docs-8g-work.md#n1)

These are suggested labels for recovery work within Docs. All implementation units remain open. [The queue](docs-8g-work.md) gives the code entry points, cases, fixtures and completion criteria. [The recording index](docs-8g-recordings.md) links each clip to the units in the last column.

| Order | Work and first proof | Input | Lead |
|---|---|---|---|
| 1 | H1 → H2. Reproduce and repair a lost or partial insertion. Compare V30 with earlier 6195. | Current baseline, no new UI | Editor integration and tests |
| 2 | I1. Unify slash, + and block commands. Validate V01, V21, V30 and V39 with actual results. | H2 | Command routing |
| 3 | J2 basic child entry and L1 creation from zero. Prioritize working Page and Collection before expanding menus. | H2 and I1 | Editor and local store |
| 4 | I2 → I3 → J1 → J2 full parity. Text handles, gap, type chooser, contextual bars, drag, pages, cards and toggles. | H2 and I1 | UIKit selection and block model |
| 5 | K1 → K2 and K3 → K4. Real grid, touch selection, coordinates, formula and style popovers, child pages in cells. | J1, then J2 for K4 | Table model and Docs host |
| 6 | L2 → L3. Record pages, fields, filters, summaries, Gallery and board. | L1 and J2 | Collections |
| 7 | M1–M6. Page appearance, inspector, daily tasks, attachments, exports, source blocks, drawing and templates. Move independent fixes earlier when their dependencies pass. M7 lists scope decisions. | See individual units | Docs presentation and content owners |
| 8 | N1. Repeat integrated journeys on hardware and compare all affected modes. | Every included unit | QA and reviewer |

### What the annotations change

- V15 and V17 show a page in a cell. V22 explicitly identifies a **whole Collection row** as a page. New Cell Block is a third, separate document insertion behavior.
- V37 demonstrates writing over an image. V39 identifies **Callout** as the shaded **Block** style. V40 asks for the native Veritas whiteboard. V41 corrects the drawing comparison to a single Pages-style page. Keep those three drawing contexts distinct.
- V49 calls attention to dated-note navigation. V48 includes an embedded tutorial on another platform. Use it to understand task relationships, not as evidence of iPad touch targets.
- The earlier formula comparison asks to preserve speed while simplifying the picker. Measure both. A PDF opened in V12 contains unrelated handwritten review material. It is sample content and does not expand the task to canvas changes.

### Questions to resolve only when their unit is reached

- **I2 and J1** · The owner specified a single selected block. Multiple parents, nonadjacent selection and permanent side-by-side layout after a vertical drop need separate proof. Test a persistent example before defining new layout storage.
- **K4** · Ordinary cell pages need an agreed calculation and plain export rule. Copy and link semantics are confirmed. Do not choose a numeric coercion by guesswork.
- **L2** · Confirm whether richer record data can survive all current readers without changing behavior outside Docs. Defer incompatible writes for an explicit scope decision.
- **M5–M7** · A locked preview establishes an entry point only. For exact output or a feature behind a paywall, obtain a reference result or explicit specification before promising parity. Do not add accounts or copy unrelated product limitations.

The optional research backlog on charts, conditional formatting, merged cells, cross-table formulas, scientific functions and freehand ink inside cells remains separate. A drawing or a page inside a table does not demonstrate editable ink within an ordinary cell.

## How to resume and hand off

1. Read [the engineering guide](../AGENTS.md), its five briefs, latest handover, case definitions and [execution guide](../Regression/README.md). Check `git status -sb`, `git log -1 --oneline` and upstream. Look for a newer unit record before using this index. Start at the earliest unmet prerequisite. Do not reset a different checkout.
2. Claim a small unit in [team activity](team-activity.md) with owner, dependencies, touched symbols, case IDs, fixture, baseline and rollback. Reserve one editor integration owner at a time. Separate model or test work can proceed on a frozen interface. Keep incomplete work labelled and leave a reproducible checkpoint before switching people.
3. Write the failing test and record the first mismatch. For replacements list every current capability, its new route, fallback and proof before removing anything. Keep the last working path reachable while proving its successor. One operation, one authoritative state, one visible control for the same job. Keep Classic, accessibility and existing hardware paths.
4. Close one independently reversible change at a time. Update tests, affected briefs and [handover](handover.md). Follow branch policy, inspect the diff, commit only the finished slice, push to the assigned branch and compare full local and remote revisions. Attach CI links and exact build to the unit. Never mark a physical check passed based on CI. If blocked, name the failing step and the next independent unit.
5. Resume by the record below. Use **open → claimed → reproduced → implemented → automated → device verified**. Mark **blocked** with reason at any step. For design-only decisions record **awaiting owner** separately. Automation and device status stay distinct.

```text
Unit / owner / status / date / dependency revisions
Branch / full base / local HEAD / remote SHA / build / CI evidence
Recording IDs + time / explicit exception / prior case IDs / new case IDs
Fixture / exact input / expected visual and persisted result / observed difference
Changed paths + symbols / decisions / failed approaches / current blockers
Commands + actual counts / device + OS + orientation + pane / private evidence locator
Rollback + preserved data / unresolved decision / exact next action and failing test
```

## Release and rollback

For each code slice run the portable catalogue, package and applicable focused suites, full hosted Debug and optimized simulator suites, then applicable hardware cases. Use `python3 Regression/check.py --full` with Xcode and XcodeGen on macOS, plus the [guide](../Regression/README.md) for the Release and named-result requirements. Use `python3 Regression/table_tests.py` and its `-c release` variant for table or Collection dependencies on supported hosts. A Windows documentation check alone establishes no interaction result. Full catalogue review is required for replacements and release.

If a new path fails, preserve a redacted fixture, revert the isolated change through a reviewed follow-up commit or route the **Docs** presenter back to its last working implementation. Preserve the PF-30 type boundaries and other independent fixes. Keep readers for any newly written data. Do not revert a schema blindly, purge shared records, reset a branch or restore a stale backup over current work. Exercise both directions of native restore on copies before any writer rollout. Phase 9 remains separate.
