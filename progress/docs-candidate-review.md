# Docs candidate review · Q05.1

## Current execution authority

After 9c49c67 the owner approved parallel independent work, scoped commits and pushes to codex/craft-tables, a fresh storage baseline and R8 once the prerequisites pass. Aim for a working candidate in 48 hours and continue through acceptance. Use GitHub standard macOS on this public branch to conserve CircleCI. Check [handover](handover.md) for new evidence. No release approval is implied.

## Decision at Q05.1

Hold for implementation and verification. All 37 work orders have been reached across nine phases. A, B, C, D, E and G have a first implementation pass for every order. F and S have partial or gated work. Q remains open. No phase has final device acceptance. No release, R8 or publication authorized in this run.

The integrated source on codex/craft-tables is 28a4853b659ee20e57070a978a2ab0eda5a808be, parent 613731f1f3e93200683abcec510ec6af07a12947. The following reporting commit changes records only. Use the exact checkout SHA for subsequent builds and evidence. The earlier 9d71ffeec5e871fbb64e4bb713c58ddc7b59140d is the comparison baseline. No fully device-verified good build is established here. The local upstream tracking ref was 076abdc. No remote verification or new CI run.

## Evidence on Windows

- At the source SHA, 337 commits after the baseline each touched the handover. The diff spans 161 files. The InkEngine and InkEngineMath directories are unchanged. Shared host and audio behavior **did** change. Check WD-03, IN-11 and AC-17 in both modes. Recording offsets are limited to the owner, playback uses a document and URL, and cancelled highlighting no longer dispatches a later task.
- D:/Softwares/Python/python.exe -B Regression/check.py passed 377 tests. With REGRESSION_BASE set to the full baseline, the same command with --ci passed locally. git diff --check 9d71ffe HEAD passed. Local grammar inspection covered 173 Swift files. Neither grammar nor method inventory is a build.
- The --full run stopped at missing Swift. The 344 package and 762 hosted test methods were inventoried only. Run the package, standalone table suite, XcodeGen, simulator Debug and Release and unsigned device build per [execution guide](../Regression/README.md) on macOS. Inspect discovery, skips and failures independently.
- All 595 [permanent cases](regression-tests.md) need integrated verification. The private register retains the exact procedures, assigned follow-up and blockers. The 176 comparisons comprise 155 unverified and 21 excluded (148, 149 and 158–176). The four P1 cases separately track the three reported defects and the working sweep. The 59 recording identities and selected frames cannot establish exact motion.
- Two private ST profile sheets have 1,500 empty rows each, generated with Regression/docs_profiles.py and --template 5. The combined --unassigned check rejects blank data as expected. No latency, ink, memory or cold-save measurement is available.

## Remaining work in dependency order

1. **Apple verification.** Build the exact integration revision. Preserve the first failed command, configuration and diagnostics. Repeat the full suite after any repair. Run a physical optimized build for crash, input and persistence checks. No packaging until the required automated gates pass.
2. **Interaction and visual review.** Start with BM-03, BM-04, BM-12 and BM-18. Test both swipe signs, deselection, finger tracking, reverse, cancel, multi-row bounds and next input. Compare page flow, printed boundaries, first nested edit, Collection insertion, board/audio return, table actions, drag and keyboard paths. Record all 176 dispositions privately. Gallery endpoints remain provisional. Review all 13 languages on-device for the 59 translated labels and complete remaining English screens. Test VoiceOver, pointer, RTL fallback, large text and reduced motion.
3. **Storage and planning.** Follow the [writer matrix](docs-storage-compatibility.md) with disposable pre-change copies. Prove old writer, corrupt manifest, duplicate owner, archive, Files backup, restore, asset retention and interruption before live Inbox activation. Existing task capture requires an explicit owner. New rich task ownership, recurrence, cancellation, dated history, standalone reminders and durable pins remain unresolved. Verify day return and scheduling across time zones without creating a note implicitly.
4. **Extensions.** Session-only Collection widths/order and cross-Collection reciprocal writes remain limited. Check restricted block moves and source-only undo. Diagram rendering remains isolated. Inline math retains source fallbacks. TextBundle, migration and history work stops at review or rehearsal. Validate Word, Markdown, Collection ZIP and print output in independent readers including omitted content. Preserve the [seven service gates](docs-service-decisions.md).
5. **Handwriting and recovery.** Test each of Pages and Infinite Canvas alone, next to Docs on either side, private boards, PDF and Reading, both orientations. Compare untouched bytes, appearance, eraser, lasso, stop, scrub, focus, undo, reopen, archive restore and stale callbacks. Repeat P8–P10 with 20,000 paragraphs, 5,000 tasks and the 5k, 10k and 50k Collection variants. Reject any missing or revived stroke, wrong-owner mutation, silent fallback or data loss.

## Transfer and rollback

See the [order register](docs-implementation.md) and [handover](handover.md). Each order has its own fallback and commit history in the private plan. Recover only the offending change after checking its dependencies. Preserve compatible readers, data and prior protections. For Q04 isolate clock cancellation, playback ownership and capture metadata in reverse dependency order. For Q03 keep the evidence validator separate from translation rollback. Removing this report alone has no product effect. Keep all device traces and real libraries outside Git.
