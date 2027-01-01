# Veritas decisions

## CircleCI CL-119 TB-18 IX-16 · 2027-01-01

Include the current integration branch in the same Release package and isolated table checks as the explicit craft-tables job. Keep triggers, other branches, tests and failure propagation unchanged.

## Build 362 IX-16 CL-120

Revealing a live child unfolds its ancestors in the active route. The outline retains its own fold memory until the underlying ID disappears. A record dismissal must match both the presenter and record before consuming focus. Page changes already clear focus explicitly in leave. Do not use a mismatched callback to simulate a page change.

## Build 358 CL-119 · 2027-01-01

CL-119 reset clears manual positions and preserves grouping. Compare each reset view to its own pre-edit order and check the raw records separately. A full backup includes the independent control Collection. Verify both restores and zero failures or skipped files.

## Docs CL-119 CL-120 AC-21 DS-27 · 2027-01-01

CL-119 supersedes per-view record order in CL-114 and CL-117. Retain independent widths, group ordering, unrelated memberships and the saved schema. Reject a move or reset if either current or proposed connected views sort or filter. Keep drops local to a group and revision. Preserve the original record save and dismissal path and compact action access. AC-21 uses the existing undo path and explicit removal. Normalize a lone CR before LF so reopening cannot collapse two separators into one.

## Docs DS-26 BM-25 DI-23 WD-18 · 2027-01-01

Use visible geometry for empty board owners. A new leading text row keeps the board ID on the right. Shared text has no explicit RTF intent flag for a color equal to default ink. Preserve distinct authored runs. A nil gradient direction uses the previous diagonal.

CL-118 CL-119. Keep the integrated 52 pt gutter and group sizing. Use a flat backing behind pinned handles only while scrolling. The checkbox task lifetime belongs to the cell so a busy-state redraw cannot cancel its own save. Updated the imported 36 pt source assertion and tested the actual cancellation owner. A records array mutation leaves revision unchanged. G30 now constructs the same ID with a different revision to test rejection. Shared manual record order is requested across views. Keep group order and widths separate.


## Docs BM-03 BM-04 BM-12 BM-18 BM-19 KA-06 · 2027-01-01

Use a horizontal pull for anchored preview selection in modern Docs. Keep ordinary taps for the underlying controls. Active-row text editing still owns indentation and native selection. Confirm cancellation, scroll priority and selection in each pane on hardware.

## Docs KA-10 DT-02 DT-03 DT-17 · 2027-01-01

Batch 06 keeps all 59 newly added table UI catalog keys strictly in the 13-locale `stringUnit` schema (`extractionState: "manual"`, CRLF, original 166 keys preserved verbatim). Added non-English translations are explicitly labeled as drafts pending native-speaker verification, with clear-vs-delete and row-vs-column distinctions preserved. Two `test_portable.py`-pinned literals (`Select Range` and `Copy Cells` in `DocsTableBar.swift`) stay unchanged in Gemini's branch and are handed to Codex as a paired code + test proposal so unowned `Regression/test_portable.py` is never edited here.

## Docs PF-31 · 2027-01-01

The built application must be iPad only. Set target device family at target scope and check generated metadata. Do not rewrite the signed or packaged plist.

## Docs TK-20 KA-10 · 2026-12-31

Keep `App/Docs.xcstrings` entries strictly in the existing 13-locale `stringUnit` format (no `variations.plural` dicts, preserving `test_q03_docs_catalog_has_all_reference_languages_and_stable_keys`), using positional neutral count labels (`Photos: %1$lld · Collection links: %2$lld`, `Some Docs could not be read (%1$lld).`). Search localized built-in display titles/summaries/categories alongside canonical English descriptor fields while deduplicating by `item.id` and never translating literal personal titles or mutating inserted `document.title`. Checkpoint 03 locks four template-gallery invariants: (1) preview load ownership uses a unique per-attempt UUID alongside `sourceID` so cancelled detached reads cannot interfere with retries; (2) stale source validation exits to a refreshed list for explicit re-selection while stale destinations guide closing/reopening at the intended insertion point without refreshing sources or silently retargeting; (3) any failed Doc read yields neutral `.incomplete(count:)` whenever no matching saved cards are loaded (never definitive absence or total-failure wording); and (4) personal template sorting preserves baseline raw stored-title `localizedStandardCompare` with UUID tie-break strictly on `.orderedSame`, keeping localized `"Untitled"` strictly for display and search. Keep `Blank`/`Example`, native `Back`, single-tap `Cancel`, personal `My Templates` designation toggle, Classic `TextTemplateSheet`, and Daily two-column Expense Tracker preset intact.

## Docs BK-16 BK-11 BK-14 TK-27 ST-07 · 2027-01-01

Use verified file identities for ordinary note access. Count only successful mutations. Treat the links and tags index as derived data. Never seed a fresh library over an incomplete recovery scan.

## Docs DI-16 BK-15 CL-86 DT-25 · 2026-12-31

Build 349 fixture corrections preserve the restricted Assets root, unchanged Collection revisions on no-op saves and full-precision grid geometry. Compare actual path coordinates at native or exact Float storage precision only. Keep the production storage, save and renderer contracts.

## Docs CL-117 CL-105 CL-114 CL-109 ST-07 · 2026-12-31

Collection table rows, header, footer and column widths share one hidden-filtered, manually ordered visible field projection (`projection.result.fields` via `visibleFields`). Positioned rows must not reference the full schema (`projection.item.fields`) or a body-local binding; the scope repair is limited to that projection at line 477. Existing schema 7 layout persistence, sorted-row restrictions and hidden-field behavior stay unchanged.

## Docs TK-29 TK-27 TK-28 TK-08 TK-10 TK-16 TK-17 TK-21 WD-04 BK-14 · 2026-12-31

Use the private owner in Tasks and Home Calendar. Verify identity and publish task moves with the ordinary documents in one journal. Keep hidden IDs out of Library, ordinary navigation and OCR. Protect mounted panes with read-only previews. Reconcile reminders only with verified snapshots. Earlier pushes include 930df2c storage and c83b005 TextKit correction. Stop after this integration and review the exact build before resuming.

## Docs AC-20 DS-19 ST-07 · 2026-12-31

GitHub job 164004791572 on fd488c2 passed package and isolated table gates but stopped in simulator compilation at DocsPageFlow.swift lines 601, 611 and 612. Correct the characterRange argument label and give the attributed string dictionary an explicit type. Keep the reverse glyphRange conversion intact.

## Docs TK-27 IT-03 IT-04 BK-11 BK-14 · 2026-12-31

The task-only owner lives outside ordinary Notes. Publish its versioned manifest entry, independent recovery copy and edited notes in the same checked journal. Validate both native archives and Files mirrors, retain remote-only data and reject divergent histories and hidden-ID collisions.

## Docs TK-28 TK-08 TK-19 WD-04 BK-14 · 2026-12-31

Store a whole-second completion event on the checked block across inline taps and task edits. Clear it on reopening. Keep deadlines separate, and group legacy checked rows under unknown date.

## Docs BM-18 BM-03 BM-04 BM-12 BM-19 DT-07 CL-108 · 2026-12-31

Use actual table viewport, Collection and photo frames while leaving text exclusions alone. Prevent empty anchors from stretching selection across sheets. Continue horizontal pulls into sparse vertical sweeps, reject stale layouts, expand and collapse fast feedback on the persistent stage.

## Docs CL-117 CL-105 CL-114 CL-109 BK-14 · 2026-12-31

Schema 7 stores optional per-view widths and stable row positions by grouping and lane. Save only on release through revision-checked view edits. Keep sorted results authoritative and retain hidden slots. Earlier schemas remain for views without layout metadata.

## Docs integration · DA-01 ST-07 PF-30 · 2026-12-31

Publish on codex/craft-tables after local checks. Use the public repository standard GitHub macOS runner and retain the complete package, table and simulator gates. Reserve CircleCI for explicit run_craft_macos triggers here. The owner accepts dropping development downgrade support when necessary. Preserve existing data and protect current production saves, backup and restore. R8 is authorized after engineering prerequisites pass.

## Docs Q05.1 · ST-07 KA-10 WD-03 · 2026-12-31

Match audio by recording directory for capture and by initiating document and URL for playback. Never infer playback ownership from a shared asset alone. Localize fixed Docs labels in a dedicated table. Keep user content and raw identities unchanged. See the [candidate review](docs-candidate-review.md).

## Docs S05 · OS and provider decisions · 2026-12-31

Preserve local links and the existing offline editor. Keep seven optional integrations off until each has explicit approval and installation proof. Keep 21 excluded comparisons outside the current delivery. See [service decisions](docs-service-decisions.md).

## Docs S04.21 · Word interchange · IT-18

The approved nine-phase plan names offline DOCX writing under S04. This supersedes the older unavailable-format disclosure for this scoped writer only. It uses no additional dependency, import route, persistent model change or service. External viewer verification is still required.

## S03 · Offline formula boundaries · 2026-12-31

Use the existing bounded Swift parser and UIKit renderer for comparison 132, preserving original source and fallback. No third-party dependency, network, stored preview or executable macros. Keep new inline representations and baseline persistence gated by the storage register. Verify [Craft formula behaviors](https://support.craft.do/en/write-and-edit/math-formulas) on iPad.

## S02.1 · Docs query scope · 2026-12-31

Use the [Craft iOS search syntax](https://support.craft.do/en/organize-and-find/search) as the reference for comparison 48. Quick Open searches destinations, paths and aliases. Keep document Find literal by default. Preserve the separate Library and handwriting index. A title hit is insufficient proof of document body search.

## G05.6 · Collection preview delivery · 2026-12-31

Apply CL-86 to explicit Export Note with Previews. Keep the unavailable status visible in Manage Collections and stop file generation if any chosen view is missing. Preserve independent repeated placements with distinct IDs. Require the same active note and saved view revisions at delivery.

## G04.11 · Slash code commands · 2026-12-31

Clip 10 at 8 seconds lists Code and Insert Code Block. Use those names. Retain the R2 exact /code block command first for Return and touch order. Keep /mono, /code snippet and standalone backtick behavior. Add /inline code, /code block and /insert code block aliases.

## G04.4 · Indentation · 2026-12-31

Clip 10 does not establish tab width. Use literal tabs for code indentation and remove one tab or up to four leading spaces for Shift-Tab. Leave Return, paste, marked input, equations and inline code alone.

## G03.2 · Copied private boards · 2026-12-31

Retain remappingCopies and immutable payload reuse for a duplicated Doc. Normalize the live editor draft to the manifest ID at the root Doc entry only. Neither the original asset nor strict Collection payload validation changes. Keep the existing native binding identity check.

## G03.1 · Board insertion · 2026-12-31

Clip 11 at 222–229 seconds. Whiteboard in modern Docs inserts one private board titled Whiteboard. Open it explicitly. Keep the named creation and Library picker on Whiteboard Options and the Classic picker. Preserve R4 parent ownership, source order, native editor and two handwriting modes.

## G02.19 · Attachment appearance · 2026-12-31

Use a per-pane, per-attachment display choice for the open document. V12 supports a row and tile. Wide is adapted from the Web reference. Sizes are provisional pending device comparison. No change to file schemas, export or shared backups.

## G02.1 · Five-photo grouping · 2026-12-31

Comparison 117, Clip 11 at 29 seconds. An eligible modern Docs batch of five uses two then three. For six and above prefer full trios with a final pair, two pairs or pair then trio as needed. Longer arrangements are a Veritas choice. Keep the small-batch similarity rule, existing group IDs, explicit large photos and separate anchors.

## F02.16 task label hierarchy · 2026-12-31

Use the compact V50 title and adjacent context pattern. Show high and low priority inline. Normal remains the default in Details and is spoken by VoiceOver. Keep exact deadline and reminder times in the row. Preserve accessible action targets and allow labels to stack.

## F02.7 task date shortcuts · 2026-12-31

For the Tasks popover use the device calendar week boundary for Next Week, local noon for schedules and the last second of the local day for a date-only deadline. Relative reminders are measured from selection. These are Veritas defaults pending exact comparison. Existing stored instants stay unchanged until edited.

## F02 task editing safety · 2026-12-31

Library Tasks edits use a read-only snapshot of existing unambiguous Docs. Reject pending saves and changed file revisions. Use the existing recoverable note and manifest publication path. No new schema, implicit bootstrap, write through a Collection draft or write to a live pane. The existing publication path invalidates derived link caches, so measure large libraries on target before release.

## F01 Inbox boundary and task reads · 2026-12-31

The approved managed Inbox supersedes the visible Library proposal in the [planning contract](docs-planning-contract.md). Preserve the explicit v1 path until compatibility, restore and ownership tests pass.

## Docs E03.4 · CL-111 BK-14 · 2026-12-31

Nested record workspaces are explicitly marked in memory. The Files library scheduler and sync entry reject them before touching any existing scheduled or queued sync. Only saving into the actual parent library publishes a record tree to its library backup. Keep the original library constructor, schema, archive content and opt-in readable mirror policy.

## Docs E01.2 · CL-104 CL-110 · 2026-12-31

Use the owner midpoint rule for Medium. The available Clip 05, V26 and V42 reference frames do not identify both endpoints under matched conditions. Keep 156 and 272 point minimum widths and 68 and 132 point preview heights provisionally. Medium becomes 214 and 100. Do not report these as measured Craft endpoints. Confirm both sizes and breakpoints before sign-off.

## Docs D01.4 · DT-13 DT-17 · 2026-12-31

Match the requested Craft control order in Clip 14 at 122–142 seconds. This supersedes C01.6’s four-column regular-size expectation. Preserve adaptive two-column and accessibility layouts. Select Range remains in the strip and moves one level into Select Cells in the inspector. Keep direct confirmed Delete Table separate from Clear Cell Contents.

## Docs D01.2 · DT-01 DT-13 DT-20 · 2026-12-31

The approved D01 one-tap editing step supersedes the 8K.1 two-tap rule for modern ordinary Docs cells. A plain tap both selects and starts writing. Finish editing to retain a selected cell and its range handle. The first tap on a formula or page still selects so its actions remain available without opening a separate destination. Keep modifier and range selection, locked tables, Classic and canvas as before.

## Docs B05.7 · BL-14 · 2026-12-31

The existing text, split and photo card values display as Standard, Book and Sticky Note. Preserve the text snippet, split image and text, and leading photo respectively. Keep Emoji, Gallery and the recorded None action. Older cards adopt the updated presentation on read without rewriting the saved style. Revert this presentation change alone to restore the old appearance.

## Docs B04.5 · DI-19 DS-12 · 2026-12-31

Store the three-dot shortcut as a centered editable rich text row. It has no dedicated legacy divider token. Keep all five existing divider choices, clipboard and export markers unchanged. Native attachment interactions for the three-dot ornament remain open pending a compatible representation.

## Docs B04.1 · BM-21 · 2026-12-31

Craft’s [iOS gesture guide](https://support.craft.do/en/introduction/mobile-features/gestures) differentiates caret indentation from selection. Use right to indent and left to outdent pending paired iPad evidence. Protect direct caret positioning and composition.

## Docs B02.1 · BM-03 BM-12 BM-18 KA-08 · 2026-12-30

Further changes are local only. Preserve the actual starting touch when resolving swipe intent. The existing 36 pt threshold and system edges remain unchanged pending paired native evidence.

## Docs A00 · PF-30 KA-06 ST-07 · 2026-12-30

Carry out one issue and one part per change, including cross-phase prerequisites. The first 48 hours are a checkpoint. Preserve four-finger Quick Open, drag-capable panels, three Gallery sizes and both handwriting modes. The approved Inbox design supersedes the visible Doc proposal in D03.1. No new writes until F01 and S01 prove ownership and recovery.

## Build 343 · DS-19 DS-18 · 2026-12-29

Return the complete Pages backdrop explicitly after the geometry calculations. Retain the existing single writing surface, modifiers and break animation. A syntax scan alone missed the missing return.

## Build 342 and Collection page tools · CL-109 CL-111 CL-112 CL-113 CL-108 CL-99 CL-101 AC-15 BK-14 DI-07 DS-03 PF-30 IN-01 · 2026-12-29

Schema 6 continues to carry version 1 bodies. New bodies with nested Collections, private boards or audio use version 2. Old body readers reject them. Each record owns a temporary Collection store, including unplaced siblings and revisions. A successful write marks the session dirty even with identical parent text. Save checks the child write marker and record revision. Existing Collection backup and restore carry the complete value. A duplicate has its own namespace. No new standalone notes or global search entries.

Clip 01 associates rich blocks with properties and returns to the row. Clip 05 distinguishes direct Collection creation from adding views. Clip 11 at 03:25–06:12 shows a board between blocks and reopening beyond prior bounds. Use the native private canvas and source jump with a refreshed preview. The 15 clip notes provide no audio reference. Use the existing Veritas recorder, playback and offline transcription. Check access before page capture, stage each take separately, promote to hashed assets, and retain the pending take for retry on import failure.

To roll back, disable the new editor entry points first, keep the version 2 reader and asset checks, and retain pre-change backups. Never overwrite a migrated Collection using an older build.

## Docs interaction follow-up · BM-18 BM-19 DS-19 DS-18 BL-07 CL-99 CL-101 CL-108 CL-109 DT-07 DT-25 CL-104 CL-105 DS-01 DS-16 PF-30 · 2026-12-29

The owner approved C01.3 and C01.4 for shared rich records with handwriting preservation. This supersedes the schema-5-only hold for these paths. Keep [the migration contract](docs-record-body-contract.md), record ownership, older-client rejection, existing Collection history, stale revision checks and plain projections. No changes to handwriting, shared note schema, ink, canvas or global asset cleanup. Use live geometry for breaks and separate horizontal selection from lifting.

## Build 340 device follow-up · PF-30 CL-108 BM-18 DT-07 DS-19 · 2026-12-28

PF-30 applies during keyboard transitions as well as at launch. Use optional value replacement behind SwiftUI state and keep one mounted editor. Resigning the keyboard inside the original gesture call stack can force nested layout. Retain the original insertion ticket and revalidate after unwinding. Preserve modern creation, Classic recovery, and shared data ownership.

Separate swipe entry from ongoing ownership. Keep normal record opening available alongside explicit selection. Table removal requires confirmation and the current unlocked table. Preserve Pageless as continuous editing with a visible manual gap. Pages keeps its print stride. No mode switch on insertion, no format or export changes.

## Build 339 · BL-17 · 2026-12-28

Preserve the line-start slash rule and explicit page activation. In the repeated-page test the first NOW occupies the previously assumed blank line. Use a separate blank paragraph for the next command and test NOW/page as ordinary prose. Keep all history, picker, ownership and persistence assertions and the existing timeout.

## Build 338 · DA-01 · 2026-12-28

Keep one undo baseline until the first recorded edit. Do not require shouldChangeTextIn for earlier text to be recoverable. Deliver synthetic shortcuts to a mounted, focused responder and route Insert keys to its search field. Composition still owns Tab and Return until unmarking.

Correct outdated fixture expectations. Pages projects table frames without persisting sheet coordinates. BL-17 places the caret in the parent continuation after creating a page or card. Open the child by ID. CL-108 publishes modern starters directly and keeps Classic picker coverage. CL-110 uses 56 pt for empty state and 36 pt for a row, yielding heights of 202 and 182 pt. IT-14 prints text on a labeled break. Only empty consecutive breaks coalesce in the two-page fixture. Retain the labeled case and require all three pages.

## Build 337 · DT-22 · 2026-12-28

Keep spreadsheetFormula writable only within DocumentModel. Use the public isFormula reset when attaching a page. Test that the cached formula is gone before encoding and stays gone after reopening.

## Build 336 · CL-109 · 2026-12-28

Keep selection-only checks with their request setup. Verify saved scroll ownership and the resulting state separately. A grammar check cannot prove Swift declaration order.

## Build 335 · AC-15 · 2026-12-28

Use the thumbnail type that declares the overview renderer. Preserve the distinction between incomplete and empty boards when saving previews.

## Build 334 · BM-19 · 2026-12-28

Keep tracker writes on the main actor. Preserve immediate gesture cleanup. Never capture the dying surface or unconditionally clear the shared flag in a queued callback.

## Build 333 · IT-12 · 2026-12-28

Keep the stricter binary check local to Docs Markdown. Retain explicit byte order marks as encoding evidence and verify decoded NULs separately. Never trim fenced code wholesale.

## Phase 11 · IX-26 CL-109 AC-16 PF-30 · 2026-12-28

A01–A14 integration. Preserve unique parent and pane ownership across import, recovery, private search and Collection return. Write a retry signature before separate typed and handwriting transactions. Only the explicit return scrolls to a saved occurrence. Resume code styling after composition even when selection does not move. Keep U+2028 in one heading block. Preserve visible retry for incomplete previews and cancellation of staged Markdown.

## Phase 10 · BK-14 BK-15 · 2026-12-28

A01 through A06, A13 and A14. Use the same private graph validation for direct portable export and scoped recovery. Raw JSON interchange retains its prior behavior. Restrict successful cleanup to app-owned input. Finish only the exact provider marker for the current transaction.

## Phase 9 · IT-12 AC-16 PF-30 · 2026-12-28

Bound Markdown staging and keep code line maps during composition. A11 A12. The parser reuses delimiter searches, polls cancellation, limits raw rows and rejects more than 131,072 lines, 20,000 blocks or 65,536 inline runs before review. The original 8 MiB and 20,000 cell limits remain. Staging yields to input, rechecks ownership and propagates serialization errors. Code line maps remain visible during composition, tokens resume on unmark and active-line paint uses visible fragments.

## Phase 7 · AC-15 BM-20 · 2026-12-28

Reject incomplete private previews and support retry. A10, A07 and A13. Resolve legacy board assets through the owner. Validate nested inventory and render current image bytes. Propagate incomplete photo or PDF rendering to the card. Preserve labeled prior previews and intentional empty state. Retry on demand. Standalone thumbnails keep their cache.

## Phase 6 · CL-109 · 2026-12-28

Consume Collection selection through the owning return request. A08. Remove the persistent placement-only selection input. Clear the parent draft on close and use a scoped, claim-once selection for Add and Duplicate. Clear stale selection, origin and scroll targets on a view switch. Keep the current search and grouping for new records.

## Phase 4 · IX-26 AC-15 · 2026-12-28

Track live private board membership and retry incomplete indexing. A07 and A09. Index only uniquely reachable board placements. Version both refresh paths against active IDs, searchable metadata, revisions and payload names. Incomplete payload, render or Vision work stays retryable. Check soft-break Outline ownership with search navigation. No standalone schema change.

## Phase 2 · BM-06 IX-26 · 2026-12-28

Use persisted paragraph ranges for soft-break headings. A09. Return, Outline and snapshot use one TextBlockIndex range, excluding paragraph terminators. Preserve soft breaks, saved IDs and list commands.

## Phase 1 · BK-11 BK-13 BK-14 BK-15 · 2026-12-28

Protect pending edits, import and shared backup recovery. A01–A06, A13 and A14. Failed writes retain pending edits. Compare actual note and catalog digests at publication. Block launch and further writes after failed rollback. Publish picker and Open In imports before cleanup and indexing. Validate board closure, listed assets and stickers. Include new stickers in the restore journal. Persist provider before-images and require local replay proof. Keep peer inventories and remove only explicitly deleted matching note revisions. Retain shared assets when reachability is uncertain.

## Final re-audit · data and interaction limits

Daily refuses a move before mutation if the source owns attachments. Preserve an empty identified destination paragraph. Print groups photos on a scoped copy only. Markdown file staging accepts up to 8 MiB and 20,000 grid cells including padding and headers across tables. These provisional limits cover the existing large grid fixture and need measurement. Code retains the existing 65,536-unit token limit. Install visible attributes in slices of up to 4,096 UTF-16 units. Profile the worker and UI separately. No new file format or persisted settings.

## Final review · recovery boundaries

Keep existing archive schemas and apply a local rollback journal to note and manifest publication. Collection imports retain independent conflict and failure reports after that publication. Require verified local digests for raw notes and preserve legitimate copy identities. Keep standalone search separate from private-board routing.

## Phase 11 · Audit follow-up boundaries

Use the original schema and preserve previous readers. Shared restore and parent-scoped private-board search were separately approved for the audited defects. Calendar recovery uses Test 25. Keep the existing finite sheet until native parity and recovery are demonstrated. Hold rich record storage, Inbox, recurrence, description, completion log, new permissions and Mermaid. A source classification or a synthetic profile cannot pass a device gate.

## D03.3 · TK-23 scheduled recovery

Owner Test 25 supersedes shared badge inclusion for the dated Completed list. Only scheduled tasks appear on that day. Retain badges, open matching and all-completed recovery. A completion timestamp and history remain proposals.

## Docs audit remediation · 2026-12-28

The owner approved scoped archive version checks, missing-asset handling, failed installs and nested reference repairs across shared restore, plus exact private-board search destinations without changing standalone search or storage schemas. Preserve legacy raw reads. Record migration, new planning data and diagram rendering remain held. Local phase commits only.

## Docs Phase 11 · 2026-12-28

For KA-01, the receiver must still own input when the hardware action arrives. Keep the existing Reading, composition, slash and history guards and touch paths. Compare matched device traces by event and fixture. A missing run or a stale result blocks that conclusion. Preserve explicit page opening, direct Collection defaults, plain record storage, existing task ownership and offline rendering. No migration or installer changes here.

## Docs Phase 10 · 2026-12-28

An export shortcut selects a format in the review sheet. It cannot widen a selection. Hidden titles use neutral output names. Reload the saved projection before delivery even when a notification has not arrived. A revision change requires review again, even if displayed values match. Preserve saved filters, default-off consent, 20 records, eight fields and 160 characters per value. Keep Complete Collection independent.

Keep the original committed metadata for backups, including legacy notes without a block array. Compare the editor's persisted divider representation. Require explicit consent for all owned files, including private boards. Related notes, independent boards and Collections remain references. A share handoff gives no evidence about the destination. Keep global restore, backup settings and archive format unchanged. No new release policy.

## Docs Phase 09 · 2026-12-28

Keep `TextBlockContent.Language` at its exact original 6 cases (`Plain text`, `Swift`, `Python`, `JavaScript`, `JSON`, `SQL`) so older decoders never fail on newer code blocks; store the full 37 `Code-menu.csv` languages and 19 themes via optional backwards-compatible `TextBlock.codeLanguageID` / `codeThemeID` (nil for core 6 / `Auto`, untouched verbatim for unknown future IDs) and keep source language, syntax theme, and document block color strictly independent. Sanitize Markdown code fences (`TextBlockContent.codeMarkdown(fence:source:)`) with dynamic backtick lengths. Keep Mermaid / diagram engine and inline math renderer unenabled pending separate licensing/security/offline design approval per [docs-mermaid-and-code-contract.md](docs-mermaid-and-code-contract.md). Implement Markdown import strictly via pure-Foundation `MarkdownImporter` and an isolated modern Docs `"Import Markdown…"` entry (`DocsMarkdownImportBridge`) that never fetches remote URLs, never reads local relative paths, and never modifies protected `LibraryRootView` / `UniversalFileImportPicker` or existing `TextAndEbookImportManager` formats.

## Docs Phase 08 · 2026-12-28

Resolve and validate task destinations in `DocsCalendarView` before any template lookup (`DocsTaskDestinationResolver`); keep `.newDaily` strictly opt-in so adding a task on an empty day schedules into an existing non-daily Doc without creating a Daily Note or loading a template. Keep `DocsPlannedTask.ordered`, `DocsPlannedTask.completed`, and `TextTaskList` `View Completed Tasks (N)` driven by shared inclusion rules so counts and rows never diverge, and surface completed tasks explicitly in Inspector (`Open`/`Completed`), Calendar (day + all), Daily card, Library Tasks, and the transient guarded `"Completed · <title> · View completed · Undo"` banner (matching `Owner-decisions.md` Test 25 / `Clip-02` `736s`). Refuse silent fallback from a stale removed page in `DocsQuickEntry` to root. Keep Inbox storage, task descriptions, recurrence series, and dated completion history log disabled as proposals in [docs-planning-contract.md](docs-planning-contract.md) until separately approved; preserve `TextTaskAlerts` opt-in authorization, `activeIDs` guard, 48-slot bound, Classic `TextTaskSheet`, and `GAP-10` Library Home Quick Actions untouched.

## Docs Phase 07 · 2026-12-28

Keep `PhotoLibraryPickerView`'s default `selectionLimit = 4, ordered = false` for non-Docs callers while enabling `selectionLimit = 0, ordered = true` with `maxConcurrentLoads = 2` and explicit partial-error recovery strictly inside Docs (`DocsOrderedPhotoPickerStep`). Preserve existing 2-photo `DocsPhotoRows.pairBatch` and geometry while allowing explicit 3-photo aspect-proportioned rows capped within column width (separating 1 leaves 2 paired). Keep `DocsFileAttachment.assetFilename` immutable on disk; display rename edits `displayName` only while preserving the extension. Route private Doc whiteboards through one native Veritas toolbar surface and one existing Back chevron (removing redundant `"Return to Text"` overlays while preserving standalone whiteboard behavior). Keep `DocsSketchSheet` `.pkdrawing` compatibility unchanged. Store optional derived `DocsPrivateBoard.searchableText` (default `nil`, backwards-compatible `decodeIfPresent`) strictly for parent-scoped search — never emit it in ordinary exports, never write private boards to `Notes/`/`manifest.json`, and never index private boards as standalone FTS5 notes. Keep `previewFilename` intact on render failure and clear it only when the board has genuinely zero visible content.

## Docs Phase 06 · 2026-12-28

Route modern Docs `/collection`, `/gallery`, and `/kanban` directly through `DocsCollectionPlacement.createDirect` (skipping the configuration sheet with keyboard dismissed, per Clip-05 and owner direct-create decision), while routing pending/damaged receipts to `DocsCollectionStart` recovery, preserving Classic's setup sheet, and keeping `Link Existing Collection…` + pending recovery inside `CollectionPlacementSheet.manager`. Updated `CL-96` accordingly while retaining counts, Undo/Redo, and field naming in setup/Configure. Keep `CollectionModel.currentSchemaVersion = 5` and rich nested record-body writes disabled until separate approval satisfies [docs-record-body-contract.md](docs-record-body-contract.md); never downgrade rich records to plain `pageText`. Catch post-save view-switch failures in `commit` so sheets dismiss rather than duplicating saved views. Pin `DocsCollectionTable`'s left gutter via one outer horizontal-scroll preference read to keep zero vertical and zero horizontal drift without iOS 18-only APIs.

## Docs Phase 05 · 2026-12-28

Keep `DocsCellSlashCommand.allCases` at its exact 13 stable codes (`C01–C13`) and `DocsCellSlashState.filtered` unchanged so existing assertions remain intact; expose cell `Page` creation through `DocsCellSlashEntry` / `filteredEntries` / `acceptsPage` routed to explicit-open `createCellPage` (leaving the originating cell selected until tapped, per `DT-20` / `N03.1`). Reuse `DocsStyleScope.clamp` to make `DocsFormulaBar` draggable over the active pane without document reflow. Preserve `docsColumnIDs` and `docsColumnSummaries` inside `VeritasTableObject.applyGrid(from:)` so `DocsTableBar` summary footer edits persist. Keep `docsCode` cleared whenever a font face or `"Default Font"` is chosen in `DocsTableFormat` so checkmarks and rendered typefaces agree across Back navigation. Zero schema migrations.

## Docs Phase 04 · 2026-12-28

Enforce the owner's explicit-open decision on both page creation flows: inline `/page` and `/card` run `continuation(after:)` and stay in the parent document, and `createCellPage` keeps focus on the originating table cell until explicitly tapped (`DT-20`, `BL-13`). Updated `testThreeNestedPagesUseLiveChildAndDistinctIDs` and `testPageTwiceWithChildTypingAndReopen` explicitly to match. Keep `pinnedJump` active across sidebar close, rotation, and Reading width reflow while clearing it immediately on user scroll, edit, explicit Back, or document swap (rejecting Craft's `12-A`/`12-B` return-to-top defect). Key outline and heading jumps by committed block ID with active-route highlighting, preserve exact duplicate match ranges on jump, and share `DocsPageEntryRoute` across child/card/cell/record surfaces with no schema changes. Keep `DocsPageDraft.resetToOriginal()` preserving legacy `.tight` spacing when `original == nil`.

## Docs Phase 03 · 2026-12-28

Allow blank inline toggle creation with a non-persisted `"Empty Toggle"` placeholder while keeping `.page`, `.card`, `.group` and classic `.toggle` non-empty validation intact. Keep `TextBlockPlan.ungroup` unchanged and compose double-toggle-off blank placeholder removal inside `TextDocumentEditorView.convertParagraph` in one Undo step. Keep nested descendant fold states intact (`Apple` stays closed when `Fruits` reopens) and keep unrelated carets/focus (`Tomato`) untouched. Keep moving `.inside` a `.page` tile or folded `.section` closed (`revealFocus: false, focusOverride: targetID`) per owner explicit-open preference. Share one selection state between continuous swipe-to-sweep and hold, preserve all R3 gesture guards, gate vertical photo-beside pairing strictly to single unlocked ungrouped anchored images, and swallow `TextBlockError.invalidDestination` no-op drops silently.

## Docs Phase 02 · 2026-12-28

Keep sheet projection out of the document. Only explicit breaks enter history. Keep current focus, visible selection and user pans ahead of stale reveals. Preserve explicit ink, links and highlight runs by default. Bind the movable style panel to its captured pane and range.

**[Docs Phase 01](handover.md) · 2026-12-28.** Only an accepted ticket can publish a file. Check focus again after dismissal. Restore the mounted history snapshot before advancing its timeline. Keep both toolbar positions and require fresh consent after a saved view change. The full archive remains separate from scoped output.

[R7.11](docs-r7.11.md) finishes the eleven-phase R7 Docs audit/repair sequence locally, gates the sole unguarded Docs `withAnimation` call in `DocsDailyTasksCard` on `accessibilityReduceMotion`, adds no extensions/entitlements/windows, leaves 5k/10k/50k live profiles honestly unverified on Windows, and stops without starting R8 or S phases.

[R7.10](docs-r7.10.md) strictly enforces owner hold #1 (no new export-integrity release policy, recovery pipeline, archive redesign, or shared backup changes), discloses `20 records, 8 fields, and 160 characters per value` in `DocsExportSheet` (`R7.10-C`), verifies scope isolation, Letter/A4, R6 breaks, TextBundle staging, and private-board label policy (`R7.10-A/B/D` sound in source), and retains all four owner holds.

[R7.9](docs-r7.9.md) keeps the active 6 code languages and bounded offline TeX subset (Mermaid, inline math, extra engines deferred), reuses `TextBlockContent.code`/`equation` `.markdown` in `DocsExportPayload` (`R7.9-C`), resets stale `copied` state in `DocsCodeEditorSheet` (`R7.9-A`), leaves PDF fallback formatting to `R7.10`, and retains all four owner holds.

[R7.8](docs-r7.8.md) keeps `TextTaskAlerts.activeIDs` intact (preventing deleted notes from re-queueing reminders), keeps H23–24 external routes / Inbox persistence / recurrence / new permissions outside R7.8, fixes stale `QuickEntry` page-load errors, deterministic same-title Calendar task ordering (`DocsPlannedTask.ordered`), and empty task-title saves in `DocsTaskDetailsSheet` (`R7.8-A/B/D`), and retains all four owner holds.

[R7.7](docs-r7.7.md) guards `TextNoteLibrary.scan` cancellation in `DocsTemplateGallerySheet` (`R7.7-C`), confirms photo row narrow-stacking/locked peers, explicit-only web metadata fetches, and manifest-only private whiteboard isolation (`R7.7-A/B/D` sound in source), and retains all four owner holds.

[R7.6](docs-r7.6.md) aligns `DocsCollectionSizing.height` with `DocsCollectionGallery`'s accessibility Dynamic Type single-column layout (`R7.6-E`), keeps `Q7-01` rich record bodies held, verifies `R7.6-A/B/C/D` sound in source, and retains all four owner holds.

[R7.5](docs-r7.5.md) keeps `F27` extensions research-only, fixes sparse-selection mixed-state detection in `DocsCellTraits` and case/bounds safety in `DocsFormulaBuffer.insert`, verifies `C01–C13`, page cells, and summary footers sound in source (`R7.5-A/C/E/F`), and retains all four owner holds.

[R7.4](docs-r7.4.md) releases cached cover image state in `DocsCover` on removal (`R7.4-A`), verifies saved-style photo stripping / default scoping, template link remapping, and presentation-only viewing modes (`R7.4-B/C/D` sound in source), and retains all four owner holds.

[R7.3](docs-r7.3.md) preserves stable UUID routing, moved-parent reconciliation, card presentation/reset, folded `.inside` drops (`DocsBlockOrganizerTests.swift:85`), and hidden-subtree ordering (`R7.3-A/B/D` sound in source), adds zero-height/invalid-zoom guards in `DocsDirectLayout.drop`, and retains all four owner holds.

[R7.2](docs-r7.2.md) keeps R1/R2/R3/R6 writing, slash ranking, insertion acknowledgements, gesture separation, and separator semantics unchanged (`R7.2-A/B/C/E` verified sound in source), fixes mixed-selection Outdent/Indent, contrast warning staleness, and Display P3 clamping in `R7.2-D`, and preserves all four owner holds.

[R7.1](docs-r7.1.md) completes the modern Docs navigation, search, and inline-tag audit (`R7.1-A`–`E`) without changing `DocsQuickTap` / `DocsQuickOpen` core gesture arbitration (sound in source), keeps the dedicated bottom rail footer row (last row clears mode pill), and preserves all four owner holds (no new export-integrity policy, no live Craft Web, no R8 acceptance, no S-phase planning).

[R7 planning](docs-r7.md) replaces one broad ticket with R7.1–R7.11. Keep the existing Library, Home, Handwritten Notes and Split intact. Exclude widgets, Siri, stock image search and app locking. The owner reserves four decisions for later approval. Do not establish a new export-integrity release requirement, explore Craft Web live, start R8 integrated iPad acceptance or begin post-R8 assessment or S work. Keep R7.10 limited to existing formats. End R7.11 with the R7 record.

[R6](docs-r6.md) fixes phantom blank sheets in Pages (print layout) mode by snapping `.pageBreak` via `DocsPageBreakLayout` (coalescing breaks within `1 pt` of a fresh sheet origin), coalesces leading/consecutive/trailing empty breaks in `TextContentRenderer.pdfSections` to match `DocsExportSheet`, uses unambiguous Markdown `"<!-- pagebreak -->"` (matching `TextBlockContent.pageBreak.markdown`), and adds full CSS reset/`page-break-after:always` on HTML `.break`.

[R5](docs-r5.md) keeps view reordering, calculation-row visibility, and wide view-tab toggling strictly placement-local on `DocsPlacementStyle` so shared Library Collections remain untouched. Inline Docs Collections default to a single compact named selector (`showViewTabs == false`), use compact `DocsNewViewPanel` with free suggested names (`New Table`/`New Gallery`/`New Kanban`), and hide the footer row without deleting saved summary rules.

[R4](docs-r4.md) enforces parent-only ownership exclusively for **new Whiteboards created inside Docs** via `VeritasDocument.docsPrivateBoards` and SHA-256 `Assets/` payloads (`isPrivateDocBoard = true`). Fail-closed guards block direct Library writes and global FTS5 indexing for private boards. No migration, cleanup, or alteration of existing test boards, deliberate Library links, standalone Whiteboards, or Handwritten Notes.

[R3](docs-r3.md) replaces the obsolete left-gutter `Select Block` grip (`IMG_0714.jpg`) with one subtle active-row highlight band and one trailing in-row three-line grip inside `[0, columnWidth]` (`RPReplay_Final1798305381_still.jpeg` / `R5381 2.683s`). Selection and movement are strictly separate deliberate actions: holding an unselected row or object selects first without lifting or dragging. Swipe hit-testing uses laid-out line fragments with window-edge safety while preserving active-row editing protection and vertical scrolling.

[R2](docs-r2.md) keeps native before-object edits and resolves an intentional lower gap by stable neighbors. Focus alone never creates a saved paragraph. An explicit New Cell Block still commits one immediately. Reserve /co for Collection, keep /code and /collapse exact and search beyond the current category. These are Veritas choices.

[R1](docs-r1.md) repairs the source path that acknowledged rejected loads. Only the matching live body can retire a pending installation. A display retry never repeats a committed action. Preserve the single chronological Undo, exact slash range and existing Library and handwritten behaviour. Same-offset affinity and ranking remain separate R2 work.

[R0](docs-r0.md) records the Build 328 failure before changing editor policy. Distinguish tap position, ranking, committed token, visible result and delayed overwrites. A proven pre-commit boundary failure routes to R2 before R1. Preserve standalone handwritten notes, Library data and existing board links. Keep phase commits local.

[Q9](docs-q9.md) requires matched SHA evidence for each configuration and device. Count registered cases in both directions. Separate portable results, Swift inventory, cold store reads, actual restart and physical acceptance. Keep the protected Home routes and storage decisions open.

[Q8](docs-q8.md) uses explicit saved-view consent per scope and limits previews to 20 records, eight visible fields and 160 characters per value. OQ-07 remains proposed only. No production history, Word writer, permission or entitlement change.

[Q7](docs-q7.md) retains plain shared records. OQ-06 is a proposal requiring separate approval. Use the existing placement for view tabs, a cleaned C05 seed over the original grid, existing photo group IDs and block-owned media slots.

[Q6](docs-q6.md) retains inclusive 50 and 100 title tiers and literal search. Child overrides affect width and backdrop only to protect shared rich text. Keep media document-owned and technical renderer proposals separate.

[Q5](docs-q5.md) uses explicit capture destinations, combined Calendar event labels and separate strict task filters. Keep unused calculator queries, local default templates and duplicate-day choice. OQ-05 remains design only. Library Home Quick Actions stay protected.

[Q4](docs-q4.md) confines four-finger Quick Open to the active modern Docs body. Keep two and three fingers for history. Tags remain ordinary text. Derive occurrences from Docs only and never rename shared Library tags.

[Q3](docs-q3.md) bounds transient navigation to 12 roots and 32 page returns per root. Only Q2 identifiers survive scene restoration. Checkpoint before replacement, avoid repeated swap and close flushes, confirm a right-hand Doc replacing handwriting on the left.

[Q2](docs-q2.md) counts active descendant Docs once per UUID. Virtual Unfiled and unresolved folders remain browse-only. Confirm creation in a real subject. Keep tab references per scene and pins in Docs preferences.

[Q1 navigation](docs-q1.md) uses one collapsed icon with a context menu and expanded chevron. Each Docs pane docks at 780 pt independently. Use live note summaries and preserve global Library structure, tags, handwritten editors and Split commands.

**8O.1** · [Backup integrity & export correctness](docs-8o1.md) enforce a single portable archive asset inventory (`PDFAndExportManager.referencedAssetNames` + `installRestoredAssets`), fail-closed scoped exports (never fall back to `wholeBody`), explicit confirmation before full-note `.veritas` backup inside a partial scope, and children-only `activePageBody` so titles render at most once.

**8M.7 & 8N.1** · [Scope decisions & retrospective Craft parity audit](docs-8m7-and-8n1.md) keep local comments/reactions, Collection `Move Out`, `M6d` Mermaid, and `.docx` writer explicitly gated pending owner specs; exclude cloud AI, stock image search, public web publishing, and remote version history to preserve offline-first privacy; unlock all local presets/exports/Print with zero paywalls. Fixed dynamic page-title scaling (`default.css` tiers) and pinned `#`/`1..N`/`+` table gutter strictly inside modern Docs (`!classicToolbars`).

**8M.6** · [Source blocks, native drawing and templates](docs-8m6.md) keep Veritas's unbounded native `Whiteboard` unchanged (`V40`), add a separate finite single-page `DocsSketchSheet` stored under deduplicated `drawingFilename` (`V41`), upgrade Docs code/equation editing (`V46`) and template gallery (`V52`) strictly under `!classicToolbars`, and keep **M6d (Mermaid)** gated pending a populated example and approved local rendering/export contract.

**8M.5** · [Selection and page export](docs-8m5.md) keep `includeCollectionPreviews` off by default, never write temp files on Cancel, exclude unselected siblings from scoped output, unlock `US Letter`/`A4`/`Portrait`/`Landscape`/`Print` locally with zero paywalls, and honestly disclose omitted content and the absence of a `.docx` writer. Classic and existing export handlers remain unchanged.

**8M.4** · [Media, files, rich links and markup](docs-8m4.md) keep original image and file assets immutable under SHA-256 `Assets/`. Photo markup stores separately as deduplicated `markupFilename` (`.pkdrawing`); `Attach File` uses throwing `importDeduplicatedAssetDataOrThrow` with a truthful 250 MB local safety cap (distinct from content import). Rich link cards work offline and fetch metadata strictly on explicit `Reload Link Info` (never auto-fetched), discarding stale responses after deletion or note switch.

**8M.3** · [Tasks, reminders and daily notes inside Docs](docs-8m3.md) keep all task and daily note UI strictly inside modern Docs (`!classicToolbars`) with zero schema changes and zero new global Calendar/Tasks/Library UI. `DocsTaskMutation.moveBlockToDaily` always saves and flushes the destination Daily Note **before** removing the block from source. Reminder dates save locally immediately regardless of device/LiveContainer notification availability; alerts stay opt-in and off by default. Classic retains `TextTaskSheet`.

**8M.2** · [Document Inspector Sidebar](docs-8m2.md) mounts as an overlay with wide-width leading content inset (`>= 780 pt`) so `UITextView` never remounts when toggling tabs or visibility. Excludes blank/unfinished task lines (`V11`). Keeps recent `@` mention targets purely in-memory (`DocsRecentMentionCache`, capped at 6 per note) with zero schema changes. `DocsPageInfoSheet` reports verified local counts only (no fake cloud backups or paywall).

**8M.1** · [Floating Page Style Bento Dock & Focus](docs-8m1.md) live-previews changes onto modern Docs via `activePageStyle` / `DocsBackdropView` without writing or creating undo steps until `Apply`. Uses 16 original Veritas presets and 8 native vector separators (zero copied Craft artwork/code; offline-first Photos/gradients/solids only). Preserves `DocsPageInspector` and `focusBar` for Classic toolbars. `backdropFilename` is tracked/remapped alongside `coverFilename`. After completing all Phase 8 milestones, run a full retrospective parity check across every Docs feature before final acceptance.

**8L.3** · [Inline Collection views](docs-8l3.md) reuse authoritative `CollectionViewEvaluator`, `CollectionSummary`, `CollectionBoard` and `CollectionEditingSession` over a full revision-keyed `DocsCollectionInlineProjection` (modern Docs only). Optional Docs view metadata uses schema 5 only when non-nil; untouched schema 1–4 files stay unchanged. Placement container styling (`CollectionPlacement.docsStyle`) belongs strictly to the note placement and survives text shifts and resizes. Hidden Kanban lanes filter display only without changing counts, summaries or exports. `Move Out` remains gated pending owner conversion rules.

**8L.2** · [Storage contract](docs-8l2.md#storage-contract-before-implementation) preserves the eight typed values and ordinary page text. Use schema 5 only for new metadata. The bounded cover is record-owned and self-contained for restore. Incoming properties project same-Collection edges. No second writer or hidden reverse link. Preserve Whiteboard and Pages Notes behavior.

**8L.1** · [Collection creation](docs-8l1.md) uses IDs and layout in a per-Doc recovery file before either payload is published. Retry checks current ownership and links the existing Collection. Never delete shared data on failure, dismissal or note Undo. Use Link view to share and Make a copy to remap identities. No schema change.

**[Build 286](docs-8k2.md#build-286)** · Distinguish document changes that invoke onSaveDocument from text commits that emit saved. A queued callback identifies the document action. Prove persistence separately by flushing and reopening the note through a fresh store.

**Docs 8K.4** · [Page cells](docs-8k4.md) count as text even when numeric. Confirm occupied Paste and Link, preserve displaced pages in Outline and support undo. Copy independently, move on first cut paste and expose Link separately. Flatten exports to title and excerpt.

[Docs 8K.3](docs-8k3.md) keeps the menu on a visible selected member. Use side-by-side panels when space allows and a Back path on compact panes. Preserve a captured style draft, raw values, sparse coordinates, independent authored headers, and existing formula, undo and conversion paths.

[Docs 8K.2](docs-8k2.md) keeps one provisional UTF-16 span per pick. Only direct variadic arguments accept nonadjacent lists. Use the existing parser and dependency graph on a copy before offering a close or Apply. Retain the separate reference grid and existing import protection.

[Docs 8K.1](docs-8k1.md) keeps rails and scrolling in presentation coordinates. A tap selects and a second tap edits. Direct insertion keeps A1 focus. Select Range and Select Cells preserve exact membership on mode changes. Modern Tab on the right and Return on the bottom grow their respective axes. Canvas and Classic keep existing navigation.

[Build 279](docs-8j2.md#build-279-follow-up) · Release only the active request’s title field on explicit Cancel or successful save. Validate the original slash selection and respect other responders. Keep reserved Pageless leading outside the insertion caret without editing RTF.

[8J.2](docs-8j2.md) keeps one Docs body, full UTF-16 coordinates, local page routes and folds. Page and Card share one identity. Duplicate remaps only internal targets. Stage local backgrounds until Apply. Use the installed RTF text for native selection tests. Verify visual and motion parity separately on iPad.

For 8J.1 modern Docs, swipe and Select Block enter inline selection. Keep Organize Blocks for precise movement, folding and accessible navigation. Honor the owner's requirement to copy the recorded UI and animations for each subsequent Docs unit and implement missing earlier states during [final review](docs-8g-work.md#n1). [Scope and rollback](docs-8j1.md).

8I.3 follows the owner's direction to copy the Craft Docs UI in the supplied recordings. Keep native selection, Veritas additions and one live body. List depth uses RTF indentation, structural Toggle and Page use child blocks. Copy Format cannot transfer a source URL, task or attachment. [Details](docs-8i3.md).

8I.2 keeps a single native body and uses layout-only spacing for the modern Pageless editor. A verified gap inserts before the right neighbor. Insert Below and New Cell Block follow a subtree. Preserve Page card as a multiword command while keeping it out of single-word Page results. [Parity and rollback](docs-8i2.md).

8I.1 uses one action catalogue and the existing pane-local 8H.2 insertion lifecycle. New Cell Block first commits an editable blank after the selected subtree. Filling it must preserve its identity. Body search accepts only recognized multiword title prefixes. Existing saved Collection views remain separate from L1 creation.

Docs 8H.2 mixed history follows live coordinator stacks. Keep the installed insertion body only until the first edit, restore or reload. Record a missing first native edit through the existing chronological text history. Preserve normal grouping, trimming and redo invalidation.

8H.2 supersedes the diagnostic hold for Docs. Flush dirty edits before capture and transfer focus before mounting Insert search. Focus loss alone must never rewrite clean RTF. Acknowledge external revisions after installing the matching body and index. Validate delayed commits against their original pane, revision and generation. Retain the prior query on failure.

Docs 8H.1 preserves the current insertion, focus and save policies pending runtime evidence. Compare cleaned target, candidate, binding, installed index and disk in that order. Never attach user content. The saved-view-only Collection route is separate from the body issue.

Docs 8G planning only. The receiving textDocument pane owns gap insertion, cross-block text handles, touch range and individual selection, and Excel-style address rails. New Cell Block inserts a sibling and opens a type chooser. Dismissal keeps a focused empty text block. A copied cell page is independent. Link to Page is explicit. Use native Whiteboard and a separate single-page Sketch in Docs. [Requirements and remaining decisions](docs-8g.md).

Phase 8F — Preserve the full Debug simulator run. Require the complete hosted XCTest inventory in both Debug and Release with testability enabled. Keep device acceptance separate. In Docs, marked text owns editing and navigation keys, including previously cached commands. The canvas cell editor retains its default input policy.

DT-10 — In Docs a document command or undo starts a new cell typing group without recreating the UITextView. A lost or out-of-bounds selection must be dismissed. Keep the default group constant in canvas. Apply a nonempty format to selected empty coordinates as well as stored cells.

Phase 8E — Use a scrollable bar in the receiving pane for tables and photos. Keep the address menu available when gutters cannot fit. Preserve exact custom membership and require a rectangle for paste. Keep existing shared model operations and canvas defaults. Style freezes the original selection and grid. Formula uses a dedicated reference grid with separate destination and dependency markers. Only the Docs host requests the new presentation. Keep fixed SwiftUI type boundaries around Docs subtrees for PF-30.

Phase 8D — Use the same ordered catalogue for +, Classic and slash. Keep a clean draft for picker previews. The body retains the prefix until a choice succeeds. Recheck note, session, selection, text, revision and anchor offsets. Use one existing undo path for compound results. A typed size inserts on selection. Table opens the existing 3 by 3 picker with sizing and Excel options. Collection management is an action in +. Gallery and Kanban place existing matching saved views. Keep shared table controls and canvas behavior unchanged.

Phase 8C — Render a structured organizer inside the requesting pane while keeping the writing view mounted. Folding is local to this organizer. Reuse the original sheet, full TextKit layout, history and export. Allow direct touch swipes on inactive text and keep native selection and composition first. Recheck the session, note, revision, attachment ownership and attributed snapshot on commit. Reject recursive moves and locked attachment deletion. Shared targets survive. No cross-document moves.

Phase 8B — The owner approved Docs implementation through the shell and page style. Keep one mounted TextKit editor and a reversible Classic toolbars preference. Photo headers have their own deduplicated asset reference. Preserve existing Library covers, regular document history, explicit formatting and per-pane commands. Keep paper in the existing paperColor property. Require opt-in to update matching body runs. New references follow native export and backup remaps.

Phase 8A updates the earlier visual constraint for Text Notes only. A complete Docs redesign is permitted for review. Keep the app, canvas editors, Library, persistence and shared commands unchanged during design. The [proposed interactions](docs-8a.md) and six possible extensions await review.

Phase 7E.4 Performance and regression review — Keep TextKit as the layout authority. Ignore nonfinite and sub-threshold changes. Preserve the 250-step and 128 MiB limits and the newest snapshot. Test structure, navigation, queue bounds, source order, CRLF, formatting and anchors under load. The full catalogue review is in the regression guide.

Phase 7E.3 Keyboard, accessibility and pane history — Route shortcuts through the receiving UITextView. Give the toolbar and block controls accessible labels. Explain break and content cards even when their title is empty. New edits clear text and document redo together. Check note ownership before a deferred table history append. Keep the first-keystroke table snapshot and chronological hardware undo.

Phase 7E.2 Tasks, restore and export — Keep notification settings local. Do not infer a deadline from a Daily Note. Resolve legacy tasks only on an unchanged note. In explicit Collection preview exports, work in live TextKit coordinates and shift block metadata and anchored objects in the temporary export copy. Keep standard exports private.

Phase 7E.1 Text Note discovery — Continue using the local typed FTS index and page signatures. Upgrade existing structured notes during background reconciliation. Identical source terms share a row. Legacy, fuzzy or unresolved results can open without a paragraph jump. A deleted result cannot restore a document. Backlinks scan saved RTF on demand and recheck the source on selection. Require stable paragraph IDs, ignore external links and keep excerpt backlinks separate.

Phase 7D Writing and Daily Notes — Focus is temporary and pane-local. Keep TextKit mounted. An optional Gregorian calendar date on a regular Text Note and its summary supports offline navigation without scanning bodies. Creation inherits the current subject or the normal Library destination. Renames preserve the date. Copies are undated, trash is excluded and restored conflicts remain selectable. Creation checks active dates again before saving. Reuse 7B templates and their existing copy and asset rules.

Phase 7C.2 Whiteboards and explicit page breaks — Store a local board ID. Reuse the Library thumbnail and focus an already open board. Undoing insertion keeps the drawing in the Library. Ordinary exports identify the reference and omit drawing contents. Page boundaries use block metadata. Preserve live UTF-16 positions before expanding source or dividers. A separator-only join keeps attached source on the surviving paragraph and the editor blocks a backspace joining two cards.

Phase 7C.1 Code and equations — Keep source in optional TextBlock metadata and count it in the undo budget. Resolve full-width cards below live paragraphs through TextKit. The code editor disables smart punctuation. Highlight Swift, Python, JavaScript, JSON and SQL lexically up to 65,536 UTF-16 units, with plain monospace beyond that. No execution. The offline equation parser supports groups, scripts, fractions, square roots, common Greek letters, operators and functions. Unsupported or oversized notation displays source. PDF uses styled code and rendered equations. RTF retains source and Markdown uses adaptive fences and display math.

Phase 7B.3 Local reminders — Follow [Apple permission guidance](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications) and [local scheduling](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app). Request alert permission only on explicit opt-in. Store the preference locally and keep dates in the note. Generic alerts omit user text. Use whole-second UTC instants, the note and block IDs and a Veritas prefix. Remove only superseded Veritas task requests. Preserve an existing host delegate. The 48-request budget is a Veritas choice. [LiveContainer compatibility](https://github.com/LiveContainer/LiveContainer/blob/main/README.md) documents Fix Local Notifications in app-specific settings and excludes remote push. Alert display and tap routing depend on the host and OS. No remote service or entitlement added.

Phase 7B.2 Offline Tasks — The rich checklist glyph owns completion. TextBlock stores optional dates and priority. Document undo restores formatting, details and anchors together. The task list projects saved notes off the main thread, with no separate persistent copy. Legacy checklist results require unchanged content before assigning IDs. A copied block retains its visible checklist and starts without scheduling details. Template sources and trash are excluded. Today includes schedules, deadlines or reminders on the local day. Overdue means an open task past its deadline.

Phase 7B.1 Content Templates — Template sources stay in the library with ordinary backup and trash rules. Copy rich paragraphs, sections, pages, dividers, internal links and anchored objects. Give objects, table cells and blocks fresh IDs. Keep the grid order and local formula references, asset contents and shared Collection targets. Anchor floating objects at the end. Leave audio, title and paper settings in the source. Read the last saved source when inserting from another pane. Use one document undo step.

Phase 7A.2 Pages and Blocks — TextBlockBrowser is a structured reading and command view of the single rich body. Folds are local to the sheet. Continuous editing, search and export retain the full contents. Pages are note-local and in-app URLs use veritas://block/<note UUID>/<block UUID>. No external URL handler. The first copy in editing mode saves legacy identities. Reading permits copying existing IDs only. TextKit changes and undo track block order, image, table and Collection offsets together. Structural commands validate the snapshot and serialize the transformed runs before a single document undo step. Whole-line checklist replacements keep identities.

Phase 7A.1 Text block model — The first paragraph of a page or section is its title. Depth determines the parent in document order. No secondary file or independent child note is created. Retain links by note and paragraph ID. Preserve shared targets when copying objects. Ignore malformed hierarchy without discarding the body.

Phase 6F.5 — Large accessibility sizes use a single flexible Gallery column and expanding search and conversion samples. Board headers announce counts and preview controls name the placement. Keep Collection history separate from note history. No changes to document schema, ink, gesture routing or backup formats.

Phase 6F.4 — Retain the existing backup formats. Verify Keep Local, Keep Newer and Overwrite against edited data, old archives without Collections, interrupted staging, hash and missing-file failures, revision invalidation, search refresh and recovery of linked identities.

Phase 6F.3 — Use Export Note with Previews from Manage Collections for a PDF or, in Text Notes, Markdown or RTF. An individual placement menu includes only that placement. The full manager includes all placements. Temporary copies render bounded excerpts as canvas tables or insert them at UTF-16 offsets. Standard exports and backups keep prior privacy behavior. Missing pages block this export.

Phase 6F.2 — CollectionSearchIndex keeps a transient 16 MiB estimated payload cache scoped to the search session. It compares file identity, size and modification time, searches each active file once per query and refreshes after store notifications. Relation IDs stay shallow. Search the target record directly for its text. No private copy enters the note index.

Phase 6F.1 — Keeping the original is the default. Formulas copy as inert results and errors as text, excluding unsupported caches. Formulas, grouped or connected tables and floating Text Note tables cannot be replaced. Confirmed replacement removes styling and rotation, creates an ID-only placement and uses one note undo. The independent Collection survives undo or a stale replacement.

Phase 6E.2 uses VeritasPageLayout as implemented on this branch, including its zero-gap page origins. Only the move handle starts a placement drag. Clear Everything removes placements in the existing canvas snapshot, leaving library data intact. A preview is a bounded excerpt. Open the saved view for full records and summaries. Keep the Library's last-view preference independent. Preserve note text and RTF when managing placements, and track UTF-16 shifts with the existing text save and undo events. Text Reading mode displays previews without editing controls.

Phase 6E.2 placement contract. Insert an existing saved view from the current pane. A tap opens the shared Collection editor. Placement controls select an instance by ID, change view or target, resize by preset, relocate or remove. Canvas uses a move handle with one write at lift. Its coordinates are page-local by stable page ID for Pages and Single Page, world coordinates on Infinite Canvas. Clamp to the sheet. Keep orphaned anchors recoverable through management. Text Notes use the existing UTF-16 line anchor and full-width text exclusion, with an explicit move to caret. Keep previews distinct from ink, lasso selection, RTF payloads and ordinary tables. Placement mutations check the source note and reference, then use that pane’s document undo stack. Shared edits retain Collection revision checks and independent history. Publish a refresh after successful store writes. Persist no preview data in the note.

Phase 6E.1 supersedes read-only relation fields. Relations are directed links to existing records, including self. The editor asks the store to validate newly linked identities during the serialized commit. Keep unresolved IDs during unrelated edits, recovery and undo. Inspect one related page at a time without a second writer. Resolve labels once per target Collection per request. Retain ID-only storage and the established duplicate rules.

Each view can save one typed operation and scope per field. Compute before grouping, only for visible configured fields, on the revision-keyed evaluator task. Follow the [calculation definitions](craft-text-tables-review.md#phase-6e1-relations-and-summaries). Schema 4 protects summaries from older writers. Keep schemas 1 through 3 for compatible data.

Phase 6D stores the layout and options on each saved view and optional pageText on the record. Each page reuses the typed record form and a native plain text editor. Rich Text Notes depend on VeritasDocument, note anchors, assets, indexing and a separate history. A Collection page needs none of these. One revision-checked save includes text and all values. Keep imported relations read only. Page order follows the first occurrence of each matching ID in the selected view. Collapsing groups affects presentation only. Reject stale page indices and prompt before discarding dirty drafts.

Use Collection schema 3 for Gallery, Kanban or page text. Continue emitting 1 for default Tables and 2 for configured Tables without bodies. Reject mismatched or unknown versions. Keep full backup manifests and single-note reference encoding unchanged. Drag data stays in process and carries only identity and revision. Require a single or multiple choice grouping for a board. Moving replaces the source membership, preserves unrelated memberships and avoids duplicates. Confirm clearing multiple choices. Deleting a column field switches the affected boards to Table and removes dependent settings in the same undo step.

Phase 6C.2 keeps the last library view ID in device preferences per Collection. Missing preferences fall back to the first view. Show a notice for a missing ID and leave note references unchanged. Keep collapsed group keys in the open Table. Only the current result matching the Collection, revision, view ID and configuration may render. A filter draft’s Done updates the options sheet. Apply commits all settings once. Keep all fields available in record drafts. Preserve original record identity across filters and repeated choice memberships.

Phase 6C.1 uses Collection schema 2 whenever any view has nondefault settings. Default-only views still encode as schema 1. Reject mismatched versions and invalid field or operand references. Shared filtering, stable sorting, grouping and display order use an immutable revision. Multi-choice grouping counts each membership and counts the record once overall. The editing session restores views alongside fields and records. Removing an option used by a filter is blocked. Confirm field deletion before pruning dependent rules in that same undo step. Keep selection and collapsed groups local to the presentation.

Phase 6B integrates full backups before exposing creation. Keep file reads and local staging serialized with edits. Run provider work outside the Collection queue. Publish a version 3 manifest only after uploading the referenced payloads. Keep destination-only Collections. Retire superseded hashes only after successful publication. Include trash and unreferenced records. Older backups leave local Collections alone. Restore checks identity, schema and values before applying the selected conflict policy. A restore preserves modification time and assigns a fresh revision. Overwrite skips damaged local Collections. Single-note shares carry only placement and target IDs.

Use explicit Save for field and record drafts. Keep field types fixed after creation, retain choice IDs on rename and block removal of choices in use. Confirm destructive changes. Undo and redo belong to the open Collection and follow the existing 250-step and 128 MiB limits. Reject edits that cannot retain an inverse within the budget. Existing relation values remain read-only. See [Phase 6B](craft-text-tables-review.md#veritas-phase-6b-on-codexcraft-tables).

Phase 6A. Each library owns versioned Collections separately from notes and ordinary tables. A single process-wide utility queue orders Collection file operations across handles, independent of debounced note saves. Await writes and retain the returned revision. Reject stale changes, duplicate identities and unreadable replacements. Preserve unresolved links. Trash marks the original file, and explicit restore retains identities with a fresh revision. Removing even the last referring note cannot delete shared records. Copies of a note share their targets, while copies of a Collection get independent identities.

The Phase 6A backup prerequisite is addressed by Phase 6B, pending Apple verification. Permanent removal needs explicit confirmation and must leave other notes' references recoverable. See [the agreed boundary](craft-text-tables-review.md#veritas-phase-6a-on-codexcraft-tables).

For TB-18 and TB-19 only explicit XLSX formula elements can enable calculation. Translate supported expressions into local coordinates. Preserve the original expression and result separately. Never feed unsupported caches into arithmetic. A repeated first row must not create a range across missing pages. CSV, inline strings, plain clipboard text and old literals remain inert. The existing 4,000-row and 128-column limits now report oversized data instead of silently discarding it. Formatting-only cells outside the grid do not count. For TB-20 and TB-21 preserve native text entry and avoid history changes on unchanged, locked, cancelled or stale transforms.

Phase 4 uses relative column widths inside a fixed rect. A divider transfers space between neighbours with a 32 pt minimum or half the mean width on compact grids. A previously narrower column can grow. Reset one returns that column to the mean, distributing the change across the others. Equalize removes width metadata. A move carries width with content. Insert and delete use current widths before page clamping. The 1–9 picker is a Veritas insertion choice. Tables can grow afterward. Cell fill overrides header tint, then bands follow every second visible body row. Reset Table Appearance preserves cell formats, widths and header flags. Drag guides and sheet drafts never write history per tick.

Phase 3 supersedes the first-row-per-sort rule when Header Row is on. Header flags apply to leading positions and survive manual moves. Sort fixes the first row. Above and Left exclude the respective header and the origin, including in the selection menu. Explicit addresses and selections still count headers. No frozen scrolling. Number styles are display-only, with local separators, 0–12 decimal places and ties rounded away from zero. Currency selection changes the label and uses no exchange rates. Automatic removes only the number format.

For TB-08, references follow the same permutation as existing cell IDs. An insertion inside a range expands it. Removal shrinks a range or emits #REF! for a lost target. A sort can split an aggregate into comma-separated rectangles. Directions follow the new position. Explicit Copy Formula keeps relative offsets and styles in this app session until the pasteboard changes. Generic copy produces values. External TSV cannot turn on formula intent. Replace skips formulas and locked cells.

Phase 2 supersedes the snapshot-only scope. Keep the selection summary. Evaluate explicit formulas only, using bounded local expressions, Double arithmetic and 15 significant digits for display. Directions exclude the origin. Veritas uses floor for INT and returns a value error for MODE without repeats. These are product choices, not verified device parity.

The Craft branch starts with bounded size shortcuts and shared table actions. Calculations are read-only snapshots. Preserve literal cell text including leading equals signs. Keeping the first row fixed is a per-sort choice. Directional calculations include every cell to that edge except the origin.

On drawer moves follow the first moved page at the current zoom. Keep the original PDF export rendering separate from the native reader. Preserve stroke identity, masks, object ownership and the fixed page gap.

Build 211. An intact held line or arrow stays ink on selection. Dragging a connector grip or body promotes it to an editable connector in the same undo step. Mixed selections keep group bounds. Keep the normal PDF export path separate from reader rendering.

Build 210 correction. Pins are fixed page landmarks. Double-tap opens settings. Preserve the confirmed outline during Chain and text promotion. Keep native Hold to Snap and editable Veritas shapes side by side. Standalone Cloud and Speech Bubble are Veritas presets.


Use these constraints to review proposed changes. See [chat history](chat-history.md) for how requests evolved and [handover](handover.md) for implementation evidence. Preserve the old entry and record the reason when a newer user decision supersedes it.

## Writing and editing

- **Build 203 follow-up.** Keep the document canvas attached through all tools. Tag confirmed native holds without changing their live animation. Promote an intact eligible closed stroke only when Chain or a text label requires a shape. Cut fragments stay strokes. Preserve the pending erase across tool changes until the index, contact or history supersedes it. Verify with [PF-16](ipad-checklist.md).

- **Native editor trial on PencilKit-Native-Canvas.** Default to a visible native canvas for regular ink and erasing after the PF-14 iPad result. Native snaps stay strokes. Keep editable shapes and chains available through Shapes and retain the older editable hold route in Settings → About. Existing note migration is not requested. Keep using the shared document format.

- **PencilKit appearance.** Preserve Apple ink while writing and after lift. Keep Pen, Monoline and Fountain separate, alongside Pencil and Highlighter. The later request removed duplicate Calligraphy. Keep native defaults and use PencilKit-rendered input for deliberate custom responses. No silent Classic fallback. See the [ProDrafts review](prodrafts-ink-review.md) for evidence limits. Do not claim private behavior or constants are verified without direct evidence.
- **Controls.** Keep numeric values, tenths for width, full pressure at 100% and no extra pressure boost. Stabilization should affect the live path. Avoid rewriting finished strokes solely to simulate a setting.
- **Guides and snapping.** Preserve the Veritas ruler controls and units. Show the snapped shape during hold. The later Pencil-specific request prioritizes visible pressure-dependent opacity, grain and thickness over a uniform preset. Preserve angles and nib properties. The unsuccessful recognition-only experiment was rolled back. Check the current implementation before planning a replacement.
- **Erasing.** Preserve tilt, one accurate cursor and live deletion feedback. A partial erase leaves independently editable visible fragments, without chain behavior. Neither refresh nor delayed callbacks may resurrect erased ink. Explicit undo can restore it.
- **Selection.** Apply the same grip behavior on creation and reselection where applicable. Empty note space and erased gaps do not select. A PDF content excerpt retains its traced crop and edit bounds. Preserve single-tap shape text entry and dragging from inside a selection.
- **Connections and media.** Only an endpoint dragged onto an edge attaches. Preserve arbitrary edge position and chain ink appearance. Locked media stays outside selection and transforms. A single lock tap hints and a double tap unlocks.

## Safety and verification

Keep offline storage and old documents readable even though the original tester planned a fresh start. Never restore test backups into a production library. Respect split-pane coordinates, dark-paper handling and undo order. Keep native archives through save and export.

Reject changes that hide flicker using delays, opacity, duplicate ink or relaxed assertions. Compare model, cached raster and displayed pixels separately. Record failed attempts in [known issues](known-issues.md) and use the [test catalogue](regression-tests.md) for exact acceptance criteria.
