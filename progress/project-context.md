# Veritas project context

## Docs CL-119 CL-120 AC-21 DS-27 · 2027-01-01

DocsCollectionCard passes row order and save callbacks to inline and expanded Gallery. DocsRowOrder proposes one view edit. CollectionEditing checks the connected restrictions and propagates compatible positions. DocsRecordPage supplies the parent actions to the embedded editor. DocsPageBreakTyping, DocsSheetHeader and DocsPDFPreviewLayout coordinate manual cuts, first-sheet layout and preview.

## Docs DS-26 BM-25 DI-23 WD-18 · 2027-01-01

Modern Docs uses page ink for embedded controls and selection, inline private boards rendered from existing assets, a Docs-only thumbnail variant, and library detail routes for Calendar, Tasks and Daily Notes. Standalone pickers remain available.


## Docs WD-15 TK-22 · 2027-01-01

Verified Freebuff finding 2. Calendar Daily Note previews use the four TextBlockIndex paragraph delimiters including CRLF as one Character. Preserve empty rows, U+2028 soft breaks, depth filtering, cover, three-line bound, 256-character input and 120-character output. No change to note storage.

## Docs TK-19 TK-22 · 2027-01-01

Verified Freebuff finding 1. Task Details and Add Task now use DocsTaskTiming for both the initial date and date picker changes. Keep the reminder default one hour ahead and its selected instant exact. No migration or writes merely from opening a task.

## Docs BL-13 BL-14 DS-04 DS-17 TK-20 · 2027-01-01

Verified Gemini G18–G20 through a2410c8a. Merged only the reviewed delta, retaining the localized Cancel accessibility label and actor-isolated tests. Empty or blank card and template titles use display fallbacks. Larger accessibility sizes can wrap titles. Saved styles show font, ink and paper previews. Escape cancels the card editor or closes the gallery.

## Docs DI-12 DI-16 · 2027-01-01

Reviewed the D4 proposal against the unchanged file probe. Content fingerprints now bracket the asynchronous playback check, using existing cancellable local reads only on requested media previews. Recheck availability, path and bytes before exposing supported or unsupported results. Clear the last preview when starting a new check. Inline cards retain their lightweight checks.

## Docs IT-14 IT-08 · 2027-01-01

Integrated DeepSeek 2b690edb scoped Markdown metadata escaping. Keep the raw title recoverable via a quoted YAML scalar. Filter remaining nonprinting controls in the separate visible Markdown title while preserving newlines and Unicode joiners. No change to body text, HTML, PDF, or stored titles. Test fixture checks both paths, hidden titles and scoped bundle cleanup.

## Docs AC-13 AC-17 DI-20 · 2027-01-01

Integrated the capture change from DeepSeek ed056a20 after verifying packet 2b690edb. Quick Capture requires a regular, non-symlink, byte-identical stored image before appending it. Tests cover a damaged destination and retry, plus two same-title record sessions with independent recordings. Corrected a worker test that expected the old token to succeed after cancellation. Check one-shot success before supersession and reject both superseded and cancelled tokens.

## Docs AC-10 AC-11 DS-19 · 2027-01-01

Build 356 Debug confirmed the fractional owner line stayed put but both suffixes began at 40.57421875 instead of at least 128.57421875. A full-width path alone did not keep text out. Modern Docs now gives its existing sheet container the exclusion bottom by live UTF-16 break offset, before installing the path. Only later lines are advanced. Reset before reflow. Sheet margins apply after the minimum. Classic, print, ink and storage paths unchanged.

## Docs DI-06 AC-07 CL-112 CL-96 CL-104 CL-108 · 2027-01-01

CircleCI 356 at a083beba passed portable, packages and tables. Debug ran 852 tests with 17 assertion failures across five methods. Collection create and undo completed in 9.079 s. No IPA. Four methods had 15 stale expectations. The user removed the printed Whiteboard label and the rendered Collection uses 42 pt regular rows plus divider budget. Correct the exact expected bodies and sizes, check board position and 56 pt accessibility rows. No product behavior changes here.

## Docs DI-03 DS-15 DS-24 ST-07 · 2027-01-01

Root Docs checks the regular file and stored bytes before publishing a photo batch, excerpt image, card background, cover, backdrop, replacement or markup. Reuse the existing throwing verification path. No shared store, picker, drawing engine or format change.

## Docs DS-02 BM-09 DS-21 · 2027-01-01

Keep the original caret separate from the temporary heading range when applying Aa inline styles. Refresh only the affected typing attribute. Existing native ranges, list commands, undo snapshot and both split pane owners are preserved.

## Docs AC-10 AC-11 CL-96 CL-104 CL-108 · 2027-01-01

Build 355 compiled. Keep the exact bottom of the TextKit line for exclusions. Size inline Collection tables from filtered visible rows, collapsed groups, footer and actual row metrics. Retain measured Gallery and Board layout, Classic, placement caps and undo. Trace each hosted insertion, undo and redo phase.

## Docs BM-14 BM-16 DI-07 AC-01 AC-02 AC-16 AC-18 KA-06 · 2027-01-01

Integrate Gemini G15–G17 from 17b500d7 through 7e0629b8. Bind ordered Docs picker teardown to a per-coordinator cancellation token. Reserve each callback slot before image preparation, reject ambiguous photo IDs before caption matching, and retain the four-photo unordered route. Keep large photos out of joined rows. Retain existing main-actor fixtures and localized labels with improved code controls and equation fallback.

## Docs BM-03 BM-04 BM-18 AC-10 KA-06 · 2027-01-01

Align page-break pickup and selection with the visible cut for an empty owner. Retain the actual text in mixed rows. Resolve a hold from the starting point, check row bounds and scaled travel, and recheck the recognized hit before pickup. Keep taps lightweight and leave selected-row drag unchanged.

## Docs CL-112 AC-07 BK-14 ST-07 · Build 354 · 2027-01-01

DocsPrivateBoardStore.commit keeps a verified import name separate from the optional next preview. Board rendering, asset encoding, shared storage and both handwriting modes are untouched.

## Docs AC-10 AC-11 AC-12 DS-02 DS-18 · 2027-01-01

Reserve the entire laid-out line before computing the next anchored exclusion. Use the same sheet origin for the first-page header and TextKit, with a measured top inset in modern Pages. Keep subsequent sheet edges unchanged. Cover menu stages position, photo, illustrated design, camera, Files and removal through the existing style draft. Preserve PDF, hidden titles and subpage policy.

## Docs DS-02 DS-21 BM-18 BL-07 · 2027-01-01

In the modern Aa menu use More for role choices, ellipsis for typography and keep advanced controls available. Apply inline traits and font changes to an existing heading at the caret. Preserve explicit ranges and ordinary body typing. Use font-aware spacing and selection padding in pageless Docs only.

## Docs BM-10 BL-07 AC-07 CL-112 · 2027-01-01

A gap below an owned card or media preview lacked an independent offset. Verify its live owner ID and end position and insert the first keystroke as one undoable sibling edit. New board anchors omit the generated paragraph. Default sketch and board labels stay available in metadata, custom titles stay visible.

## Docs BM-03 BM-04 BM-12 BM-18 BM-19 KA-06 · 2027-01-01

Build 353 missed non-text pulls because the text-only pan rejected exclusions, and hold covered only selected chrome. Use scroll-host contact coordinates, live object and page frames and media owner IDs for a horizontal pull or stationary hold. Keep the active text caret for indent, protect composition and system edges, and animate a tracking handle through release. Retain selection surface sweep, tap and lift.

## Docs DT-20 DT-21 CL-101 DS-16 · 2027-01-01

After cut and Undo the same clipboard generation could move a restored page twice. Recheck source cell identity and original address at apply, cloning on a restored or absent source. Distinguish populated Collection bodies from title-only rows and simplify the pinned number column.

## Docs CL-101 CL-105 AC-07 DT-02 KA-10 CL-104 TK-08 WD-04 IX-11 IT-08 · 2027-01-01

Integrate local worker deltas aefe1adf..17b500d7 and 9bab63b1..b4ef0aac. Verify board assets before publishing and isolate draft covers. Keep legacy hide-Unassigned readable and clear lane metadata through setGroupingField in both Library pickers. Combine narrow Tasks, Calendar, Quick Open, sidebar, Collection and table changes with root export disclosure. Keep localized Copy Cells and Select Range in all 313 keys across 13 locales. Preserve actor isolation for planning tests.

## Docs KA-10 DT-02 DT-03 DT-17 · 2027-01-01

Gemini Batch 06 through aefe1adf plus both proposed pinned controls. Localize 81 static table sites using 61 new keys across 13 locales. Preserve 166 original entries and both Select Range and Copy Cells action checks. Removing the label wrappers reconstructs all three original Swift sources exactly.

## Docs KA-10 DT-02 DT-03 DT-17 · 2027-01-01

Gemini batch 06 (`gemini/docs-ui-02` after `39c6be2`) wraps 79 fixed literal table controls with `DocsStrings.label(...)` across `DocsTableBar.swift` (47), `DocsTableFormat.swift` (25), and `DocsTableInspector.swift` (7), adding 59 draft 13-locale `stringUnit` entries to `App/Docs.xcstrings` (`166 → 225` keys, original 166 entries byte-exact with CRLF). Verified byte-exact Swift round-trip after stripping wrappers. Both `test_portable.py`-pinned controls (`Select Range` and `Copy Cells` in `DocsTableBar.swift`) stay unwrapped with a paired proposal for Codex. Added `Regression/test_gemini_table_localization.py`.

## Docs TK-07 ST-07 · 2027-01-01

Reviewed DeepSeek through 9bab63b1. Retain unchanged task title runs on both sides of a rename. The changed span inherits only consistent title attributes. Preserve marker, indentation, completion handling and offset updates. No storage, reminder or canvas changes.

## Docs F01 F04 TK-07 ST-07 · 2027-01-01

Task title attribute preservation uses explicit `oldTitle` if/else assignment and explicit optional binding; behavior unchanged.

## Docs F01 F04 TK-07 TK-10 TK-21 ST-07 · 2027-01-01

`TextTaskDraft.applying` with `editedTitle` now rebuilds the title with per-character attributes sampled from the original title range (font, foreground/paragraph style, link, background, underline) while marker/indent keep base attributes and completion controls strikethrough; unknown attributes are still excluded. Hosted `DeepSeekTaskTitleFormattingTests` and portable guard added; Apple execution remains open.

## Docs IT-08 IT-14 DT-24 DT-25 CL-109 CL-102 IX-24 BL-10 · 2027-01-01

Reviewed seven DeepSeek changes through 69dc4259. Preserve table metadata in edit guards, validate final Collection choices and count only current live placements. Respect matching inline code fences in tags. Limit sketch warnings to text formats. Preserve inline Markdown emphasis with edge spaces outside delimiters and escape UTF-16 controls including both Unicode separators. Retain older owner, title and URL protections. No canvas edits.

## Docs S02 S03 IX-24 IX-25 BL-10 ST-07 · 2027-01-01

`DocsInlineTags.scan` excludes equal-length backtick code spans via `inlineCodeRanges` instead of a single-backtick regex, so double/triple spans hide tags even with literal backticks inside; URL/math/link exclusions and fence handling remain. Hosted `DeepSeekInlineTagCodeSpanTests` and portable guard added; Apple execution remains open.

## Docs E03 E04 CL-102 CL-103 ST-07 · 2027-01-01

`DocsViewReferenceInspector.inspect` now reads latest summaries per ID (`NoteCardSummary.latestByID`) before skipping deleted/loading notes, preventing duplicate/stale revisions from inflating placement counts or reporting false unreadable notes. Hosted `DeepSeekCollectionInspectorTests` covers both cases. Apple execution remains open.

## Docs G05 IT-14 S04 ST-07 · 2027-01-01

`DocsExportPayload.inlineText` applies Markdown emphasis markers (`**`, `*`, `~~`, `<u>`) to normal and grouped code runs using the same scoped font/strike/underline projection as HTML, preserving safe backtick fences and escaping. Hosted `DeepSeekExportEmphasisTests` and portable guard added; Apple execution remains open.

## Docs E03 E04 CL-109 CL-101 ST-07 · 2027-01-01

`CollectionEditingSession.apply(.docsPage)` now updates the edited record before field schema changes; removing an option cleared in the same record save succeeds, while `store.save` validation still rejects options used by any other record. Package `DeepSeekCollectionEditingTests` covers success/readback and other-record refusal. Apple execution remains open.

## Docs G05 S04 IT-14 ST-07 · 2027-01-01

`DocsExportBuilder.yamlQuoted` scans UTF-16 units to escape YAML-special/control characters while preserving surrogate pairs; Apple execution remains open.

## Docs D02 D01 DT-24 DT-25 ST-07 · 2027-01-01

`VeritasTableObject.hasSameGrid(as:)` now compares `docsColumnIDs` and `docsColumnSummaries` in addition to grid/style/cells, matching fields overwritten by `applyGrid(from:)`. Package `DeepSeekTableGridTests` covers summary/ID/clear changes and identity; Apple execution remains open.

## Docs G05 IT-08 IT-14 S04 ST-07 · 2027-01-01

`DocsExportBuilder.omissionWarnings` emits the sketch-omission warning only for Markdown/HTML/RTF/Plain Text, where sketches are flattened to labels; Word embeds sketch pictures and PDF/PNG render them. Package `DeepSeekExportRegressionTests` covers both sides; Apple execution remains open.

## Docs PF-31 PF-11 PF-30 · 2027-01-01

Build 353 at 0b2167a passed 369 package tests and all 824 Debug and 824 Release simulator methods, including the previous six failures. Its arm64 IPA declared [1, 2] despite the project default. Set the iPad family explicitly at the application and test target level. Verify the generated Release plist in local --full and both CI packaging jobs. The old IPA is unchanged.

## Docs IT-08 IT-14 IX-25 AC-15 · 2027-01-01

Verified DeepSeek through 38abf14. Preserve unowned root media when subpages are excluded, without admitting child-owned or stale anchored content. Quote controls and backslashes in legacy Markdown properties. Exact private board terms precede partial matches only in the legacy lookup path. Modern board identity and revision checks stay in place.

## Docs G05 S04 IT-14 IT-08 ST-07 · 2027-01-01

`DocsExportBuilder.buildMarkdown` frontmatter titles now use `yamlQuoted`, escaping backslash, quote, newline/CR/tab and control scalars so YAML double-quoted scalars round-trip exact titles. Package `DeepSeekExportRegressionTests` covers backslash/control title and normal Roadmap; existing payload JSON frontmatter unchanged. Apple execution remains open.

## Docs G03 S02 IX-25 AC-15 ST-07 · 2027-01-01

`TextBlockSearch.destination` private-board fallback resolves exact body then exact title before phrase-containing fuzzy candidates, so same-title boards cannot steal an exact matched term. Package `DeepSeekSearchDestinationTests` covers exact body/title, fuzzy first-block control and missing term; Apple execution remains open.

## Docs G05 S04 IT-08 IT-14 ST-07 · 2027-01-01

`DocsExportPlan.build` emits root-only orphan media (unanchored table/image, blockID-less file/sketch/link) for whole-document scope regardless of `includeSubpages`; active-page scope still excludes root orphans because orphan arrays are populated only for whole-document scope. Package `DeepSeekExportRegressionTests` covers both positive and active-page negative; Apple execution remains open.

## Docs BK-14 BK-16 DS-19 AC-01 BL-15 BM-18 KA-06 · 2027-01-01

CircleCI 352 on ab8ae7d with Xcode 26.6 passed package and table gates. Debug ran 824 distinct tests, 818 passed and six failed with 13 failed assertions. No Release simulator or IPA. Check the existing manifest identity and digest before the generic filename error while retaining both validations before any write. Four workflow failures shared a prepared-copy helper that only removed slash triggers. Verify exact typed token and offset before comparing the prepared copy. Live cancellation, publication, undo and failed-write assertions stay intact. The narrow-pane test compared unscaled geometry to screen points at 50% zoom. Assert exact scaled right edge, 44-point target and 18-point icon inset at all three zooms. No gesture change.

## Docs DI-12 DI-16 · 2027-01-01

The previous Apple log flagged the synchronous AVAsset playability query. Load playability asynchronously for media previews only. Cancel superseded probe tasks and validate the local URL again after suspension. Keep verified unsupported files available for fallback. Extended the hosted file test with broken MP4, inline preview distinction and removal.

## Docs KA-10 TK-23 WD-04 · 2027-01-01

Use existing Docs translations in Calendar, Daily Notes, Quick Entry, Daily Export and spoken task status and badge names. Keep user-authored badge text and task identity unchanged. No new catalog keys or storage changes.

## Docs IX-25 IX-29 IT-13 DS-07 CL-104 · 2027-01-01

Published Candidate05 ab8ae7d on codex/integration-74 for CircleCI 352. Independently reviewed the DeepSeek 8bbaaef Git delta. Separate stale storage length from an actual divider replacement and confirm a changed sibling with a refreshed index still resolves. Require both exported headers to exist, retaining neutral Parent when hidden and the real title only when shown. Removed a stale private file reference from a projection test comment. No production changes.

## Docs BM-16 BM-18 KA-06 · 2027-01-01

CircleCI 351 on 9cedd53 passed portable, package, table Debug and Release and XcodeGen steps. Simulator compilation stopped at DocsDirectBlocks.swift line 308 before tests or packaging. Reading computed self.index requires a fully initialized layout. Use the existing local snapshot index for the sole-photo subtree check. Retain row ownership, card exclusion, locks, zoom and drop geometry.

## Docs KA-10 DS-04 TK-23 IX-21 CL-104 AC-16 · 2027-01-01

Candidate04 9cedd53 was published on codex/integration-73 for CircleCI 351. Local Candidate05 connects 81 fixed display sites to existing Docs strings in 13 locales. No catalog, command, identifier, action, document, or ink format changes. Updated portable assertions for localized buttons and added checks for matching control labels.

## Docs IX-25 IX-29 IT-08 IT-13 IT-14 DI-12 DI-14 DS-07 · 2027-01-01

Reviewed DeepSeek f5fce6d and a92e66e. Exact UTF-16 paragraphs win before mapping saved dividers to live attachments. Both navigation paths use the resolved range. Decode metadata entities once. Reject credential-bearing and oversized link targets in previews, actions and both export paths without rewriting saved cards. Retain the neutral Parent backlink when Show Title is off. This supersedes the worker claims below about revealing hidden titles and raw URL fallback.

## Docs G05 IT-08 IT-14 ST-07 · 2027-01-01

Hosted `DeepSeekExportParentTitleTests` builds a title/child/body Doc through `DocsExportSource`, asserts the child `pageSectionHeader.parentTitle` is the real document title with Show Title off and unchanged with Show Title on. Apple execution remains open.

## Docs G02 G05 IT-14 DI-12 ST-07 · 2027-01-01

`DocsMediaValidation.safeExternalURL` now matches `DocsWordDocument.link`: http/https with nonempty host, no user/password credentials, and UTF-8 absolute URL length ≤ 8192. Cards with rejected URLs keep their raw text display and are omitted as link targets rather than failing the whole Word export. Package `DeepSeekMediaAndLinksTests` and portable guard cover credentials/length/normal links; Apple verification remains open.

## Docs G02 DI-12 DI-14 IT-12 ST-07 · 2027-01-01

`DocsMediaValidation.decodeBasicEntities` now performs a single UTF-16 scan for the existing basic entity set (`amp/lt/gt/quot/#39/apos/nbsp`), so `&amp;lt;` decodes to literal `&lt;` instead of `<`; emoji surrogate pairs stay intact and unknown/numeric entities remain literal. Applies to both HTML title and description extraction; package `DeepSeekMediaAndLinksTests` covers double-escaped, mixed, emoji and unknown cases. No network or stored-field change; Apple execution remains open.

## Docs S02 IX-25 IX-29 IX-30 ST-07 · 2027-01-01

`DocsContentSearch.Occurrence.resolve` compares the live paragraph after normalizing restored divider attachments to the plain `---` projection, then maps the stored plain relative range onto the live UTF-16 attachment range; paragraphs without dividers keep direct offsets. Hosted `DeepSeekSearchDividerTests` and portable output/search guard cover the unchanged-note divider hit and negative owner/text cases. Apple execution remains open.

## Docs G05 IT-08 IT-14 AC-11 ST-07 · 2027-01-01

`DocsExportSource.fragments` always supplies the actual document/active-page title to `DocsExportPlan.build`; Show Title controls only the main title rendering in payload/renderers. Child page back-link labels therefore carry the real parent title even when Show Title is off. Portable guard `test_deepseek_output_search.py` locks this. Apple output verification remains open.

## Docs CL-99 CL-104 DS-04 TK-23 WD-04 IX-21 BL-14 AC-16 KA-06 · 2027-01-01

Reviewed Gemini 7181391, fbadf3e and 39c6be2. Integrated Gallery and Board summaries, record targets, style filtering, task and planning counts, Quick Open, equation labels and page card contrast. Kept collection navigation and template repairs. Shared the field summary, expanded lane controls and placed equation targets inside the button. Use public collection initialization for stale revisions, locale-aware assertions and main actor view tests.

## Docs BM-03 BM-12 KA-06 · 2027-01-01

Frozen 511b627 on codex/integration-72 passed CircleCI pipeline 358 job 350 portable, package and table checks. The iPad simulator test target failed compilation before execution. No IPA. Use CGFloat.nan and CGFloat.infinity in GeminiP1GeometryTests to select the intended CGPoint initializer. Preserve invalid-input and recovery assertions. No application change.

## Docs CL-99 CL-109 IX-25 KA-06 · 2027-01-01

Route saved and deleted feedback through the same placement, view and pane token as selection. Clear hidden selection, retain filters and scroll offsets, and consume each result once. Reuse the outcome handler across sheets and expanded views.

## Docs CL-91 CL-94 CL-109 IX-25 · 2027-01-01

Permit a hidden Find hit to open only by exact record ID in the same collection revision and saved view. Use single-record navigation and disclose hidden membership. Confirm visibility before restoring selection.

## Docs TK-10 TK-12 TK-17 TK-27 · 2027-01-01

Track unreadable owners separately. Reserve actual pending slots and protect delivered alerts even on a cold start. Live edits, successful reads, owner removal and explicit opt-out supersede protection. Retain the Inbox guard.

## Docs BK-16 IX-06 TK-27 ST-07 · 2027-01-01

Serialize cache upserts and removals with the note writes. Cold callbacks rebuild from current owners, including pending notes, without forcing an early save. Preserve the existing legacy restore owner comparison.

## Docs CL-99 CL-109 CL-117 · 2027-01-01

Keep record title identity shared with DocsRecordDraft and visible fields in presentation order. Provide separate Open Record in the pinned row menu and accessibility actions with the exact group and index.

## Docs DT-03 DT-04 DT-25 DT-26 DS-02 DS-08 KA-06 · 2027-01-01

Reviewed Gemini C01 D01 D02 through a6df84f. Use one source, completion, address and locale match for the grid and formula editor. Speak the active source while waiting and retry error announcements when composition or dragging ends.

## Docs BK-16 IX-02 IX-04 TK-27 ST-07 · 2027-01-01

VisionOCRIndexer compares the filename owner before indexing. Incomplete startup scans skip pruning. Explicit rebuild checks documents before deleting search data, clears rows and signatures transactionally and reports preflight failures to Settings. Typed signature v5 refreshes Docs. Drawing formats and standalone recognition are unchanged.

## Docs CL-117 CL-105 CL-114 CL-109 ST-07 · 2027-01-01

DeepSeek test-only coverage on `deepseek/docs-72`: `CollectionProjectionOrderTests` verifies hidden B ordering/filtering, primary/grouped/peer width dictionaries and schema-7 round-trip; `Regression/test_deepseek_p4_projection.py` guards shared visible-field projection in `DocsCollectionTable` header, rows and footer plus per-view width isolation. Production source and the CL-117 `visibleFields` fix are unchanged. Apple execution and P4 device checks remain open.

## Docs BM-03 BM-04 BM-12 BM-18 BM-19 DS-21 KA-06 DI-17 · 2027-01-01

DocsDirectReflowGate is owned by each editor flush box. Both the entering recognizer and overlay protect a layout during interaction. The final owner schedules one measurement against current anchor positions. TextKit contentFrame now supplies the editing band too.

## Docs TK-20 KA-10 · 2026-12-31

`gemini/docs-ui-02` adds UI-only `App/Sources/Editor/DocsTemplatePresentation.swift` driving modern Docs `DocsTemplateGallerySheet`, `DocsTemplateThumbnail`, and `DocsTemplatePreview` (M6c in `App/Sources/Editor/DocsSourceAndSketch.swift`). Through Checkpoint 03 (`4b086eb..HEAD`), it separates loading, empty library, neutral `.incomplete(count:)` read-failure states, and filtered no-match states (never asserting definitive misses or empty-library advice while `readFailureCount > 0`, and guarding scan publication by `scanAttempt`); tracks personal previews with per-attempt `DocsTemplatePreviewRequest` + `DocsTemplatePreviewLoadState`; separates `.preview`/`.source`/`.insertion`/`.designation` stale errors (guarded preview exit back to refreshed list on stale source, close/reopen guidance + `destinationStale` retry gating on stale destination); restores raw stored-title `localizedStandardCompare` ordering with UUID tie-break only for `.orderedSame`; adds 102 additive 13-locale `stringUnit` entries to `App/Docs.xcstrings` (64 → 166 keys; existing 64 unchanged); searches localized display copy alongside canonical English descriptors with diacritic/case/width-insensitive matching; preserves literal user titles and canonical IDs; and applies adaptive narrow-pane/Dynamic Type/VoiceOver layout refinements matched to Craft V52 (`RPReplay_Final1798180751.MP4`, 6–41 s). No model, storage, Classic, Daily, or handwriting changes.

## Docs BK-16 BK-11 BK-14 TK-27 ST-07 · 2027-01-01

VeritasLibraryStore validates note identity on read, recovery and deletion. FilesFolderBackupManager checks logical filenames for legacy restores. The derived links and tags index reuses stamped entries only after checking the file generation.

## Docs IT-18 DI-17 · 2026-12-31

For automatic Word preview and explicit export, DocsWordDocument writes an OPC part name with a leading slash and DOCXParser resolves the corresponding relative ZIP member before looking up image relationships. WordUndoTextView routes direct modern body keys through the existing preflight with a synchronous echo check.

## Docs CL-117 CL-105 CL-114 CL-109 ST-07 · 2026-12-31

`DocsCollectionTable.positionedRow` now passes the authoritative `visibleFields` projection (`projection.result.fields`) to `dataRow`, matching header, widths and footer. This corrects the simulator scope error at line 477 without changing hidden-field filtering, presentation order, grouping, sorting, widths or persisted row order. Apple build verification remains open.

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

Ordinary pushes on codex/craft-tables use GitHub macOS 26 for portable, package Debug and Release, isolated table Debug and Release, XcodeGen, iPad simulator Debug and Release, and unsigned Release build before packaging. CircleCI is opt-in on this branch only. Preserve result directories under build/artifacts.

## Docs Q05.1 · ST-07 KA-06 KA-10 BK-14 WD-03 BM-18 IN-11 · 2026-12-31

Q05.1. All 37 work orders reached with this report. Six phases have a first pass across every order, F and S remain partial and Q is open. Zero phases have full device acceptance. See [candidate review](docs-candidate-review.md). Source 28a4853, 595 cases, 176 comparisons, 21 excluded and 155 unverified. No safe integrated binary confirmed.

## Docs Q03.4 · KA-10 KA-04 TK-08 TK-19 TK-22 · 2026-12-31

Comparison 152. The Tasks workspace now localizes the primary controls, completed switch, empty heading, filter strip, filter picker, grouping and order labels. Keep the difference between scheduled today and any date today. Raw IDs, sorting, user titles, query content and persistence remain unchanged.

## Docs Q03.3 · KA-10 KA-04 BM-03 DI-01 · 2026-12-31

Comparison 152. Added 21 command names for navigation, pane controls, recording, editing and history to the dedicated catalog. The existing Docs icon helper uses the same local text for help and accessibility. Updated equivalent Page Style and Select Block buttons. Command routing and shortcuts stay unchanged.

## Docs Q03.2 · KA-10 KA-04 TK-08 WD-04 CL-96 · 2026-12-31

Comparison 152. The supplied localization inventory names English and twelve other locales. Original Docs strings now cover five Library entries and four matching sheet titles. App/Docs.xcstrings uses a dedicated table and manual keys. English fallback stays independent of stored content and identifiers. No external strings or tooling copied.

## Docs Q04.3 · WD-03 IN-11 PF-30 ST-01 ST-06 KA-06 · 2026-12-31

WD-03. The published main actor clock delivers synchronously. Updating the highlight in the same delivery prevents a queued task from repopulating a cleared renderer after cancellation. Dismantling still flushes native ink first. Keep the 50 ms highlight threshold and existing incremental display invalidation. No ink geometry, persistence or renderer changes.

## Docs Q04.2 · WD-03 AC-15 AC-17 DI-16 KA-06 IN-11 · 2026-12-31

WD-03. Two documents may share a deduplicated audio URL. Key the shared player by document UUID and URL, changing ownership only after successful start. Scope the inspector, banners, Focus, preview pause and return, private board exit and canvas clock to that document. An explicit play in the peer can still switch tracks. Preserve native capture, seeking, rates and offline file lookup.

## Docs Q04.1 · WD-03 AC-15 AC-17 IN-11 UN-01 KA-06 · 2026-12-31

Q04.1. WD-03 reopened by source inspection. The G03 Stop guard did not cover new stroke metadata or flow boxes. The shared provider captures the receiving directory and rechecks recorder ownership at sampling. Flow text keeps its existing meter time only for the owner. Both native writing paths still consume the same callback. No redraw, drawing mutation, writer, clock or history changes.

## Docs Q03.1 · BM-03 BM-04 BM-12 BM-18 KA-01 KA-04 KA-06 KA-08 KA-09 · 2026-12-31

Q03. Reconciled the private comparison and decision records against 3987d89. Of 176 comparisons, 155 lack matched proof and 21 are outside this delivery. Zero matched. All four P1 traces remain open. The 59 source identities and selected frames do not prove replay or gesture parity. Added a read-only validator with no private data in Git.

## Docs Q02.1 · IT-19 PF-30 KA-07 ST-07 · 2026-12-31

Q02 discovered that the isolated table and Collection suite staged MarkdownImporterTests without its new TextBundleReview dependency. Include the real source and verify its staged bytes. Inspected both CI workflows and tool availability. Python 3.11.9 on Windows. No swift, swiftc, xcodegen, xcrun or xcodebuild. No CI triggered.

## Docs Q01.1 · BM-03 BM-04 BM-12 BM-18 BM-19 · 2026-12-31

Comparisons 61–62. Reopened BM-18 by source inspection. The last changed event could precede a row crossing or reversal delivered only at lift. The old lift recalculated horizontal intent but reused stale multi-row membership. Use the same stage conversion, gaps and sweep in both paths. Preserve the last valid range off-row and retain current lease checks and cancellation. No threshold or caret indentation changes.

## Docs S05.1 · KA-08 IT-01 TK-18 · 2026-12-31

S05. Inspected targets, entitlements, plist, launch, Settings and Calendar. Documented provider decisions for 24, 32, 33, 54, 146, 147 and 150. Preserve internal links under 53. Leave 148, 149 and 158–176 outside scope. No integration enabled.

## Docs S04.29 · IT-21 BK-15 BK-14 IT-15 UN-01 · 2026-12-31

Comparison 154. Add an isolated recovery test for a checked v2 archive and two same-owner revisions. Attempt a mismatched owner and injected low budget before scratch restoration and compare the live note and both audio blobs. No production history writer, automatic backup, retention or restore action. S04 outputs 37, 137, 140, 144 and 156 have first passes. The remaining three are gated.

## Docs S04.28 · IT-20 IT-19 IT-15 BK-14 · 2026-12-31

Comparison 136. Accept supplied Markdown and TextBundle members for in-memory review. Return one outcome per source and distinct outcomes for ambiguous identities, failed inputs and verified retries. Bind retry keys to source, destination and ordered member bytes. No live import, provider, ID persistence or cross-tool workspace reconstruction.

## Docs S04.27 · IT-19 IT-12 IT-15 BK-14 · 2026-12-31

Comparison 134. Inspect bounded in-memory TextBundle v2 Markdown packages without opening file paths. Reject aliases, malformed names, multiple bodies, transient packages and missing direct attachments. Recognize standalone Docs attachment lines outside fenced code, leave unsupported syntax literal and list unreferenced files. No importer registration or Library changes.

## Docs S04.26 · CL-116 CL-115 IT-16 · 2026-12-31

Comparison 140. Expose direct media only after choosing Complete Collection, Markdown, One File per Record and Include Attachments in ZIP. Reset consent on scope or format changes. Disclose IDs, originals and excluded data. Reuse checked public records, validate the final revision after staging and discard stale output. Ordinary CL-115 files stay text only.

## Docs S04.25 · CL-116 CL-115 AC-10 IT-14 · 2026-12-31

Comparison 140. Reuse the Docs photo compositor and bounded sketch export with verified in-memory record assets. Fail the entire archive for unreadable markup. Include generated PNGs only. No changes to live PencilKit or canvas data.

## Docs S04.24 · CL-116 CL-115 IT-16 · 2026-12-31

Comparison 140. Build an isolated archive member list for direct files and recordings from an explicitly complete Collection. Use generated relative paths and record folders, validate exact hashes and file sizes and bound member count and total bytes. No asset access from ordinary files, saved views or Library roots. No UI yet.

## Docs S04.23 · CL-115 CL-82 IT-14 · 2026-12-31

Comparison 140. Collection records may contain a page without a single property. Allow an empty property vector for explicit complete output, synthesize a numbered heading and include the body once. Retain the saved-view refusal for no visible fields.

## Docs S04.22 · CL-115 CL-82 CL-83 IT-14 · 2026-12-31

Comparison 140. Keep ordered property pairs and add aligned field types only for the projected columns. Include stable record IDs only for Complete Collection with properties enabled and disclose scope in the sheet. Preserve view privacy, numbered filenames and plain output.

## Docs S04.21 · IT-18 IT-08 IT-14 CL-82 · 2026-12-31

Comparison 137. Enable Word in the existing Docs format picker. Offer paper, orientation, numbering and subpage controls. Use a content-only readback preview with pictures listed separately. ZIP assembly and import parsing for preview run off the editor actor. Use exactly reviewed bytes and retain pane, saved-view and owner checks before sharing. No new dependency.

## Docs S04.20 · IT-18 IT-14 IT-08 CL-82 · 2026-12-31

Comparison 137. Project scoped runs and section headings, editable cell text, explicit saved-view previews, verified flattened images and sketches, visible captions and web cards. Equations and code retain source. Use file and board labels only. Fail on unavailable previews or media. No import or delivery changes.

## Docs S04.19 · IT-18 IT-14 AC-10 · 2026-12-31

Comparison 137. Repaint flattened images into PNG with ordinal internal names, constrain dimensions to page and media budget and require exact readback for each placement. No source filenames, editable layers or image metadata copied.

## Docs S04.18 · IT-18 IT-14 IT-08 · 2026-12-31

Comparison 137. Generate editable Word tables from rectangular cell text, with a repeating first row, explicit limits and independent table separation. Pair subpage bookmarks and returns using local ordinals. Reject missing targets and unsafe web links. No document IDs enter the package.

## Docs S04.17 · IT-18 IT-16 IT-14 IT-12 · 2026-12-31

Comparison 137. Add a bounded document package with XML-safe runs, tabs, line and page breaks, margins, orientation and optional page numbering. Use the existing ZIP reader and independent import parser for readback. No UI exposure or external libraries in this part.

## Docs S04.16 · IT-17 BK-14 PF-30 · 2026-12-31

Comparison 156. Open Settings, Connected Services, Storage & Cleanup, Library Usage. Show local saved sizes and distinct files separately from active counts and repeated references. Disclose exclusions and incomplete scans. Refresh explicitly and reject stale responses. Keep the current provider dashboard and cleanup actions unchanged.

## Docs S04.15 · IT-17 IT-15 BK-14 PF-30 · 2026-12-31

Comparison 156. Keep the existing backup dashboard. Measure saved local note and Collection JSON, shared hash-named files, other assets and stickers once. Count repeated active Doc references separately. Skip symlinks, recovery and private record stores. Flag unreadable and over-32 MiB Doc bodies without treating them as unused. No provider, cleanup or write calls.

## Docs S04.14 · IT-16 IT-08 WD-17 BK-14 · 2026-12-31

Comparison 144. Long-press a populated folder or All Docs to review exact ZIP members. Include subpages only by choice. Disclose text-only limits. Require active pane and operation before and after staging. Reuse the Calendar owner checks, hide from private draft contexts and discard on changed selection or cancellation.

## Docs S04.13 · IT-16 IT-15 IT-14 BK-14 · 2026-12-31

Comparison 144. Stage only reviewed Markdown and explicit subpages. Read closed Docs against one snapshot and check their hashes and catalogue again. Re-render mounted values before handoff. Discard staged output on failure. Work on stored files and ZIP encoding runs outside the editor actor. Limit files to 8 MiB individually and 64 MiB combined.

## Docs S04.12 · IT-16 IT-15 BK-14 IN-11 · 2026-12-31

Comparison 144. Added a read-only Library method for closed text Doc export and a revision comparison on existing snapshots. Require exact file hashes, regular files, correct owner and no pending writes. Exclude deleted Docs, drafts, boards and templates. No loader changes or new persisted fields.

## Docs S04.11 · IT-16 IT-08 IT-14 BK-14 · 2026-12-31

Comparison 144. Construct a ZIP32 archive only from reviewed in-memory members. Detect path aliases and file versus directory collisions in either order. Verify names, order and payload with the separate FileParsers reader. No disk enumeration, imports or encoding changes to existing backups.

## Docs S04.10 · IT-16 IT-08 IT-14 BK-14 · 2026-12-31

Comparison 144. Plan a selected subtree or all active Docs through the existing rail tree. Reject missing and duplicate ancestry, oversized batches and deep paths. Prefix safe components with independent file and folder ordinals. Keep empty groups out of text exports. Existing browsing and mirror settings are unchanged. No delivery yet.

## Docs S04.9 · CL-115 CL-82 CL-83 CL-86 · 2026-12-31

Comparison 140. Enable One File per Record only in explicit Markdown exports of public Collections. Keep single-file output as default and use scope-sensitive metadata. Share Files discloses the text-only scope and uses checked temporary files. Discard on cancellation or stale generation. No changes to ordinary note exports or Collection editing.

## Docs S04.8 · CL-115 CL-82 CL-83 CL-86 WD-17 · 2026-12-31

Comparison 140. Reuse the temporary file writer and scoped cleanup from Daily Notes. Verify every output byte, stop on cancellation and reject a changed Collection after all files are staged. Discard the batch on failure. No duplication of file-writing logic or model changes.

## Docs S04.7 · CL-115 CL-82 CL-83 CL-86 · 2026-12-31

Comparison 140. Carry the existing library record-draft indicator into its CollectionStore handle in memory only. No Codable, on-disk or write behavior changes. Check public provenance, selected view and matching saved value before projection. Re-read after rendering and reject changes or cancellation.

## Docs S04.6 · CL-115 CL-82 CL-83 CL-86 · 2026-12-31

Comparison 140. Reuse the existing saved-view and complete projections. Emit stable ordinal filenames and optional YAML frontmatter with ordered JSON-quoted property pairs. Exclude record bodies in saved-view scope. Explicit Complete keeps existing field and body disclosures. No asset lookup, relationship traversal or draft reads. Limit to 1000 files, 8 MiB each and 64 MiB total.

## Docs S04.5 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Comparison 37. Open Export Daily Notes from the Calendar display menu. Start on the selected date, list exact Markdown filenames, disclose title, date and attachment scope, and default subpages off. Only Share initiates staging. Cancel or stale requests discard the batch. Reuse the existing activity sheet for the Library and Docs Calendar.

## Docs S04.4 · WD-17 WD-12 IT-08 BM-08 · 2026-12-31

Comparison 37. Register an optional read-only snapshot on each existing Doc editor. Resolve the selected owner through the current Calendar operation and reject duplicate, draft, retired, missing, uncommitted or marked-text owners. Match visible rich text with the saved plain projection. Keep tasks, navigation and peer focus independent.

## Docs S04.3 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Comparison 37. Reuse checked temporary staging with a 366-file and 64 MiB batch budget. Yield between notes. Re-render the selected values for byte comparison before delivery. On cancellation, mismatch or read failure, discard only the private temporary UUID directories from this batch. No Files-provider writes or backup changes.

## Docs S04.2 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Comparison 37. Resolve mounted Docs through a required live source and closed Docs through the checked folder reader. Verify owner identity, civil day, deletion and template status. Render independent UTF-8 Markdown with date frontmatter, explicit subpage scope, no Collection records and an 8 MiB per-note output cap.

## Docs S04.1 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Comparison 37. Derive an inclusive list from DailyNoteIndex. Skip missing days and deleted revisions. Preserve distinct restored owners under a stable ordinal suffix without putting titles or raw IDs in filenames. Reject reversed dates. No file or document writes.

## Docs S03.11 · AC-20 AC-05 AC-16 IT-12 · 2026-12-31

Comparisons 58 and 130. Measured test-only label frames and directed edges in left-to-right or top-down layout. Bound the vector PDF page to 1024 points per axis. Keep exact code source as the app fallback. No third-party library or shipping renderer.

## Docs S03.10 · AC-20 AC-05 AC-16 IT-12 · 2026-12-31

Comparisons 58 and 130. D04.3 requires a distinct approved diagram representation. Keep ordinary code blocks literal. Assess the offline grammar and failure states in a test-only Swift experiment. Limit a directed chain to twelve nodes and 4096 UTF-16 units. Reject markup, directives and external references. No third-party dependency or runtime integration.

## Docs S03.9 · AC-19 AC-03 BM-09 BL-10 · 2026-12-31

Comparisons 69 and 131. Draw only fully visible, exact single-line formula glyph ranges using the existing typesetter and baseline. Keep original text on partial runs, wrapping, undersized space, parse failures, composition, search or native selection. Refresh only selection boundaries with nearby delimiters. No layout or storage mutation. Preserve fold positioning, clipboard, history and plain source.

## Docs S03.8 · AC-19 AC-03 BM-09 BL-10 · 2026-12-31

Comparisons 69 and 131. Identify whole double-dollar expressions in visible ordinary paragraphs using exact UTF-16 ranges. Leave selections, active editing, links, attachments, code, escaped delimiters, ordinary currency, environments and long inputs literal. No attachments or attribute mutation.

## Docs S03.7 · AC-19 IX-24 BM-09 · 2026-12-31

Comparisons 69 and 131. Exclude paired inline math before legacy single-dollar runs when collecting tags. Allow tags after an inline expression at line start. Preserve existing multiline fence exclusion and UTF-16 locations. No index schema change.

## Docs S03.6 · AC-19 AC-03 BL-10 BM-09 · 2026-12-31

Comparisons 69 and 131. The explicit formula sheet previously stripped one delimiter on each side even for double-dollar notation. Match complete double pairs first. Keep an existing single pair, use double delimiters for new expressions and reject embedded delimiters and malformed arguments. Store only ordinary editable text. No persistent baseline or attachment.

## Docs S03.5 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Comparison 132. Support two nonempty columns in cases with a single brace and left alignment. Preserve whitespace and multilingual characters in literal text commands. Reject nested formatting, escaped commands and multiline literal arguments. Add Cases and Matrix snippets. No new storage or runtime dependency.

## Docs S03.4 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Comparison 132. Support aligned and align* rows with exactly one alignment mark per row. Permit a missing first expression before the mark. Use a shared right and left alignment axis without matrix borders. Retain malformed matrix rejection and existing bounds. Add a selectable Align snippet.

## Docs S03.3 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Comparison 132. Parse matching matrix, pmatrix, bmatrix, vmatrix and Vmatrix environments. Limit both axes to 12, retain depth and input limits and reject missing cells and mismatched widths. Measure cells, column widths and row baselines before drawing. Preserve source-only storage and the existing image envelope.

## Docs S03.2 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Comparison 132. Parse a bounded degree and radicand instead of treating the opening bracket as the square-root argument. Retain plain roots, original source, invalid-input errors and depth and size limits. Share the measured radical drawing path across block, preview and PDF.

## Docs S03.1 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Comparison 132. Existing row layout advanced horizontally for each script. Opposite adjacent scripts now share one column in either order. Use measured heights for clearance around nested fractions. Retain the single-script path, bounds, source, PDF and fallback. No dependency or persistence change.

## Docs S02.33 · BM-24 BM-05 BM-08 BL-10 BK-14 · 2026-12-31

Comparison 66. Add Move to Document to Actions for eligible direct text ranges. Reuse the existing picker, peer checks and publication, validating exact range, IDs, route, zoom, locks, revision and lift state after scanning. Suppress the selection slash shortcut while the picker is in front. Preserve local Move To.

## Docs S02.32 · BM-24 BM-01 BM-08 BL-10 BK-14 · 2026-12-31

Comparison 66. Add Another Document to Move To. Recheck the originating editor, live snapshot, journal baseline, selection session, both revisions and active Doc links before publication. Only then update the destination through the host and install the source in one history step. Reject drafts, templates, open peers and unsupported ownership. No new storage format.

## Docs S02.31 · BM-24 BM-01 BM-08 BL-10 · 2026-12-31

Comparison 66. Show only eligible destinations and search by folder or title. Use identity for dispatch even when titles match. Require explicit destination confirmation, describe source-only undo, lock re-entry during checks and surface errors. No editor entry until live selection and peer validation are connected.

## Docs S02.30 · BM-24 BM-08 BL-10 BK-14 · 2026-12-31

Comparison 66. Use the existing task snapshot and restore publication API for ordinary Docs only. Check catalog, both disk revisions, pending saves, mounted destinations and complete normalized source. Stage destination, source and summaries under the existing before-image marker and verify each replacement before removing the marker. No new storage format or standalone writes.

## Docs S02.29 · BM-24 BM-01 BM-08 BL-10 · 2026-12-31

Comparison 66. Render a prospective destination first. Keep block identities, inline runs, order and relative links. Guard ID conflicts and incoming local links. Apply the source removal with TextBlockPlan and verify ownership lists, rich text, identity and link readback on both candidates. No disk write.

## Docs S02.28 · BM-24 BM-01 BM-08 BL-10 · 2026-12-31

Comparison 66. Existing Move To handles a local outline. Define the cross-Doc selection separately for plain and styled siblings. Exclude structured content, attached rows, tasks, trash, the source and mounted destinations. Keep internal references distinguishable from incoming references that would become stale. No publication yet.

## Docs S02.27 · BM-23 BM-03 BM-04 BM-08 BL-10 · 2026-12-31

Comparison 65. Scope the UIKit secondary click recognizer to indirect pointer input on the modern direct selection surface. Recheck hit, layout, locks, selected identities and active gesture before dispatch. Keep primary tap, sweep, pull, hold and native editing separate.

## Docs S02.26 · BM-23 BM-15 BM-08 BL-10 · 2026-12-31

Comparison 65. A keyboard slash opens an explicit selection command on the active direct bar for mergeable rows. Return accepts, Escape cancels. Remove the shortcut while editing a group title or showing page and delete prompts. Selection changes dismiss it. Ordinary text input and existing slash insertion stay independent.

## Docs S02.25 · BM-23 BM-09 BM-08 BL-10 · 2026-12-31

Comparison 65. The native Blocks edit menu supports a whole range of visible sibling paragraphs, including selections through a final terminator. Partial text, hidden or preview rows and single blocks keep existing text actions. Recheck input, owner, generation and selection when the action fires and after the reference scan.

## Docs S02.24 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Comparison 65. Offer the same eligible action under Group in the modern organizer. Keep Group, Ungroup and child actions available separately. Check selection and session again after the scan, disable re-entry and surface errors inside the organizer.

## Docs S02.23 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Comparison 65. Keep Group as Page and Section. Offer Merge Into One Block for eligible direct selections. Check the current route, pane, snapshot, selection, anchor map and edit generation before and after the saved and live Doc backlink scan. Recheck mounted links. Prepare, persist and publish once through the existing undo path. In a Collection the enclosing record retains save ownership.

## Docs S02.22 · BM-23 BL-10 BL-07 · 2026-12-31

Comparison 65. Reject incoming links from another Doc to identities that would disappear, and incomplete backlink results. Decode the candidate through the existing RTF and insertion readers. Compare precise UTF-16 content and link ranges and destinations before returning it. Original note remains untouched.

## Docs S02.21 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Comparison 65. Prepare a value copy using the first identity, paragraph styling and base size. Keep emphasis, outgoing links, untouched text and the last terminator. Redirect same-Doc links to consumed rows. Shift later anchored tables, photos and Collection references only by the actual UTF-16 contraction. No publication yet.

## Docs S02.20 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Comparison 65. Group and Ungroup operate on hierarchy. Add an independent merge eligibility check for one contiguous range of two or more sibling paragraphs. Reject structural metadata, task markers, lists, embedded content and row attachments. No write or command yet.

## Docs S02.19 · BM-22 BM-15 BL-10 · 2026-12-31

Comparison 71. Keep SwiftUI title editing, styling, wrapping and saving. Observe only while the modern title owns focus. Check native first responder, window, overlap, exact text, selection, composition, pane, route and edit generation. Use native selection and insertText for one explicit choice. No delegate replacement. Unknown shortcode text remains literal.

## Docs S02.18 · BM-22 BM-15 IX-23 BL-10 · 2026-12-31

Comparison 71. Use the existing inline suggestion position and keyboard command priority. Re-evaluate only bounded typed tokens. Exclude composition, links, code fonts, object content, anchors and hidden rows. Verify pane, owner, generation, caret, route, edit and token on choice. Escape leaves text as entered. Use one existing attributed edit for history and caret, preserving ordinary Return until highlighted. No new recognizer or storage.

## Docs S02.17 · BM-22 BM-15 IX-23 · 2026-12-31

Comparison 71, BM-22 and the [Craft emoji guide](https://support.craft.do/en/write-and-edit/formatting/emoji). Use an explicit colon-code token bounded to 64 ASCII code units, grapheme-safe selection checks, standard aliases and local Unicode names from the existing card catalogue. Prefer exact and prefix choices. No replacement on typed delimiters. Keep the system keyboard and card picker unchanged.

## Docs S02.16 · IX-25 IX-30 IT-09 · 2026-12-31

Comparison 48. Read each referenced Collection once per owner and project views in placement order. Mix visible field values with Doc terms and exclusions. Discard owners whose complete view cannot be evaluated. Keep a revision per placement and re-read before navigation. Cancel stale openings on query or Collection changes. Use only a proven placement block, with owner fallback for ambiguous serialized divider offsets. Record bodies remain in scoped Find.

## Docs S02.15 · IX-25 IX-30 IT-09 · 2026-12-31

Comparison 48. Use only the Collection and saved view referenced by a placement. Validate identity, deletion, schema, filters, visible columns and visible board groups. Include all visible rows within an explicit work bound. Exclude record bodies, relation traversal, hidden fields and filtered lanes. Carry placement identity and revision for revalidation. No writer changes.

## Docs S02.14 · IX-25 IX-28 IX-30 · 2026-12-31

Comparison 48. Show folder paths, reuse Quick Open identity suffixes for identical names under the same path and avoid repeating a matching title as the excerpt. Hold the exact displayed hit during taps. An older row action cannot open a replacement at the same list index.

## Docs S02.13 · IX-25 IX-26 IX-30 · 2026-12-31

Comparison 48 and Clip 12. Carry the expected body paragraph and relative match only during the synchronous checked navigation call. Bind it to the exact jump address, rebase in receiving TextKit storage after divider restoration and reject changed text, a different owner or a newer composition. Existing ordinary and tag jumps retain their original behavior.

## Docs S02.12 · IX-25 IX-28 IX-29 IX-30 · 2026-12-31

Comparison 48. Make destination search and owner-wide content search separate tabs. Keep four-finger entry, keyboard navigation, tag mode and the typed query. Read active unsaved owners and eligible closed Docs. Suppress cancelled or stale results. Revalidate owner, match and selected block before closing. Highlight an exact local paragraph range, route other stable blocks through the existing pane transaction and open owner-level matches at the Doc. Linked Collection record search remains in Find.

## Docs S02.11 · IX-25 IX-28 IX-29 IX-30 · 2026-12-31

Comparison 48. Resolve the latest active summary per ID, accept unsaved live snapshots, skip a mounted owner without a usable snapshot and load other Docs off the UI thread. Reject mismatched IDs, private boards, record draft stores, deleted and non-Docs owners. Keep unrelated results, report incomplete owners and propagate cancellation. Rank title matches first.

## Docs S02.10 · IX-25 IX-28 IX-29 IX-30 · 2026-12-31

Comparison 48. Quick Open destinations cannot answer an owner-wide query. Add a separate read-only matcher for one Doc, including title, rich body lines, tasks, content sources, supported embedded board metadata, cells and media labels. Keep phrases within a field, require positive terms anywhere in one owner and reject late exclusions. Count distinct matching sources and capture a stable relative body occurrence. No OCR, shared index or persistence edits.

## Docs S02.9 · IX-24 IX-29 TB-21 · 2026-12-31

Comparison 48. Enforce an aggregate pattern budget for raw and formatted cells in scope. If a later cell fails, discard the combined navigation list and disable both replacement commands instead of reassigning the selected match. Expose a table-specific problem in the inspector. Keep ordinary literal and Classic paths.

## Docs S02.8 · IX-24 IX-25 IX-29 · 2026-12-31

Comparison 48. A large record field or block source could masquerade as a clean miss. Count incomplete scans once per record even with repeated placements. Keep the first valid later property, preserve unrelated targets and disclose incomplete source, attachment or title coverage. The read-only secondary lookup has an aggregate time bound.

## Docs S02.7 · IX-24 IX-29 BL-10 TB-21 · 2026-12-31

Comparison 48. Require the exact displayed body ranges, validate all in-scope source matches, linked text, list markers, table locks, formulas and page cells before publishing. Preserve intervening runs and shift anchors in reverse order. Bound the batch by work, added text, time and cancellation. Any refusal discards the candidate. Use the single checked save, install and Undo path. Literal Find and Classic keep their original actions.

## Docs S02.6 · IX-24 IX-29 BL-10 TB-21 · 2026-12-31

Comparison 48. Stage one exact live range in a copy of the active owner. Revalidate page scope, structure, list prefixes, anchors and cell ownership. Protect links, object boundaries, formulas, derived results, locked and page cells. Shift later anchors, round-trip RTF, then use existing checked saves, record drafts and one structured Undo. Replacement text is literal.

## Docs S02.5 · IX-24 IX-25 IX-29 · 2026-12-31

Comparison 48 and Clip 12. Keep Text as the default. Add Regular Expression to the Find menu with case, whole words, exact accents and current page constraints. Reuse the existing ranges for highlights, activation, table and secondary results. Bound the in-memory compiled pattern cache to eight. Show body errors and prevent pattern edits until replacement validation is in place.

## Docs S02.4 · IX-24 IX-25 IX-28 IX-29 · 2026-12-31

Comparison 48. Compile unquoted regex: terms once, including exclusions. Match fields independently. A malformed or interrupted scan clears tag branches and results, including when the failing term is negative. Preserve quoted operators as literals. Add searchable syntax examples and a destination-wide deadline.

## Docs S02.3 · IX-24 IX-28 IX-29 · 2026-12-31

Comparison 48. Added a Foundation-only matcher for the documented alternatives, date classes and task-ID patterns. Check Unicode scalars before compilation. Limit expression size, alternation, nesting and repetition, reject empty and unsupported patterns, bound input, time and results, check cancellation and return only whole grapheme UTF-16 ranges. No UI or search index changes yet.

## Docs S02.2 · IX-24 IX-25 IX-28 · 2026-12-31

Comparison 48. A leading unquoted hyphen excludes a word or quoted phrase in any destination field. Preserve lone and internal hyphens, literal quoted negatives, incomplete quotes, and exclusion-only filtering. Recheck the query before activation when keyboard Return races onChange.

## Docs S02.1 · IX-24 IX-25 IX-28 · 2026-12-31

Comparison 48, B04 and G01. Match straight or smart quoted phrases inside a single destination field. Preserve ordinary case-insensitive AND terms, punctuation, incomplete literals, aliases, recents, mounted roots and tag routing. Cap input and terms, clear rejected results. No change to Library or handwriting search.

## Docs G05.17 · IT-08 IT-13 IT-14 · 2026-12-31

An 80-character stem could exceed the filename byte limit, hide as a dotfile or include controls. Keep the original 80-character cap, allow at most 200 UTF-8 bytes at complete character boundaries and reserve suffix space including .textbundle. Preserve the actual document title and keep readable backup mirrors opt-in.

## Docs G05.16 · IT-08 IT-14 AC-13 · 2026-12-31

Actual Docs and record sessions pass Assets/<note>. The fallback also ran for a direct Assets directory and could select an unrelated namesake beside Assets. Restrict shared-first lookup to note folders under Assets. Keep other roots local, refuse linked roots, and require an exact reviewed markup entry before flattening a bundle photo. Preserve legacy and content-addressed files.

## Docs G05.15 · IT-12 IT-14 · 2026-12-31

The Markdown bridge counted the full RTF divider token before TextBlockRTF.insert replaced it with one attachment. Count one live UTF-16 unit for each divider. Preserve the RTF tokens and plain representation, empty break rows, separators and all other UTF-16 lengths.

## Docs G05.14 · AC-13 IT-08 IT-13 IT-14 · 2026-12-31

Comparison 143 and V41. Reviewed PDF stretched ink and included off-page extents while TextBundle omitted paper. Render the finite authored page and the same paper view once per output. Center the image at a uniform print scale. Keep valid empty pages, verify the exact bytes decoded and reject missing reviewed assets. No drawing is mutated.

## Docs G05.13 · IT-12 ST-05 · 2026-12-31

Use only local picker URLs. Preserve the early size rejection and independently enforce 8 MiB during cancellable short reads, including an EOF probe. Propagate cancellation and the existing file-size guidance. Preserve security-scoped access and the isolated Markdown flow.

## Docs G05.12 · AC-11 IT-05 IT-12 IT-14 · 2026-12-31

R6 emits an unambiguous standalone marker. Parse that exact line outside code, math and literal metadata, show the count at review and stage one empty native break block for each occurrence. Leave other markup literal. Rendering retains its existing blank sheet rules.

## Docs G05.11 · IT-12 AC-11 ST-05 · 2026-12-31

YAML frontmatter was staged as a single multiline paragraph. TextBlockIndex counts its physical lines, which could misalign subsequent task and source identities. Keep each metadata row literal including internal blanks, retain the warning, apply both construction budgets and support cancellation.

## Docs G05.10 · AC-01 AC-11 IT-12 ST-05 · 2026-12-31

The reader closed a span at the first backtick, even with longer delimiters. Use a cancellable width index and consume matching runs once. Preserve all-space spans and backslashes. Coalesce adjacent code font runs before export and apply the existing literal code face at import. Block fences and offline policy unchanged.

## Docs G05.9 · AC-11 IT-08 IT-12 IT-14 ST-05 · 2026-12-31

Use the same scoped emphasis projection as print. Escape HTML before wrapping portable styles. Delimit single-line Markdown code with a backtick run longer than the selected content, padding the edges where necessary. Keep plain text literal, omit attributed destinations and preserve task prefixes.

## Docs G05.8 · AC-11 IT-05 IT-08 IT-14 ST-05 · 2026-12-31

The reviewed PDF and RTF projection kept emphasis but stripped inline code width. Rebuild monospaced runs from the permitted font traits, respecting the selected UTF-16 slice. Preserve bold and italic without copying link destinations or foreign attributes. Give RTF code and TeX blocks a fixed-width font.

## Docs G05.7 · CL-85 CL-86 IT-05 IT-08 · 2026-12-31

The position helper returned zero for nontext anchors and the text exporter clamped invalid offsets. Check layout and page identity before preview reads. Validate all UTF-16 offsets against the original TextKit body after restoring dividers, before any insertion. Keep valid legacy default positions and stable same-offset order.

## Docs G05.6 · CL-85 CL-86 IT-05 IT-09 IT-11 · 2026-12-31

Manage Collections could deliver status text as an excerpt or outdated values after a concurrent write. Keep status in the manager and stop incomplete file generation. Check unique placements, current note binding and bounded preview values with their revisions before handoff. Keep standard export and backup unchanged.

## Docs G05.5 · CL-82 CL-83 CL-84 CL-86 IT-11 IT-13 · 2026-12-31

Replace the one-time revision check with full equality against the stored item before and after rendering. Require the captured saved view and keep editable JSON complete-only. A generation ID prevents a canceled render from presenting Files or clearing another request. Clarify saved lanes and transient search in disclosure.

## Docs G05.4 · CL-82 CL-85 CL-86 CL-110 IT-05 IT-09 · 2026-12-31

The Manage Collections opt-in note exporter and compact preview used the first three raw lanes. Filter before sampling both the excerpt and its matching record destinations. Count distinct visible records only when lanes are hidden. Preserve multi-membership cards and full evaluator totals. Shared Collection preview values change, no ink or document writes.

## Docs G05.3 · CL-82 CL-85 CL-110 IT-09 IT-11 · 2026-12-31

Comparisons 139 and 141. Standalone saved-view export iterated every evaluated lane. Reuse the board and reviewed Doc visibility rule before deduplicating records. Skip hidden and hidden Unassigned lanes, retain shared visible cards, preserve filters and full evaluation summaries. Complete Collection remains explicit and independent.

## Docs G05.2 · IT-08 IT-09 IT-11 IT-13 · 2026-12-31

The block bar captured disjoint rows, while general shortcuts consulted the underlying text selection. Use a single entry. Give active block selection precedence, verify every visible ID, route, revision, live rich body and ownership and reject stale or partial captures before closing selection. Never widen a failed capture. Keep explicit full backup confirmation.

## Docs G05.1 · AC-11 IT-05 IT-08 IT-11 IT-14 · 2026-12-31

Comparisons 138 and 143. The whole Doc path emitted a label before a hard break, while a disjoint selection dropped it. Emit a nonempty label once within the covered visible row. Retain empty-break coalescing, text-range isolation and exclusion of unselected siblings.

## Docs G04.12 · AC-01 AC-02 AC-03 AC-06 AC-16 · 2026-12-31

Keep a weak reference to the test window before presenting. UIKit may detach the underlying Doc from that window while the full-screen editor is up. Exercise both source types against the owning window and assert the presented dimensions, input, committed body and independent peer. Production UI unchanged.

## Docs G04.11 · AC-01 DI-03 DI-17 AC-16 · 2026-12-31

Clip 10 at 8 seconds identifies both slash choices. Use the recorded labels after matching and expose the typed phrases. Preserve the R2 exact /code block priority above the inline action, a deliberate ordering difference. Keep original Classic labels.

## Docs G04.10 · AC-01 AC-16 DI-17 · 2026-12-31

The panel and shortcut bar set ordinary Mono, backticks used a system face, and the insertion command could style a whole paragraph. Use the existing literal Menlo convention in all modern entries. Preserve emphasis, size, attachments, selection, and ordinary Mono. Toggle back to the body face. Keep Classic and the full code block route distinct.

## Docs G04.9 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

V46 at 7, 13 and 23 seconds and Clip 10 at 11, 30 and 186 show the title at left and brush, language, copy and confirmation at right. Use the leading Code menu for Veritas Wrap, Preview, Cancel and confirmed removal with current metadata. Keep Done and Copy in Reading. Remove the permanent footer. Use the selected palette for controls.

## Docs G04.8 · AC-03 AC-06 AC-16 · 2026-12-31

Update the pinned preview on source and appearance changes. Keep the previous valid expression labeled during malformed input, rerender it for a different appearance and clear it for blank input. Remove redundant equation renders in the view body. The Save action uses only the live source.

## Docs G04.7 · AC-03 AC-06 AC-16 · 2026-12-31

Clip 10 at 370–414 seconds keeps editable TeX below the preview. The Veritas shortcuts always appended. Route shortcuts to the live native input with selection, ownership and marked text guards. Preserve surrounding Unicode, distinguish control words and use the end caret for the initial insertion.

## Docs G04.6 · AC-01 AC-03 AC-06 AC-16 · 2026-12-31

Check active pane and source, detect canonically equivalent byte changes and prepare the same validated body as insertion. For legacy notes without RTF, encode the captured rich body first. A root Doc write must succeed before history, installation or dismissal. Keep enclosing record session durability and Classic routes unchanged.

## Docs G04.5 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Resolution trims unknown IDs and canonicalizes aliases for display. Compare each selected option to its original resolved ID. Keep raw identifiers and legacy fallback unless the corresponding choice actually changes. Clear metadata on removal. Use existing serialization.

## Docs G04.4 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Only the active editable code view handles hardware Tab and Shift-Tab outside composition. Replace a UTF-16 line range once, map both selection bounds and preserve existing terminators. A bare Tab inserts one literal tab. An outdent removes one tab or up to four spaces. Width is a Veritas choice pending measurement.

## Docs G04.3 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Clip 10 at 11 and 30 seconds shows explicit keyboard entry. Do not force focus on presentation. Preview previously dismantled the live editor. Keep the same selectable text storage, disable editing, hide the gutter and active band and restore the previous selection, offset and active keyboard on return. Preserve Reading copy and wrap.

## Docs G04.2 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Comparison 129 and Clip 10 at 18 and 370 seconds. Reuse one content builder for each route and one insertion dismissal path. Limit full screen to modern code and equations. Preserve Classic, Whiteboard Options, all other pickers, the original request and checked Save or Cancel. Split the presentation expressions to limit generic depth per AC-06.

## Docs G04.1 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Comparison 129. Matched all 37 language and 19 theme labels and positions against the reference list. Clip 10 at 113, 135, 186, 214 and 225 seconds shows a bounded menu with a single check and theme samples. Use the existing palette for each letter, follow the selection on reopen and keep the original custom option available. Isolate fixed appearance from Auto. No changes to source or storage.

## Docs G03.16 · AC-13 DI-14 DI-16 CL-112 UN-01 · 2026-12-31

Comparison 128. Flush the body and revalidate unique unchanged Sketch identity after typing and before edit or removal. Require a visible placement and a successful parent save or owned record draft before removing it from the live Doc and publishing history. Keep drawing bytes available for undo.

## Docs G03.15 · AC-13 DI-16 KA-06 · 2026-12-31

Comparison 128. Decode only a validated local drawing. Read once per visible request off the UI thread and bound the rendered image. Show a distinct unavailable state with Retry for missing, unsafe or invalid assets. Recheck the path and bytes on edit. Preserve Drawing and Reading.

## Docs G03.14 · AC-13 DI-16 KA-06 · 2026-12-31

Comparison 128. Inline previews previously dropped the grid and lines. Use one paper renderer and scale page and drawing together. Resolve rules to dark strokes against the fixed white sheet even in dark appearance. Keep editing paper choices and drawing bytes.

## Docs G03.13 · AC-13 DI-14 DI-16 CL-112 KA-06 · 2026-12-31

Comparison 128. V41 at 7, 35 and 55 seconds shows the drawing surface and native tool picker. Use full-screen presentation with canonical saved dimensions, fixed page origin and proportional fit. Existing custom sizes remain intact and rotation does not transform drawing data. Keep Cancel, save retry and undo controls.

## Docs G03.12 · AC-17 DI-16 CL-113 WD-03 KA-06 · 2026-12-31

Comparison 123. Do not switch AVAudioSession to playback during capture. Check play success before updating the visible player. Detach the retired delegate. Revalidate the finishing player and active clock on the main actor to protect a newer track or capture.

## Docs G03.11 · AC-17 CL-113 WD-03 BK-14 · 2026-12-31

Comparison 123. Existing ordinary audio used second-resolution filenames. A quick restart could overwrite a take or remove it on failed start. Keep the conventional name when free and use a UUID on collision. Keep record sessions on UUID names.

## Docs G03.10 · AC-08 AC-15 AC-17 CL-113 KA-06 WD-03 · 2026-12-31

Comparisons 115, 123 and 127. Move active board sessions with their parents on a native swap. Reject displacement of a live board and closing the editor from the peer while a board needs Back. Reject replacement of a recording pane. On ordinary editor dismissal attach the take to the recorded directory owner even after focus changes.

## Docs G03.9 · AC-08 AC-15 AC-17 CL-113 WD-03 BK-14 · 2026-12-31

Comparisons 115 and 123. Select the visible board directory on the shared toolbar. Stop its own take on return and leave peer capture alone. Promote new ordinary private board tracks and record takes to verified shared assets before generating the manifest. Keep existing ordinary legacy references and retain original draft names on partial failure.

## Docs G03.8 · AC-17 CL-113 WD-03 KA-06 PF-30 · 2026-12-31

Comparison 123. Sharing the recorder between panes previously allowed a peer Stop or Play to attach the file to the wrong document. Check the actual take directory for Docs and native pane controls, retain record session scratch ownership and retry, and report failed start. No ink, drawing, timestamp or persistence changes.

## Docs G03.7 · AC-17 CL-113 WD-03 BK-14 KA-06 · 2026-12-31

Comparison 123. The shared recordings sheet previously wrote delayed transcripts to the old row index, cleared existing text on failure and removed by stale position without notifying the owner. Revalidate the exact unchanged recording, cancel publication on dismissal and protect shared or out-of-folder bytes. Preserve supported legacy recording deletion and notify the owner.

## Docs G03.6 · AC-08 AC-15 CL-112 CL-113 WD-03 BK-14 · 2026-12-31

Comparisons 123 and 126. Audio and paper sheets were bound to the hidden parent outside Collection pages. Resolve by target pane and keep changes on that board until Back. Check the captured owner before saving a modal callback. Use the board draft for direct tool mutations in ordinary Docs too. Preserve ordinary pane saves and native drawing.

## Docs G03.5 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Comparisons 115 and 127. Check synchronous body serialization before entry. Repeated references are valid, duplicate source IDs are ambiguous. Check the invoking block, owner and board before opening a Doc or record and before committing a changed draft. Guard against replacing an active session. Preserve the draft on failure.

## Docs G03.4 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Comparisons 115 and 125. CollectionModel rejects external board IDs in records. The picker nevertheless described a Library link and displayed an empty section. Show private creation and reference removal there. Reject injected external IDs in the picker and both commits. Preserve the Library choice for ordinary Docs.

## Docs G03.3 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Comparison 125. Clip 11 at 229 seconds shows a single centered invitation. Suppress the redundant open badge on positively empty boards only. Preserve accessible names, title, privacy, management, retry and last saved preview. Give Reading a distinct prompt.

## Docs G03.2 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Comparisons 125–127. A whole Doc copy remaps the board ID while sharing immutable payload bytes. The native binding rejects the old payload ID, dropping changes. Adopt the manifest ID in the root editor draft only. Retain strict record validation and reject crossed drafts, ambiguous entries, same-revision replacement and revision overflow before staging.

## Docs G03.1 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Comparison 125. Clip 11 shows immediate insertion with the parent still visible. Use the checked block and manifest insertion for the primary command in modern Docs and nested records. Retain the form for named or linked boards as a separate command and leave Classic on its picker. No changes to board payloads.

## Docs G02.23 · DS-15 BM-20 DI-14 IX-19 UN-01 · 2026-12-31

DS-15. Asset import alone cannot establish that the note references the drawing. Flush, validate the photo and dimensions and use the throwing save before undo and publication, including Clear. Leave record durability with the existing parent draft. Propagate failure to the open sheet for retry.

## Docs G02.22 · DS-15 BM-20 IX-19 KA-06 · 2026-12-31

Comparison 118 and V37. The sheet previously replaced the authored size with the latest fit without moving the strokes. Restore stored dimensions or keep the first valid fit for new and legacy unsized drawings. Scale only the displayed photo markup surface. No drawing transforms, canvas replacement, standalone ink or archive change.

## Docs G02.21 · DS-15 BM-20 DI-14 IX-19 UN-01 · 2026-12-31

Comparison 118. The modern action row still exposed Display, Markup and Delete on a locked photo. Keep View and excerpt actions. Reject replaced, duplicated and locked targets at deletion and caption save. Check typing and save before creating caption history. Preserve Classic controls.

## Docs G02.20 · DI-12 DI-14 DI-16 IX-19 UN-01 · 2026-12-31

Comparisons 120 and 124. Rename and Remove previously accepted an ID alone and published before save. Hold the alert value through dismissal. Require a unique unchanged file on the current page and flush typing first. Use the existing throwing Doc save or record draft owner before history and publication. Preserve immutable bytes and extensions.

## Docs G02.19 · DI-12 DI-16 DI-22 IX-19 · 2026-12-31

Comparison 120. V12 at 44 and 52 seconds shows the compact row and tile. Adapt the wider Web treatment separately. Preserve the preview actions, immutable assets, sizing feedback and nested route. Use provisional dimensions and reset presentation per pane on document change.

## Docs G02.18 · DI-12 DI-14 DI-16 IX-19 · 2026-12-31

Comparisons 120 and 122. V12 at 44 seconds and V44 at 24 seconds show a small document thumbnail beside three metadata lines. Request bounded Quick Look artwork for verified local loaded files. Preserve icons, warning labels and the original file. Give the preview a separate button from Retry and Options, replacing the ancestor tap.

## Docs G02.17 · DI-01 DI-07 DI-14 DI-21 IX-19 · 2026-12-31

Comparison 59. Use the native UIKit Live Text responder action only for a supported editable body caret. Check recording, marked input, object boundary, owner, snapshot and responder again before starting. Preserve native composition, history, Camera, Scan and Gallery.

## Docs G02.16 · DI-01 DI-07 DI-14 DI-20 BM-20 IX-19 · 2026-12-31

Comparison 59. Offer Camera separately from Gallery and Scan on supported hardware outside recording. Ask only after explicit selection. Route the single result through the checked image insertion and existing downsampling, history and asset ownership. Invalidate delegates on teardown and keep permission denial and failed insertion cancellable. Update the usage description.

## Docs G02.15 · DI-12 DI-14 IX-19 UN-01 · 2026-12-31

The previous ID-only request could outlive page navigation and clear a newer request. Track each explicit reload with the existing media ticket, cancel changed cards and retired scopes, revalidate owner, pane, route, edit, revision and exact card before edits and errors. Only the current token can clear its loading state.

## Docs G02.14 · DI-12 DI-14 IX-19 · 2026-12-31

V45 reload. The old 256 KiB prefix ran after buffering the whole response. Stream a bounded prefix with cancellation and an eight second resource timeout in an ephemeral session. Reject empty, non-success and unsupported media responses before changing a card. Keep explicit-only retrieval, original URL and offline fallback.

## Docs G02.13 · DI-12 DI-14 DI-16 AC-15 IX-19 · 2026-12-31

The old dismissal path could reopen a stopped track or replace a different paused player. Capture the actual paused URL and clock with the pane origin. Recheck owner, focus, origin, playback, recording, file and time before resuming without a forced seek. Require the current file and refuse duplicate opens. Keep the existing keyboard return.

## Docs G02.12 · DI-12 DI-14 DI-16 BM-14 IT-12 · 2026-12-31

V12 and V44. File probes retained an earlier availability while their source changed and Quick Look allowed Share for missing assets. Key checks by filename, owner directory, extension, media mode and retry. Reuse Docs export location validation, re-resolve legacy paths and expose a URL only for a readable regular asset. Preserve explicit sharing for unsupported playback.

## Docs G02.11 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Clip 11 at 56 and 85 seconds. The tapped-photo drag used the full source at its original X coordinate. Build one capped preview from the cached image and existing markup on pickup. Move it on both axes in stage coordinates, dim the stationary original and retire both on cancellation or release. Keep the original motion for unavailable previews, floating images, resize and Classic. No per-tick encoding or model write.

## Docs G02.10 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

The ordinary tap-then-drag path only moved vertically and could detach a grouped image during a horizontal pull. For modern anchored photos show a travelling divider on eligible outer edges, validate the same frame at release and reuse the grouped placement command once. Reject stale or unadvertised side drops. Preserve vertical moves, resize, Classic and cancellation.

## Docs G02.9 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Clip 11 at 56 and 85 seconds. Single selected photos previously expanded to the entire column and clipped at 170 points. Reuse the one existing visible snapshot, preserve its aspect ratio at a provisional 62 percent with a 212 point maximum edge, convert zoom once and retain the original multi-item stack, marker, source highlight and cancellation path.

## Docs G02.8 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Clip 11 at 56 and 85 seconds. The edge indicator and commit rejected every grouped source. Share visible, unlocked, same-anchor member and capacity checks. Reorder the involved slots only or separate and join a new pair or trio in the existing single history action. Keep intervening objects, IDs, original bytes and no-op drops unchanged.

## Docs G02.7 · BM-03 BM-14 BM-16 BM-18 BM-20 IX-19 · 2026-12-31

Direct layout searched only the last two equal-top rectangles, so a first-lane tap in a trio could miss. Preserve binary lookup and resolve every sibling at that same top before nearest-row fallback. No recognizer or model changes.

## Docs G02.6 · BM-16 BM-20 DS-15 IX-19 BK-14 · 2026-12-31

An unreadable referenced drawing silently opened blank and a failed asset import dismissed the sheet. Require a decodable referenced drawing, check active owner and original photo and markup before saving, propagate storage failures to the sheet, keep the draft available for retry and avoid an identical-asset undo step. Preserve explicit Clear and the ordinary deferred document save path.

## Docs G02.5 · BM-16 BM-20 DS-15 IX-19 DI-14 · 2026-12-31

A one-turn dispatch can present Caption or Markup over the outgoing viewer. Carry the requested action to onDismiss, consume once and check mount, pane, owner, route, edit, lock, asset and existing markup or caption. Never resurrect a removed target in the viewer. Clear pending presentations on Doc changes.

## Docs G02.4 · BM-16 BM-20 DS-15 IX-19 · 2026-12-31

Clip 11 at 107, 114 and 124 seconds separates full-photo viewing from placement fit. The previous viewer enlarged only the photo frame and left markup at viewport size. Scale both together over black. Match the placement menu default of Fill, show the full original in the viewer and block edits on a locked target. Keep native drawing bytes and pinch and double-tap ranges unchanged.

## Docs G02.3 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

A Large photo still belonged to its prior trio, invalidating every slot. Reuse Separate for the chosen placement and update display size in one Doc history step. Keep IDs, row order, hidden and locked guards and the remaining pair. Auto does not silently rejoin.

## Docs G02.2 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Clip 11 at 29 and 85 seconds. Equal lanes with independent heights left blank space around mixed pairs. Allocate the existing usable width by bounded aspect ratios, align the shared baseline, preserve pair height ceiling, minimum lane, caption reservation, twelve point tested gap, narrow stacking and the same geometry in PDF. No model or asset changes.

## Docs G02.1 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Clip 11 at 29 and 39 seconds shows two rows. The previous similarity-only pairing could leave one or more singles. Group eligible five-plus modern inserts at one anchor into pairs and trios without rewriting assets or existing IDs. Preserve smaller similar pairs, earlier photos, locks, large size, narrow stacking and the original single insertion transaction.

## Docs G01.20 · IX-07 IX-16 IX-17 IX-19 IX-25 BL-16 · 2026-12-31

Comparison 51. The existing page footer required a separate sheet for every link. Show up to three source paths and excerpts below page content, retain Show All search and add Refresh for a partial or changed result. Scope the lazy footer by Doc and page, scan on appearance or explicit refresh, validate again on tap and reuse the existing pane navigation. No repeated per-keystroke scan.

## Docs G01.19 · IX-07 IX-16 IX-17 IX-19 IX-25 BL-16 · 2026-12-31

Comparison 51. Saved RTF can show a removed link or miss an unsaved one. Add a read-only provider to registered Doc editors, reuse the same link parser, skip disk for mounted owners and count missing providers. Revalidate before navigation and refuse a pane handoff during the saved read. No global index or body writes.

## Docs G01.18 · IX-11 IX-12 IX-13 IX-14 IX-19 IX-27 KA-08 · 2026-12-31

Comparison 42. Folder, tab and Starred rows expose one trailing action tray with 44 point targets. Share the same commands with context menus and VoiceOver. Lock the initial axis, cap and reverse translation, mirror the drag in RTL and disable the settling animation under Reduce Motion. Long pulls only expose actions. Keep scroll position, pane gestures and current Trash restrictions.

## Docs G01.17 · IX-19 IX-27 IT-08 IT-09 IT-12 BK-14 · 2026-12-31

Sidebar Share opens the current pane review for an active Doc, respecting page and selection. Closed Docs use their own frozen body and legacy asset directory and must remain closed and unchanged through delivery. Never shares immediately, loads a peer from disk or replaces the current pane.

## Docs G01.16 · IX-19 IX-27 IT-08 IT-09 IT-12 BK-14 · 2026-12-31

Reuse closed Doc metadata checks for sidebar export. Freeze the saved source with its own TextKit snapshot, require the complete original saved value again on copy, print, bundle, file or backup delivery and discard invalid backup output. Keep the existing live source validation and scope rules. No change to actual destinations or consent.

## Docs G01.15 · IX-13 IX-14 IX-15 IX-19 IX-27 BK-14 · 2026-12-31

The current Doc can now star or unstar from its own sidebar. Require a matching active lease, clean draft and successful navigation flush. Use the host save callback shared with Quick Entry to update both the note and summary in either pane. No saved-file reload, Trash for a mounted owner or peer metadata action.

## Docs G01.14 · IX-13 IX-14 IX-15 IX-19 IX-27 BK-14 · 2026-12-31

Closed Doc rows in tabs, folders and Starred now offer a context menu. Recheck owner, read-only state, drafts, navigation and registered panes at action time. Confirm Trash with folder and title, invalidate the alert on pane changes, forget a tab only after success and report failures. Existing open and close routes remain intact.

## Docs G01.13 · IX-13 IX-14 IX-15 IX-19 IX-27 BK-14 · 2026-12-31

Comparison 42. Prepare explicit Star and recoverable Trash for closed Docs via existing revision-checked publication. Require a unique active matching summary and matching saved Doc, exclude mounted owners, apply only the changed card in memory after success, prune trashed OCR and schedule backup. Existing summary observers reconcile alerts. No UI action yet, new storage fields or Library behavior changes.

## Docs G01.12 · IX-16 IX-19 IX-20 IX-21 · 2026-12-31

A missing live provider removed the mounted ID from the saved scan exclusion set. Include each active Doc from the pane ticket even while its editor is registering, report a skipped owner and allow Retry. Retain valid live rows, ordinary root navigation and saved reads for other Docs.

## Docs G01.11 · IX-16 IX-24 IX-25 · 2026-12-31

Find previously showed only a truncated record title for a page, text or URL match. Reuse composed-character context and current highlight options, prefer page text then saved field order with stable fallback for unmapped fields. Preserve one destination per matching record per placement.

## Docs G01.10 · IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

An unchanged Collection link and a surviving block can become unrelated after reordering. Reproject only current text anchors inside the live body and selected page. Require the original link and block together, reject a concurrent jump and leave navigation intact on failure.

## Docs G01.9 · IX-16 IX-19 IX-24 IX-25 · 2026-12-31

Find previously reloaded the same Collection per placement and could list records for a missing view or trashed owner. Group reads by owner within one request, retain distinct routes in original order, count unreadable placements and keep retry. No cross-query cache or index changes.

## Docs G01.8 · IX-16 IX-19 IX-25 AC-15 · 2026-12-31

The inspector and recording list converted stored seconds to Int unconditionally. A finite oversized value can trap during a read. Both labels now use the same checked conversion, retain ordinary truncated times and show Duration unavailable for invalid metadata. Audio bytes, playback, save and undo stay unchanged.

## Docs G01.7 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

V14 at 11, 25 and 42 seconds. Highlight matching label and snippet ranges using current Find options and the pane accent. Show a filename when it alone matched. Keep highlighting transient, limited to 64 ranges per label and independent of the body and global indexes.

## Docs G01.6 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

V14 at 11 seconds and comparison 47. Equal inline links within one paragraph previously collapsed by a randomized hash. Identify each link by block and relative range, then verify URL and label. Re-resolve attachment objects against the current editor before opening. Moved objects use their current block. Report removed, ambiguous or unanchored targets.

## Docs G01.5 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

Comparison 55 and IX-26. Validate zero-length source hits against the displayed block and current query before navigation. Enforce owner, page, board identity, revision and payload checks in the inspector. Retain the existing private board isolation and Library index.

## Docs G01.4 · IX-11 IX-16 IX-19 IX-20 IX-21 IX-25 · 2026-12-31

Comparisons 43–46. Search Docs Home, All Docs, Starred, Recently Closed and New Tab by name and aliases. Home returns to the top of the Docs rail. Starred opens the favorites subset even if the rail section is hidden. Dispatch after validating the initiating pane. No shared Library navigation or creation.

## Docs G01.3 · IX-19 IX-20 IX-21 IX-22 IX-23 IX-25 · 2026-12-31

Comparison 50. Aggregate direct slash-delimited subtag counts in pinned and opened tag views. Navigate child branches and Back, preserve exact-only filtering, and keep the original owner, block and ordinal per occurrence. No Library tag writes or global index changes.

## Docs G01.2 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

V09 51–59 seconds and IX-26. Outline previously scrolled to the old character offset when a heading no longer existed. Current heading producers supply the committed block UUID. Resolve its current kind and refuse deleted or demoted rows. Only close an overlay after the intended jump is accepted. Classic toolbar unaffected.

## Docs G01.1 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

V14 21–42 seconds and comparison 55. The rail previously forwarded an old absolute range after failing to match the current text. Rebase the exact UTF-16 occurrence from an unchanged paragraph by ID and recheck query, owner, page scope and intervening blocks. Refuse a stale tap before closing. Preserve separate attachment and source routes.

## Docs F04.2 · TK-13 TK-16 TK-17 TK-27 IT-02 IT-03 IT-04 IT-15 WD-10 · 2026-12-31

Validate exact task order and asset sets for staged candidates through the existing self-contained Docs validator. Reject local content conflicts, different registered owners and corrupt or missing payloads before any proposed restore. No archive format, actual Inbox writer or Logbook enabled.

## Docs F04.1 · TK-13 TK-16 TK-17 TK-27 IT-02 IT-03 IT-04 IT-15 WD-10 · 2026-12-31

Implement pure validation for independent Inbox registrations and candidate owners. Distinguish an unallocated Inbox from a missing registered owner. Reject public, foreign, duplicate, orphaned and invalid candidates. Require stable task identities. No production allocation, persistence or UI enabled.

## Docs S01.4 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 BK-15 · 2026-12-31

Recorded each conditional storage disposition and the additional pin and view preferences in [S01](docs-storage-compatibility.md). Retain existing source formats. No migrations or service enablement. Separate read-only eligibility from feature authorization.

## Docs S01.3 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 TK-13 TK-16 TK-17 WD-10 · 2026-12-31

Classified the eight conditional F04 features individually in [S01](docs-storage-compatibility.md). Preserve ordinary task ownership. Added temporary-store tests for reminder identity, one publication, failed owner checks, unchanged predecessor bytes and pending save retry. No Inbox or new task schema writes.

## Docs S01.2 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 CL-114 CL-112 · 2026-12-31

Compared schema 6, body versions 1–2 and both backup representations. Added fixture coverage for nested trees, copy, trash, restore, stale save, incompatible bytes and denied provider writes. Keep new widths and order session-only, reciprocal writes disabled. See [S01](docs-storage-compatibility.md).

## Docs S01.1 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 TK-16 TK-17 · 2026-12-31

Compared the pre-plan 9d71ffe task and manifest fields with current readers, recovery and publication. Registered IT-15. A regular Doc can surface during recovery even without a summary. A new optional field can be lost by older encoders. See [S01](docs-storage-compatibility.md).

## Docs F03.18 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-22 · 2026-12-31

Creation correction for comparisons 28 and 29. The form offered Schedule Off, then silently reapplied the original day. Retain the initial date, respect explicit clearing or replacement, use Tasks date normalization, show the chosen schedule and stop cancelled or skipped-day requests before capture. Preserve GAP-10.

## Docs F03.17 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-11 TK-19 · 2026-12-31

Comparisons 34–35. Keep editable tasks in the Daily Note card. Show other Docs in separate expandable groups for planned work, rollover on Today and completed schedules. Use mounted snapshots and omit a missing live peer instead of reading its saved copy. Route source jumps through the existing pane coordinator.

## Docs F03.16 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-22 · 2026-12-31

Comparison 29. Use the Collection board pattern for a process-local Calendar drag. Transfer only identity, originating date and scan generation. Offer a highlighted target and confirmation. Recheck the generation, exact source and destination before the checked schedule operation. The date button remains available independently.

## Docs F03.15 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-13 · 2026-12-31

Comparison 70. Add Date & Time and /time to the modern chooser. Optionally include the selected local time in the visible text. The existing day link keeps its civil date. Preserve Today, Classic insertion and archived URLs.

## Docs F03.14 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-22 · 2026-12-31

Comparison 38. Calendar previously wrote a whole legacy Doc before opening a task. Validate the displayed owner and exact task, then pass the in-memory block address with the Doc to the editor. Keep mounted sidebar navigation and expose stale results with refresh.

## Docs F03.13 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 · 2026-12-31

Comparison 27. Selected day previews use the verified Calendar scan for up to 120 root characters. Decode only a 192-pixel thumbnail of a content-addressed Docs cover in a background task. Keep duplicate owner labels and independent actions. Legacy and unavailable covers use text only.

## Docs F03.12 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 · 2026-12-31

Comparison 38. Capture just the selected civil day after successful navigation. Home and both editor roles have independent scene slots. Consume once, scroll to the day card and retain skipped-day warnings. Ordinary Done stays a fresh open. No note creation, pane swaps or focus override on restore.

## Docs F03.11 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-26 · 2026-12-31

Comparison 30. Add explicit Schedule to the same day review. Require a chosen valid date. Validate all source rows and change only schedule metadata per selected block in the shared transaction. Preserve legacy prefixes, RTF and the other dates.

## Docs F03.10 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-26 · 2026-12-31

Comparison 30. Review distinct open matches for the chosen day with origin and reasons. Select individually or as a set. Freeze the selected day and edits, exclude unreadable scans, and publish all changed owners in one transaction. No automatic rollover inclusion.

## Docs F03.9 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Comparison 29. Home Calendar title taps open the existing Task Details form. Commit against the current task and clear the sheet only after success. Keep a separate Show in Document arrow, preserve sidebar live navigation and stack controls at accessibility sizes and compact widths.

## Docs F03.8 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Comparison 35. Home Calendar checkboxes apply the verified owner operation from Tasks to a single open or completed row. Use a separate 44-point target, keep source navigation independent and surface stale edits with refresh. No completion date inferred.

## Docs F03.7 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Comparison 29. Give Home Calendar rows the Tasks date picker. Keep each presentation local to its own row, including duplicate completion views. Respect the chosen week boundary for Next Week. Share checked date edits with Tasks and preserve Show in Document.

## Docs F03.6 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-24 · 2026-12-31

Existing Doc and Daily Note appends from Home Calendar now use the same revision checks, joint note and manifest publication, alerts, indexing and backup scheduling as Tasks. Evict changed owners even on same-second saves. Preserve the editor capture path. Report navigation failures separately after a successful save.

## Docs F03.5 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Comparison 34. Derive unfinished work from the Tasks rollover predicate in Calendar. Keep original scheduled dates. Exclude checked tasks and anything already visible for Today by deadline, reminder or Daily Note. Keep the regular counts separate.

## Docs F03.4 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

Comparison 31. Calendar Display controls tasks, completed work and notes independently. Keep each day menu available with filters off. Apply one weekday preference to both the week and date picker without changing the system time zone. No provider access.

## Docs F03.3 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

V49 at 12 seconds shows separate Task and Daily Note actions on a neighbouring date. Pass the chosen day through task defaults and note requests. Resolve restored owners individually. Capture blank versus default at invocation, clear the checkbox on day change and recheck ownership before and after asynchronous template reads.

## Docs F03.2 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

V49 at 4 and 12 seconds and V50 at 10 seconds show an expanded day alongside adjacent previews. Calendar now displays the week, active tasks with source labels, independent Add Task and Create Daily Note, duplicate owner choice and lightweight adjacent summaries. Keep picker, previous and next day, Today, partial reads, blank template override and both completion lists. Compact panes and accessibility type stack the date and contents.

## Docs F03.1 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

V49 at 4 and 12 seconds shows a selected day alongside other dates. Derive the visible calendar week and unique task matches in one pass. Respect local week start, skipped days, four independent open-task badges and owner Test 25 scheduled-day completion. Unscheduled completions stay in the existing recovery list. No UI route changed yet.

## Docs F02.17 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-21 · 2026-12-31

Control Command T adds a task in the Library list with no draft or selection active. Keep the existing Create or Edit Task command at the editor caret, Command Shift E for Quick Entry and document-local inspector context. Leave Home Quick Actions unchanged. The managed Inbox, cancellation state and durable pin backup remain gated.

## Docs F02.16 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 · 2026-12-31

Match the adjacent title, path and date placement seen in V50 at 19 seconds. Fall back to stacked badges when needed. Surface high and low priority and overdue deadlines. Normal priority stays available through VoiceOver and Details. Retain independent action targets and exact deadline and reminder times.

## Docs F02.15 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 · 2026-12-31

V50 at 19 seconds shows inline emphasis. Extract bold, italic, highlight and linked or underlined spans while the Tasks reader holds each Doc. Use Dynamic Type and noninteractive link styling. Refresh only changed owners after an edit. Fall back to exact plain titles on mismatched rich text. Calendar and alerts skip title decoding.

## Docs F02.14 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 BK-14 · 2026-12-31

Move to Document now includes New Document. Allocate a fresh ordinary Doc only on explicit Move. Require one existing source and an absent destination in both disk and catalog. Publish both notes and the updated manifest together. Refresh active indexing and reminders after publication. A failed move does not leave a new empty document. No change to Inbox or implicit Daily creation.

## Docs F02.13 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 TK-26 BK-14 · 2026-12-31

Clip 02 at 7m10s through 8m40s separates moving and source navigation. Choose an existing destination explicitly by ID. Preserve block, attributed title, completion, priority and independent dates. Use the existing attachment refusal and stage both owners before one publication. Warn that old owner links are not rewritten.

## Docs F02.12 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 TK-26 · 2026-12-31

Duplicate Task uses the direct block plan including lock checks and anchor remapping. Retain title, check state and ancestor page, without copying dates, priority or alerts per TK-09. Refuse non-paragraph and file, sketch or card owners whose attachment identity cannot be duplicated through this route.

## Docs F02.11 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-26 BK-14 · 2026-12-31

Selection is transient by task ID. Select a group or all visible results. Only expanded matches are eligible. Split mixed selections by completion state and publish all changed owners together. Clear selection after a successful save or explicit Refresh. Keep task cancellation separate and unavailable pending F04.

## Docs F02.10 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-26 BK-14 · 2026-12-31

Shared marker mutation for normal drafts, direct checks and planned multi-selection. Validate every row, reject duplicates and stale owners before publication. Process ranges backwards and encode once per note. Preserve IDs, title attributes and cumulative image, table and Collection offsets. Roll back as a unit to F02.9 for the former single-row path.

## Docs F02.9 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-25 · 2026-12-31

SceneStorage keeps up to 20 source IDs per window. No document schema or Favorites changes. Pin empty sources, add tasks, keep an empty pinned group after completion and remove missing owners explicitly. Keep search and flat sorting scoped to matches. S01 still owns durable backup and restore decisions.

## Docs F02.8 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-21 · 2026-12-31

Toolbar plus can now create the first task in an existing Doc or Daily Note. Search the successful scan by title or date and disambiguate duplicate titles without opening another document. Group plus preselects the owner. No silent default destination. Exclude templates, record stores and failed readers.

## Docs F02.7 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 IT-01 TK-13 · 2026-12-31

V49 at 70, 77 and 92 seconds shows separate adjacent date surfaces. Add calendar shortcuts and graphical date selection to a task row with independent schedule, deadline and precise or relative reminder. Clearing touches one value. Failure stays visible. Use calendar weeks, local day ends for new date-only deadlines and noon schedules.

## Docs F02.6 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-21 · 2026-12-31

V50 at 19 seconds includes a group plus. V49 at 77 seconds shows Create & Open. Add to the chosen existing document root with the same checked save boundary. Create stays in Tasks and clears a filter only if it hides the new row. Create & Open follows the exact returned block after dismissal. Keep current editor composer behavior.

## Docs F02.5 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-16 · 2026-12-31

Task title now presents local Details. Source reveal stays separate and Edit in Document remains on the context menu. On Save validate the row and exact line against the latest rich body and normalize dates to storage precision. Preserve drafts on errors and wait for local sheets to close before following a notification. No implicit permission prompt.

## Docs F02.4 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 BK-14 TK-15 · 2026-12-31

V50 at 30 seconds shows completion in place. Dedicated Library checkbox revalidates the exact row, toggles on the complete rich snapshot and publishes the owner and card atomically. Refresh visible rows, search, reminders and connected backup after successful publication only. Open from Completed to reverse. Source and details actions remain independent.

## Docs F02.3 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 BK-14 IT-03 · 2026-12-31

Added a read-only library snapshot for existing Docs. Reject unavailable, pending, duplicate, hidden board and stale task destinations. Stage all affected source changes before one revision-checked note and catalog publication. No schema change. No task controls write yet.

## Docs F02.2 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 · 2026-12-31

V50 at 15 and 19 seconds shows active-label expansion. Use named Open, scheduled Today, Upcoming, All Tasks and Completed. Keep the broader legacy Today predicate under Any date today and the remaining scopes and sorts in a menu. Task Alerts has a separate sheet. Leave Inbox absent until protected ownership exists.

## Docs F02.1 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 · 2026-12-31

V50 at 19 seconds shows source groups with nested page labels. Tasks defaults to Note order, retaining flat date, priority and reminder sorts. Collapse is local per owner UUID. A new search or filter reveals matches. Restored same-day Docs stay separate.

## Docs F01.5 · TK-07 TK-10 TK-12 TK-21 IT-01 TK-08 TK-09 TK-19 · 2026-12-31

V11 at 6 and 13 seconds excludes unfilled rows. The later sidebar actions at 19, 25 and 48 seconds track completion and source selection. Tasks, Calendar and inspector now share native and legacy checklist parsing. Keep schedules on intact legacy markers, exclude blank lines and ignore detached metadata.

## Docs F01.4 · TK-07 TK-10 TK-12 TK-21 IT-01 TK-08 TK-19 · 2026-12-31

Modern task Details and toggles recognize native and legacy prefixes. Change the marker span instead of replacing the attributed task title on a legacy toggle. Retain indentation, shifted anchors and block ID. Classic keeps the native default. Daily moves recognize legacy state.

## Docs F01.3 · TK-07 TK-10 TK-12 TK-21 IT-01 TK-13 TK-14 TK-15 TK-16 TK-17 TK-22 · 2026-12-31

An idle alert queue can consume the verified Tasks list result. A concurrent edit, settings change or ownership refresh invalidates that ticket. Background scans use the same checked identities and skip bodies without reminder metadata. Preserve live edit precedence, notification privacy and the 48-slot limit.

## Docs F01.2 · TK-07 TK-10 TK-12 TK-21 IT-01 · 2026-12-31

Task rows derive the nearest page ID and full page and section breadcrumb in a single traversal. Tasks searches that same path. Calendar labels use it too. Throw on malformed saved hierarchies in planning scans rather than exposing ambiguous task destinations. Legacy notes with no saved identities still resolve on demand.

## Docs F01.1 · TK-07 TK-10 TK-12 TK-21 IT-01 · 2026-12-31

Tasks and Calendar now share cancellable active owner reads. Calendar retains live snapshots and successful summary caching. Tasks refreshes from disk. Reject record draft stores before scanning or replacing alert membership. Document the approved managed Inbox boundary without storage changes.

## Docs E04.8 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

The compact Open count previously ignored the live query and hidden lanes. Show distinct matching records in search, compact expansion and VoiceOver. Repeated memberships count once. Keep group counts and All or Matching summaries independent. Correct the All description during search.

## Docs E04.7 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

All three Collection field routes now fail visibly if a requested ID disappears. Check owner and revision at submission, skip unchanged existing field updates and keep dirty field drafts open until an explicit decision. Preserve fixed field types, existing data beyond 20 fields and honest one-way external relation labels.

## Docs E04.6 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Configure Collection previously dismissed its name draft when opening an existing or new field. Give the user an explicit save, discard or keep editing decision. Check the original owner and revision and transfer the field only after successful rename. Keep separate view names.

## Docs E04.5 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Reuse the existing native dismissal observer on changed Layout, Group, Filter and Sort popovers. An attempted outside dismissal invokes the same checked save. Busy or failed drafts remain in place. Explicit Cancel bypasses commit. Kanban confirmation and schema edits remain explicit.

## Docs E04.4 · CL-100 CL-102 CL-103 CL-105 CL-110 CL-104 CL-107 · 2026-12-31

Compact placement commands, hidden lane controls and the expanded host could expose edits in Reading Mode. Forward the live read-only value through Table, Gallery, Board and settings. Guard opening editors, switching placement views and committing edits. Preserve Back, expansion, scrolling and local search.

## Docs E04.3 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

V23 shows small anchored layout and grouping controls. Only Layout, Filter, Sort and Group use the anchored route. Preserve sheets for schema, creation, destructive workflows and export. Keep the field handoff separate after the layout popover closes.

## Docs E04.2 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

V23 at 118, 120 and 149 seconds shows the compact grouping prompt, Board result and layout controls. The old second sheet used the saved projection and lost pending layout changes. Keep a single sheet, cancel back to the intact draft and validate the combined view before a single save. Ask before saving pending changes to enter field creation.

## Docs E04.1 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Layout, visibility, filtering, grouping and sort settings previously validated fields but could pick up a refreshed commit closure while retaining an older draft. Recheck the captured Collection ID, revision and view, reject trashed owners, skip unchanged writes and keep validation ahead of commit.

## Docs E03.7 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 AC-15 · 2026-12-31

The system permission callback could outlive Save, Discard or a switch to a nested page or board. Each record command consumes its own one-use request and checks active ownership. Opening a child, leaving or starting capture invalidates prior requests. No standalone audio manager or handwriting changes.

## Docs E03.6 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

A failed session previously left a permanent progress indicator and active editing header. Show Retry, Close and previous or next instead. No fallback body, property changes or stale editor actions while the record is unavailable. Clear the failure on successful retry or sibling navigation.

## Docs E03.5 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

The record header checked body serialization alone. Relay the editor’s existing pending-draft predicate at attachment and on changes. Save, Delete, previous, next and Cancel cannot bypass unresolved inner editing. Preserve failure and retry without mutating the draft.

## Docs E03.4 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 BK-05 BK-14 · 2026-12-31

Nested card and tool commits can call the shared scheduler with a temporary store. This could replace a pending library request. No observed backup loss. Mark record stores in memory and reject those sources before cancellation, folder resolution and resync queueing. Ordinary parent Save still schedules library backup. No persisted data or archive change.

## Docs E03.3 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

Previous or Next followed by Save could lose selection. Regrouping could send the scroll request to a vanished occurrence. Resolve the saved identity from the committed projection, prefer its original membership, preserve pane, search and offset, and report hidden results. Deletion clears return selection. A failed refresh after save never requests a second write.

## Docs E03.2 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

Opening from a placement previously rebuilt navigation from the saved view alone. Capture session order and derive Previous and Next from matching visible rows, hidden lanes and collapsed groups. Keep the first occurrence of each identity. Validate view, placement and record against the fresh revision.

## Docs E03.1 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

V25 at 39 seconds shows the new page title, properties and keyboard. The opening task set focus before the conditional writing area mounted. Request it from the mounted title once per new record, including duplicates, and preserve body focus after nested navigation.

## Docs E02.8 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Board now shares the Gallery populated-field calculation. Empty values no longer use the two-field allowance. Separate choice and field overflow, stacked properties, named checkboxes and accessible values prevent silent loss of meaningful properties.

## Docs E02.7 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Only a specific card target accepts same-lane positioning in the active unsorted Board session. Empty lane background retains its previous rule. Explicit transfers to another lane keep existing revision, history and multi-choice confirmation. Position actions, reset and sort guidance are available in both presentations.

## Docs E02.6 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

V25 samples at 24, 31, 33 and 39 seconds show a cyan destination edge and lane change. The old conditional stack child moved the target during hover. Overlay the edge in the existing gap. Omit drag for read-only cards. Keep the Library payload readable with an optional session ID.

## Docs E02.5 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Row numbers lift an own-process identity payload. A cyan guide marks the insertion edge. Drop revalidates table session, revision, view, occurrence and both visible IDs. Read-only, sorted and single-row groups omit the drag route. No schema or order persistence.

## Docs E02.4 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Added number menu and accessibility movement, sort guidance and reset. Search uses visible slots and current row indices. Session ordering does not write a new shared order ahead of S01. CL-114 added.

## Docs E02.3 · CL-99 CL-100 CL-103 CL-105 CL-107 · 2026-12-31

Rechecked V21 at 12 and 15 seconds. Drag the header edge to preview the same width in header, rows and summary. Release updates the placement UI by view and field. Reset from the menu or accessibility actions. Cancellation drops the preview. No durable width metadata ahead of S01.

## Docs E02.2 · CL-99 CL-100 CL-103 CL-105 CL-107 · 2026-12-31

Added Edit Field, ascending and descending primary sort with retained secondary sorts, remove sort, field-specific filter draft, group toggle and visible column movement. Bound revisions and view-only writes keep live search distinct.

## Docs E02.1 · CL-99 CL-100 CL-103 CL-105 CL-107 · 2026-12-31

The whole row previously opened a page. Use stable field identity, the existing typed editor, a scoped draft and original revision for value saves. Preserve body, other fields, origin and number selection. Explicit Add Option can append choices.

## Docs E01.5 · CL-96 CL-102 CL-104 CL-108 CL-110 · 2026-12-31

Use native button press tracking so a scroll or long press can cancel. Pressed cards draw an accent perimeter with a small scale change unless Reduce Motion is on. Apply the title, visible values and selection traits to Open before adding the independent selection button. Disabled reading cards no longer announce an open command.

## Docs E01.4 · CL-96 CL-102 CL-104 CL-108 CL-110 · 2026-12-31

Gallery applies the field limit after removing absent or empty properties from the visible projection. Keep zero and unchecked. Show additional choices separately from extra fields. Stack the choice labels and allow full titles at accessibility sizes. No hidden properties or writes.

## Docs E01.3 · CL-96 CL-102 CL-104 CL-108 CL-109 · 2026-12-31

Clip 05 at 557 seconds and V42 at 23 and 37 show a flush photo above the title. The Gallery card now owns the outside corners. The record page keeps its rounded image. Tie thumbnail loading and visible image identity to both bytes and decode bound, preventing stale size or image display during replacement.

## Docs E01.2 · CL-96 CL-102 CL-104 CL-108 CL-110 · 2026-12-31

Cards and placement estimates now share preview heights and gaps. Medium interpolates 214 point minimum width and 100 point cover from current Veritas endpoints. Measure inside styled container padding and react across one-pixel breakpoints. No setting, schema or record changes.

## Docs E01.1 · CL-96 CL-102 CL-104 CL-108 CL-98 ST-07 · 2026-12-31

Clip 05 separates direct insertion from Add View. The original pane check preceded two asynchronous storage calls. Recheck it inside the validated publish closure. Losing ownership skips the link and prevents an inactive recovery sheet. Retain the receipt and shared payload, including after an inspection failure. Existing stores, setup and Add View are unchanged.

## Docs D03.4 · DT-20 DT-21 DT-22 DT-24 BL-17 DT-03 · 2026-12-31

Clip 14 shows feedback for copying a formatted row and a child page. Modern Docs now offers Copy Cells from the toolbar even without formulas. The inspector and toolbar share validated value and structured commands. Use the existing pane toast at the top with repeat-safe dismissal and an accessibility announcement identifying the range after copying. Keep literal Copy Values and Classic.

## Docs D03.3 · DT-20 DT-21 DT-22 DT-24 BL-17 DT-02 · 2026-12-31

The Docs clipboard previously dropped bounds when there were no page targets. Retain the source footprint for every local structured copy so an edge paste cannot silently truncate a formatted row or cut. Reject locked and invalid destinations. Preserve page cloning, literal external text and shared canvas behavior.

## Docs D03.2 · DT-20 DT-21 DT-22 DT-24 BL-17 · 2026-12-31

Clip 14 at 349–363 seconds names a cell page in place. Add Content and slash Page share the existing IME-aware Docs title control. Blank input defaults to Page Title. Cancel preserves the original. Confirm verifies the live owner, revision, table and selection before the existing single creation transaction. Keep occupied text and multiline conversions intact.

## Docs D03.1 · DT-20 DT-21 DT-22 DT-24 BL-17 · 2026-12-31

Creation previously queued a body jump and registered a cell return for a hidden target. Commit the structured edit with no body destination. Reserve origin and parent capture for an explicit successful open. Other structured commands retain their focus and reveal policies.

## Docs D02.4 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 DT-06 · 2026-12-31

V16 at 9, 17 and 43 seconds separates format, style and header commands. Keep preview and Apply, with separate Cell Format and Cell Style sections. Supply document paper per pane to both formatting paths. Sample uses the authored text, grid and header fallbacks. Keep overrides, dark-paper inversion and draft boundaries.

## Docs D02.3 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 · 2026-12-31

V19 at 61 seconds displays function help while completing a name. Give all 27 supported options concise explanations, scroll to keyboard highlights and reset them on caret movement. Suppress automatic suggestions inside strings, selections or an unfinished token suffix. Preserve explicit operator and menu choices.

## Docs D02.2 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 · 2026-12-31

V19 at 15 and 55 seconds shows a single reference, then one purple perimeter across the reversed range. Derive it from the actual table edges only for a picked rectangle. Separate taps keep separate outlines. Keep cyan destination and green dependency marks, per-cell VoiceOver and explicit badges under Differentiate Without Color.

## Docs D02.1 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 · 2026-12-31

V19 at 12, 28 and 69 seconds shows compact controls at the source. The address doubles as a drag grip. Normal panes share one row for reference choices and feedback. Narrow and large-type panes keep scrolling labeled tools. The same mounted source, operator strip, keyboard, cancellation and validated Apply remain.

## Docs D01.5 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-09 · 2026-12-31

Comparison 91 calls for an outlined origin. Capture pane-local visible width, resolved anchor and sheet-clamped height once when transforming a Docs table. Use a noninteractive dashed outline during a move or whole-table resize. The existing draft handles lift, cancellation and teardown. Classic retains its original top coordinate and no outline.

## Docs D01.4 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-13 · 2026-12-31

Clip 14 shows Edit Table, Select Cells and Format, then Cell, Column and Row. Both inspector grids now use three columns at normal sizes and adapt for width and type. Keep range selection on the strip and under Select Cells. Place confirmed Delete Table after the cell commands and divider.

## Docs D01.3 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-09 · 2026-12-31

Clip 14 at 18 and 72 seconds shows fine rules on the page and a distinct active perimeter. Modern Docs uses the document paper for the table and pinned rail, with one half-point default rule per boundary from the same measured columns as hit testing. The range overlay owns focus. Keep user borders, reading-page header tint, search, rails, Classic and canvas.

## Docs D01.2 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-13 DT-20 · 2026-12-31

Modern Docs still required two taps to type. Use the D01 single-tap rule for ordinary cells through the existing edit and focus path. Preserve explicit page and formula opening, modified selection, mode switches and finish-to-select.

## Docs D01.1 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DS-18 · 2026-12-31

Clip 14 at 18 and 72 seconds shows a regular blank grid with distinct cell focus. The supplied three-row sample has 120 points of body height. Previously a 44 point multiplier included the rail, giving different row heights at different counts. Add the 32 point rail once and allocate 40 per new row. Preserve Classic and saved dimensions, 38 point minimum, wrapping, page previews, footer and zoom.

## Docs C03.15 · TK-01 TK-03 TK-04 TK-05 TK-06 TK-20 WD-07 · 2026-12-31

V52 at 6 and 31 seconds uses portrait samples in category rows with persistent search. Give each template a visual thumbnail, horizontal alignment and a dynamic outer label. Keep full summaries for accessibility, personal search and the explicit selection workflow. Modern plus and slash routes both open the gallery.

## Docs C03.14 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Record one moment, reflect on it and leave a note for tomorrow. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.13 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Organize household supplies, quantities and shared responsibilities. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.12 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Build a portfolio case study from a brief, evidence and a result. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.11 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Build a trip itinerary with connections, alternatives and a packing list. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.10 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Track milestones, owners and blockers through a project handoff. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.9 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Plan a day around a single outcome and two concrete actions. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.8 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Trace an idea back to a passage and test your interpretation. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.7 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Connect wins and lessons to a concrete plan for next week. Use the same native section, table and cursor insertion paths. Keep original content out of the blank start and create no alerts.

## Docs C03.6 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Preserve the agenda, discussion, decisions and two real action items. Link each decision to an owner and review prompt in a native table. Offer separate blank and worked versions with no scheduled alerts.

## Docs C03.5 · TK-01 TK-04 TK-05 TK-20 WD-07 · 2026-12-31

The modern Expense Tracker provides an editable category grid, planned cost, actual cost, per-row differences and balance. Preview shows computed results and formulas for bounded built-ins. Keep the established two-column B5 sum for Classic and existing Daily defaults. Personal previews show source only.

## Docs C03.4 · TK-01 TK-04 TK-05 TK-20 WD-07 · 2026-12-31

Offer a seven-day grid and three checklist checkpoints with an independent filled example. Only the example shows dates, computed by civil day. No automatic dates, reminders or Daily creation. Keep the existing raw template key and ordinary blank default.

## Docs C03.3 · TK-01 TK-04 TK-05 TK-20 WD-07 · 2026-12-31

The reference inventory includes 84 template files. A local inspection found nested text and native tables among the recurring structures. Replace the old heading list with original prompts, five sections, a measurement grid and a separate illustrative physics example. Blank is the default including deliberate Daily use. Classic keeps its direct workflow.

## Docs C03.2 · TK-02 TK-03 TK-04 TK-05 TK-06 TK-20 WD-07 · 2026-12-31

The modern gallery now reads the saved template without asset copying. Confirming checks the exact reviewed document, rechecks after image preparation and delivers to the existing caret validation only if the task is still active. Classic and Daily callers keep direct insertion.

## Docs C03.1 · TK-01 TK-04 TK-05 TK-06 TK-20 WD-07 · 2026-12-31

V52 at 6, 10, 17, 31 and 39 seconds shows gallery, preview, explicit Use Template and inserted content. Pin the selected built-in in the modern gallery, show real rows and formula source and insert only on confirmation through the captured snapshot. Preserve Classic, Daily, ID remapping and Undo behavior.

## Docs C02.9 · DS-13 DS-04 DI-19 DS-17 · 2026-12-31

Previously the independent preview used different weights, wave length and diamond spacing. Reuse all eight editor paths in the dock and gallery. Keep the chosen tint, compressed ornaments in narrow samples, attachment dimensions, token semantics, local overrides and history isolation.

## Docs C02.8 · DS-25 DS-06 DS-13 DS-24 · 2026-12-31

DS-25. The Cover palette stages Herbarium, Night sky or Last light as a bounded image using the existing crop, undo, deduplicated save and restore path. No remote assets. Selecting a preset alone never replaces a personal cover. Cancel remains inert.

## Docs C02.7 · DS-04 DS-06 DS-13 DS-17 DS-24 · 2026-12-31

Compared the three exemplar combinations in source and extended the layout rule to all 15 named alternatives. Original keeps existing leading and width. Each layout is applied only by explicit selection. See [catalog](docs-style-catalog.md) for fixtures and known limits.

## Docs C02.6 · DS-24 DS-06 DS-13 DS-04 · 2026-12-31

The dock used unscoped picker results and could assign through a binding after dismissal. Tie the dock to a draft presentation and reuse card request identities for both image loads. Reset, Remove and a new backdrop type invalidate pending work. Retain drag placement while editing, a bounded decode and Classic inspection.

## Docs C02.5 · DS-06 DS-13 IT-10 IT-13 · 2026-12-31

Use the editor cover aspect and position for PDF, print and image export. Rasterize the strip before drawing into PDF, bounded at 1600 pixels. Retain whole-document and Show Cover gates, missing-file reporting and original assets.

## Docs C02.4 · DS-13 DS-04 IT-10 IT-13 · 2026-12-31

Offer Use Page Colors for styled Docs. Select it initially for explicit paper or text colors in the review sheet. Dark Appearance overrides it. Both off keeps white print paper. The option participates in review equality and invalidation, including PNG padding. Warn on low contrast and preserve the authored choice. No new stored property on documents or backups.

## Docs C02.3 · DS-04 DS-06 DS-13 DS-17 DS-24 · 2026-12-31

Warm Paper uses relaxed serif type, Midnight compact wide system type and Sunset rounded regular type with a faded horizon. Preserve existing cover, crop and description. Show custom status when width, rhythm or backdrop diverge. Stored preset IDs do not restyle notes on read.

## Docs C02.2 · DS-04 DS-13 DS-17 DS-24 · 2026-12-31

V51 at 12s shows a roughly 128 by 160 tile and 59 by 90 paper in a 968 pixel sample. V07 at 158s confirms the light appearance. Use relative proportions, bounded columns, the faded backdrop treatment and persistent search. Saved opens personal controls and search includes both lists. Preserve selection, close, Apply and cancellation.

## Docs C02.1 · DS-04 DS-06 DS-13 DS-17 DS-24 · 2026-12-31

Preset selection and Reset set a removal flag even with no backdrop file. Resolve actual filename cleanup before comparison and skip unchanged drafts ahead of text flush, undo and save. Classic photo arguments still count. No style schema changes.

## Docs B06.4 · DS-18 BM-20 IT-10 AC-11 · 2026-12-31

The editor and print renderer share anchored photo frames, proportional row slots and the 14 point inset. The PDF fits all marked pixels inside each frame, keeps labeled captions underneath and still paginates oversize text. Loose photos retain their prior fit. No asset or grouping writes.

## Docs B06.3 · DS-19 DS-18 AC-10 AC-11 · 2026-12-31

Clip 06 at 72–73 seconds shows a paper separation with keyboard visible. Pageless waits for the measured paper and inserted cut. Only the new inner radii grow with the gap. Pages retains the sheet offset path. Keep one text view, stored breaks, Reduce Motion and interruption handling.

## Docs B06.2 · DS-18 AC-11 IT-05 · 2026-12-31

Use the printed lane labels and the same TextKit line heights for PDF reservation and drawing. Keep the actual 16 points of row padding and four per caption. Oversized captions continue line by line. No change to source images or stored captions.

## Docs B06.1 · DS-18 DS-19 AC-10 AC-11 IT-05 · 2026-12-31

Clips 06 and 07 distinguish the continuous cut from print overflow. Use a shared usable-height test in the editor and PDF renderer for lines and fitted objects. Keep the 18 pt editor gutter out of PDF coordinates. Retain portrait Letter margins, selected print size, oversized table slicing, coalesced manual breaks, Pageless and Reading. Different type metrics, headers and content wrapping can still change page starts.

## Docs B05.15 · BL-15 DS-23 DS-08 · 2026-12-31

Clip 03 at 00:18 and 01:55 shows the prompt beneath the title, even for named empty toggles. The old overlay depended on a blank title and used a fixed title offset. Show a noninteractive hint only on an expanded, empty, measured first child. Use subdued filled triangles for empty branches and move guides with the same fold timing. Keep model depths and eight-step typing limits unchanged per comparison 79.

## Docs B05.14 · BL-15 DS-23 DI-12 · 2026-12-31

A visually blank child could be mistaken for a disposable placeholder because only offset-based attachments were checked. Include stored file, link card and sketch owners in both disclosure state and cleanup eligibility, even when the visible projection filters those items. Leave audio tracks, assets, drawing data and model unchanged.

## Docs B05.13 · DS-23 BL-15 BM-09 · 2026-12-31

Clip 03 leaves the Tomato caret outside folded Fruits. Checking only the start offset could keep a native range over hidden content. Check both handles including a range that crosses the entire branch. End editing only for affected ranges, use the same rule for Style and reject stale hidden disclosures. Preserve sibling focus, nested states, undo and stored content.

## Docs B05.12 · BL-07 BL-13 BL-15 KA-06 · 2026-12-31

Clip 01 at 04:21.45 shows the outgoing photo, text and incoming document side by side. The transition previously targeted only UITextView. Move the same 0.24 s push to the nearest enclosing scroll viewport, mirror it for RTL and cancel on disabled motion or owner changes. Keep one editor, existing fold geometry, scroll restoration and responder guards. No screenshot or window animation. Respect [Core Animation transition keys](https://developer.apple.com/documentation/quartzcore/calayer/add%28_%3Aforkey%3A%29) and skip any transition owned by another feature.

## Docs B05.11 · BL-07 BL-14 BL-17 BM-03 · 2026-12-31

Clip 01 at 03:34 and 04:27 distinguishes an empty preview from a mixed page summary. Show an ordered miniature photo when present and include anchored image, table and Collection labels across up to sixteen rows and ten tokens. Exclude cell-only branches from the text excerpt. Preserve the empty prompt, existing 180-character cap, navigation IDs and tile bounds.

## Docs B05.10 · BL-14 BM-20 BK-14 · 2026-12-31

Clip 01 at 05:09–05:13 shows a three-column backdrop grid and selection indicator. Use a shared tone gradient for preview and Apply, checked thumbnails, local page assets and Photo Library. Keep the existing six tone indices, support shuffling and expose missing thumbnails. No external image service or new saved fields. Keep free custom colors and gradients for S01 compatibility review.

## Docs B05.9 · BL-14 DS-08 BK-14 · 2026-12-31

Loading was set inside the asynchronous photo task, leaving an early Apply window. Bind loading to the selected request immediately. Reject cancelled and superseded callbacks, allow a same-item retry and retain the previous preview on failure. Cancel loading, Reset and tone selection invalidate pending work. Keep import on Apply only with existing downsampling and asset handling.

## Docs B05.8 · BL-14 DS-08 DS-09 · 2026-12-31

S38 at 00:08 shows a two-row illustrated choice grid alongside the preview. Replace generic glyphs with original miniature treatments and retain named VoiceOver choices. Previously a 260 pt minimum carousel could take the full height in a short pane. Keep preview, settings and Apply in one vertical scroll there and at accessibility text sizes. Keep Cancel outside it, the page-style carousel and the draft transaction intact.

## Docs B05.7 · BL-14 BL-17 DS-08 · 2026-12-31

Clip 01 at 04:54–05:05 and S38 at 00:23.7–00:31 show miniature pages, taped yellow paper and an empty preview option. Use the existing text, split and photo values, keeping the first photo and excerpt in the same tile and configurator. No model migration. Retain the legacy stack and five sizes.

## Docs B05.6 · BL-14 BM-20 DS-08 · 2026-12-31

Clip 01 at 05:05 and 05:09 shows framed placeholders and a count picker. Fit a trailing collage into the existing clipped card and use one to three photos in page order. Preserve older four-to-six image stacks for display and restoration in the picker. This limit affects the preview only. Keep stored blocks, image count and assets intact.

## Docs B05.5 · BL-14 BM-16 BM-20 · 2026-12-31

Preview generation sorted by paragraph then asset filename. Same-line insertions and swaps could therefore disagree with the editor. Use live offsets first and document image order for a shared anchor. Keep repeated assets, the legacy six-item read limit, hidden descendants, and existing layout and storage.

## Docs B05.4 · BL-14 BL-17 DS-08 · 2026-12-31

S38 at 00:10–00:14 and the [Craft card guide](https://support.craft.do/en/write-and-edit/styling/cards) show four editable emoji with a scattered preview. Use four slots, local Unicode name search and keyboard input. Preserve existing longer cards and edit the local draft only. No network, new model fields or asset changes. The browser is a curated Unicode subset. Keyboard paste supports complex sequences.

## Docs B05.3 · BL-07 BL-13 BL-17 BM-10 · 2026-12-31

Connect page-end placement to the existing writing boundary, first input, paste, composition, Insert Below, picker and undo paths. Use visible text and object bottoms, check pane and responder ownership, and yield to a newly focused body before a queued page jump. No placeholder is persisted on entry. Existing plain paragraphs keep their ordinary entry offset.

## Docs B05.2 · BL-07 BL-13 BL-17 BM-10 · 2026-12-31

A page without an ordinary direct paragraph fell back to the first character of the title. Remove the fallback and prepare a transient end-of-page boundary using the existing first-input edit. Preserve the heading, descendants, following sibling IDs and offsets. This part defines the boundary only. The next part connects focus and input.

## Docs B05.1 · BL-07 BL-13 BL-17 DS-09 · 2026-12-31

Clip 01 at 03:16–04:26 keeps the parent continuation separate from explicit entry. Previously page entry resigned before saving the parent and Back never resumed typing. Capture before resignation, resolve visible stable endpoints with whole graphemes, and resume only through the pane and responder guarded body route. Yield to a newer edit or focused body. Keep cell selection, inspector routing, child opening and scroll anchors. No storage changes.

## Docs B04.20 · DS-02 DS-22 DS-23 · 2026-12-31

The caret list menu had no current state, the Style panel omitted active disclosure, and Indent remained available at its maximum. Use the live block kind plus marker, hide single choices for mixed runs and share depth limits. Preserve the original command handlers including ungrouping. Standalone and block reminders need F04, and richer colors remain C02. Keep the direct reminder command with its actual F04 storage rather than converting arbitrary text to a task.

## Docs B04.19 · DS-22 DS-11 BM-09 · 2026-12-31

An interior caret used the next stored character even after a typing-only format change. Read UIKit typing attributes at a modern Docs caret. Continue reading selected characters for ranges and preserve Classic behavior. Leave link probes, list markers, mixed-state checks, storage and undo intact.

## Docs B04.18 · DS-08 DS-11 DS-20 · 2026-12-31

S29 at 00:24 shows a popover with a circular ink row and checked square highlights. Keep removal, six ink presets, seven fill presets, both custom pickers and the captured range. Use 44 pt cells, a shared scroll fallback for narrow widths, and the applied paper color for each fill. Reset custom picker drafts on opening. Preserve the three adaptive highlight commands.

## Docs B04.17 · DS-11 DS-22 DS-20 · 2026-12-31

Clip 08 at 04:22 shows two rows with a selected outline and a custom color cell. Use eleven paper-aware presets in that order, with Indigo retained under More. Reflect the active style on the color button and selected swatch. Keep custom text and fill, contrast warnings, mixed state and movement. Palette values are approximations pending paired color review.

## Docs B04.16 · BL-16 DS-11 DI-02 DI-03 · 2026-12-31

Use Up and Down to wrap through the active mention results. Highlight and reveal the exact destination. Return commits only after explicit selection. Escape keeps the literal text. Release the menu on undo. Slash, reading, composition and other pane focus retain priority.

## Docs B04.15 · BL-16 DS-11 DI-03 BM-09 · 2026-12-31

Offer filtered @ and double-bracket suggestions in the active modern editor. Use stable block IDs and a single attributed replacement with the existing undo path. Preserve the prefix on dismissal or stale results. Guard marked text, read-only, link, route, revision, pane and anchors. Keep selected-text Mention available.

## Docs B04.14 · BL-16 DS-11 DI-03 · 2026-12-31

Add a local block lookup model for typed @ and double-bracket prefixes. Keep duplicate titles separate by ID and parent path. Exclude the current row, blanks, page breaks, attachments, escaped triggers and email. Build candidates once per trigger. No UI activation in this part.

## Docs B04.13 · BL-16 DS-11 DI-03 · 2026-12-31

The mention picker recorded a destination before validating the live target. Check the editor and active pane, apply the selected link, verify the destination attribute and only then update the in-memory six-item list. No storage or navigation schema changes.

## Docs B04.12 · DI-02 DI-09 DI-01 · 2026-12-31

Clear used to replace the whole navigation model and filtering erased the saved parent. Keep a separate return position for browsing and category navigation. Preserve the search result when leaving a category mid-query. Keep existing matching, Escape, IME and caret checks.

## Docs B04.11 · DI-01 DI-02 DI-05 DI-09 · 2026-12-31

Clip 05 at 12.85s and 23.64s shows a short anchored list above the caret, with Gallery and Kanban first respectively. Use one 44 pt minimum row per result, up to seven before scrolling. Keep the original category browser for empty queries, drill-down, accessibility type and Classic. Keep keyboard, VoiceOver and Clear or Close under Insert options. No reranking without evidence.

## Docs B04.10 · DI-01 DI-02 DI-05 DI-09 KA-06 · 2026-12-31

Clip 05 at 00:46 and 00:51 shows More then Collection then three layout choices. Replace only the modern lower plus entry with a native menu. Keep Quick Insert and full search under More, existing separate Classic and selection entry points, permission filtering and exact insertion ownership. Compare the captured target again on activation. Media Gallery and Gallery Collection use separate commands.

## Docs B04.9 · DI-17 DI-03 IX-23 BM-09 · 2026-12-31

Closing a Markdown link converts a complete unescaped labeled span with a supported absolute web or mail address. Keep label styles and surrounding typing attributes. Literal images, incomplete parentheses, unsupported schemes, hidden rows, anchors and marked text remain untouched. No fetch or open on conversion.

## Docs B04.8 · AC-01 AC-16 DI-03 DI-17 DI-18 · 2026-12-31

Use the source editor for three backticks or apostrophes followed by Space. Recognize smart single quotes and keep the original marker through cancellation. All typed shortcuts now share slash literal, marked input, link and owner checks. The portable assertion follows the shared gate and requires the extra protections.

## Docs B04.7 · DI-06 DI-03 DI-10 BM-09 · 2026-12-31

Plus and Space on a fresh line now invoke the existing inline toggle transaction. Keep the complete prefix through cancellation or failure. Consume it only with a successful title and child insertion. Restore keyboard ownership through the existing pane checks.

## Docs B04.6 · DS-19 DI-19 DI-06 BM-09 · 2026-12-31

Recognize a typed third equals on a standalone Docs paragraph. Validate the post-edit text, pane, route, block ID and caret. Strip only the captured range from the candidate. Reuse Insert for persistence, animated landing and history so a rejected save leaves the literal command editable. Preserve paste, slash and Classic behavior.

## Docs B04.5 · DI-19 DS-12 DS-13 DI-18 · 2026-12-31

Recognize four typed divider patterns on an otherwise empty line. Existing rule attachments handle three patterns. Three dots use ordinary centered rich text to keep older documents and clients compatible. Keep page breaks on the durable insertion path.

## Docs B04.4 · DS-12 DS-13 DI-18 · 2026-12-31

The previous refresh mutated shared attachments in place and applied page defaults to every divider. On restore, style and width changes, update only mismatched local attachment attributes. Preserve explicit styles, existing tokens, regular inheritance, undo snapshots and peer appearance.

## Docs B04.3 · DI-18 BM-09 DI-02 DS-20 · 2026-12-31

Space after an exact prefix now formats a fresh paragraph. Use existing four heading roles, task and bullet markers, and the vertical focus rule for quotes. Explicit decimal starts already continue through DocsMarker. Keep modified, scheduled, anchored, hidden and pasted content protected. No storage changes.

## Docs B04.2 · DI-17 BM-09 DI-02 DS-20 · 2026-12-31

Selected brackets already used protected edits. Add live inline emphasis, combined bold italic, highlight, strike and code for modern Docs. Single typed closers reuse rich replacement and chronological undo. Exclude marked text, paste, links and embedded content. Reference [Craft Markdown](https://support.craft.do/en/write-and-edit/formatting/markdown-shortcuts).

## Docs B04.1 · BM-03 BM-09 BM-21 DI-10 · 2026-12-31

An active paragraph could neither select nor indent on swipe. Route that pull to the existing indentation command once on release. Guard route, owner, revision, caret, text range, paragraph kind and depth. Retain inactive selection and native caret handling.

## Docs C01.6 · DS-02 DS-08 DT-01 DT-04 · 2026-12-30

The table inspector previously compressed four command tiles into one fixed row in every pane. Use the shared Docs material and selected keys, two columns on narrow widths or large type, one accessible column at accessibility sizes. Keep protected edits, Back, Close, Delete Table and Clear Cell Contents distinct.

## Docs C01.5 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

The Page Style handle was decorative. It now moves the existing dock within the active pane using the same clamp as Style and Formula. Preserve the single draft, mode switch, photo pickers, gallery and Apply or Cancel path. Reset via accessibility action. No persistent position.

## Docs C01.4 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

The formula keypad, function choices and status shared a fixed stack with the active field. Move only command rows into a height-adaptive scroll area. The single input and its cancel and apply actions stay mounted. Use the observed operator order before additional actions.

## Docs C01.3 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

Formula editing previously started at pane bottom regardless of the destination. Resolve the destination anchor by draft inside its own editor. Prefer below, above or beside the cell, then the farther edge. A drag sets an independent manual position. Reset resumes tracking. An unavailable anchor uses the prior bottom placement.

## Docs C01.2 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

S42 shows an inset editor with a compact operator strip. Apply the Docs surface and command keys to formula suggestions, reference selection and operators. Grow the field with text size and scroll the reference choices independently. Keep the mounted input, composition, confirmation and evaluation paths.

## Docs C01.1 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

The fixed 420 pt style strip clipped controls in narrow panes. DocsToolSurface now provides a continuous outline, adaptive surface and separate shadow behind the tools. DocsToolKey distinguishes pressed and selected states. Keep the original history position, drag and reset actions. Reference S29 distinguishes inline selection from full block commands.

## Docs B03.3 · BM-04 BM-05 BM-08 BM-13 BM-19 KA-06 · 2026-12-30

Holding an unselected row used to publish membership before release, bypassing cancellation. Stage the added row until release and check the live selection and surface token before publishing a hold, sweep or drop. Native word selection and direct tap remain available.

## Docs B03.2 · BM-04 BM-05 BM-08 BM-13 BM-19 KA-06 · 2026-12-30

The direct surface already tracked concurrent owners. Editor teardown and image, table and formula drags bypassed it by clearing the shared flag. Those Docs paths now acquire once and release per gesture, including cancellation and teardown. Neither handwriting path was edited.

## Docs B03.1 · BM-04 BM-05 BM-08 BM-13 BM-19 KA-06 · 2026-12-30

The old layout survived a content width change with stale boxes or closed when object tops changed. Rebuild after the measured layout generation settles. Match document, revision, route, body, selected IDs and row ownership. Keep the sparse set but retire prior gesture callbacks. A move cannot reuse a stale drop.

## Docs B02.3 · BM-03 BM-12 BM-18 KA-08 · 2026-12-30

Active selection re-tested the 36 pt threshold on each tick while body selection retained it until 18 pt. Both paths now capture direction and preserve engagement through minor drift. A final reversal on lift can cancel the initial row without clearing an extended sweep.

## Docs B02.2 · BM-03 BM-12 BM-18 KA-08 · 2026-12-30

The body used to ignore began and remove the preview on a fast end. Feedback now starts with the first accepted sample. The moving edge tracks both directions and settles toward the marker on commit or returns to the original edge on cancel. No vertical scaling or changes to saved text. Reduce Motion keeps static feedback.

## Docs B02.1 · BM-03 BM-12 BM-18 KA-08 · 2026-12-30

The inactive recognizer gated on instantaneous velocity and the active surface inferred the start from pan translation. Those two paths could disagree or lose the travel before recognition. Both now capture initial touch and correct translation once. No device trace yet identifies which rejection occurred on the reported build.

## Docs B01.2 · BM-03 BM-04 BM-18 DS-21 · 2026-12-30

The previous drag preview used one caret plus eight points and subtracted the trailing reserve. A single TextKit content frame now covers all used line fragments of the paragraph, excluding spacing. Recognition caches that frame. Final paint converts to stage points once.

## Docs B01.1 · BM-03 BM-04 BM-18 DS-21 · 2026-12-30

Pages used the entire column after applying the indent. Render, pickup and direct selection now use DocsPageFlow.previewFrame, including the compact cap, centered vertical gap and trailing blank layout. A 42 pt inset in a 600 pt column leaves 558 pt. Section disclosure and reserved line heights stay unchanged.

## Docs A01 · BM-18 CL-104 DS-19 · 2026-12-30

[Paired fixtures](docs-paired-checks.md) define P1 selection, P2 page flow and P4 Gallery. Keep source footage outside the repository.

## Docs A00 · PF-30 KA-06 ST-07 · 2026-12-30

The [Docs implementation register](docs-implementation.md) maps nine phases to 37 orders and dependencies. The baseline at 9d71ffe is shared by the Docs hosts, two handwriting modes and both pane roles. Preserve the shared document and restore boundaries.

## Build 343 · DS-19 DS-18 · 2026-12-29

The Pages backdrop lives in TextDocumentEditorView.printLayoutBackdrop. Its returned sheet stack sits behind the writing surface with hit testing disabled. Sheet count, dimensions, opening offsets and zoom are unchanged.

## Build 342 and Collection page tools · CL-109 CL-111 CL-112 CL-113 CL-108 CL-99 CL-101 AC-15 BK-14 DI-07 DS-03 PF-30 IN-01 · 2026-12-29

Build 342 passed 315 package tests and failed compiling TableChecks at CollectionModel.swift line 176. Its source list omitted VeritasLibraryStore. Stage all DocumentModel sources, including LibraryCollectionBackup, and retain the production hash check. Linux TableChecks uses Apple Swift Crypto via SwiftPM and needs a cache or network on first run. Apple builds keep CryptoKit.

Schema 6 continues to carry version 1 bodies. New bodies with nested Collections, private boards or audio use version 2. Old body readers reject them. Each record owns a temporary Collection store, including unplaced siblings and revisions. A successful write marks the session dirty even with identical parent text. Save checks the child write marker and record revision. Existing Collection backup and restore carry the complete value. A duplicate has its own namespace. No new standalone notes or global search entries.

## Docs interaction follow-up · BM-18 BM-19 DS-19 DS-18 BL-07 CL-99 CL-101 CL-108 CL-109 DT-07 DT-25 CL-104 CL-105 DS-01 DS-16 PF-30 · 2026-12-29

1. BM-18 BM-19. A second horizontal gesture previously entered the lift path or failed on an unselected row. A signed pull now previews progress, toggles against the starting set and cancels cleanly. Keep taps, vertical moves, stationary hold, sweep and native editing guards. Compare Clip 04 A/C and 15.
2. DS-19 DS-18. The old gradient and cursor-based background offset could not show a physical cut at the live anchor. Shape the paper behind a single TextKit view, including the heading and trailing content. Animate the opening at the measured break and keep the next editable row, print stride and PDF semantics. Compare Clips 06 and 07 separately.
3. BL-07. Explicit page entry was landing on the title after resigning focus. Bind focus to that jump, choose a visible direct writing row after layout, and yield to newer text or composition. Creation still stays in the parent. Check Clip 01, 03, 09 and 12 with identical page titles and nested folds.
4. CL-99 CL-101 CL-108 CL-109 PF-30. The former record TextField could only save plain text. Owner approved the shared storage, restore and old-reader boundary. Use a record-scoped Docs editor with properties above the body, its own jump binding, draft history and isolated temporary assets. Flush on navigation and commit one revision-checked Collection edit. Rich rows opt into schema 6. Keep the plain projection, protect the Library plain editor, remap block IDs and media and cell targets on duplication, and check embedded content-addressed bytes on creation and decode. Shared backup uses that same decoder. No standalone note publication, canvas edits or global OCR registration. Compare Clip 01 and 05.
5. DT-07 DT-25. Empty linked page titles previously skipped preview measurement. Reserve page preview height, simplify rails and use a distinct whole-table outline. Preserve locked and custom styles, sticky headers, resizing, ranges and confirmed removal. Compare Clip 14.
6. CL-104 CL-105 DS-16. Separate view configuration from explicit container styling. Remove the extra default frame, adapt to paper, outline the returned first field, trim empty gallery fields, support the first embedded photo and make board titles clearer. Compare Clips 05 and 13.
7. DS-01 DS-16. Group navigation, move modern title metadata to Page Info, and use a compact writing strip with a prominent Insert button. Keep Classic controls. Compare Clips 03, 08 and 09. Include task, code, photo and whiteboard controls from Clips 02, 10 and 11 in overlap checks.

## Build 340 device follow-up · PF-30 CL-108 BM-18 DT-07 DS-19 · 2026-12-28

Moved direct Collection keyboard dismissal into the existing main actor task with request, owner, route, responder and insertion checks before storage work. SwiftUI stores large transient editor values indirectly and builds modifier groups and card content separately. Only Classic also needs a preview provider fetch. Kept receipt recovery and the shared item transaction. Added content-free insertion milestones.

The first horizontal swipe disabled its own eligibility, changed wrapping and could lose its receiving view. Preserve the text inset, keep the original view mounted and accept updates only from the initiating layout. Expand circle hit targets and show a selection count. Route Select to the placement, expose inline and expanded record selection separately from opening, and keep ordinary cell taps and drags distinct. Expose confirmed Delete Table outside the scrolling strip and in the cell inspector. Pageless now reserves an opening gap and Pages places the control at the sheet gutter. The scissors menu offers removal and a switch to Pages where applicable.

## Build 339 · BL-17 · 2026-12-28

N03.1 leaves typing in the parent. After archive restore the first continuation contains NOW. The old second slot at UTF-16 offset 29 produced NOW/page, which TextDocSlashState.detect correctly leaves literal. The repeated-page fixture now reserves a second blank line. Both commands must start on empty lines and the final archive must preserve both pages and both NOW runs. Only this test requests the additional blank paragraph. Editor and persistence code are unchanged.

## Build 338 · DA-01 · 2026-12-28

Plain, decoded and restored text now keep a first-edit snapshot like prepared insertions. UIKit can deliver text changes without delegate preflight. Normal history recording consumes the snapshot. Replacing the dismissed slash invalidates suppression for the matching owner, revision and route. The hosted observer also exposes live table geometry and the state captured before direct Collection publication. Product layout, placement and export rules are unchanged.

## Build 337 · DT-22 · 2026-12-28

All three paths retain isFormula = nil. The VeritasTableCell property observer in DocumentModel clears the imported formula snapshot. Removed the redundant cross-module assignments. No changes to the model, schema, import, page identities or undo.

## Build 336 · CL-109 · 2026-12-28

The CL-109 test now creates the selection-only request before checking scroll ownership. It also checks that applying that request leaves scrollRowID nil. All original assertions remain. Application code is unchanged.

## Build 335 · AC-15 · 2026-12-28

DocsPrivateBoardStore calls CachedNoteThumbnailView.drawWhiteboardOverview, the existing nonisolated static renderer in LibraryRootView.swift. The parent asset directory, completion result and standalone cache path are unchanged.

## Build 334 · BM-19 · 2026-12-28

DocsDirectResizeLocks tracks one UUID per active Docs lift or sweep. stop releases synchronously before checking active state. The deinit fallback passes only the outstanding UUID to the main actor. Removing an old owner cannot clear another Docs drag, and duplicate releases are ignored.

## Build 333 · IT-12 · 2026-12-28

MarkdownImporter now checks for repeated zero padding on the same byte parity in unmarked input before using PlainTextImporter. Ambiguous short text may need a UTF-16 BOM or UTF-8. Only unclosed code drops one terminal split component. Preserve intentional blank lines, spaces, warnings, cancellation and limits.

## Phase 11 · IX-26 CL-109 AC-16 PF-30 · 2026-12-28

A01–A14 integration. Preserve unique parent and pane ownership across import, recovery, private search and Collection return. Write a retry signature before separate typed and handwriting transactions. Only the explicit return scrolls to a saved occurrence. Resume code styling after composition even when selection does not move. Keep U+2028 in one heading block. Preserve visible retry for incomplete previews and cancellation of staged Markdown.

## Phase 10 · BK-14 BK-15 · 2026-12-28

A01 through A06, A13 and A14. Use the same private graph validation for direct portable export and scoped recovery. Raw JSON interchange retains its prior behavior. Restrict successful cleanup to app-owned input. Finish only the exact provider marker for the current transaction.

## Phase 9 · IT-12 AC-16 PF-30 · 2026-12-28

A11 A12. The parser reuses delimiter searches, polls cancellation, limits raw rows and rejects more than 131,072 lines, 20,000 blocks or 65,536 inline runs before review. The original 8 MiB and 20,000 cell limits remain. Staging yields to input, rechecks ownership and propagates serialization errors. Code line maps remain visible during composition, tokens resume on unmark and active-line paint uses visible fragments.

## Phase 7 · AC-15 BM-20 · 2026-12-28

A10, A07 and A13. Resolve legacy board assets through the owner. Validate nested inventory and render current image bytes. Propagate incomplete photo or PDF rendering to the card. Preserve labeled prior previews and intentional empty state. Retry on demand. Standalone thumbnails keep their cache.

## Phase 6 · CL-109 · 2026-12-28

A08. Remove the persistent placement-only selection input. Clear the parent draft on close and use a scoped, claim-once selection for Add and Duplicate. Clear stale selection, origin and scroll targets on a view switch. Keep the current search and grouping for new records.

## Phase 4 · IX-26 AC-15 · 2026-12-28

A07 and A09. Index only uniquely reachable board placements. Version both refresh paths against active IDs, searchable metadata, revisions and payload names. Incomplete payload, render or Vision work stays retryable. Check soft-break Outline ownership with search navigation. No standalone schema change.

## Phase 2 · BM-06 IX-26 · 2026-12-28

A09. Return, Outline and snapshot use one TextBlockIndex range, excluding paragraph terminators. Preserve soft breaks, saved IDs and list commands.

## Phase 1 · BK-11 BK-13 BK-14 BK-15 · 2026-12-28

A01–A06, A13 and A14. Failed writes retain pending edits. Compare actual note and catalog digests at publication. Block launch and further writes after failed rollback. Publish picker and Open In imports before cleanup and indexing. Validate board closure, listed assets and stickers. Include new stickers in the restore journal. Persist provider before-images and require local replay proof. Keep peer inventories and remove only explicitly deleted matching note revisions. Retain shared assets when reachability is uncertain.

## Docs Phase 11 final remediation

Reviewed gesture interruptions, translated fold tiles, private previews and one-shot Collection returns. The remaining preview helper now also reads the current payload. No device motion claim. Reviewed visible code styling and bounded Markdown staging. Keep startup, frame pacing, input, memory, cancellation and long-line costs open until measured on both device classes. F02 and F05. Require readable provider inventory and all catalogued source files before complete backup. Check Collection deliveries with byte readback. Added restart cases for all four interrupted note and manifest boundaries plus retry. All F01–F23 have local changes. The first working --full attempt preceded this handover and stopped at the handover guard. Rerun after recording the change.

## Docs Phase 10 final remediation

Keep review, scope and fragment membership fixed before print grouping. No inclusion of outside assets or change to other formats. F19. Reassemble valid anchored photo groups in print order on a render copy. The middle singleton and both captions survive separation, swap and decoding. Different anchors and page breaks terminate grouping. Carry forward Phase 01 preflight, recoverable note publication and readback. Archive formats and separate Collection policy unchanged.

## Docs Phase 09 final remediation

F20. The lexical worker checks cancellation during regex matching. The editor installs at most 4,096 visible UTF-16 units per turn with source, generation and composition guards. F20. Logical line offsets drive the visible gutter and longest-line sizing. Existing language, theme and token limits remain. Reviewed equation recovery and the diagram decision. No re-audit code change to these paths. F18. Read and parse the selected copy off the UI actor, reserve up to 20,000 cells across all tables before padding and recheck before construction. Refuse files above 8 MiB. Cancel and stale insertion discard the staged value.

## Docs Phase 08 final remediation

F17. Refuse transferring a paragraph with bound files, cards, sketches, images, tables or Collections before writes. Preserve any existing empty block identity when appending to a Daily. Reuse only the blank placeholder. Keep completed recovery by scheduled civil day. No change to held planning features.

## Docs Phase 07 final remediation

Preserve ordered photo preparation. Retain photo grouping until Phase 10 output alignment. Keep media probes. F12. Validate existing and installed bytes, then persist the note before history, model publication and dismissal. F13. Render the current bounded payload regardless of cached PNG filename. Keep the prior image labeled on failure and distinguish empty boards. Phase 04 handles tagged search provenance and interrupted refresh.

## Docs Phase 06 final remediation

Keep insertion defaults. Maintain saved view identity. No migration or storage change. F11. Consume the matching parent token after the view resolves. Acknowledge state, lane, row and offset independently across remounts. Prevent stale queries and record positioning overriding later selection. Preserve measured sizing.

## Docs Phase 05 final remediation

F10. Capture the full clipboard footprint. Preserve structural movement. F09. Bind formula Return to the active mounted field before changing the session or submitting. Retain raw values and formatting-only clears. F10. Preflight the entire page and ordinary-cell footprint before paste or consumption.

## Docs Phase 04 final remediation

Use shared mixed heading policy. Keep viewport pin validation. F14, F15, F23. Require content tokens for tagged FTS and typo matches. Prevent untagged table-to-board guesses. Use private revision and payload signatures at launch, and refresh stale tapped results. Keep explicit page entry. Preserve existing child return, with record handling in Phase 06. Keep style reversal.

## Docs Phase 03 final remediation

Keep disclosure and empty-state behavior. F08. Bound display invalidation to visible glyphs and translate the draw clip into source geometry. Preserve both selection paths. Keep lift and drop geometry. Preserve move and cancellation history.

## Docs Phase 02 final remediation

Preserve caret reflow. Retain TextKit sheet layout. Keep break history. Preserve authored ink. Keep panel anchors. Retain command contexts. Keep slash insertion local. F07. Share prevailing heading-level detection across Return, snapshot levels and live Outline. Ignore trailing separators and ties.

## Docs Phase 01 final remediation

Retain existing file diagnostics pending matched crash replay. Preserve the picker reservation and single dismissal gates. Recheck direct formula Return with the Phase 05 field owner. Preserve mixed history availability and keyboard routing. Keep the original interleaved history and eviction limits. Preserve scoped output review and separate Collection consent. F01–06, F16, F21–22. Validate root identity, verified local raw assets, folder inventory, note digests and actual bytes. Journal note and manifest publication, defer independent Collection merges until it succeeds, renew Library copy identity and report failed Open In. Exercise direct denied audio installation and retry.

## Docs Phase 11 audit follow-up

Cancel pending fold motion on editing, redraw the settled geometry after interruption and keep separate preview identities for repeated attachments. Added hosted interruption coverage. Compare matched assigned and every-tenth-unassigned profiles separately. Check distinct build labels, source fixtures, controls, trace references and blank inputs. Reconciled 55 body commands, 13 cell commands and 27 formula names in 18 contexts. Added exact command and category checks and require eight distinct hosted audit receipts. Preserve prior incidents.

## Docs Phase 10 audit follow-up

Capture hashes for included sidecars before Markdown review. Validate the actual raw or rendered inputs and staged attachments and reject source drift before sharing. Render adjacent grouped photos at a common anchor in up to three lanes. Keep every caption, stop at intervening blocks and retain disclosed page and image limits. Exercise nested legacy remaps against verified bundle bytes. Reject unknown folder schema, conflicting identities and private standalone owners. Stage transformed folder notes before publishing them.

## Docs Phase 09 audit follow-up

Cancel superseded work on a serial tokenizer. Validate generation, exact source and marked text before applying colors. Grow the unwrapped container with source length. Retain all 37 language and 19 theme entries, fallbacks and unknown IDs. Shared token families still need representative samples. Retain editable equation source, last-valid preview and invalid-source recovery. Mermaid remains a proposal. Reserve the original insertion through picker dismissal and review. Validate RTF before persistence. Fill grids in linear order and warn while retaining overflow values.

## Docs Phase 08 audit follow-up

Preserve the moved paragraph ID, materialize legacy identity, read back the destination and save removal before reporting success. Reject a repeat ID and surface interrupted moves. Retain separate existing-day and explicit creation paths, stale-target and duplicate-day refusal and blank override. Use scheduled civil day for dated Completed. Test mismatched Daily, due and reminder while preserving All Completed. No new Inbox, recurrence, history, descriptions, alerts or permission requests. Existing notification checks remain open.

## Docs Phase 07 audit follow-up

Prepare downsampled assets within the loader limit, map temporary bytes and release decoded selections before confirmation. Reserve all three minimum widths before distributing space by aspect. Exercise every extreme placement. Inspect file availability off the main thread on presentation, reactivation and retry. Discard cancelled results. Refuse editing on failed decode or changed sketch source. Preserve the filename for unchanged ink and keep the finite sheet pending parity proof. Reviewed saved, cleared and fallback previews. Standalone and private visual parity remains unverified. Tag private typed and handwriting rows by board ID and revision in both index paths. Preserve source filters, reject stale destinations and check payload and language before OCR cache use.

## Docs Phase 06 audit follow-up

Direct insertion keeps the existing two-stage creation path. View switch failures retain the existing saved-view recovery banner. Schema 5 stays in place pending approved migration and verified downgrade recovery. The parent now carries a record return token across card remounts. View, pane, search, groups and horizontal offset are validated and restored. Use stable group and record IDs after a sort. Rich editing remains disabled. Preserved the separation of temporary search and saved-view totals. Table, gallery and board feed measured stack dimensions into the capped layout. Until layout publishes a measurement the existing estimate remains available.

## Docs Phase 05 audit follow-up

Docs cell key handlers now check the current responder, ownership and composition before delivery. Kept local grid controls and row and column identity. Formula suggestion navigation rejects detached fields, marked text and retired sessions. Preserved formatting-only clears and raw values. Paste validates all page destinations before applying any cell edits or consuming a cut. Added an overflow and retry test.

## Docs Phase 04 audit follow-up

The outline no longer falls back to a stale character offset after UUID loss. Late height changes reapply a valid pin and include a wrapped result end when it fits. Preserved scoped occurrence selection and manual-scroll cancellation. Kept explicit child activation. Child return now validates the captured parent chain and resolves a logical viewport anchor. Record-specific context is handled in Phase 06. Kept document style and independent inherited child overrides.

## Docs Phase 03 audit follow-up

Preserved independent disclosure controls, empty state and first-line hit geometry. Fold motion uses the measured first following sibling and a reversible offset. It avoids a whole-view fade and commits no intermediate document state. Kept swipe and hold selection and Organizer access. Kept existing lift and guide validation. Preserved one move transaction and cancellation cleanup.

## Docs Phase 02 audit follow-up

Width reflow prefers the visible active caret unless the user has panned or selected a range. Preserved TextKit sheet bounds and oversize windows. Preserved distinct manual breaks and cancellation. Automatic ink detection now preserves authored near-neutral colors. Literal black and white still lack an intent flag. Preserved panel and selection owners. Retained separate body and cell rankings and all 18 contexts for independent evaluation. Kept the existing reservation validation and literal code path. Return uses prevailing heading font coverage instead of relying on a single first run. Large regular body text no longer implies a heading.

## Docs Phase 01 audit follow-up

Insert File still needs a matched crash trace. Existing picker diagnostics remain available. Preserved the single-claim file session and dismissal gates. Chooser key delivery now requires the current responder, window and composition state. Kept live stack availability and toolbar positions. Kept mixed history order and eviction checks. Preserved reviewed selection and view boundaries. Mutable TextBundle assets are addressed in Phase 10. The v2 reader rejects unsupported and incomplete envelopes. Legacy raw decoding remains. Required assets are read back before use. Nested board remapping validates the decoded graph. Folder lookups are owner-specific.

## Docs Phase 11 · 2026-12-28

Hardware shortcuts in WordUndoTextView now recheck the current responder when delivering a cached selector. See [TextKeyboardHistoryTests](../Regression/iOS/TextKeyboardHistoryTests.swift) for two mounted views and [DocsScopedExportTests](../Regression/iOS/DocsScopedExportTests.swift) for raw document, v2 and restart coverage. [Profile comparison](../Regression/docs_profiles.py) reads manually instrumented physical Release runs. See the [interaction and performance protocol](../Regression/README.md#docs-phase-11) before collecting data.

## Docs Phase 10 · 2026-12-28

Modern Docs menu and block exports enter `DocsExportSource` with a pane-local route and revision. `DocsExportRequest.review` accepts exactly the saved placements of the chosen scope. `DocsExportSheet.deliver` compares the current projection with the accepted one before copy, print, TextBundle or share. `DocsExportPayload.render` holds a single in-memory artifact. `DocsExportRenderer` uses the editor's Letter margins and paginates tall cells.

For a separately confirmed full note, `DocsExportArchive.prepare` checks the source inventory and reopens a unique staged v2 file through `PDFAndExportManager`. See [Phase 10 checks](../Regression/README.md#docs-phase-10) for what remains unverified.

## Docs Phase 09 · 2026-12-28

`DocsCodeCatalog.swift` adds `DocsCodeLanguage` (exact **37** `Code-menu.csv` entries with family lexical tokenizers bounded to `65,536` UTF-16 units, sanitized fence helper, and `.unknown(String)` preservation) and `DocsCodeTheme` (exact **19** `Code-menu.csv` entries incl. `Darcula`/`Dracula`, distinct RGB palettes, and `.unknown(String)` fallback to `Auto`) while leaving `TextBlockContent.Language` untouched at its original **6** cases. Optional backwards-compatible `TextBlock.codeLanguageID` / `codeThemeID` (`decodeIfPresent`/`encodeIfPresent`, preserved across `TextBlockIndex.replace` join, `TextBlockPlan.duplicate`, `TextBlockTemplate`, `DocsExport`, `DocsExportSource`, `DocsExportPayload`, `PDFAndExportManager`) keep older builds decoding extended code blocks as `.plain` with exact source intact. `DocsSourceAndSketch.swift` upgrades `DocsCodeEditorSheet` with a `NSLayoutManager`-synchronized logical line-number gutter + active-line band (`DocsSynchronizedCodeEditor`), Wrap toggle, independent Language (37) and Theme (19) menus, and upgrades `DocsEquationEditorSheet` with a pinned Preview pane above editable TeX source plus `lastValidImage` / `"Last valid preview"` recovery during intermediate errors. `TextDocumentEditorView` upgrades `DocsPendingInstallationRetryBanner`, propagates `codeLanguageID`/`codeThemeID` through `advancedCard`/`commitAdvancedContent`/`.styledCode`, clarifies `"Monospaced"` vs `"Code Snippet"` in `DocsInsert.swift`, and adds an isolated modern Docs `"Import Markdown…"` flow backed by pure-Foundation `Packages/VeritasKit/Sources/FileParsers/MarkdownImporter.swift` + `App/Sources/DocumentIO/DocsMarkdownImportBridge.swift` (leaving protected `LibraryRootView` picker and `TextAndEbookImportManager` untouched). Mermaid remains unenabled per [docs-mermaid-and-code-contract.md](docs-mermaid-and-code-contract.md). See [Phase 09 checks](../Regression/README.md#docs-phase-09).

## Docs Phase 08 · 2026-12-28

`DocsPlanning.swift` adds `DocsDayTaskDestination` and `DocsTaskDestinationResolver` so `DocsCalendarView` resolves and validates task destinations (`.existingDoc`, `.existingDaily`, or explicit opt-in `.newDaily`) before any template lookup (`requiresTemplateLookup` is `true` only for `.newDaily`). `DocsCalendarView` replaces the implicit Daily-Note composer with private `DocsCalendarTaskSheet`, keeping `Create Daily Note` separate from `Add Task for YYYY-MM-DD`, preserving duplicate-day disambiguation, and adding `Completed on YYYY-MM-DD` and `View All Completed Tasks` disclosures (including empty/yesterday states) backed by shared `DocsPlannedTask.completed(on:rows:zone:)` and `DocsPlannedTask.allCompleted(rows:)`. `DocsQuickEntry` adds `pagesLoadedForOwner`/`isSelectedPageMissing` stale-page protection (never redirecting to root), explicit `Owner:` display, failure clearing across destination edits, and `Retry` button copy. `DocsTaskDetailsSheet` displays `Owner: <ancestorPath>`. `DocsInspectorSidebar` adds `Open (N)` / `Completed (N)` via `DocsRailMemory.showCompletedTasks` (pure view state), `DocsDailyTasksCard` keeps `Completed Tasks` expandable with empty copy, `TextTaskList` adds `View Completed Tasks (N)` using `TextTaskRow.select(..., filter: .completed, ...)` plus explicit `Origin:` and `Show in Document` labels, and `TextDocumentEditorView` shows transient `TaskCompletionNotice` (`"Completed · <title> · View completed · Undo"`) guarded by `document.id`, `docUndoTimeline.count`, `document.richBodyPlainText`, `!docViewMode.isReadOnly`, and `undoAvailable`. Proposed durable Inbox, task descriptions, recurrence, and dated completion log remain disabled per [docs-planning-contract.md](docs-planning-contract.md); `TextTaskAlerts`, Classic `TextTaskSheet`, and `GAP-10` Home Quick Actions stay untouched. See [Phase 08 checks](../Regression/README.md#docs-phase-08).

## Docs Phase 07 · 2026-12-28

`DocsPhotoBatchOrdering` (`DocumentModel/DocsMediaAndLinks.swift`) and `DocsPhotoBatchLoader` (`DocsPhotoRows.swift`) add bounded-concurrency (`2`) ordered multi-photo selection with 1-based partial error reporting; `PhotoLibraryPickerView` (`NoteEditorView.swift`) is parameterized (default `selectionLimit = 4, ordered = false` leaving non-Docs callers unchanged; Docs passes `selectionLimit = 0, ordered = true, autoDismiss = false` via `DocsOrderedPhotoPickerStep` in `DocsInsertPicker.swift`). `DocsPhotoRows` and `DocsDirectBlocks` add aspect-proportioned 3-photo rows (preserving 2-photo geometry and automatic `pairBatch`), and `DocsImageViewerSheet` provides a black-backdrop zoomable full-screen viewer with presentation-only Fit/Fill/Auto/Large/Caption/Markup controls and return to the exact item. `DocsFileAvailability` / `DocsFileAvailabilityResolver` and `DocsMediaValidation.displayRenamePreservingExtension` add distinct availability badges, Retry, cancel-safe extension-preserving display rename (keeping `assetFilename` immutable), and QuickLook audio playback snapshot/restore in `TextDocumentEditorView`. `NoteEditorView` routes toolbars, `activeFocusedDocument`, and `isDualCanvasSplit` via `effectiveDocument(for:)` (restoring native toolbars for single-pane private whiteboards), replaces redundant `"Return to Text"` overlays with one existing Back chevron (`handleBackAction(for:)`, `VeritasCanvasPaneView.showBackForEmbeddedBoard`), renders revision-keyed bounded PNG previews via `DocsPrivateBoardStore.renderPreviewPNG` / `LibraryRootView.drawWhiteboardOverview` using `DocsPrivateBoardRules.contentBounds` (exact rotated shape corners, connectors, tables, mind maps, pins, tapes, off-center ink), and caches read-only legacy fallback previews on `DocsPrivateBoardCard`. `DocsPrivateBoard.searchableText` (optional, default `nil`), `TextBlockSearch`, `VisionOCRIndexer` (`textIndexVersion = "text-blocks-2"`, parent-only typed + cached handwriting OCR), and `DocsInspectorProjection` route private board search hits strictly through the owning parent Doc's `.whiteboard` block with zero Home/Library/export leakage. See [Phase 07 checks](../Regression/README.md#docs-phase-07).

## Docs Phase 06 · 2026-12-28

`DocsCollectionPlacement` adds `inspectPending` and `createDirect`, powering form-free starter creation for modern Docs `/collection`, `/gallery`, `/kanban` in `TextDocumentEditorView.startDirectCollection` (while Classic keeps `DocsCollectionStart`, and `CollectionPlacementSheet.manager` adds `Link Existing Collection…` and inline `Pending Recovery`). `DocsCollectionCard` and `DocsCollectionExpanded` guard post-save placement-switch failures in `commit(..., switchToNewView: true)` to surface `uiState.returnBanner` without duplicating saved views, and align expanded tabs/menu with placement-local `viewOrder`. `DocsCollectionInlineStore` adds `DocsRecordOrigin` (placement, view, record, group occurrence, row, horizontal offset, search, collapsed groups, pane) propagated across all record entry/return paths with pane-checked saves and filtered-out `returnBanner` feedback. Rich nested record bodies stay disabled (`CollectionModel.currentSchemaVersion = 5`) per [docs-record-body-contract.md](docs-record-body-contract.md). `DocsCollectionTable` pins the `#`/`1..N`/`+` gutter horizontally inside one `ScrollView(.horizontal)` (`DocsTableHScrollOffsetKey`, `DS-16`) and shows `MATCH`/`ALL` scope next to summary values. Table/Gallery/Board distinguish zero-search vs filter-empty vs truly-empty vs all-hidden lanes with `Clear Search` preserving saved filters; Kanban clears drag state in `.onDisappear`; `DocsCollectionSizing.height` accounts for empty tables, Gallery `Add` tile, preview modes, hidden-lane notices, and banners. See [Phase 06 checks](../Regression/README.md#docs-phase-06).

## Docs Phase 05 · 2026-12-28

DocsTableGrid adds adaptive light/dark/custom paper selection tint and rules (`selectionTint`, `ruleColor`), `visibleContentRect` clipping below the sticky column rail, `DocsGridOrigin` re-registration on `updateUIView`, and `finishDrag()` on keyboard change. DocsTableInspector dims disabled rows/tiles (`DocsInspectorDimming`) under `.buttonStyle(.plain)`. DocsTableBar routes axis insert/move through `DocsTableEdit.run` to preserve selection identities. `VeritasTableObject.applyGrid(from:)` now preserves `docsColumnIDs` and `docsColumnSummaries` (fixing silent summary-footer drops from `DocsTableBar`). DocsFormulaBar becomes draggable over the active pane using the shared `DocsStyleScope.clamp` grip pattern with zero reflow and adds bounds checks on `buffer.pick` highlighting. DocsTableFormat syncs `effectiveFontName` with `docsCode` and clears `docsCode` when choosing a font face. DocsCellSlash preserves all 13 `C01–C13` codes while adding `DocsCellSlashEntry` / `filteredEntries` / `acceptsPage` for `/page` routed to `applyCellPageSlash` -> explicit-open `createCellPage`; `createCellPage`, `copyPageCells`, and `replaceCells` clear `editingTableCell`, `isFormula`, and `spreadsheetFormula` on page-cell assignment. See [Phase 05 checks](../Regression/README.md#docs-phase-05).

## Docs Phase 04 · 2026-12-28

DocsPageFlow adds `DocsPinnedJump` (pinned Find/Outline target preserved across width reflow) and `DocsPageEntryRoute` (unified child/card/cell/record entry & return contract, adapted from `DocsCellOrigin.entryRoute` with zero schema change). TextBlockJump adds optional `highlightRange`. DocsInspectorModel/Sidebar show `"Empty Toggle"` fallback, active-route highlight (`activePath`), distinct `"BODY & ATTACHMENTS"` / `"COLLECTION RECORDS"` scopes, contextual occurrence snippets, and `"Match k of n"` labels. DocsPageStyle adds `restoreInitial()` and preserves legacy `.tight` spacing on `resetToOriginal()`. TextDocumentEditorView pins jumps before rail close (including Reading reflow), preserves exact occurrence selection in `Coordinator.jump`, removes implicit `route.reveal(..., enter: true)` from inline `/page`, `/card`, and `createCellPage` (explicit-open decision), resolves `showHeading` by block ID first, and clears `pageDraft`/`pinnedJump` on document swap. See [Phase 04 checks](../Regression/README.md#docs-phase-04).

## Docs Phase 03 · 2026-12-28

DocsPageFlow models toggle states (`DocsToggleState`), depth-derived vertical guides (`DocsSectionGuide`), atomic placeholder detection, branch/nested-fold helpers and interruptible `DocsFoldMotion`. DocsInsertPicker allows blank inline toggle titles without persisting placeholders while preserving non-empty validation for pages, cards, groups and classic toggles. DocsPhotoRows adds explicit `pair(dragged:beside:trailing:images:visible:)` reuse. DocsDirectBlocks adds gap-bridging `sweepRow`, entry fade, empty-exit cleanup, indented horizontal guides with hollow anchor ring, gated photo-beside vertical bar targets, `paperBackground` dimming, clamped edge-scroll `dt`, `route` ownership, `holdsResizeLock`, `willResignActive` and `deinit` cleanup. TextDocumentEditorView wires scoped `toggleSection`, `sectionFold` `CATransition`, suppressed-highlight filtering, continuous `blockSwipe`, `.page` tile hold pickup, `pairDirectPhoto`, closed-target move routing (`revealFocus`/`focusOverride`), `invalidDestination` no-op handling and `hadDirectLift` disappear cleanup. See [Phase 03 checks](../Regression/README.md#docs-phase-03).

## Docs Phase 02 · 2026-12-28

TextDocumentEditorView owns sheet layout, break delivery and rich paste. DocsPageFlow resolves block-relative viewport anchors. DocsStylePanel checks the captured selection. DocsInsert and DocsCellSlash keep body and grid commands separate. See [Phase 02 checks](../Regression/README.md#docs-phase-02).

**[Docs Phase 01](handover.md) · 2026-12-28.** File presentation and keyboard return are pane-local in TextDocumentEditorView, DocsInsert and TableCellTextEditorView. DocsHistoryWindow bounds the shared text and object timeline. DocsExportSource, DocsExportSheet and DocsExportPayload pin each export to its captured selection, note and saved views.

[Docs R7.11](docs-r7.11.md) completes the R7 sub-phase series (`R7.1`–`R7.11`, all local, not pushed), audits `DocsNavigationRail`, `DocsQuickTap`, `DocsSplitBridge`, keyboard/undo/stress suites, and all 15 `withAnimation` calls in `App/Sources/Editor/Docs*.swift`, gates `DocsDailyTasksCard` on `accessibilityReduceMotion` (`R7.11-B`), and adds 3 regression tests (`DocsAccessibilityAndSplitR711Tests`). Protected surfaces and all four owner holds stay untouched.

[Docs R7.10](docs-r7.10.md) audits `DocsExportSource`, `DocsExportAssets`, `DocsExportPayload`, `DocsExportSheet`, and `DocsExport` (`R7.10-A`–`D`), adds the missing `160 characters per value` disclosure in `DocsExportSheet`, and adds 3 regression tests (`DocsExportR710Tests`). Shared backups, `CollectionExportSheet`, Handwritten Notes, Standalone Whiteboards, Library, Home Quick Actions (`GAP-10`), and shared tags remain untouched.

[Docs R7.9](docs-r7.9.md) audits `TextBlockContent`, `DocsSourceAndSketch`, `AdvancedTextContent`, `TextContentRenderer`, `DocsExportPayload`, and `DocsExportSheet` (`R7.9-A`–`C`), resets stale `copied` badge on `source`/`language` change in `DocsCodeEditorSheet`, updates Markdown export in `DocsExportPayload` to reuse `TextBlockContent.code`/`equation` `.markdown`, and adds 3 regression tests (`DocsSourceAndMathR79Tests`). Handwritten Notes, Standalone Whiteboards, Library, Home Quick Actions (`GAP-10`), and shared tags remain untouched.

[Docs R7.8](docs-r7.8.md) audits `DocsPlanning`, `DocsCapture`, `DocsQuickEntry`, `DocsCalendarView`, `DailyNoteSheet`, `DocsTasksAndDaily`, `TextTaskEditor`, `TextTaskAlerts`, `TextTaskList`, and model task/day/reminder types (`R7.8-A`–`E`), clears stale page-load errors on `owner` switch in `DocsQuickEntry`, adds deterministic `DocsPlannedTask.ordered(on:rows:zone:)` for `DocsCalendarView.plannedWork`, rejects blank titles on non-remove saves in `DocsTaskDetailsSheet`, and adds 3 regression tests (`DocsPlanningR78Tests`). Handwritten Notes, Standalone Whiteboards, Library, Home Quick Actions (`GAP-10`), and shared tags remain untouched.

[Docs R7.7](docs-r7.7.md) audits `DocsPhotoRows`, `DocsPrivateBoard`, `DocsPrivateBoardStore`, `DocsMediaAndLinks`, and `DocsSourceAndSketch` (`R7.7-A`–`D`), adds a `Task.isCancelled` guard in `DocsTemplateGallerySheet`, and adds 3 regression tests (`DocsMediaR77Tests`). Handwritten Notes, Standalone Whiteboards, Library, Home, and shared tags remain untouched.

[Docs R7.6](docs-r7.6.md) audits inline Collections, Gallery, Board, records, covers, and caches (`R7.6-A`–`E`), adds `accessibilitySize` single-column Gallery height sizing in `DocsCollectionSizing.height` / `DocsCollectionCard`, and adds 3 regression tests (`DocsCollectionsR76Tests`). Shared Library Collections, Handwritten Notes, Home, and shared tags remain untouched.

[Docs R7.5](docs-r7.5.md) audits Docs tables, cell slash (`C01–C13`), page cells, formulas, and summary footers (`R7.5-A`–`F`), fixes sparse-selection mixed-state detection in `DocsCellTraits`, hardens `DocsFormulaBuffer.insert(_:completing:)`, and adds 4 regression tests (`DocsTablesR75Tests`). `F27` extensions remain research-only. Handwritten Notes, Canvas tables, Library, Home, and shared tags remain untouched.

[Docs R7.4](docs-r7.4.md) audits `DocsPageStyle`, `DocsPageStyleDock`, `DocsStyleGallery`, `DocsSavedStyles`, `TextPageStyle`, and `TextBlockTemplate` (`R7.4-A`–`D`), releases stale cover bitmap state in `DocsCover` on removal, and adds 3 regression tests (`DocsStylesR74Tests`). `R7.4-B`, `C`, and `D` required no code change. Handwritten Notes, Library, Home, and shared tags remain untouched.

[Docs R7.3](docs-r7.3.md) audits `DocsPageFlow`, `DocsPageCard`, `TextBlockPlan`, and `DocsDirectBlocks` (`R7.3-A`–`D`), adds zero-height/invalid-zoom drop guards in `DocsDirectLayout.drop`, and adds 3 regression tests (`DocsStructureR73Tests`). `R7.3-A`, `B`, and `D` required no code change. Handwritten Notes, Library, Home, and shared tags remain untouched.

[Docs R7.2](docs-r7.2.md) audits all 7 core Docs writing, insert, boundary, and style-panel files (`R7.2-A`–`E`) and fixes mixed-selection Outdent/Indent disabling, stale contrast warnings in `DocsStylePanel`, and extended-sRGB `NaN` clamping in `DocsFormat.contrast`. `R7.2-A`, `B`, `C`, and `E` required no code change. Handwritten Notes, Library, Home, and shared tags remain untouched.

[Docs R7.1](docs-r7.1.md) audits all 14 modern Docs navigation, search, Quick Open, and inline-tag files (`R7.1-A`–`E`) and applies surgical fixes for `railNotes` tie-break sorting, empty-title VoiceOver labels, blank-query `find.match` reset, `findBodyLimit` reset on query change, `DocsFindRecords` / `TextBlockBacklinks` title/link/whitespace guards, and `inlineTagBar` Unicode ordering. `R7.1-C` required no code change. Handwritten Notes, Library, Home (`GAP-10`), and shared tags remain untouched.

[R7 feature plan](docs-r7.md) maps 50 Docs journeys to eleven separately authorized sub-phases, source entry points and regression cases. R6 at ba3d19a is the implementation baseline. The external repair handoff adds files 35–38 for the plan, active checklist, source-row index and launch prompt. R7.1 starts with the modern Docs navigation rail, search and tags. No implementation in this planning update.

[Docs R6](docs-r6.md) adds pure `DocsPageBreakLayout` for phantom-free Pages-mode sheet snapping, coalesces empty `.pageBreak` sections in `TextContentRenderer.pdfSections`, aligns HTML `.break` print CSS and Markdown `"<!-- pagebreak -->"` output in `DocsExportPayload`, and adds accessibility labels/`minHeight: 32` on `TextBreakCard`. Handwritten Notes, Standalone Whiteboards, Library, and R0–R5 remain untouched.

[Docs R5](docs-r5.md) adds placement-local `viewOrder`, `showCalculationRow`, and `showViewTabs` on `DocsPlacementStyle`, `DocsCollectionViewNaming`, compact `DocsNewViewPanel`, `DocsReorderViewsSheet`, and adaptive Gallery column-count height sizing in `DocsCollectionSizing`. Shared Library Collections, `CollectionViewDraft`, Handwritten Notes, and Standalone Whiteboards remain untouched.

[Docs R4](docs-r4.md) adds pure-Foundation `DocsPrivateBoard` / `DocsPrivateBoardRules`, optional `VeritasDocument.docsPrivateBoards` and `isPrivateDocBoard`, fail-closed `VeritasLibraryStore` / `VisionOCRIndexer` guards, `DocsPrivateBoardStore` / `DocsPrivateBoardCard`, single-commit private board creation inside Docs, and `NoteEditorView` `privateBoard: true` canvas hosting. Standalone Whiteboards, legacy links, Handwritten Notes, and Library remain untouched.

[Docs R3](docs-r3.md) adds pure `DocsActiveRowGeometry` shared by the active editing row band, trailing in-row grip (`DocsActiveRowGripButton`), reserved trailing text inset, selection-mode circle centers/sweep hit-zones, and swipe hit bands. `DocsDirectSurface` now separates hold-to-select from deliberate drag/lift and permits object-chrome hold while the keyboard is open. Table drags require prior selection on modern Docs. No shared model or handwritten changes.

[Docs R2](docs-r2.md) adds a transient DocsWritingBoundary between TextKit layout and the next edit. The coordinator supplies a visible object order and live offsets. DocsInsertion carries a reserved destination through a picker. DocsInsert owns command ordering. The stored model is unchanged.

[Docs R1](docs-r1.md) keeps the insertion operation through the existing TextKit bridge. DocsInsertionOrigin identifies a mounted edit, DocsBodyInstallation validates publication, DocsInsertionReveal targets the owning layout, and DocsMediaTicket separates attachment presentations. All are transient.

[Docs R0](docs-r0.md) extends the optional insertion observer with validation, explicit write, mounted load source, anchors, layout and gesture checkpoints. Only the disposable hosted workflows install the observer. DocsInsertionProbe lives in the regression target.

[Build 327](docs-q9.md#build-327) separates TextDocumentEditorView lifecycle work into editorDidAppear, editorDidDisappear and resetForDocumentChange. Keep the existing modifier order and one mounted editor.

[Q9 integrated review](docs-q9.md) links DocsProjectWorkflowTests to capture, persisted tags, task scans, record editing, scoped exports and both pane roles. The simulator inventory includes inline @MainActor test declarations. No Q9 production changes.

[Q8](docs-q8.md) captures DocsExportSource per pane. DocsExportPlan scopes descendants and media. DocsExportRows evaluates saved views on explicit consent. DocsExportPayload feeds the sheet and DocsExportAssets writes scoped TextBundles. No shared store changes.

[Q7](docs-q7.md) connects DocsViewTabs, DocsRecordPage, DocsCellSlashSession and DocsPhotoRows to checked placements and live paragraph geometry. BM-16 and BM-17 cover the photo lanes and media owners.

[Q6 writing, appearance and retrieval](docs-q6.md) connects DocsFindOptions, placed records and history to the modern inspector and editor. DocsSavedStyles stores device preferences. Only blank Folders Docs consume the default.

[Q5 Docs planning](docs-q5.md) adds Quick Entry, civil-day links, Daily defaults and a Calendar projection over saved and live task owners. TK-21, TK-22, WD-12, WD-13 and DI-13 cover these routes.

[Q4 Quick Open and inline tags](docs-q4.md) adds Docs destination search, local tag badges and checked occurrence navigation. IX-20 through IX-23 cover gestures, keyboard, tag swaps and rebuilds.

[Q3 Documents and Split](docs-q3.md) adds a per-window inspector cache, checked link navigation, pane ownership and explicit return handling. IX-16 through IX-19 cover these changes.

[Docs Q2](docs-q2.md) adds a read-only folder projection, scene tab references, confirmed Doc creation and sidebar preferences to the modern Docs rail. IX-13 through IX-15 cover these paths.

[Docs Q1](docs-q1.md) introduces a pane-local sidebar, inspector memory and checked note switching. The neutral shared drawer remains available to Classic and canvas. IX-09 through IX-12 cover the new paths.

**Docs 8O.1** · [Backup integrity & export correctness](docs-8o1.md) pack/remap `markupFilename`, `docsFiles`, `docsSketches`, and `docsLinkCards.thumbnailFilename` in `.veritas` archives (`G1`), add fail-closed `DocsExportScopedContent` (`G2`), children-only `activePageBody` (`G26`), paginated PDF/table/untruncated PNG rendering (`G3`), honest `includeCollectionPreviews` (`G4`), and Craft V29 image aspect/font controls (`G25`).

**Docs 8M.7 & 8N.1** · [Scope matrix & retrospective Craft parity audit](docs-8m7-and-8n1.md) complete the Phase 8 Docs audit against Craft 3.7.3 IPA (`default.css`, bundles), `V01`–`V52`, and official docs. Fixed dynamic page-title scaling (`DocsPageLayout.dynamicTitleFontSize` / `dynamicTitleWeight`) and genuinely pinned `#`/`1..N`/`+` left gutter in `DocsCollectionTable` (`DS-16`). Release sign-off remains gated on CircleCI and physical iPad matrix (`PF-30`, `DA-01–05`, `ST-01–07`).

**Docs 8M.6** · [Source blocks, native drawing and templates](docs-8m6.md) add pure-Foundation `DocsSourceAndSketch.swift` (`DocsSketchBackground`, `DocsSketchObject`, `DocsTemplateCategory`, `DocsTemplateCardDescriptor`), optional `VeritasDocument.docsSketches`, Craft V46 `DocsCodeEditorSheet` + `DocsEquationEditorSheet`, V41 bounded single-page `DocsSketchSheet` + `DocsSketchCardView`, and V52 searchable `DocsTemplateGallerySheet`. Native `Whiteboard` stays intact; M6d Mermaid stays gated; Classic retains `AdvancedTextSheet` and `TextTemplateSheet`.

**Docs 8M.5** · [Selection and page export](docs-8m5.md) add pure-Foundation `DocsExport.swift` (`DocsExportScope`, `DocsExportFormat`, `DocsExportPaperSize`, `DocsExportOrientation`, `DocsExportOptions`, `DocsExportBuilder`) and two-pane `DocsExportSheet.swift` (`DocsExportRenderer` with PDF + markup compositing, PNG, RTF, Markdown/HTML/plain text preview, unlocked `Print`, truthful omission disclosures, zero write on Cancel). Wired strictly under `!classicToolbars` via `Export & Preview…`.

**Docs 8M.4** · [Media, files, rich links and markup](docs-8m4.md) add pure-Foundation `DocsMediaAndLinks.swift` (`DocsImageFit`, `DocsImageSize`, `DocsLinkDisplayStyle`, `DocsFileAttachment`, `DocsRichLinkCard`, `DocsMediaValidation`), optional default-`nil` fields on `VeritasImageObject` / `VeritasDocument`, Craft V38 `DocsImageStylePopover`, V37 non-destructive `DocsImageMarkupSheet` (SHA-256 `.pkdrawing`), V12/V44 `DocsFileAttachmentCard` + `DocsQuickLookSheet`, V45 offline-first `DocsRichLinkCardView` + explicit-only `DocsMetadataFetcher`, and Inspector `.file`/`.link` indexing.

**Docs 8M.3** · [Tasks, reminders and daily notes inside Docs](docs-8m3.md) add `DocsTasksAndDaily.swift` (`DocsTaskMutation`, `DocsDailyNoteHeaderBar`, `DocsDailyTasksCard`, `DocsTaskDetailsSheet`, `DocsQuickTaskComposer`, `DocsMoveToDailyNoteSheet`), optional `TextTaskDraft.editedTitle`, native `"○ "`/`"☑ "` recognition and inline checkbox toggling in `DocsInspectorModel`/`DocsInspectorSidebar`, and DST/leap-day safe `DocsTasksAndDailyTests`. Classic retains `TextTaskSheet`; zero schema changes; no new global Calendar/Tasks/Library UI.

**Docs 8M.2** · [Document sidebar, search and links](docs-8m2.md) add `DocsInspectorProjection`, `DocsInspectorSidebar` (4-tab Table of Contents / Tasks / Attachments / Find, docked `>= 780 pt` / overlay `< 780 pt` without remounting TextKit), `DocsPageInfoSheet` (real local stats), and `DocsRecentMentionCache` (`Recently Used` in `@` mentions). Classic toolbars keep `outlineDockPanel` and `inNoteSearchStrip`.

**Docs 8M.1** · [Page style, layout and Focus](docs-8m1.md) add optional `TextPageStyle` fields (`Face.rounded`, text/document hex colors, backdrop kind/colors/asset/blur/effect, 8 vector `SeparatorStyle`s, `presetID`), `DocsStyleGallerySheet` (16 original searchable presets), `DocsPageStyleDock` (Craft V07 floating Bento Dock for modern Docs), `DocsBackdropView`, Craft V35 minimal Focus chrome (`modernFocusBar` + transient banner), and V51 overflow menu ordering. Classic toolbars retain `DocsPageInspector` and `focusBar`.

**Docs 8L.3** · [Inline Collection views and summaries](docs-8l3.md) replace the truncated modern Docs `CollectionPreview.Sample` with `DocsCollectionInlineProjection`, `DocsCollectionInlineCache`, `DocsCollectionMenus`, `DocsCollectionTable`, `DocsCollectionGallery` and `DocsCollectionBoard`. Schema 5 gains optional Docs view metadata (`docsFavorite`, card/preview/column/lane options) and `CollectionPlacement` gains note-owned `DocsPlacementStyle`. Classic, canvas previews and exports stay bounded.

**Docs 8L.2** · [Record pages](docs-8l2.md) use DocsRecordDraft, DocsRecordPage, DocsRecordProperty, DocsFieldEditor and DocsCoverImage from DocsCollectionCard and the opt-in expanded editor. CollectionModel owns optional presentation metadata. CollectionEditingSession commits one page with its field changes.

**Docs 8L.1** · [Create or place Collections](docs-8l1.md) maps DocsInsertPicker, DocsCollectionStart, DocsCollectionPlacement, TextDocumentEditorView and DocsCollectionCard. Only modern Docs ask CollectionPreview for inline targets. Library, canvas and export callers retain ordinary samples.

**Docs 8K.4** · [Ordinary cell pages](docs-8k4.md) use optional cell and block metadata, DocsCellPages, DocsCellPageEdit, DocsPageFlow, the Docs table controls and existing text history. The body owns each page and the cell caches its literal title.

[Docs 8K.3](docs-8k3.md) routes modern table menus through DocsTableInspector and DocsTableFormat. DocsTableEdit returns a grid and selection for one pane history operation. DocsTableTypography uses optional Docs cell overrides in layout, editing and Docs PDF export.

[Docs 8K.2](docs-8k2.md) connects TextDocumentEditorView and DocsTableGrid to DocsFormulaSession, DocsFormulaBuffer and DocsFormulaBar. TableFormulaHost defaults to the prior modal path. The new route is opt-in for modern Docs.

[Docs 8K.1](docs-8k1.md) adds DocsGridLayout, DocsTableGrid, DocsPickMode and DocsGridStep. TextDocumentEditorView hosts the modern grid, shares measured heights with the text stage and retains Classic. DocsTableBar provides cell and table commands. DocsInsert exposes square presets. TableSizeSheet opts into host-owned confirmation for Docs.

[Build 279 follow-up](docs-8j2.md#build-279-follow-up) connects DocsInsertPanel.InputField to inline titles and search. DocsTextBoundaries and WordUndoTextView now share Pageless terminal geometry.

[Docs 8J.2](docs-8j2.md) uses DocsPageFlow and DocsFlowManager for pane-local routing, disclosure and TextKit layout. DocsPageCard renders descendant previews and configures optional TextBlock.card. See TextBlockPlan for copy link remapping and TextPageStyle for native asset remapping.

Docs 8J.1 adds a pane-local selection and drag surface over the live text stage and a disjoint selection initializer for TextBlockPlan. [Ownership, sources and tests](docs-8j1.md). No storage schema changes.

Docs 8I.3 connects the editing strip, Style panel, block actions, list markers, clipboard representations and divider rendering. [Implementation and persistence map](docs-8i3.md). Only the optional focusRule flag extends the saved paragraph model.

Docs 8I.2 adds [visible gap checks, selection safeguards and photo drafts](docs-8i2.md) to the pane-local TextKit coordinator. TextBlockPlan.emptyBefore preserves the right neighbor’s depth. The prior emptySibling route keeps its subtree behavior.

Docs 8I.1 connects the catalogue, caret-relative panel, picker, organizer and table shortcuts. TextBlockPlan reserves an empty sibling and TextBlockTemplate can fill that explicit ID. [Entry points and ownership](docs-8i1.md).

Docs 8H.2 follow-up retains the normalized inserted body until the first history snapshot. The existing coordinator owns both the normal pre-edit route and recovery for a first storage mutation. See [build 273](docs-8h2.md#build-273-follow-up).

Docs 8H.2 uses one pane-local request, checked RTF and block index, an explicit store write for confirmed compound edits, then the existing history, publication and layout path. Ordinary typing stays debounced. See [implementation and verification](docs-8h2.md).

Docs 8H.1 adds a pane-local insertion observer and [hosted workflows](../Regression/iOS/DocsInsertionWorkflowTests.swift) with writable document and jump bindings. Only the synthetic tests install the observer. See [trace interpretation](docs-8h1.md).

Docs planning checkpoint 8G on codex/craft-tables. [Restart guide](docs-8g.md), [52 reference recordings](docs-8g-recordings.md) and [implementation queue](docs-8g-work.md). H1 starts at DocsInsert, DocsInsertPicker, the live TextDocumentEditorView and persisted revision. No app, model or test changes.

Phase 8F — [Docs acceptance tests](../Regression/iOS/DocsAcceptanceTests.swift) exercise mounted panes, Reading, large type, input composition, a dense note, formula and style views and a mixed document round trip. The [simulator runner](../Regression/simulator.py) verifies named tests in both configurations and exports synthetic Release attachments.

Phase 8E — [DocsTableBar](../App/Sources/Editor/DocsTableBar.swift) routes scopes and commands to TextDocumentEditorView. [Cell traits](../App/Sources/Editor/DocsCellTraits.swift), the shared format and appearance forms and the Docs branch of TableFormulaEditor use local drafts. CollectionPreviewCard opts in from Docs. See the [table and card guide](craft-text-tables-review.md#phase-8e-docs-tables-and-cards).

Phase 8D — [Docs Insert](../App/Sources/Editor/DocsInsert.swift) provides one option list and prefix validation. [The picker](../App/Sources/Editor/DocsInsertPicker.swift) uses the existing editors, grid and media providers. TextDocumentEditorView owns the receiving pane, TextKit commands, captured insertion, undo and final save. See the [walkthrough](craft-text-tables-review.md#phase-8d-docs-insert).

Phase 8C — [Docs organizer](../App/Sources/Editor/DocsBlockOrganizer.swift) projects one immutable TextBlockSnapshot into pane-local pages, folds, selection and destinations. TextDocumentEditorView routes to the existing serializer and document history. TextBlockPlan also supports explicit destinations and removal. [Using blocks](craft-text-tables-review.md#phase-8c-docs-blocks).

Phase 8B — [Docs shell and Page Style](craft-text-tables-review.md#phase-8b-docs-shell-and-page-style). TextDocumentEditorView owns the new default header, context bar, Aa and existing Classic toolbars. DocsPageStyle.swift handles preview, cover, text defaults and pane keyboard overlap. TextPageStyle.swift stores optional note settings. No 8C changes.

Phase 8A adds the [Docs design specification](docs-8a.md), [offline review screens](docs-8a.html) and [optional table research](docs-8a-research.md). The live editor remains at 7E.4. Open the local HTML file in a browser to compare screens and themes.

Phase 7E.4 Performance and regression review — Large notes now reuse the byte estimate of each immutable text undo snapshot. Trimming finishes before history is exported. The editor looks up anchored objects by ID and applies changed positions together, rejecting retired layouts. Task and outline scans avoid copying irrelevant lines. Source export appends styled spans in document order.

Phase 7E.3 Keyboard, accessibility and pane history — With the Text Note body active, hold Control and Command and press B for Pages & Blocks, D for Daily Notes, K for Block Backlinks, T for task details or J for Focus. Escape exits Focus after the slash menu and text composition have finished. The existing menus remain available. Reading keeps Find and navigation and blocks insert, replace and undo actions.

Phase 7E.2 Tasks, restore and export — In Library → Tasks choose On Date. Open tasks from the selected Daily Note appear alongside tasks due, scheduled or set to remind you that day. The original Today filter and reminder eligibility stay unchanged. Restore rebuilds calendar and layout flags from the accepted document.

Phase 7E.1 Text Note discovery — Use the typed filter in Library search for code, equation source or a Daily Note date. Matching a saved source or literal paragraph opens its first current block. In a Text Note, View → Block Backlinks finds referencing paragraphs in other active Text Notes. Select one to return to its source. Missing destination paragraphs are labeled.

Phase 7D Writing and Daily Notes — In a Text Note choose View → Focus Mode to hide toolbars, outline and inactive audio controls. Exit Focus restores the previous layout. Undo, redo and active audio controls stay accessible. Open Daily Notes from the Library sidebar or the Text Note View menu. Pick a date, use Today or jump between existing dates. Open a match or create a blank note or a copy of a content template. Reading only opens existing days.

Phase 7C.2 Whiteboards and explicit page breaks — Insert → Whiteboard embeds a new or existing Library drawing. Open the preview and use Return to Text on the native canvas to revisit the paragraph. Manage changes the reference. Insert → Page Break reserves the next sheet in Pages and shows a removable marker in continuous layouts. Each break starts a new PDF section. Markdown and RTF keep explicit markers.

Phase 7C.1 Code and equations — In a Text Note use Insert → Code Snippet or Equation. A new title paragraph owns the content. Edit the source in its card, copy it or remove the content while retaining the paragraph. Reading allows inspection and copying. Use Pages & Blocks for movement or duplication. Reuse the note as a template for independent copies.

Phase 7B.3 Local reminders — Set Remind Me in task details. Library → Tasks → Reminders shows all open reminder dates offline. Local Alerts on This Device is optional and off by default. Allow alerts on that installation to queue the next 48 future reminders. The queue refills when Veritas becomes active, on refresh and after relevant edits. Return to the Library after tapping an alert while editing. A supported tap opens the original paragraph after checking that the reminder still matches.

Phase 7B.2 Offline Tasks — Place the caret in a paragraph and choose Insert → Create or Edit Task. Add a priority, schedule, deadline and reminder independently. Toggle the existing checkbox or use Completed. Convert to Text removes the marker and task details. In Library → Tasks, search across active Text Notes, choose a status or date filter and sort. Tap the row to edit in the source or its arrow to jump. Reading allows navigation only.

Phase 7B.1 Content Templates — Use Insert → Content Templates in a Text Note. Insert Lab Report, Revision Schedule or Expense Tracker. Choose Use This Note as a Template to make an editable source available in other Text Notes. Unmark it to stop future reuse. Insertions use the start of the selection and preserve selected text. In the middle of a paragraph the rest continues after the inserted blocks.

Phase 7A.2 Pages and Blocks — In a Text Note open View → Pages & Blocks. Tap a paragraph to jump, a page to enter, Back to return or a chevron to fold a heading or section. Use the row menu for a single block or choose Select From Here and use the last sibling’s menu. Group as Page or Section adds a title. Move up or down, move into the preceding group, lift out, duplicate, add a child page or ungroup while keeping title text. Use Copy Block Link, then View → Paste Block Link or paste the URL into Add Link. Open Link resolves the target in the existing pane or switches the requesting pane after saving.

Phase 7A.1 Text block model — TextBlockIndex maps live UTF-16 paragraph offsets to optional ordered TextBlock identities on VeritasDocument. TextBlockPlan computes movement, duplication, wrapping, nesting and ungrouping. The Foundation tests in TextBlockTests exercise changes, rich runs, identity, invalid metadata and anchored copies.

Phase 6F.5 — Search builds and checks entries together, discards projections above budget and stops at the first match beyond the page. CollectionStore publishes the new revision. The shared editor offers Reload on external changes and Retry on a failed load. Close a draft before reloading. Use Command-R for recovery and Shift-Command-E for export.

Phase 6F.4 — LibraryCollectionBackupMatrixTests exercise converted choices, hidden and ordered fields, all three layouts, scoped summaries and page text across folder and legacy recovery. CollectionBackupIntegrationTests now restore two notes sharing a view plus a trashed relation target through Files, ZIP and legacy containers.

Phase 6F.3 — Choose Export Collection in the editor menu. Save CSV, PDF, Markdown or RTF. Saved view includes visible fields in order, every matching row once including collapsed groups, and relation counts. Complete includes hidden fields, all rows, page text and relation IDs. Complete JSON preserves typed data, settings and identities. Use full library backup for restore. CSV prefixes formula-like text with an apostrophe.

Phase 6F.2 — Use Collections in the global Library source filter. CollectionSearchSection searches titles, fields, choice labels, typed values and page text. Open a record by ID even when a saved view filters it out. Edit through the existing page, then use Collection undo. Results show 50 at a time.

Phase 6F.1 — Use Convert Table to Collection from a selected cell or range in either editor. TableCollectionSheet previews the whole grid using TableCollectionConversion. A stored header wins. Otherwise distinct text labels above typed data suggest a header. Override it before mapping fields. Rename columns and choose text, number, date, checkbox, URL, single choice or multiple choice. Commas split multiple choices. Labels ignore surrounding spaces and case, keeping the first spelling. Empty cells stay blank.

Phase 6E.2 places saved Collection views in notes. [Placement geometry and changes](../Packages/VeritasKit/Sources/DocumentModel/CollectionPlacement.swift) keep local IDs and anchors in VeritasDocument. [The picker and manager](../App/Sources/Editor/CollectionPlacementSheet.swift) open the existing Collection editor. [Preview cards](../App/Sources/Editor/CollectionPreviewView.swift) use the shared evaluator and CollectionStore notifications. [The canvas layer](../App/Sources/Editor/CanvasCollectionLayer.swift) culls by pane viewport. TextDocumentEditorView resolves line exclusions and records offset changes with text history. See [workflows](craft-text-tables-review.md#phase-6e2-collections-in-notes) and [CL-62 through CL-71](../Regression/README.md#collections-in-notes-on-ipad).

Phase 6E.1 connects the [record picker and linked page inspector](../App/Sources/Library/CollectionLinks.swift) to [relation navigation](../Packages/VeritasKit/Sources/DocumentModel/CollectionRelations.swift) and CollectionStore. [Summary controls](../App/Sources/Library/CollectionSummaryViews.swift) configure [typed summaries](../Packages/VeritasKit/Sources/DocumentModel/CollectionSummary.swift) in the existing saved view. See [workflows](craft-text-tables-review.md#phase-6e1-relations-and-summaries) and [CL-51 through CL-61](regression-tests.md#cl-library-collections).

Phase 6D adds [Gallery, Kanban and record pages](craft-text-tables-review.md#phase-6d-gallery-kanban-and-record-pages) to Library Collections. [Card views](../App/Sources/Library/CollectionCards.swift) and the existing Table consume one immutable [presentation](../App/Sources/Library/CollectionTablePresentation.swift) at a time. [Board operations](../Packages/VeritasKit/Sources/DocumentModel/CollectionBoard.swift) create typed drafts and validate moves through the existing history and store. [Record pages](../App/Sources/Library/CollectionDraftView.swift) edit properties and an optional plain text body. The [Collection model](../Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift) derives schema 1, 2 or 3 at file boundaries. See [board tests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionBoardTests.swift) and [CL-39 through CL-50](regression-tests.md#cl-library-collections).

Phase 6C.2 connects the [Library Collection editor](../App/Sources/Library/CollectionLibraryView.swift) to [Table presentation](../App/Sources/Library/CollectionTablePresentation.swift), [Table controls](../App/Sources/Library/CollectionTableView.swift), [View Options](../App/Sources/Library/CollectionViewOptionsSheet.swift) and [filter drafts](../App/Sources/Library/CollectionFilterSheet.swift). See [saved view workflows](craft-text-tables-review.md#phase-6c2-saved-table-views) and [CL-21 through CL-38](regression-tests.md#cl-library-collections). Records, options and fields share one CollectionEditingSession. Both the focused runner and hosted test target include [presentation tests](../Regression/iOS/CollectionPresentationTests.swift).

Phase 6C.1 extends CollectionSavedView with [view configuration](../Packages/VeritasKit/Sources/DocumentModel/CollectionViewConfiguration.swift). [CollectionViewEvaluator](../Packages/VeritasKit/Sources/DocumentModel/CollectionViewEvaluator.swift) evaluates a validated immutable Collection. Row indices belong only to the input revision. Use the stable record ID for edits. [View tests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionViewTests.swift) cover CL-21 through CL-36 and CL-38 model behavior. See [the saved view contract](craft-text-tables-review.md#phase-6c1-view-model). UI follows in 6C.2.

Phase 6B adds [Collections in the library](../App/Sources/Library/CollectionLibraryView.swift), [typed drafts](../App/Sources/Library/CollectionDraftView.swift) and a [shared Table view](../App/Sources/Library/CollectionTableView.swift). [CollectionEditingSession](../Packages/VeritasKit/Sources/DocumentModel/CollectionEditing.swift) commits through CollectionStore and owns the open editor's history. [FilesFolderBackupManager](../App/Sources/BackupManager/FilesFolderBackupManager.swift) uses [LibraryCollectionBackup](../Packages/VeritasKit/Sources/DocumentModel/LibraryCollectionBackup.swift) for folders and ZIPs, and [CollectionBackup](../Packages/VeritasKit/Sources/DocumentModel/CollectionBackup.swift) for legacy archives and restore reporting. Settings includes file counts and bytes. See [workflow and recovery](craft-text-tables-review.md#veritas-phase-6b-on-codexcraft-tables) and [CL-11 through CL-20](regression-tests.md#cl-library-collections).

Phase 6A adds the [Collection model](../Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift) and [CollectionStore](../Packages/VeritasKit/Sources/DocumentModel/CollectionStore.swift) under DocumentModel. Use VeritasLibraryStore.collections for asynchronous access. Each Collection owns fields, choices, records and views. A [document](../Packages/VeritasKit/Sources/DocumentModel/VeritasDocument.swift) carries optional placements only. Use setCollectionReferences to validate a replacement and renewIdentityForCopy when copying a note. Tables and TableCalculation do not depend on these records. There is no creation UI or production backup integration in 6A. See [storage and compatibility](craft-text-tables-review.md#veritas-phase-6a-on-codexcraft-tables) and [CL-01 through CL-10](regression-tests.md).

Phase 5 shares [SpreadsheetTableImporter](../App/Sources/DocumentIO/SpreadsheetTableImporter.swift) between workbook notes and [in-note import](../App/Sources/Tools/SpreadsheetTablePicker.swift). ParsedSheet stores explicit formula elements separately from the string grid. [TableSpreadsheetFormula](../Packages/VeritasKit/Sources/DocumentModel/TableSpreadsheetFormula.swift) tracks source, worksheet address, optional cache and unsupported reason. [TableCellAccessibility](../App/Sources/Tools/TableCellAccessibility.swift) supplies VoiceOver actions. [TableTransformDraft](../Packages/VeritasKit/Sources/DocumentModel/TableTransformDraft.swift) keeps previews outside the document. See [the workflow and limits](craft-text-tables-review.md).

Phase 4 shares [column layout and row styling](../Packages/VeritasKit/Sources/DocumentModel/TableLayout.swift) between canvas, Text Notes and PDF. The [handles](../App/Sources/Tools/TableColumnHandles.swift) use table-local coordinates inside the rotation. [Table Appearance](../App/Sources/Tools/TableAppearanceSheet.swift) edits a draft from the range badge. [Custom Table](../App/Sources/Tools/TableSizeSheet.swift) returns TableDimensions to the existing pane or anchored insertion path. Split View routes through PaneCommandHandlers.chooseTableSize. See [TB-14 through TB-17](regression-tests.md).

Phase 3 stores optional [TableNumberFormat](../Packages/VeritasKit/Sources/DocumentModel/TableNumberFormat.swift) on each cell and independent header flags on the table. TableCalculation.value(at:) is raw. Use display(at:) for user-visible output. [TableNumberFormatSheet](../App/Sources/Tools/TableNumberFormatSheet.swift) and TableSelectionMenu are shared by both editors. Grid commits preserve the live rect and placement.

Phase 2C puts reference updates and local relative copies in [TableReferences](../Packages/VeritasKit/Sources/DocumentModel/TableReferences.swift). TableCalculation supplies display values to the editors, selection commands, PDF, Markdown, RTF, excerpts and search. The editable document and archive keep source and optional isFormula. User-facing workflows and limits are in the [table review](craft-text-tables-review.md).

[TableFormulaEditor](../App/Sources/Tools/TableFormulaEditor.swift) hosts one sheet per presenting pane. Type = in an empty cell or use the badge. Tap addresses or enable Select Range and drag. The grid reads immutable background results. TableFormulaDraft checks the document, table contents, dimensions and lock before committing.

Phase 2A adds [TableFormula](../Packages/VeritasKit/Sources/DocumentModel/TableFormula.swift) and [TableCalculation](../Packages/VeritasKit/Sources/DocumentModel/TableCalculation.swift). Cell text remains source. Optional isFormula enables evaluation. Derived snapshots stay outside document history.

Table selection commands live in [TableSelectionMenu](../App/Sources/Tools/TableSelectionMenu.swift) for both TextDocumentEditorView and VeritasTableOverlayLayer. [TableOperations](../Packages/VeritasKit/Sources/DocumentModel/TableOperations.swift) holds transient calculations and coordinate edits. There is no new stored format.

For page moves the drawer supplies the destination with the reordered snapshot. After rebuilding the spatial index the drawer pane and observing panes call InkCanvasView.applyPageReorder with the new pages and their own viewport. NativeNoteCanvas refreshes its visible window on the existing surface. PDF background jobs notify all requesting panes. Insert Space captures source rectangles. The reader uses SnappedInkRenderer for solid editable graphite outlines.

Build 211. PagesReaderPDFCache paints native ink for on-demand native sheet PDFs as well as imported PDF overlays. PageManagerDrawer sends the reordered document directly to its save handler. CanvasInkGeometry classifies intact held connectors for the shared arrow editor.

Build 210 follow-up. PagesReaderOverlay supplies a visible PencilKit renderer to PDFAndExportManager. CanvasInkGeometry owns the shared cloud and speech bubble paths, snap contour promotion and persisted transverse scaling. CanvasSelectionTransforms resolves Insert Space membership.


Veritas is an offline-first iPadOS 17+ notebook and document reader. A user should be able to annotate a PDF, write on a page or infinite board, organize material in a library, and restore it on another installation. Handwriting should keep its appearance through lift, edits, navigation, export and reload.

Start with [agent instructions](../AGENTS.md). Check [team activity](team-activity.md) for the integration point, [known issues](known-issues.md) for open verification, [decisions](decisions.md) for constraints and [chat history](chat-history.md) for intent. The [handover](handover.md) is the detailed engineering record.

## Follow an edit through the app

On PencilKit-Native-Canvas, start with [NativeNoteCanvas](../App/Sources/InkEngine/NativeNoteCanvas.swift) and InkCanvasView.updateWritingSurface. PF-16 keeps the pane canvas attached. PencilKitMotionPreview handles only selected strokes in native mode. PencilKitWritingSurface captures ruler and compass contacts separately. VeritasInkBridge records holds, NativeInkPayload stores optional identity, and CanvasInkGeometry maps an intact selection to an editable node for Chain or text.

| Area | Start here | Check downstream |
|---|---|---|
| Library and launch | VeritasApp, LibraryRootView, SettingsSheetView | Library index, thumbnails, tags, OCR, subjects and recovery on startup |
| Editor | NoteEditorView, SplitPaneCommandBus, VeritasCanvasPaneView and VeritasCanvasPaneActions | Focused pane, toolbar, Arch, document coordinates and undo snapshots |
| Ink | [Writing surface](../App/Sources/InkEngine/PencilKitWritingSurface.swift), [stroke bridge](../App/Sources/InkEngine/PencilKitStrokeBridge.swift) | Input tool, native archive, masks, transform, appearance and stroke ID |
| Presentation | [Display entries](../App/Sources/InkEngine/PencilKitDisplay.swift), [motion preview](../App/Sources/InkEngine/PencilKitMotionPreview.swift), [layout](../Packages/VeritasKit/Sources/InkEngineMath/NativeInkPreviewLayout.swift) | Separate document pixels, selected ink, live input and native tile handoff. Never persist a preview as the document |
| Objects and guides | CanvasSelectionTransforms, ShapeEraseSplitter, PaperCanvasUnderlayView | Hit testing, partial erase, connectors, text, locks, gesture cancellation and transforms |
| Documents and assets | VeritasDocument, VeritasLibraryStore, FilesFolderBackupManager | Backward-compatible decoding, asset references, portable backup, folder restore and search |
| Reading and export | PagesReaderOverlay, TextDocumentEditorView, PDFAndExportManager | Rotated PDF coordinates, both reading orientations, image memory and text history |

The app lives in `App/`. Shared Swift modules and package tests live in `Packages/VeritasKit/`. Keep FileParsers independent of UIKit. XcodeGen uses [project.yml](../project.yml). On this branch [VeritasPageLayout](../Packages/VeritasKit/Sources/DocumentModel/VeritasPageLayout.swift) joins Pages and Single Page at zero gap and reserves 16 points for legacy migration. Whiteboard is unbounded. Text Document has its own editing and undo timeline.

## Starting in a fresh checkout

1. Confirm the task branch, base SHA, local changes and available tools. A cloud checkout cannot rely on another user's Downloads folder or unpushed commits.
2. Trace the requested interaction from input to model, display, history and persistence. Identify applicable [regression cases](regression-tests.md) before editing.
3. Follow the [execution guide](../Regression/README.md). Run `python3 Regression/check.py` at the repository root. Use `--full` on a Mac with Swift, XcodeGen, Xcode and an iPad simulator. Record any missing tools explicitly.
4. Verify CI against the exact SHA. The [CircleCI workflow](../.circleci/config.yml) and [GitHub workflow](../.github/workflows/build-ipa.yml) gate packaging. A successful simulator run cannot establish on-device flicker, hover or Pencil feel.
