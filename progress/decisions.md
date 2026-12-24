# Veritas decisions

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
