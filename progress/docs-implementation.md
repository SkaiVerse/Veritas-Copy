# Docs implementation register

Nine phases and 37 orders. A is baseline, B editor, C design, D tables, E Collections, F planning, G navigation and media, S storage and extensions, Q verification. Complete one part at a time. Respect prerequisites even when they cross phases. Use [handover](handover.md) for exact evidence and [permanent cases](regression-tests.md) for procedures. Each commit needs a scoped rollback. CI, physical comparisons and release approval are separate.

See the [candidate review](docs-candidate-review.md) for phase counts, limits and outstanding proof. See the [storage compatibility register](docs-storage-compatibility.md) for per-feature writer decisions. See [service decisions](docs-service-decisions.md) for the OS and provider gates.

The ordered register below includes seed cases. Retain independent Split panes, both handwriting modes, legacy documents, offline privacy and recovery. Four fingers open Quick Open. Keep two-finger Undo and three-finger Redo, three Gallery sizes, draggable tools and quiet table coordinates. Inbox uses a managed system document protected in full backups. R8 is authorized after engineering prerequisites pass. Existing external service exclusions remain. Check progress at 48 hours and continue until all agreed changes pass. Any missing proof stays open.

| ID | Goal | Requires | Seed cases | State |
|---|---|---|---|---|
| A00 | Baseline and safety | Start | PF-30 KA-06 ST-07 | Baseline recorded |
| A01 | Reference workbook and fixtures | A00 | BM-18 CL-104 DS-19 | Fixtures ready, measurements open |
| B01 | Row frames and selection bounds | A00 A01 | BM-03 BM-04 BM-18 DS-21 | Wrapped text shares geometry, physical checks open |
| B02 | Two-way selection and pull | B01 | BM-03 BM-12 BM-18 KA-08 | Release and reversal handling shared, device proof open |
| B03 | Sweep, hold, move and pane ownership | B02 | BM-04 BM-05 BM-08 BM-13 BM-19 KA-06 | Fixed rendered bounds and active pull sweep. Physical checks remain open |
| C01 | Shared Docs appearance and floating tools | A01 | DS-02 DS-08 DS-22 DT-04 | Inspector adapts commands, visual checks open |
| B04 | Writing and commands | B03 C01 | DI-01 DI-02 DI-05 DI-09 DI-10 BM-09 BM-10 BM-21 DI-17 DI-18 DI-19 DS-19 DS-20 BL-16 DS-11 DS-08 DS-22 DS-02 DS-23 | Caret menu and Style show the active list including toggles |
| B05 | Pages, cards, toggles and Back | B04 | BL-07 BL-13 BL-14 BL-15 BL-17 DS-23 BM-09 | Empty toggle prompt follows the measured blank child |
| B06 | Animated page boundaries | B05 | DS-18 DS-19 AC-10 AC-11 | Fit anchored PDF photos to their saved editor frames |
| C02 | [Original themes and style gallery](docs-style-catalog.md) | C01 | DS-04 DS-06 DS-13 DS-17 DS-24 DS-25 | Use the document divider strokes in every style preview |
| C03 | Useful original templates | C02 B05 | TK-01 TK-03 TK-04 TK-05 TK-06 TK-20 WD-07 | Browse twelve templates in horizontally scrolling categories |
| D01 | Quiet grid and ordinary table actions | C01 B01 | DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 | Mark the visible table origin throughout whole-object drags |
| D02 | Formulas and formatting | D01 | DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 | Preview table formatting on the receiving document paper |
| D03 | Page cells and structured copy | D02 B05 | DT-20 DT-21 DT-22 DT-24 BL-17 | Offer formatted Copy Cells on the strip and confirm the copied range |
| E01 | Immediate Collections and matched Gallery | A01 C01 | CL-96 CL-102 CL-104 CL-108 | Separate Gallery press feedback from persistent selection |
| E02 | Collection table and Kanban gestures | E01 B03 | CL-99 CL-100 CL-103 CL-105 CL-107 | Widths and manual row positions persist per saved view under schema 7. Positioned rows share the visible field projection; Apple build verification open |
| E03 | Full editing inside records | E02 B05 | CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 | Bind microphone permission to the requesting record and invalidate it on exit |
| E04 | Views, fields and relations | E02 | CL-100 CL-102 CL-103 CL-105 CL-110 | Distinct live search counts and explicit calculation scope in both presentations |
| F01 | One task identity across surfaces | A00 | TK-07 TK-10 TK-12 TK-21 IT-01 | Shared checklist projection, nested identity, alerts and unavailable states. Apple proof open |
| F02 | Tasks workspace | F01 C01 | TK-08 TK-11 TK-19 TK-22 TK-23 | Grouped workspace, capture, dates, batch actions, moves and keys. Apple and S01/F04 proof open |
| F03 | Calendar and Daily Notes | F02 | WD-04 WD-07 WD-09 WD-12 WD-14 TK-23 | Day cards, checked edits, date links, linked tasks, day return and date-range export. Home Inbox capture and mounted previews integrated. Historical completion gaps remain |
| F04 | Inbox and richer task persistence | F01 S01 | TK-13 TK-16 TK-17 IT-02 IT-03 IT-04 WD-10 | Task-only Inbox and Logbook integrated across Tasks and Home Calendar. Verify native restore and real device behavior. Other task metadata remains open |
| G01 | Navigation and retrieval | A01 C01 | IX-11 IX-16 IX-19 IX-20 IX-21 IX-24 IX-25 IX-26 IX-27 | Show incoming paragraphs below the linked page |
| G02 | Photos, files, playback and insertion recovery | B04 | BM-14 BM-16 BM-20 DI-07 DI-12 DI-14 DI-16 DI-20 DI-21 DI-22 | Keep photo markup open when the Doc write fails |
| G03 | Board, sketch and audio continuity | E03 G02 | AC-07 AC-08 AC-09 AC-13 AC-15 AC-17 CL-112 CL-113 BK-14 | Boards, capture, playback and sketch changes. Q04 scopes offsets and highlights to the owner. Physical checks open |
| G04 | Code, inline notation and math | C01 | AC-01 AC-02 AC-03 AC-06 AC-16 | Check code and equation presentation against the mounted window |
| G05 | Import, export and print fidelity | B06 D03 E03 G02 | AC-11 IT-05 IT-08 IT-09 IT-11 IT-12 IT-13 IT-14 | G05.1–17 first pass across scoped export, import and print. Apple output comparison open |
| S01 | Compatibility before new writes | A00 F01 | IT-03 IT-04 CL-109 BK-14 IN-11 | Journaled task-only owner plus native archive and folder protection. Apple recovery gates open |
| S02 | Advanced editing and search | B04 G01 | IX-24 IX-25 IX-28 IX-29 IX-30 BM-01 BM-15 BM-22 BM-23 BM-24 BL-10 | Advanced search, emoji, rich merge and restricted closed-Doc moves. Verify source-only undo and interruption |
| S03 | Additional renderers | G04 | AC-03 AC-05 AC-16 AC-18 AC-19 AC-20 IT-12 | Inline math TextKit compiler correction. Apple rendering evidence and diagram gates pending |
| S04 | New interchange and history | G05 S01 | IT-03 IT-08 IT-12 IT-14 BK-14 WD-17 CL-115 CL-116 IT-16 IT-17 IT-18 IT-19 IT-20 IT-21 | Date, Collection, folder and Word exports plus storage usage. TextBundle and migration review only. Recovery rehearsal only |
| S05 | OS and service decisions | A00 | KA-08 IT-01 TK-18 | Record seven service gates and preserve existing local routes |
| Q01 | Interaction review | A01 B02 | BM-18 BM-19 DS-19 CL-104 | Final touch correction implemented. Four physical P1 scenarios open |
| Q02 | Apple build and automation | A00 | PF-30 KA-07 ST-07 | Branch pushes use GitHub macOS. CircleCI is opt-in. Verify native results at each candidate SHA |
| Q03 | Matched visual and input proof | Q01 Q02 | KA-01 KA-04 KA-06 KA-08 KA-09 KA-10 | 176 comparisons reconciled. 59 translated labels in 13 languages. Matched input, visual and remaining localization work open |
| Q04 | Recovery, handwriting and performance | Q02 | IN-11 ER-01 UN-01 BK-14 PF-30 ST-01 ST-06 WD-03 AC-17 | Scoped recording metadata, playback ownership and cancellation. Recovery, handwriting and stress runs open |
| Q05 | Disposition and transfer | Q01 Q02 Q03 Q04 | ST-07 KA-06 BK-14 | Hold acceptance and record the remaining work across all nine phases |
