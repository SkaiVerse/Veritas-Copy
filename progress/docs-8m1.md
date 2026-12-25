# 8M.1 · Page style, layout and Focus in Docs

Base `7646f35aefe0adb47861c372374ab872a39aece8` on `codex/craft-tables`. [Scope](docs-8g-work.md#m1) · [Prior inline Collections](docs-8l3.md) · [Regression cases](regression-tests.md#ds-docs-shell-and-page-styling).

## Before editing

| Baseline and dependencies | Preservation and change |
|---|---|
| `DocsPageInspector` was a modal form sheet with `PaperThemeColor`, cover crop/description, `showTitle`, `wide`, `face` (`system`/`serif`/`mono`), and `spacing`. | Modern Docs (`!classicToolbars`) now opens a floating bottom Bento Dock (`DocsPageStyleDock`) live-previewing directly onto the Doc without writes or undo steps until `Apply`. Classic toolbars keep `DocsPageInspector` unchanged. |
| `TextPageStyle` lacked `.rounded`, custom text/document colors, backdrop configuration, separator style, and preset ID. | Added optional default-`nil` properties with `#RRGGBB` and path-traversal sanitization so legacy notes decode unchanged and untouched files emit zero new keys. |
| `focusBar` showed a full-width top toolbar row. | Modern Docs uses Craft V35's minimal top-left circular `∨` Exit Focus control, compact Undo/Redo capsule, and transient `Focus Mode On` banner while keeping active audio controls and Escape exit. |
| `VeritasLibraryStore.cleanUpUnusedAssets` preserves all JSON keys ending in `filename`. | Added `backdropFilename` explicitly to `VeritasDocument.remapTextCover(_:)`, `VeritasLibraryStore` asset reconciliation, and `PDFAndExportManager.referencedAssetNames(in:)`. |

Rollback by reverting the 8M.1 commit after native backup. Older writers may ignore/drop optional 8M.1 `TextPageStyle` properties on resave, so keep readers compatible and preserve deduplicated backdrop/cover assets.

## Evidence reviewed

### Craft reference recordings (keyframes extracted outside Git)

- **V07 (`1798168673`, 8 s, 10 s, 30 s, 38 s, 45 s, 58 s, 63 s, 68 s, 82 s, 91 s, 98 s, 102 s, 113 s, 128 s, 136 s, 145 s, 159 s, 165 s, 170 s, 181 s):** Floating bottom 2-row Bento card (`Text Color` pen-nib preview, `Backdrop` live miniature, `Cover` thumbnail; `Font`, `Separators`, fanned `Styles` deck, `Paper` tile). Sub-panels swap in place with reset `↺` and close `×` returning to Bento: 2×6 circular swatches + contrast warning `⚠️` + custom picker (`Text Color` & `Document Color`), 4-tab `Backdrop` (`None`/`Solid`/`Gradient`/`Image`, `Blur`, `Immersive`/`Faded`), 4-pill `Font` (`Aa System`, `Ss`, `00`, `Rr`), visual `Separator Style`, searchable 3-column `Style Gallery`.
- **V08 (`1798168833`, 50 s) & V51 (`1798180684`, 4 s, 12 s, 17 s, 25 s, 33 s):** Overflow `...` menu hierarchy (`Page Style`, `Text Size`, `Wide Page`, `Find in Page`, `Table of Contents`, `View >`) and searchable Style Gallery on daily/dated notes preserving document identity.
- **V31 (`1798177178`, 22 s):** Existing `DocsPageCard` Page-vs-Card segmented toggle and preview picker already align closely; left card conversion semantics unchanged.
- **V35 (`1798177494`, 3 s, 6 s, 15 s, 31 s):** Outline/sidebar context menu exposes `Enable Focus Mode`; active Focus collapses chrome to a circular top-left `∨` button with transient `Focus Mode On` pill banner.
- **V36 (`1798177617`, 12 s, 22 s):** Horizontal rule separator styles distinct from layout page breaks.

### Craft 3.7.3 IPA reference (read-only metadata check)

- Verified `Payload/Craft.app/PageStyles/default.css` confirms the exact 4 font families (`system`, `system-serif`, `system-mono`, `system-rounded`) and baseline typography/heading hierarchy. No proprietary source code, binaries, CSS assets, or images were copied into Veritas; all 16 presets and 8 vector separator drawings are original Veritas implementations.
- **Tooling note:** Located existing Ghidra 12.2 (`C:\rea-work\tools\ghidra_12.2_PUBLIC`), JDK 27 (`C:\Program Files\Java\jdk-27.0.1.0.3`), and REA 6.10.1 (`rea doctor --provider ghidra` returned `healthy: true`). Deep Mach-O decompilation was not needed for 8M.1 because the videos + `default.css` fully established the UI structure, states, and font families.

## Implemented changes

- [TextPageStyle.swift](../Packages/VeritasKit/Sources/DocumentModel/TextPageStyle.swift): Added `Face.rounded`, `BackdropKind`, `BackdropEffect`, `SeparatorStyle` (8 styles), optional `textColorHex`, `documentColorHex`, `backdropKind`, `backdropPrimaryHex`, `backdropSecondaryHex`, `backdropFilename`, `backdropBlur`, `backdropEffect`, `separatorStyle`, `presetID`, `normalizedHex(_:)`, `sanitizedFilename(_:)`, and `backdropFilename` remapping in `remapTextCover(_:)`.
- [DocsStyleGallery.swift](../App/Sources/Editor/DocsStyleGallery.swift): 16 original searchable `DocsPagePreset` themes, `DocsSeparatorPreview` native vector renderer (`Canvas`), and searchable 3-column `DocsStyleGallerySheet`.
- [DocsPageStyle.swift](../App/Sources/Editor/DocsPageStyle.swift): `.rounded` font support, hex/RGB/darkness/WCAG contrast helpers, `effectivePaperUIColor` / `effectiveTextUIColor`, live `DocsBackdropView` (solid, gradient, SHA-256 downsampled image, blur, immersive/faded), and extended `DocsPageDraft` (`coverPhoto`, `backdropPhoto`, `removeBackdrop`, `hasChanges`, `resetToOriginal()`).
- [DocsPageStyleDock.swift](../App/Sources/Editor/DocsPageStyleDock.swift): Craft V07 floating Bento Dock and 7 in-place sub-panels (`Text Color`, `Backdrop`, `Cover`, `Font`, `Separators`, `Document Color`, `Layout`) plus `Style Gallery` sheet, respecting `accessibilityReduceMotion`, WCAG contrast warnings, `Cancel` inertness, and single-step `Apply`.
- [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift): Live visual preview via `activePageStyle` / `activePaperColor`, floating rounded paper sheet over `DocsBackdropView` in modern Pageless mode, `modernFocusBar` (`∨` Exit Focus + compact Undo/Redo capsule) + transient `Focus Mode On` banner, Outline button `.contextMenu` with `Enable Focus Mode`, Craft `V51` `docsMore` menu hierarchy (`Page Style`, `Text Size`, `Wide Page`, `Find in Page`, `Table of Contents`, `View >`), `VeritasDividerAttachment` support for all 8 separator styles, custom `textColorHex` in `defaultForeground` / `normalizeForegroundIfNeeded`, and `applyPageStyle` importing `backdropPhoto` in one undo step.
- [VeritasLibraryStore.swift](../Packages/VeritasKit/Sources/DocumentModel/VeritasLibraryStore.swift) & [PDFAndExportManager.swift](../App/Sources/DocumentIO/PDFAndExportManager.swift): Reconcile/bundle `backdropFilename` and respect `documentColorHex` / `textColorHex` / `.rounded` in Docs PDF export.
- Tests: [TextPageStyleTests.swift](../Packages/VeritasKit/Tests/VeritasKitTests/TextPageStyleTests.swift) (4 methods) and [DocsPageStyleFocusTests.swift](../Regression/iOS/DocsPageStyleFocusTests.swift) (5 hosted methods).

## Post-Phase-8 retrospective note (owner directive)

Per owner confirmation during 8M.1 kickoff: proceed phase by phase through Phase 8 first, and once all Phase 8 milestones are implemented, perform a dedicated **full parity check across every Docs feature** (including work predating 8M.1 such as 8L.3 pinned `#` left gutter, animations, spacing, popovers) and fill any remaining gaps before final release acceptance (`8N.1`).

## Build 293 repair

Supplied CircleCI step 107 log (`Debug-iphonesimulator`, Xcode `26.6`, base `355426a2c523e33712f7c94f387e284739aab73a`) failed in `EmitSwiftModule` with exit 65 on one distinct error reported 3 times:

- `App/Sources/Editor/DocsStyleGallery.swift:27, 67, 75`: `type 'PaperThemeColor' has no member 'obsidian'`.

Valid dark cases in `PaperThemeColor` are `.dark`, `.charcoal`, and `.chalkboard`. Replaced all 5 `.obsidian` references — the 3 reported sites in `DocsStyleGallery.swift` (`midnight`, `forest`, `blueprint`) plus 2 additional uncompiled sites in `DocsPageStyleDock.swift` (`Ink` swatch and custom dark-paper picker fallback) — with `.dark`. Zero `.obsidian` references remain across `App/`, `Packages/`, and `Regression/`.

Rollback by reverting this repair commit to reproduce the compile failure. No model, schema, or data changes.

## Build 294 repair

Supplied CircleCI step 107 log (`Debug-iphonesimulator`, Xcode `26.6`, base `9084f834eba0172a5e7acdeb6837d43b5d9ababd`) passed `EmitSwiftModule` and failed compiling `DocsPageStyleDock.swift:148` with exit 65:

- `extra argument 'height' in call` (SwiftUI forbids mixing `maxWidth:` with `height:` in one `.frame()` overload).

Scanned all `8M.1` and `8L.3` editor files for mixed fixed/flexible `.frame()` arguments and replaced all 3 occurrences in `DocsPageStyleDock.swift` (`lines 148, 211, 245`) with `minHeight: ..., maxHeight: ...`. Zero mixed `.frame()` calls remain.

Rollback by reverting this repair commit. No model, schema, or data changes.

## Known gaps and next steps

1. **Apple & device verification open:** Windows lacks `swift`, `xcodegen`, `xcodebuild`, Apple simulator, and physical iPad. Run `python3 Regression/check.py --full`, `swift test --package-path Packages/VeritasKit` (Debug/Release), and physical iPad checks for `DS-03`–`DS-08`, `DS-13`, `DS-14`, `WD-01`–`WD-03`, `AC-10`–`AC-11`.
2. **Online image providers / Create Image:** Intentionally excluded (offline-first privacy boundary; local Photos/gradients/solids only).
3. **Washi tape / bitmap decorative patterns:** Replaced with original native vector separators (`doubleLine`, `wavy`, `loop`, `diamond`, `regular`, `dotted`, `strong`, `dashed`).
4. **Stop point:** Stop after Phase 8M.1. Next planned milestone is **Phase 8M.2** (Document sidebar, search and links) — not started.
