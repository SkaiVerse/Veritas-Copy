from contextlib import redirect_stdout, redirect_stderr
import io
import re
import runpy
import shutil
import sys
import tempfile
from pathlib import Path
import unittest
from unittest.mock import patch
from check import catalogue, verify_context, verify_report
from frames import compare
from simulator import choose_ipad, passed_methods, run_tests, test_inventory, verify_results


class EvidenceTests(unittest.TestCase):
    def test_integration_candidate_runs_release_and_isolated_tables(self):
        circle = Path(".circleci/config.yml").read_text(encoding="utf-8")
        section = circle.split("name: Verify Craft tables and Collections", 1)[1].split("      - run:", 1)[0]
        self.assertIn('set -eo pipefail', section)
        gate = 'if [ "$CIRCLE_BRANCH" = "codex/craft-tables" ] || [ "$CIRCLE_BRANCH" = "codex/integration-80" ]; then'
        commands = section.split(gate, 1)[1].split("\n            fi", 1)[0]
        self.assertIn("swift test --package-path Packages/VeritasKit -c release", commands)
        for mode in ("debug", "release"):
            self.assertIn("python3 Regression/table_tests.py -c " + mode, commands)

    def test_docs_branch_keeps_full_apple_gates_without_automatic_circle_jobs(self):
        github = Path(".github/workflows/build-ipa.yml").read_text(encoding="utf-8")
        circle = Path(".circleci/config.yml").read_text(encoding="utf-8")
        self.assertIn("codex/craft-tables", github.split("pull_request:", 1)[0])
        self.assertIn("if: github.ref == 'refs/heads/codex/craft-tables'", github)
        self.assertIn("build/artifacts/**/*.xcresult", github)
        self.assertIn("run_craft_macos:\n    type: boolean\n    default: false", circle)
        self.assertIn('not:\n            equal: ["codex/craft-tables", << pipeline.git.branch >>]', circle)
        self.assertIn("- << pipeline.parameters.run_craft_macos >>", circle)
        for command in ("swift test --package-path Packages/VeritasKit -c release -Xswiftc -enable-testing",
                        "Regression/table_tests.py -c debug", "Regression/table_tests.py -c release -Xswiftc -enable-testing"):
            for workflow in [github, circle]:
                self.assertLess(workflow.index(command), workflow.index("Regression/simulator.py"))
                self.assertLess(workflow.index("Regression/simulator.py"), workflow.index("Package Unsigned .ipa"))

    def test_q03_task_filters_keep_ids_and_localize_only_display_text(self):
        import json
        strings = json.loads(Path("App/Docs.xcstrings").read_text(encoding="utf-8"))["strings"]
        model = Path("Packages/VeritasKit/Sources/DocumentModel/TextBlockTask.swift").read_text(encoding="utf-8")
        for enum in ("Filter", "Order"):
            body = model.split("public enum " + enum + ":", 1)[1].split("}", 1)[0]
            keys = re.findall(r'=\s*"([^"]+)"', body)
            self.assertTrue(keys)
            self.assertFalse(set(keys) - {"Note"} - set(strings))
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        self.assertIn('.id(value.rawValue)', view)
        self.assertIn('Text(DocsStrings.label(title))', view)
        self.assertIn('DocsStrings.label(value == .scheduledToday ? "Scheduled Today" : title)', view)
        self.assertNotIn('DocsStrings.label(row.title)', view)

    def test_q03_toolbar_commands_use_the_same_spoken_and_pointer_label(self):
        import json
        catalog = json.loads(Path("App/Docs.xcstrings").read_text(encoding="utf-8"))["strings"]
        editor = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        labels = re.findall(r'(?:docsButton|inlineKey)\("([^"]+)"', editor)
        self.assertIn("Select Block", labels)
        self.assertIn("Strikethrough", labels)
        for label in labels + ["Hide Keyboard", "Show Keyboard", "Hide sidebar", "Show sidebar"]:
            self.assertIn(label, catalog)
        helper = editor.split("private func docsButton(", 1)[1].split("private var findVisible", 1)[0]
        self.assertIn("let localized = DocsStrings.label(title)", helper)
        self.assertIn(".accessibilityLabel(localized)", helper)
        self.assertIn(".help(localized)", helper)

    def test_q03_docs_catalog_has_all_reference_languages_and_stable_keys(self):
        import json
        catalog = json.loads(Path("App/Docs.xcstrings").read_text(encoding="utf-8"))
        languages = set("en de es fr hu it ja ko pl pt-BR vi zh-Hans zh-Hant".split())
        self.assertEqual(catalog["sourceLanguage"], "en")
        for key, entry in catalog["strings"].items():
            values = entry["localizations"]
            self.assertEqual(set(values), languages, key)
            self.assertEqual(values["en"]["stringUnit"]["value"], key)
            for item in values.values():
                self.assertTrue(item["stringUnit"]["value"].strip())
        library = Path("App/Sources/Library/LibraryRootView.swift").read_text(encoding="utf-8")
        for key in ["Tasks", "Calendar", "Daily Notes", "Templates", "Collections"]:
            self.assertIn(key, catalog["strings"])
            self.assertIn('DocsStrings.label("' + key + '")', library)

    def test_q03_reviewed_controls_use_the_docs_catalog_for_fixed_copy(self):
        root = Path("App/Sources")
        import re
        # These actions share the Docs table. Dynamic titles and identifiers stay verbatim.
        for name, keys in {
            "DocsCalendarView": ["Today", "Refresh", "Schedule", "Add Task", "Daily Notes"],
            "DocsCollectionBoard": ["Clear Search"],
            "DocsCollectionGallery": ["Clear Search"],
            "DocsCollectionMenus": ["Select", "Cancel"],
            "DocsCollectionCard": ["Back", "Retry"],
            "DocsQuickOpen": ["Back", "Cancel"],
            "DocsMediaAndLinks": ["Preview", "Retry"],
            "DocsPageCard": ["Cancel"],
            "DocsStylePanel": ["Preview", "Back"],
            "DocsSourceAndSketch": ["Undo", "Redo"],
            "DocsDirectBlocks": ["Organize Blocks"],
            "TextDocumentEditorView": ["Undo", "Redo", "Daily Notes", "Organize Blocks", "Tasks"],
        }.items():
            source = (root / "Editor" / (name + ".swift")).read_text(encoding="utf-8")
            for key in keys:
                self.assertIn('DocsStrings.label("' + key + '")', source, (name, key))
                for control in ("Button", "Text", "Section", "accessibilityLabel"):
                    # docsButton already translates its title internally.
                    literal = re.escape(control + '("' + key + '"')
                    self.assertIsNone(re.search(r"\b" + literal, source), (name, key))
        editor = (root / "Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        helper = editor.split("private func docsButton(", 1)[1].split("private var findVisible", 1)[0]
        self.assertIn("let localized = DocsStrings.label(title)", helper)
        self.assertIn(".accessibilityLabel(localized)", helper)
        self.assertIn(".help(localized)", helper)

    def test_q03_planning_labels_and_spoken_task_states_use_the_docs_catalog(self):
        import json
        keys = json.loads(Path("App/Docs.xcstrings").read_text(encoding="utf-8"))["strings"]
        root = Path("App/Sources")
        for name, labels in {
            "DocsCalendarView": ["Tasks", "Daily Notes", "Priority", "Add Task"],
            "DocsTasksAndDaily": ["Tasks", "Done", "Cancel", "Priority", "Add Task"],
            "DocsQuickEntry": ["Planning", "Priority", "Cancel"],
            "DocsDailyExport": ["Cancel"],
        }.items():
            content = (root / "Editor" / (name + ".swift")).read_text(encoding="utf-8")
            for key in labels:
                self.assertIn(key, keys)
                self.assertIn('DocsStrings.label("' + key + '")', content, (name, key))
        tasks = (root / "Library/TextTaskList.swift").read_text(encoding="utf-8")
        self.assertIn('DocsStrings.label(row.completed ? "Completed" : "Open")', tasks)
        self.assertIn('DocsStrings.label(name) + ", " + text', tasks)

    def test_q04_highlight_cancellation_has_no_escaped_tick(self):
        source = Path("App/Sources/Editor/CanvasEditorSharedHelpers.swift").read_text(encoding="utf-8")
        dismantle = source.split("static func dismantleUIView(_ uiView: InkCanvasView", 1)[1].split("private func applyConfig", 1)[0]
        self.assertLess(dismantle.index("uiView.flushNativeInk()"), dismantle.index("syncPlaybackSubscription(isPlaying: false"))
        section = source.split("func syncPlaybackSubscription(", 1)[1].split("func strokes(in", 1)[0]
        self.assertLess(section.index("playbackClockCancellable?.cancel()"), section.index("audioPlaybackHighlightTime = nil"))
        self.assertNotIn("Task {", section)
        self.assertIn("clock.$currentTimeSeconds.sink", section)
        self.assertIn(">= 0.05", section)

    def test_q04_playback_is_owned_even_with_deduplicated_assets(self):
        editor = Path("App/Sources/Editor")
        source = (editor.parent / "AudioSync/AudioSyncManager.swift").read_text(encoding="utf-8")
        self.assertIn("if let player, playbackTarget == target", source)
        self.assertLess(source.index("guard newPlayer.play()"), source.index("self.playbackTarget = target"))
        self.assertIn("playbackTarget = nil", source)
        for file in ["NoteEditorView", "TextDocumentEditorView", "VeritasCanvasPaneActions"]:
            view = (editor / (file + ".swift")).read_text(encoding="utf-8")
            calls = [line for line in view.splitlines() if "audioManager.playOrPause(" in line]
            self.assertTrue(calls)
            for call in calls:
                self.assertIn("owner: document.id", call)
            self.assertIn("audioManager.ownsPlayback(document.id)", view)
        canvas = (editor / "VeritasCanvasPaneView.swift").read_text(encoding="utf-8")
        self.assertIn("isAudioPlaying: audioManager.ownsPlayback(document.id) && audioManager.isPlaying", canvas)

    def test_q04_peer_capture_cannot_stamp_ink_or_flow_text(self):
        editor = Path("App/Sources/Editor")
        view = (editor / "VeritasCanvasPaneView.swift").read_text(encoding="utf-8")
        actions = (editor / "VeritasCanvasPaneActions.swift").read_text(encoding="utf-8")
        provider = view.split("activeAudioTimeProvider: {", 1)[1].split("},", 1)[0]
        self.assertIn("directory = assetDirectory", provider)
        self.assertIn("audioManager.records(in: directory) ? audioManager.activeSyncTimestamp : nil", provider)
        self.assertIn("audioOffsetSeconds: audioManager.records(in: assetDirectory) ? audioManager.currentTimeSeconds : nil", actions)
        self.assertNotIn("audioOffsetSeconds: audioManager.isRecording", actions)

    def test_q03_comparison_ledger_rejects_missing_and_stale_owner_proof(self):
        import csv
        import docs_comparisons
        sha = "a" * 40
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def write(name, rows):
                with (root / name).open("w", newline="", encoding="utf-8") as f:
                    writer = csv.DictWriter(f, fieldnames=list(rows[0]))
                    writer.writeheader()
                    writer.writerows(rows)
            sample = []
            for i in range(1, 177):
                excluded = i in (148, 149) or i >= 158
                sample.append({"ID": str(i), "Owner": "Review", "Next action": "Check",
                               "Candidate result": "Not applicable" if excluded else "Unverified",
                               "Scope decision": "Outside scope" if excluded else "Review",
                               "Proof": "fixture", "Build and SHA": sha, "Blocker": "No device"})
            traces = [{"ID": str(i), "Fixture": "P1", "Comparison": "61" if i < 3 else "62",
                       "Result": "Unverified", "Blocker": "No device", "SHA": ""} for i in range(1, 5)]
            write("Evidence.csv", traces)
            write("Comparisons.csv", sample)
            self.assertEqual(docs_comparisons.inspect(root, sha)["Unverified"], 155)
            for index in (60, 61):
                sample[index].update({"Candidate result": "Passed", "Blocker": ""})
                write("Comparisons.csv", sample)
                with self.assertRaisesRegex(ValueError, "open P1"):
                    docs_comparisons.inspect(root, sha)
                sample[index].update({"Candidate result": "Unverified", "Blocker": "No device"})
            sample[0].update({"Candidate result": "Passed", "Blocker": "", "Build and SHA": "b" * 40})
            write("Comparisons.csv", sample)
            with self.assertRaisesRegex(ValueError, "requested revision"):
                docs_comparisons.inspect(root, sha)
            write("Comparisons.csv", sample[1:] + [sample[-1]])
            with self.assertRaisesRegex(ValueError, "duplicate IDs"):
                docs_comparisons.inspect(root, sha)

    def test_q02_standalone_table_matrix_includes_bundle_and_both_configurations(self):
        runner = Path("Regression/table_tests.py").read_text(encoding="utf-8")
        group = runner.split('("Sources/FileParsers", [', 1)[1].split("])", 1)[0]
        self.assertIn('"TextBundleReview.swift"', group)
        self.assertIn('"MarkdownImporterTests.swift"', runner)
        ci = Path(".circleci/config.yml").read_text(encoding="utf-8")
        self.assertIn("Regression/table_tests.py -c debug", ci)
        self.assertIn("Regression/table_tests.py -c release -Xswiftc -enable-testing", ci)

    def test_q01_first_pull_recomputes_sweep_from_lift_coordinates(self):
        src = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        pan = src.split("@objc func swipeBlock(", 1)[1].split("shouldBeRequiredToFailBy", 1)[0]
        self.assertEqual(pan.count("active.layout.entrySelection(from: active.startIndex, at: pan.location(in: tv)"), 2)
        self.assertEqual(pan.count("offsetY: tv.contentOffset.y, engaged: engaged"), 2)
        end = pan.split("case .ended:", 1)[1]
        self.assertLess(end.index("parent.directSelectionID() == active.layout.id"), end.index("let finalIDs ="))
        self.assertLess(end.index("let finalIDs ="), end.index("parent.finishDirectSwipe(finalIDs"))
        layout = Path("App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")
        self.assertIn("if end == start && !engaged { return [] }", layout)
        self.assertIn("let end = sweepRow(at: point)", layout)

    def test_s05_offline_candidate_has_no_unapproved_service_registration(self):
        import plistlib
        info = plistlib.loads(Path("App/Info.plist").read_bytes())
        rights = plistlib.loads(Path("App/Veritas.entitlements").read_bytes())
        self.assertFalse({"CFBundleURLTypes", "NSExtension", "NSRemindersUsageDescription",
                          "NSRemindersFullAccessUsageDescription", "NSCalendarsFullAccessUsageDescription",
                          "NSCalendarsWriteOnlyAccessUsageDescription", "NSCalendarsUsageDescription",
                          "NSLocationWhenInUseUsageDescription"} & set(info))
        self.assertFalse({"com.apple.security.application-groups", "com.apple.developer.siri",
                          "com.apple.developer.associated-domains", "com.apple.developer.icloud-services"} & set(rights))
        project = Path("project.yml").read_text(encoding="utf-8")
        self.assertNotIn("type: app-extension", project)
        self.assertTrue(info.get("LSSupportsOpeningDocumentsInPlace"))
        self.assertTrue(info.get("UIFileSharingEnabled"))
        surface = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        self.assertNotIn("import EventKit", surface)
        self.assertNotIn("EKEventStore(", surface)

    def test_s04_version_recovery_fixture_is_disposable_and_compares_live_bytes(self):
        src = Path("Regression/iOS/DocsScopedExportTests.swift").read_text(encoding="utf-8")
        rehearsal = src.split("private func rehearseVersion")[1].split("func testOlderDocVersion")[0]
        for token in ("note.id == owner", "recordDraftDirectory: root", "data.count <= remaining",
                      "installed == name", "scratch.loadDocument(id: owner)", "DocsExportArchive.inventory(copy)"):
            self.assertIn(token, rehearsal)
        self.assertNotIn("publishRestoredNotes", rehearsal)
        self.assertIn("XCTAssertEqual(try Data(contentsOf: file), baseline)", src)

    def test_s04_migration_review_requires_destination_and_preserves_partial_failures(self):
        src = Path("App/Sources/DocumentIO/DocsMigrationReview.swift").read_text(encoding="utf-8")
        for token in ("$0.destination == destination", "counts[source.id]?.count == 1", "include(Data(file.path.utf8))",
                      "include(file.bytes)", "previous == key ? .alreadyImported : .changed", "catch is CancellationError",
                      "rows.append(.failed", "TextBundleReview(files", "MarkdownImporter.parse"):
            self.assertIn(token, src)
        self.assertNotIn("publishImportedCopy", src)
        self.assertNotIn("VeritasLibraryStore", src)

    def test_s04_textbundle_review_never_opens_sources_or_publishes(self):
        src = Path("Packages/VeritasKit/Sources/FileParsers/TextBundleReview.swift").read_text(encoding="utf-8")
        for token in ("seen.insert(path.lowercased())", "info.version == 2", "info.transient != true", "texts.count == 1",
                      "member.bytes.count <= remaining", "Self.safeAsset(path)", "throw Failure.missing",
                      "used.insert(path).inserted", "MarkdownImporter.parse", "try Task.checkCancellation()"):
            self.assertIn(token, src)
        for token in ("FileManager", "contentsOf:", "URLSession", "VeritasLibraryStore", ".write(to:"):
            self.assertNotIn(token, src)

    def test_s04_record_zip_requires_opt_in_and_rechecks_owner_after_staging(self):
        src = Path("App/Sources/DocumentIO/CollectionRecordArchive.swift").read_text(encoding="utf-8")
        for token in ("guard complete, !store.isRecordDraft", "records.count == item.records.count",
                      "zip(item.records, records)", "batch.discard()", "CollectionExportRenderer.checkedRecords("):
            self.assertIn(token, src)
        self.assertLess(src.index("try await package.stage()"), src.index("store.load(id: item.id) == item"))
        sheet = Path("App/Sources/Library/CollectionExportSheet.swift").read_text(encoding="utf-8")
        self.assertIn("private var attachments = false", sheet)
        self.assertIn("individual && complete && attachments", sheet)
        for value in ("complete", "separateRecords", "format"):
            self.assertIn(".onChange(of: " + value + ") { _, _ in attachments = false }", sheet)

    def test_s04_record_media_never_falls_back_to_unmarked_photos(self):
        src = Path("App/Sources/DocumentIO/CollectionRecordArchive.swift").read_text(encoding="utf-8")
        for token in ("maxPixelEdge: 2048", "if let name = image.markupFilename",
                      "try PKDrawing(data: checked(name, in: body))", "DocsExportPayload.flattenedPhoto",
                      "DocsSketchPage.exportImage", "body.document.images.enumerated()"):
            self.assertIn(token, src)
        self.assertNotIn("try?", src)
        self.assertNotIn("?? base", src)

    def test_s04_complete_attachment_archive_uses_only_direct_record_data(self):
        src = Path("App/Sources/DocumentIO/CollectionRecordArchive.swift").read_text(encoding="utf-8")
        for token in ("body.document.id == record.id", "body.assets[filename]", "VeritasLibraryStore.deduplicatedAssetFilename",
                      "Int64(bytes.count) == file.byteCount", "bytes.count <= remaining", "parts.count < 1000",
                      "body.document.audioTracks", "body.document.docsFiles", 'prefix + "Record.md"'):
            self.assertIn(token, src)
        for token in ("body.collections", "docsPrivateBoards", "store.loadDocument", "body.assets.values"):
            self.assertNotIn(token, src)

    def test_s04_complete_markdown_supports_a_body_without_columns(self):
        src = Path("Packages/VeritasKit/Sources/DocumentModel/CollectionExport.swift").read_text(encoding="utf-8")
        self.assertIn("guard count > 0 || includesRecordBody else", src)
        self.assertIn("let heading = count == 0 || row[0].isEmpty", src)
        self.assertIn("guard !result.fields.isEmpty else", src)

    def test_s04_property_types_follow_projection_and_ids_are_complete_only(self):
        src = Path("Packages/VeritasKit/Sources/DocumentModel/CollectionExport.swift").read_text(encoding="utf-8")
        for token in ("fieldTypes = fields.map { $0.kind.rawValue }",
                      "completeRecordIDs = includeBody ? order.map { item.records[$0].id } : []",
                      "encoder.encode(fieldTypes)", "completeRecordIDs[offset].uuidString"):
            self.assertIn(token, src)
        stage = src.split("public func markdownRecords")[1].split("let heading = row")[0]
        self.assertLess(stage.index("if includeProperties"), stage.index("if includesRecordBody"))
        self.assertLess(stage.index("if includesRecordBody"), stage.index("recordID:"))

    def test_s04_word_review_shares_readback_bytes_and_preserves_final_guards(self):
        editor = Path("App/Sources/Editor")
        src = (editor / "DocsExportSheet.swift").read_text(encoding="utf-8")
        self.assertNotIn("Word (.docx) writing is not yet supported", src)
        for token in ("frozen.options.format == .word", "try await writer.preparePreview()", "Text(verbatim: output.preview)",
                      "output.pictures[index]", "accepted.accepts(request, current: current)", "try validateDelivery()",
                      "writeTemporaryFile(data: artifact.bytes", "options.format == .image || options.format == .word"):
            self.assertIn(token, src)
        self.assertIn("case .word(let output): return output.bytes", (editor / "DocsExportPayload.swift").read_text(encoding="utf-8"))
        model = Path("Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift").read_text(encoding="utf-8")
        self.assertIn('case .word: return "docx"', model)

    def test_s04_word_writer_projects_only_approved_fragments(self):
        src = Path("App/Sources/Editor/DocsWordDocument.swift").read_text(encoding="utf-8").split("extension DocsExportPayload")[1]
        for token in ("source.emphasis(", "selectionOnly: options.scope == .selection", "Self.printFragments(fragments)",
                      "options.includeCollectionPreviews, let view = previews[link.id]", "[view.headings] + view.records",
                      "Self.photo(photo, directory: directory)", "Self.sketchImage(sketch, directory: directory)",
                      "try writer.link(card.displayTitle", "guard let url = card.validURL"):
            self.assertIn(token, src)
        for token in ("richBodyPlainText", "source.document.", ".assetFilename", ".payloadFilename", "link.collectionID"):
            self.assertNotIn(token, src)

    def test_s04_word_pictures_use_internal_ids_and_verify_image_payloads(self):
        import xml.etree.ElementTree as tree
        src = Path("App/Sources/Editor/DocsWordDocument.swift").read_text(encoding="utf-8")
        drawing = src.split('let picture = #"""', 1)[1].split('"""#', 1)[0]
        drawing = drawing.replace(r"\#(x)", "300").replace(r"\#(y)", "400").replace(r"\#(id)", "5")
        xml = tree.fromstring('<doc xmlns:w="word" xmlns:r="rel">' + drawing + '</doc>')
        self.assertEqual(xml.find(".//{*}blip").attrib["{rel}embed"], "figure5")
        self.assertEqual(xml.find(".//{*}docPr").attrib["id"], "5")
        self.assertEqual(xml.find(".//{*}extent").attrib, xml.find(".//{*}ext").attrib)
        for token in ("decoded.images.count == imageCount", "image.data == parts[offset].data",
                      "format.scale = 1", "32 * 1024 * 1024 - mediaBytes"):
            self.assertIn(token, src)

    def test_s04_word_tables_and_navigation_use_scoped_ids(self):
        src = Path("App/Sources/Editor/DocsWordDocument.swift").read_text(encoding="utf-8")
        for token in ("<w:tblGrid>", "columns <= 63", "row.count == columns", "destinations.count == pageNumbers.count",
                      "pageNumbers.updateValue", "destinations.insert(id).inserted", "url.user == nil, url.password == nil",
                      '["https", "http"].contains(scheme)', "Self.escape(url.absoluteString)"):
            self.assertIn(token, src)
        self.assertNotIn("uuidString", src)

    def test_s04_word_package_uses_reader_and_known_parts(self):
        src = Path("App/Sources/Editor/DocsWordDocument.swift").read_text(encoding="utf-8")
        for token in ('"[Content_Types].xml"', '"_rels/.rels"', '"word/_rels/document.xml.rels"',
                      '"word/document.xml"', "try DocsOutputArchive.encode(parts)", "try DOCXParser.parse(bytes)",
                      "pendingBreak = !body.isEmpty", "options.pageSizePoints", "options.showPageNumbers"):
            self.assertIn(token, src)
        self.assertNotIn("docProps/", src)

    def test_s04_local_usage_is_explicit_partial_and_provider_independent(self):
        library = Path("App/Sources/Library")
        settings = (library / "SettingsSheetView.swift").read_text(encoding="utf-8")
        self.assertIn("DocsLibraryUsageSheet(store: store, cards: manifest.summaries)", settings)
        self.assertIn('LabeledContent("Shared Assets/")', settings)
        src = (library / "DocsLibraryUsage.swift").read_text(encoding="utf-8").split("struct DocsLibraryUsageSheet")[1]
        for token in ("report.unscannedDocs > 0 || report.skipped > 0", "report.docReferences.formatted()",
                      "report.referenced", "report.unmatched", "ticket == token, !Task.isCancelled", "report.total"):
            self.assertIn(token, src)
        self.assertNotIn("backupManager", src)

    def test_s04_usage_separates_saved_bytes_from_logical_references(self):
        src = Path("App/Sources/Library/DocsLibraryUsage.swift").read_text(encoding="utf-8")
        for token in ("!store.isRecordDraft", "!store.requiresRestoreRecovery", "flags.isSymbolicLink != true",
                      "names[link, default: 0] += 1", "usage.shared.add(size)", "usage.referenced.add(size)",
                      "usage.unscannedDocs = active.count", "try Task.checkCancellation()", "usage.collections.add(size)"):
            self.assertIn(token, src)
        for token in ("saveDocument(", "loadDocument(", "removeItem(", "cleanUpUnusedAssets", "backupRootDirectory"):
            self.assertNotIn(token, src)

    def test_s04_folder_export_uses_reviewed_selection_in_current_pane(self):
        editor = Path("App/Sources/Editor")
        rail = (editor / "DocsFolderBrowser.swift").read_text(encoding="utf-8")
        for token in ("canExport && row.resolved && row.count > 0", "present(.export(row.id))", "present(.export(nil))"):
            self.assertIn(token, rail)
        src = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("railBridge != nil && !store.isRecordDraft && recordSession == nil", src)
        self.assertIn("canExport: canExportFolders", src)
        self.assertIn("guard canExportFolders else", src)
        self.assertEqual(src.count("try batchExportOwners(operation)"), 2)
        sheet = (editor / "DocsFolderExport.swift").read_text(encoding="utf-8").split("struct DocsFolderExportSheet")[1]
        for token in ("private var nested = false", "ForEach(review.entries)", "Text(entry.path)", "output.discard()",
                      "request == token, include == nested", "DocsActivityShareSheet(items: delivery.files)"):
            self.assertIn(token, sheet)
        self.assertEqual(sheet.count("try selection() == plan"), 2)

    def test_s04_folder_staging_revalidates_closed_and_mounted_docs(self):
        src = Path("App/Sources/Editor/DocsFolderExport.swift").read_text(encoding="utf-8")
        for token in ("!store.isRecordDraft", "store.taskEditSnapshot(for: ids)", "readExportDocument(id, from: snapshot)",
                      "source.selection.isEmpty", "includeCollectionPreviews: false", "doc.isContentTemplate != true",
                      "initial.matchesExportRevision(final)", "delivery.discard()", "current.mounted == mounted",
                      "bytes.count <= remaining", "live: true, nested: nested) == part.data"):
            self.assertIn(token, src)
        self.assertNotIn("loadDocument(", src)
        self.assertLess(src.index("try await package(parts)"), src.index("initial.matchesExportRevision(final)"))

    def test_s04_closed_export_reads_only_checked_bytes_without_writes(self):
        source = Path("Packages/VeritasKit/Sources/DocumentModel/VeritasLibraryStore.swift").read_text(encoding="utf-8")
        src = source.split("public func readExportDocument")[1].split("public func observeRestoreTarget")[0]
        for token in ("!isRecordDraft", "pendingManifest == nil", "pendingDocSaves[id] == nil", "flags.isSymbolicLink != true",
                      "Self.sha256Hex(of: data) == revision", "document.id == id", "document.isPrivateDocBoard != true",
                      "document.isContentTemplate != true"):
            self.assertIn(token, src)
        self.assertIn("catalogHash == other.catalogHash && notes == other.notes", source)
        for token in ("flushPending", "saveDocument(", "loadDocument(", "loadManifestOrBootstrap", "upsert"):
            self.assertNotIn(token, src)

    def test_s04_independent_zip_fixture_and_archive_readback(self):
        import base64, io, zipfile
        tests = Path("Regression/iOS/DocsInsertionWorkflowTests.swift").read_text(encoding="utf-8")
        fixture = tests.split('func testFolderArchiveMatchesIndependentZipfileBytes')[1].split('let fixture = "')[1].split('"')[0]
        with zipfile.ZipFile(io.BytesIO(base64.b64decode(fixture, validate=True))) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(archive.namelist(), ["F1-學/D1-a.md", "F1-學/D2-b.md"])
            self.assertEqual([archive.read(n) for n in archive.namelist()], [b"123456789", b"# Test\n"])
        src = Path("App/Sources/Editor/DocsOutputArchive.swift").read_text(encoding="utf-8")
        for token in ("!folders.contains(key)", "paths.insert(key).inserted", "!paths.contains(parent)",
                      "size <= remaining", "reader.entryNames == parts.map", "reader.data(forEntry: part.path) == part.data"):
            self.assertIn(token, src)

    def test_s04_folder_selection_is_structural_and_bounded(self):
        src = Path("App/Sources/Editor/DocsFolderExport.swift").read_text(encoding="utf-8")
        for token in ("paths[parent]", "folders.contents(row.id)", "folders.duplicateDividers.contains(id)",
                      "row.resolved, !ambiguous.contains(row.id)", "result.count == expected", "result.count < 1000",
                      "Self.component(card.title)", "value.utf8.count <= remaining"):
            self.assertIn(token, src)
        self.assertNotIn("row.path.hasPrefix", src)

    def test_s04_individual_markdown_is_explicit_and_excludes_drafts_and_note_previews(self):
        src = Path("App/Sources/Library/CollectionExportSheet.swift").read_text(encoding="utf-8")
        for token in ("private var separateRecords = false", "guard case .collection(_, _, let store) = source",
                      "format == .markdown && !store.isRecordDraft", 'Toggle("Properties as Frontmatter"',
                      "complete: complete, includeProperties: properties", "generation == ticket, !Task.isCancelled",
                      "result.discard()", "DocsActivityShareSheet(items: batch.files)", "CollectionExportRenderer.checkedData("):
            self.assertIn(token, src)
        self.assertLess(src.index("result.discard()"), src.index("batch = result"))

    def test_s04_collection_staging_rechecks_saved_value_and_discards_partial_files(self):
        src = Path("App/Sources/DocumentIO/CollectionExportRenderer.swift").read_text(encoding="utf-8")
        batch = src[src.index("static func recordFiles"):src.index("static func checkedData")]
        for token in ("try await checkedRecords", "try batch.append(record)", "try Task.checkCancellation()", "batch.discard()"):
            self.assertIn(token, batch)
        self.assertLess(batch.index("try batch.append(record)"), batch.index("store.load(id: item.id) == item"))
        self.assertLess(batch.index("store.load(id: item.id) == item"), batch.index("return batch"))

    def test_s04_record_markdown_requires_public_store_and_revision_on_both_sides(self):
        model = Path("Packages/VeritasKit/Sources/DocumentModel")
        self.assertIn("CollectionStore(libraryRoot: base, isRecordDraft: isRecordDraft)",
                      (model / "VeritasLibraryStore.swift").read_text(encoding="utf-8"))
        renderer = Path("App/Sources/DocumentIO/CollectionExportRenderer.swift").read_text(encoding="utf-8")
        body = renderer[renderer.index("static func checkedRecords"):renderer.index("static func checkedData")]
        self.assertIn("guard !store.isRecordDraft, item.views.contains(view)", body)
        self.assertLess(body.index("guard saved == item"), body.index("projection.markdownRecords"))
        self.assertLess(body.index("projection.markdownRecords"), body.index("store.load(id: item.id) == saved"))

    def test_s04_individual_record_files_use_only_scoped_rows(self):
        src = Path("Packages/VeritasKit/Sources/DocumentModel/CollectionExport.swift").read_text(encoding="utf-8")
        stage = src[src.index("public func markdownRecords"):src.index("public func readableText")]
        for token in ("rows.enumerated()", "row.prefix(count)", "if includesRecordBody", "encoder.encode(fields)",
                      "Record-%04d.md", "64 * 1024 * 1024 - total", "try Task.checkCancellation()"):
            self.assertIn(token, stage)
        self.assertNotIn("item.records", stage)

    def test_s04_calendar_share_is_explicit_cancellable_and_private_by_default(self):
        folder = Path("App/Sources/Editor")
        code = (folder / "DocsCalendarView.swift").read_text(encoding="utf-8")
        self.assertIn('Button("Export Daily Notes…"', code)
        self.assertIn("guard live.isEmpty, browseTask == nil", code)
        screen = (folder / "DocsDailyExport.swift").read_text(encoding="utf-8")
        for token in ("@State private var subpages = false", 'DatePicker("Through"', "ForEach(selection.entries)",
                      'Button("Share") { request = UUID() }', "request == token, selected == plan",
                      "delivery?.discard()", "result.discard()", "DocsActivityShareSheet(items: delivery.files)"):
            self.assertIn(token, screen)
        self.assertNotIn("saveManifest(", screen)

    def test_s04_daily_export_reads_one_current_editor_without_changing_pane_focus(self):
        src = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        reader = src[src.index("dailyExport: { [weak box]"):src.index("quickIndex: { folder in liveQuickIndex")]
        for token in ("!box.submitting", "box.pendingBody == nil", "!railHasDraft", "snapshot.noteID == root",
                      "TextBlockRTF.prepare(snapshot.rich)", "DocsExportSource(document: document, snapshot: snapshot"):
            self.assertIn(token, reader)
        self.assertNotIn("flushForNavigation", reader)
        for token in ("DocsDailyExport.Owners(mounted: folderMounts(bridge))", "editors.count == 1", "!editor.hasDraft",
                      "let read = editor.dailyExport"):
            self.assertIn(token, src)

    def test_s04_daily_staging_rechecks_all_bytes_before_handoff_and_limits_cleanup(self):
        src = Path("App/Sources/Editor/DocsDailyExport.swift").read_text(encoding="utf-8")
        for token in ("entries.count <= 366", "64 * 1024 * 1024 - total", "try Task.checkCancellation()",
                      "DocsExportFiles.stage(data, filename: entry.filename)", "zip(entries, result.files)",
                      "Data(contentsOf: file, options: .mappedIfSafe) == expected", "result.discard()",
                      "UUID(uuidString: folder.lastPathComponent)", "standardizedFileURL.path == temp.path"):
            self.assertIn(token, src)

    def test_s04_daily_markdown_checks_actual_owner_and_excludes_private_previews(self):
        src = Path("App/Sources/Editor/DocsDailyExport.swift").read_text(encoding="utf-8")
        for token in ("doc.id == entry.card.id", "doc.dailyDate == entry.day", "doc.deletedAt == nil",
                      "doc.isContentTemplate != true", "includeFrontmatter: true, includeCollectionPreviews: false",
                      "if owners.mounted.contains(entry.id)", "source = try owners.read(entry.id)",
                      "source = try DocsExportSource.folder", "data.count <= 8 * 1024 * 1024"):
            self.assertIn(token, src)
        self.assertNotIn("try? owners.read", src)

    def test_s04_daily_export_indexes_inclusive_days_without_generating_missing_notes(self):
        src = Path("App/Sources/Editor/DocsDailyExport.swift").read_text(encoding="utf-8")
        for token in ("guard start <= end", "DailyNoteIndex(cards)", "day >= start && day <= end",
                      "$0.id.uuidString < $1.id.uuidString", "day.key + suffix", "owners.enumerated()"):
            self.assertIn(token, src)
        for token in ("86400", "86_400", "DailyNoteWorkflow.make", "saveDocument("):
            self.assertNotIn(token, src)

    def test_s03_test_only_vector_diagram_is_measured_bounded_and_read_back(self):
        test = Path("Regression/iOS/DocsSourceAndSketchTests.swift").read_text(encoding="utf-8")
        for token in ("private extension DiagramEvaluation.Chain", "last.maxX + 8 <= 1024", "last.maxY + 8 <= 1024",
                      "UIGraphicsPDFRenderer(bounds: layout.bounds)", "CGPDFDocument(provider)",
                      "layout.frames[0].intersects(layout.frames[1])", "TextBlockContent.code(.plain, source).markdown"):
            self.assertIn(token, test)

    def test_s03_diagram_feasibility_remains_isolated_from_production(self):
        test = Path("Regression/iOS/DocsSourceAndSketchTests.swift").read_text(encoding="utf-8")
        trial = test[test.index("private struct DiagramEvaluation"):]
        for token in ("utf16.prefix(4097)", "names.count < 12", "label.utf16.count <= 32",
                      "lastValid = try Self.parse(source)", "draft = source"):
            self.assertIn(token, trial)
        for token in ("URLSession", "WKWebView", "saveDocument(", "evaluateJavaScript"):
            self.assertNotIn(token, trial)
        self.assertNotIn("DiagramEvaluation", Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))

    def test_s03_inline_math_draws_only_exact_single_line_glyphs_and_retains_source(self):
        editor = Path("App/Sources/Editor")
        flow = (editor / "DocsPageFlow.swift").read_text(encoding="utf-8")
        stage = flow[flow.index("override func drawGlyphs("):flow.index("override func drawBackground(")]
        for token in ("positioned(glyphsToShow, origin)", "actual == formula.range", "NSIntersectionRange(line, glyphs) == glyphs",
                      "TextContentRenderer.inline", "super.drawGlyphs", "cursor = NSMaxRange(glyphs)"):
            self.assertIn(token, stage)
        self.assertNotIn("replaceCharacters", stage)
        code = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("coordinator.parent.searchQuery.isEmpty, tv.markedTextRange == nil", code)
        self.assertEqual(code.count("refreshMathSelection(textView)"), 3)
        self.assertIn("guard scale >= 0.65", (editor / "TextContentRenderer.swift").read_text(encoding="utf-8"))

    def test_s03_inline_math_candidates_are_bounded_visible_and_editable(self):
        src = Path("App/Sources/Editor/DocsInlineMath.swift").read_text(encoding="utf-8")
        for token in ("rich.length == index.length", "span.length <= 4096", "source.utf16.count <= 256",
                      "candidates.count == 24", "NSIntersectionRange(visible, range) == range",
                      "selection.location < NSMaxRange(range)", "attrs[.link]", "attrs[.attachment]",
                      ".traitMonoSpace", "block.content == nil"):
            self.assertIn(token, src)
        self.assertNotIn("replaceCharacters", src)

    def test_s03_tags_exclude_double_dollar_content_without_hiding_adjacent_prose(self):
        src = Path("App/Sources/Editor/DocsInlineTags.swift").read_text(encoding="utf-8")
        self.assertIn(r"\$\$[^$\r\n]*\$\$|\$[^$\r\n]*\$", src)
        self.assertIn('if !closed || marker != "$$" { continue }', src)
        self.assertIn("if !closed { fence = marker }", src)

    def test_s03_formula_sheet_preserves_source_delimiters(self):
        src = Path("App/Sources/Editor/DocsStylePanel.swift").read_text(encoding="utf-8")
        helper = src[src.index("struct DocsInlineFormula"):src.index("struct DocsInlineSheet")]
        self.assertLess(helper.index('hasPrefix("$$")'), helper.index('hasPrefix("$")'))
        for token in ("dropFirst(2).dropLast(2)", "return delimiter + input + delimiter",
                      "input.first?.isWhitespace == false", "TextEquation.parse(input)", '!input.contains("$")'):
            self.assertIn(token, helper)
        self.assertIn("input = formula.source", src)
        self.assertIn("if let replacement = formula.replacement(input)", src)

    def test_s03_piecewise_support_is_literal_and_single_sided(self):
        model = Path("Packages/VeritasKit/Sources/DocumentModel/TextBlockContent.swift").read_text(encoding="utf-8")
        for token in ("kind == .cases && cells.count != 2", 'if name == "text"', "!chars[cursor].isNewline",
                      "String(chars[start..<cursor])"):
            self.assertIn(token, model)
        renderer = Path("App/Sources/Editor/TextContentRenderer.swift").read_text(encoding="utf-8")
        self.assertIn("kind == .cases ? border : 2 * border", renderer)
        self.assertIn("guard direction > 0 else { continue }", renderer)

    def test_s03_equation_alignment_keeps_empty_left_sides_out_of_matrices(self):
        model = Path("Packages/VeritasKit/Sources/DocumentModel/TextBlockContent.swift").read_text(encoding="utf-8")
        for token in ('case unnumbered = "align*"', 'kind.alignsPairs && chars[cursor] == "&" && cells.isEmpty',
                      "kind.alignsPairs && cells.count != 2"):
            self.assertIn(token, model)
        renderer = Path("App/Sources/Editor/TextContentRenderer.swift").read_text(encoding="utf-8")
        self.assertIn("kind.alignsPairs ? (j == 0 ? remaining : 0)", renderer)
        self.assertIn("guard kind != .matrix, !kind.alignsPairs", renderer)

    def test_s03_bounded_grids_match_environment_and_measure_row_baselines(self):
        model = Path("Packages/VeritasKit/Sources/DocumentModel/TextBlockContent.swift").read_text(encoding="utf-8")
        for token in ("Grid(rawValue:", "chars[cursor...].starts(with: end)", "cells.count < 12", "rows.count < 12",
                      "first.count != cells.count", "environment(depth + 1)", "content.append(try argument(depth))"):
            self.assertIn(token, model)
        renderer = Path("App/Sources/Editor/TextContentRenderer.swift").read_text(encoding="utf-8")
        for token in ("case .grid(let kind, let rows)", "ascents[i] + descents[i] + rowGap",
                      "widths[j] - box.width", "box.height < 400"):
            self.assertIn(token, renderer)

    def test_s03_indexed_radicals_are_bounded_and_render_the_degree(self):
        model = Path("Packages/VeritasKit/Sources/DocumentModel/TextBlockContent.swift").read_text(encoding="utf-8")
        for token in ('sequence(depth + 1, until: "]")', "return .indexedRoot(degree, try argument(depth + 1))",
                      "depth < 16", "input.utf16.count <= 1024", "throw Issue.incomplete"):
            self.assertIn(token, model)
        renderer = Path("App/Sources/Editor/TextContentRenderer.swift").read_text(encoding="utf-8")
        for token in ("case .indexedRoot(let degree, let body)", "index.draw(", "radical.draw(", "rise + index.above"):
            self.assertIn(token, renderer)

    def test_s03_opposite_equation_scripts_share_a_column_with_clearance(self):
        src = Path("App/Sources/Editor/TextContentRenderer.swift").read_text(encoding="utf-8")
        for token in ("upper != secondUpper", "max(top.width, bottom.width)", "top.below + bottom.above",
                      "point.y - rise", "point.y + drop", "index += 2", "box.width < 2000", "box.height < 400"):
            self.assertIn(token, src)

    def test_s02_direct_transfer_rechecks_exact_range_and_does_not_lift(self):
        folder = Path("App/Sources/Editor")
        code = (folder / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        direct = code[code.index("private func directTransfer("):code.index("private func directBar(")]
        for token in ("canTransferBlocks", "directSelection == ids", "directLayout?.id == layout.id", "!directLift",
                      "layout.route == self.route", "layout.accepts(document", "!layout.blocked(live)",
                      "directRange(layout, pick: live) == selection", "candidate.selection == selection"):
            self.assertIn(token, direct)
        bar = (folder / "DocsDirectBlocks.swift").read_text(encoding="utf-8")
        self.assertIn('Button("Move to Document…"', bar)
        self.assertIn("DocsTransferPicker(move: move, route: moveRoute)", bar)
        self.assertIn("!pageStyle, moving == nil", bar)

    def test_s02_organizer_move_checks_live_and_saved_owners_before_publication(self):
        folder = Path("App/Sources/Editor")
        code = (folder / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        stage = code[code.index("private var canTransferBlocks:"):code.index("@ViewBuilder private var blockOrganizer:")]
        for token in ("ownsActivePane", "recordSession == nil", "!store.isRecordDraft", "insertionOrigin == origin",
                      "transferTicket == ticket", "move.session.accepts", "live.mounted == peers.mounted",
                      "try move.verifyReferences(rows", "body.markedTextRange == nil"):
            self.assertIn(token, stage)
        steps = [stage.index("try validate()"), stage.index("try move.stage"), stage.index("await peers.scan"),
                 stage.rindex("try validate()"), stage.index("move.verifyReferences(links"), stage.index("try publication.commit("),
                 stage.index("publish(pair.destination)"), stage.index("commitStructuredEdit(pair.source")]
        self.assertEqual(steps, sorted(steps))
        self.assertNotIn("try persistInsertion(", stage)
        org = (folder / "DocsBlockOrganizer.swift").read_text(encoding="utf-8")
        self.assertIn('Button("Another Document…"', org)
        self.assertIn('Button("End of Document"', org)

    def test_s02_transfer_picker_requires_a_closed_destination_and_confirmation(self):
        src = Path("App/Sources/Editor/DocsBlockTransfer.swift").read_text(encoding="utf-8")
        picker = src[src.index("struct DocsTransferPicker:"):]
        for token in ("move.destinations(route.folders.docs, mounted: route.mounted)",
                      "route.folders.path($0).localizedCaseInsensitiveContains(term)", "ForEach(matches)",
                      "interactiveDismissDisabled(checking)", "guard !checking", "Undo here restores the source",
                      "try await route.publish(move, card)", "failure = error.localizedDescription"):
            self.assertIn(token, picker)
        self.assertLess(picker.index(".confirmationDialog("), picker.index("route.publish("))

    def test_s02_transfer_publishes_destination_first_against_both_disk_revisions(self):
        code = Path("App/Sources/Editor/DocsBlockTransfer.swift").read_text(encoding="utf-8")
        for token in ("!store.isRecordDraft", "!mounted.contains(destination.id)", "current == source",
                      "store.taskEditSnapshot(for: [card.id, source.id])", "original == (try persisted(source))",
                      "store.publishRestoredNotes([destination.id, source.id], manifest: catalog, expected: baseline)",
                      "catalog.summaries[target]", "catalog.summaries[origin]"):
            self.assertIn(token, code)
        self.assertNotIn("store.saveDocument(", code)
        store = Path("Packages/VeritasKit/Sources/DocumentModel/VeritasLibraryStore.swift").read_text(encoding="utf-8")
        stage = store[store.index("public func publishRestoredNotes("):store.index("public func saveDocument(")]
        self.assertLess(stage.index("encode(entries).write(to: marker"), stage.index("try bytes.write(to: target"))
        self.assertLess(stage.index("Self.sha256Hex(ofFile: target) == item.replacement"), stage.index("try fm.removeItem(at: marker)"))

    def test_s02_transfer_preflights_both_rich_bodies_and_keeps_assets(self):
        src = Path("App/Sources/Editor/DocsBlockTransfer.swift").read_text(encoding="utf-8")
        for token in ("source.id != destination.id", "throw Failure.duplicate", "movedToDocumentRoot()",
                      "TextBlockAddress(noteID: destination.id", "saved.rich.string.utf16.elementsEqual",
                      "DocsMerge.links(body.rich) == DocsMerge.links(remaining)", "base.images.map",
                      "base.tables.map", "base.collectionReferences.map"):
            self.assertIn(token, src)
        self.assertLess(src.index("let saved = try DocsInsertionBody(next"), src.index("let removal = try TextBlockPlan"))

    def test_s02_transfer_classifies_sources_destinations_and_references(self):
        code = Path("App/Sources/Editor/DocsBlockTransfer.swift").read_text(encoding="utf-8")
        for token in ("selection.range.count == selection.count", "session.attachments[i] == nil",
                      "TextBlockTask.checklist(line) == nil", "block.content == nil", "block.kind == .paragraph",
                      "NoteCardSummary.latestByID(cards)", "!mounted.contains($0.id)", "$0.id != session.snapshot.noteID",
                      "ids.contains(link.id.source.blockID)", "throw Failure.referenced", "throw Failure.incomplete"):
            self.assertIn(token, code)

    def test_s02_pointer_merge_is_secondary_only_and_rechecks_selected_hit(self):
        code = Path("App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")
        for token in ("secondary.buttonMaskRequired = .secondary", "UITouch.TouchType.indirectPointer.rawValue",
                      "model.selectionHit(configuration.sourcePoint)", "pick.contains(model.rows[row])",
                      "let merge = input.mergeAction?(model, ids)", "self.input.selection == ids",
                      "self.input.layout?.id == self.model.id", "return UIMenu(children: [action])"):
            self.assertIn(token, code)
        self.assertIn("action: #selector(tap(_:))", code)

    def test_s02_slash_merge_requires_direct_selection_and_explicit_choice(self):
        folder = Path("App/Sources/Editor")
        code = (folder / "DocsDirectBlocks.swift").read_text(encoding="utf-8")
        commands = code[code.index("private var selectionCommands:"):code.index("private var tools:", code.index("private var selectionCommands:"))]
        for token in ("if let merge, !locked, !commandSelection.isEmpty", "kind == nil, !deleting, !pageStyle",
                      'keyboardShortcut("/", modifiers: [])', "keyboardShortcut(.defaultAction)", "keyboardShortcut(.cancelAction)",
                      ".onChange(of: commandSelection)", "Button { showCommands = true }"):
            self.assertIn(token, commands)
        self.assertLess(commands.index(".popover("), commands.index("merge()"))
        text = (folder / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("guard ownsActivePane, let selection, let merge = DocsMerge(layout.session", text)

    def test_s02_native_merge_rejects_partial_and_changed_selections(self):
        editor = Path("App/Sources/Editor")
        code = (editor / "DocsMerge.swift").read_text(encoding="utf-8")
        for token in ("range.location == index.starts[selection.first]", "DocsLists.contentRange(",
                      "!flow.hidden.contains($0)", "!flow.previews.contains($0)"):
            self.assertIn(token, code)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        menu = text[text.index("let merge = parent.nativeMerge(safeRange)"):text.index('customActions.append(UIMenu(title: "Blocks"')]
        for token in ("Merge Into One Block", "textView.selectedRange == safeRange", "textView.markedTextRange == nil",
                      "self.owns(textView, owner, revision)", "self.bodyEdit == edit"):
            self.assertIn(token, menu)
        self.assertIn("canSelectBlock && insertionOrigin == origin && textFlushBox.currentSelection?() == range", text)

    def test_s02_organizer_merge_rechecks_current_range_and_preserves_group(self):
        editor = Path("App/Sources/Editor")
        screen = (editor / "DocsBlockOrganizer.swift").read_text(encoding="utf-8")
        for token in ("DocsMerge(session, selection: selected)", "guard !checkingMerge, selection == selected",
                      "try await merge(candidate) { selection == selected }", "defer { checkingMerge = false }",
                      'Button("Group as Page")', 'Button("Ungroup")'):
            self.assertIn(token, screen)
        code = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("merge: classicToolbars ? nil", code)
        self.assertIn("blockSession?.id == session.id && stillSelected()", code)

    def test_s02_direct_merge_rechecks_owner_after_scan_before_one_commit(self):
        editor = Path("App/Sources/Editor")
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        stage = text[text.index("private func mergeBlocks("):text.index("private func directBar(")]
        for token in ("ownsActivePane", "body.markedTextRange == nil", "insertionOrigin == origin",
                      "directLayout?.id == layout.id", "directSelection == ids", "layout.route == route",
                      "mergeTicket == ticket", "live.mounted == peers.mounted", "merge.checkReferences(links"):
            self.assertIn(token, stage)
        marks = [stage.index("try validate()"), stage.index("await peers.scan"), stage.rindex("try validate()"),
                 stage.index("merge.checkReferences(rows"), stage.index("merge.prepared("),
                 stage.index("try persistInsertion("), stage.index("closeDirect()"), stage.index("commitStructuredEdit(")]
        self.assertEqual(marks, sorted(marks))
        self.assertEqual(stage.count("commitStructuredEdit("), 1)
        bar = (editor / "DocsDirectBlocks.swift").read_text(encoding="utf-8")
        self.assertIn('if let merge { Button("Merge Into One Block"', bar)
        self.assertIn('Button("Group as Section")', bar)

    def test_s02_merge_verifies_rtf_and_incoming_block_links(self):
        src = Path("App/Sources/Editor/DocsMerge.swift").read_text(encoding="utf-8")
        for token in ("$0.id.source.noteID != owner", "removed.contains($0.id.target.blockID)",
                      "throw Failure.incomplete", "TextBlockRTF.saving", "try DocsInsertionBody(",
                      "utf16.elementsEqual(body.rich.string.utf16)", "Self.links(result.rich) == Self.links(body.rich)"):
            self.assertIn(token, src)
        self.assertNotIn("saveDocument(", src)

    def test_s02_merge_renders_soft_breaks_and_only_moves_following_anchors(self):
        src = Path("App/Sources/Editor/DocsMerge.swift").read_text(encoding="utf-8")
        for token in ("session.accepts(note, revision: revision)", "attributedSubstring(from: run)",
                      r'"\u{2028}"', "row == selection.last", "address.noteID == note.id",
                      "removed.contains(address.blockID)", "blocks.removeSubrange((selection.first + 1)",
                      "offset >= end ? offset + delta", "updated.images[i]", "updated.tables[i]",
                      "updated.updateCollectionTextOffsets", "TextBlockIndex(result.string, saved: blocks)"):
            self.assertIn(token, src)

    def test_s02_merge_checks_entire_sibling_selection_before_rendering(self):
        src = Path("App/Sources/Editor/DocsMerge.swift").read_text(encoding="utf-8")
        for token in ("selection.count > 1", "selection.range.count == selection.count", "checked == selection",
                      "for row in selection.range", "block.kind == .paragraph", "block.task == nil",
                      "block.content == nil", "session.attachments[row] == nil", "TextBlockTask.checklist(line)",
                      "DocsMarker(", "attrs[.attachment]", "paragraph?.textLists"):
            self.assertIn(token, src)

    def test_s02_title_emoji_keeps_native_input_and_checks_selection_and_owner(self):
        editor = Path("App/Sources/Editor")
        code = (editor / "DocsEmoji.swift").read_text(encoding="utf-8")
        session = code[code.index("final class DocsTitleEmojiSession"):]
        for token in ("view.isFirstResponder", "window === view.window", "view.markedTextRange == nil",
                      "menu.id == id", "route == menu.route", "token == menu.token", "text.utf16.elementsEqual(title.utf16)",
                      "input.selectedTextRange = range", "input.insertText(glyph)"):
            self.assertIn(token, session)
        self.assertNotIn(".delegate =", session)
        title = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        stage = title[title.index("private var titleEmojiEnabled"):title.index("private var titleMetadata")]
        for token in ("ownsActivePane", "!classicToolbars", ".focused($isTitleFocused)", "DocsTitleEmojiObserver", "axis: .vertical"):
            self.assertIn(token, stage)

    def test_s02_body_emoji_requires_live_plaintext_and_explicit_completion(self):
        src = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        section = src[src.index("private func emojiToken"):src.index("private var mention: DocsMentionQuery")]
        for token in ("parent.projectsPages", "parent.mayRevealTyping()", "marked: tv.markedTextRange != nil",
                      "canEditVisibleSelection(token.range)", "run[.link]", ".traitMonoSpace", "bodyEdit == menu.edit",
                      "emojiToken(in: tv) == menu.token", "menu.choices.contains", "editOccurrences(in: tv"):
            self.assertIn(token, section)
        self.assertIn("if let glyph = menu.highlighted", section)
        self.assertIn("DocsEmojiStrip(menu: emoji)", src)
        self.assertNotIn("saveDocument(", section)

    def test_s02_emoji_shorthand_uses_local_catalogue_and_complete_boundaries(self):
        code = Path("App/Sources/Editor/DocsEmoji.swift").read_text(encoding="utf-8")
        for token in ("DocsCardEmoji.catalogue", "exact + prefix + other", "guard !marked, selection.length == 0",
                      "last - begin < 64", "DocsTextBoundaries.complete(range", "text.character(at: begin - 1) == 58"):
            self.assertIn(token, code)
        self.assertNotIn("URLSession", code)

    def test_s02_search_reloads_view_revisions_before_delivery(self):
        editor = Path("App/Sources/Editor")
        code = (editor / "DocsContentSearch.swift").read_text(encoding="utf-8")
        for token in (r"views.map(\.placement) == note.collectionReferences", r"revisions: views.map(\.revision)",
                      "try await project(source.collectionReferences", "try match(current, query: query, views: views) == hit"):
            self.assertIn(token, code)
        quick = (editor / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        deliver = quick[quick.index("private func deliver(_ pending:"):quick.index("struct DocsTagBar")]
        self.assertLess(deliver.index("try await DocsContentSearch.project"), deliver.index("try choose("))
        self.assertIn("result.hits[index] == pending.hit", deliver)
        self.assertIn("publisher(for: CollectionStore.didChange)", quick)

    def test_s02_search_collects_only_visible_saved_view_values(self):
        src = Path("App/Sources/Editor/DocsContentSearch.swift").read_text(encoding="utf-8")
        view = src[src.index("struct ViewFields"):src.index("struct Results")]
        for token in ("item.id == link.collectionID", "item.deletedAt == nil", "try item.validate()",
                      "CollectionViewEvaluator.evaluate(item, view: view)", "result.visibleGroups(in: view)",
                      "for field in result.fields", "field.display(record.values[field.id])", "revision = item.revision"):
            self.assertIn(token, view)
        self.assertNotIn("record.pageText", view)
        self.assertNotIn("record.values.values", view)

    def test_s02_content_results_bind_both_the_label_and_tap_to_the_owner(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        for token in ("DocsQuickIndex.contentLocations(next.hits", "locations[hit.id]", "open(i, displayed: hit)",
                      "displayed == nil || displayed == result.hits[index]"):
            self.assertIn(token, source)
        index = (editor / "DocsQuickIndex.swift").read_text(encoding="utf-8")
        labels = index[index.index("static func contentLocations"):index.index("static func distinguish")]
        self.assertIn("folders.path(card)", labels)
        self.assertIn("for row in distinguish(rows)", labels)

    def test_s02_occurrences_are_scoped_to_one_block_jump_and_resolved_in_live_storage(self):
        editor = Path("App/Sources/Editor")
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("defer { bridge.session.contentOccurrence = nil }", text)
        self.assertIn("occurrence.address == jump.address, submittedEdit == coordinator.bodyEdit", text)
        self.assertIn("let resolved = occurrence.resolve(noteID, index: coordinator.blockIndex", text)
        self.assertIn("occurrence?.address == address ? occurrence : nil", (editor / "NoteEditorView.swift").read_text(encoding="utf-8"))
        src = (editor / "DocsContentSearch.swift").read_text(encoding="utf-8")
        self.assertIn("utf16.elementsEqual(paragraph.utf16)", src)
        self.assertIn("line.location + relative.location", src)

    def test_s02_content_browser_rechecks_the_request_and_destination(self):
        editor = Path("App/Sources/Editor")
        quick = (editor / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        browser = quick[quick.index("private struct DocsContentBrowser"):quick.index("struct DocsTagBar")]
        for token in ("completed == request", "key == request", "!Task.isCancelled", "try await DocsContentSearch.read",
                      "result.hits.indices.contains(index)", "try choose(result.hits[index]"):
            self.assertIn(token, browser)
        src = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        jump = src[src.index("private func openContentHit"):src.index("private func chooseQuickTarget")]
        self.assertLess(jump.index("hit.id != bridge.primary"), jump.index("store.loadDocument"))
        self.assertLess(jump.index("try DocsContentSearch.validate"), jump.index("try chooseQuickTarget"))
        # Stored dividers use three UTF-16 units and live attachments use one.
        # Applying the saved offset directly can highlight a different character.
        self.assertNotIn("start + relative.location", jump)
        self.assertIn("let highlight = occurrence.resolve(hit.id, index: snapshot.index, text: snapshot.rich.string as NSString)", jump)
        self.assertLess(jump.index("let highlight = occurrence.resolve"), jump.index("highlightRange: highlight"))
        self.assertIn("line.location + relative.location", (editor / "DocsContentSearch.swift").read_text(encoding="utf-8"))

    def test_s02_content_search_prioritizes_live_owners_and_propagates_cancellation(self):
        src = Path("App/Sources/Editor/DocsContentSearch.swift").read_text(encoding="utf-8")
        part = src[src.index("static func scan("):src.index("static func match(")]
        self.assertLess(part.index("live[card.id]"), part.index("!mounted.contains(card.id)"))
        self.assertLess(part.index("!mounted.contains(card.id)"), part.index("owner = try load(card.id)"))
        for token in ("NoteCardSummary.latestByID", "owner.id == card.id", "throw CancellationError()", "return lhs.titleMatch"):
            self.assertIn(token, part)
        self.assertIn("guard !store.isRecordDraft", src)
        self.assertIn("onCancel: { worker.cancel() }", src)

    def test_s02_content_search_is_owner_scoped_and_read_only(self):
        code = Path("App/Sources/Editor/DocsContentSearch.swift").read_text(encoding="utf-8")
        for token in ("note.layoutMode == .textDocument", "note.deletedAt == nil", "note.isPrivateDocBoard != true",
                      "guard positive.contains(i)", "guard found == positive", "try Task.checkCancellation()",
                      "visit(content.source", "visit(cell.text", "visit(file.displayName", "board.isSupportedSchema"):
            self.assertIn(token, code)
        self.assertNotIn("saveDocument(", code)
        self.assertNotIn("VisionOCRIndexer", code)

    def test_s02_table_failures_cannot_publish_or_replace_partial_results(self):
        editor = Path("App/Sources/Editor")
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        table = text[text.index("private func tableSearchMatches()"):text.index("private func searchRanges(")]
        for token in ("var budget = DocsFindTableScan()", "try ranges(cell.text)", "try !ranges(result)",
                      "try tableSearchMatches()", "return ([], error.localizedDescription)"):
            self.assertIn(token, table)
        actions = text[text.index("private func searchReplaceCurrent"):text.index("private func replaceTableOccurrence")]
        self.assertEqual(actions.count("if let problem = projection.problem"), 2)
        self.assertIn("Table search stopped.", (editor / "DocsInspectorSidebar.swift").read_text(encoding="utf-8"))

    def test_s02_limits_in_secondary_sources_are_disclosed_without_losing_other_hits(self):
        editor = Path("App/Sources/Editor")
        records = (editor / "DocsFindRecords.swift").read_text(encoding="utf-8")
        self.assertIn("if !limited { limited = true; onLimit() }", records)
        self.assertIn("limitedRecords = limited", records)
        self.assertIn("try options.checkedRanges(in: text", records)
        model = (editor / "DocsInspectorModel.swift").read_text(encoding="utf-8")
        self.assertIn("incompleteSources: incomplete", model)
        self.assertIn("includes(searchable)", model)
        self.assertIn("if result.incompleteSources", (editor / "DocsInspectorSidebar.swift").read_text(encoding="utf-8"))

    def test_s02_pattern_all_checks_one_candidate_before_single_publication(self):
        editor = Path("App/Sources/Editor")
        change = (editor / "DocsPatternChange.swift").read_text(encoding="utf-8")
        batch = change[change.index("case .all(let displayed)"):change.index("case let .cell(id,")]
        for token in ("guard hits == displayed", "try replaceBody(hits)", "options.rows(in:", "try options.checkedRanges",
                      "cell.isFormula != true", "try charge(matches.count)", "matches.reversed()"):
            self.assertIn(token, batch)
        self.assertNotIn("saveDocument", change)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        action = text[text.index("private func searchReplaceAll"):text.index("private func replaceTableOccurrence")]
        self.assertLess(action.index("replacePattern(.all("), action.index("dispatchSearch(.replaceAllBody"))

    def test_s02_single_pattern_replace_prepares_then_persists_before_publication(self):
        editor = Path("App/Sources/Editor")
        change = (editor / "DocsPatternChange.swift").read_text(encoding="utf-8")
        for token in ("hits.contains(expected)", "cell.isFormula != true", "cell.docsPageID == nil", "!table.isLocked",
                      "DocsMarker(changed).text == marker", "CollectionPlacement.shiftedTextIndex", "updateCollectionTextOffsets"):
            self.assertIn(token, change)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        stage = text[text.index("private func replacePattern"):text.index("private func searchReplaceCurrent")]
        expected = ["ownsActivePane", "try checkSnapshot", "try DocsPatternChange.prepare", "try DocsInsertionBody",
                    "body.rich.string.utf16.elementsEqual", "try persistInsertion", "commitStructuredEdit"]
        positions = [stage.index(token) for token in expected]
        self.assertEqual(positions, sorted(positions))

    def test_s02_find_modes_share_page_and_whole_word_guards(self):
        root = Path("App/Sources/Editor")
        src = (root / "DocsFind.swift").read_text(encoding="utf-8")
        self.assertIn("var regularExpression = false", src)
        pattern = src[src.index("if regularExpression {"):src.index("var start = 0")]
        for token in ("DocsFindPattern.compile", "try pattern.ranges", "if wholeWords", "allowed.contains"):
            self.assertIn(token, pattern)
        model = (root / "DocsInspectorModel.swift").read_text(encoding="utf-8")
        self.assertIn("try options.checkedRanges", model)
        self.assertIn("patternProblem: error.localizedDescription", model)
        rail = (root / "DocsInspectorSidebar.swift").read_text(encoding="utf-8")
        self.assertIn('Text("Regular Expression").tag(true)', rail)
        self.assertIn("result.patternProblem == nil, !document.collectionReferences", rail)

    def test_s02_pattern_failures_clear_quick_results_including_exclusions(self):
        editor = Path("App/Sources/Editor")
        index = (editor / "DocsQuickIndex.swift").read_text(encoding="utf-8")
        self.assertIn('term.hasPrefix("regex:")', index)
        self.assertIn("return try checkedMatch(row)", index)
        self.assertIn("try !pattern.ranges(in: field, limit: 1).isEmpty", index)
        quick = (editor / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        part = quick[quick.index("else if search.usesPatterns"):quick.index("} else if let currentTag {")]
        for token in ["try search.matchingDestinations", "rows: matches", "catch", "branches = []", "results = []"]:
            self.assertIn(token, part)

    def test_s02_pattern_engine_bounds_syntax_runtime_and_returned_ranges(self):
        src = Path("Packages/VeritasKit/Sources/DocumentModel/DocsSearchPattern.swift").read_text(encoding="utf-8")
        compiler = src.index("NSRegularExpression(pattern:")
        for token in ("source.utf16.prefix(129)", "source.unicodeScalars", "repeats == 0", "alternatives <= 6", "depth <= 6"):
            self.assertLess(src.index(token), compiler)
        for token in ("Task.checkCancellation()", ".reportProgress", "systemUptime - start", ".internalError",
                      "hits.count < 10_000", "rangeOfComposedCharacterSequences", "guard !interrupted"):
            self.assertIn(token, src)
        self.assertLess(src.index("guard !interrupted"), src.index("return hits"))

    def test_s02_excluded_terms_and_stale_return_are_checked(self):
        editor = Path("App/Sources/Editor")
        syntax = (editor / "DocsQuickIndex.swift").read_text(encoding="utf-8")
        self.assertIn('first == "-" && rest.dropFirst().first?.isWhitespace == false', syntax)
        self.assertIn("found != excluded.contains(index)", syntax)
        self.assertIn("rest = original", syntax)
        quick = (editor / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        activate = quick[quick.index("private func activate"):quick.index("private func filter")]
        self.assertLess(activate.index(".matches(row)"), activate.index("try choose(row.target)"))

    def test_s02_quoted_terms_are_parsed_outside_the_destination_loop(self):
        editor = Path("App/Sources/Editor")
        index = (editor / "DocsQuickIndex.swift").read_text(encoding="utf-8")
        search = index[index.index("struct DocsSearchQuery"):index.index("struct DocsQuickRow")]
        self.assertIn("input.utf16.prefix(513)", search)
        self.assertIn("terms.count < 32", search)
        self.assertIn("body.firstIndex(of: close)", search)
        self.assertIn("search.matches(row)", index)
        quick = (editor / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        self.assertIn("rows.filter(search.matches)", quick)
        rejected = quick[quick.index("if queryProblem != nil"):quick.index("else if term.isEmpty")]
        self.assertIn("results = []", rejected)

    def test_g05_shared_filename_budget_leaves_room_for_bundle_suffix(self):
        src = Path("Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift").read_text(encoding="utf-8")
        name = src[src.index("public static func sanitizedFilename"):src.index("public static func buildPlainText")]
        self.assertIn("for character in cleaned.prefix(80)", name)
        self.assertIn("String(character).utf8.count", name)
        self.assertIn("guard count <= 200 - bytes", name)
        self.assertIn("stem.append(character)", name)
        self.assertIn("invalid.formUnion(.newlines)", name)

    def test_g05_only_note_folders_use_the_shared_asset_fallback(self):
        source = Path("App/Sources/Editor/DocsExportAssets.swift").read_text(encoding="utf-8")
        resolve = source[source.index("static func assetLocation"):source.index("static func localAsset")]
        self.assertIn('shared.lastPathComponent == "Assets"', resolve)
        self.assertIn("perNote ? PDFAndExportManager.resolveAssetURL", resolve)
        self.assertIn("isSymbolicLink", resolve)
        self.assertIn("if let reviewed { expected = reviewed[filename] }", source)
        self.assertNotIn("reviewed?[filename] ??", source)

    def test_g05_markdown_table_offsets_use_restored_divider_width(self):
        bridge = Path("App/Sources/DocumentIO/DocsMarkdownImportBridge.swift").read_text(encoding="utf-8")
        self.assertIn("runningUTF16 += restoredLength ?? attr.length", bridge)
        divider = bridge[bridge.index("case .divider:"):bridge.index("if lines.isEmpty {")]
        self.assertIn("restoredLength: 1", divider)
        self.assertIn("anchorCharIndex: runningUTF16 + (lines.isEmpty ? 0 : 1)", bridge)

    def test_g05_sketch_exports_use_the_finite_editor_paper_and_aspect(self):
        root = Path("App/Sources/Editor")
        assets = (root / "DocsExportAssets.swift").read_text(encoding="utf-8")
        sheet = (root / "DocsExportSheet.swift").read_text(encoding="utf-8")
        sketch = (root / "DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        self.assertIn("Self.sketchImage(sketch, directory: directory, reviewed: pins)", assets)
        self.assertIn("DocsSketchPage.exportImage(sketch, drawing: drawing)", assets)
        self.assertIn("DocsSketchPaper(background: sketch.background)", sketch[sketch.index("static func exportImage"):sketch.index("struct DocsSketchCardView")])
        draw = sheet[sheet.index("func drawSketch"):sheet.index("func drawBadge")]
        self.assertIn("DocsExportPayload.sketchImage(", draw)
        self.assertIn("DocsSketchPage.scale(", draw)
        self.assertNotIn(".union(drawing.bounds)", draw)

    def test_g05_markdown_provider_reads_are_bounded_offline_and_cancellable(self):
        source = Path("App/Sources/DocumentIO/DocsMarkdownImportBridge.swift").read_text(encoding="utf-8")
        reader = source[source.index("nonisolated static func readSource"):source.index("static func stage(")]
        self.assertLess(reader.index("guard url.isFileURL"), reader.index("FileHandle(forReadingFrom:"))
        self.assertNotIn("Data(contentsOf:", reader)
        self.assertIn("min(256 * 1024, remaining + 1)", reader)
        self.assertLess(reader.index("guard chunk.count <= remaining"), reader.index("data.append(chunk)"))
        self.assertIn("catch is CancellationError", reader)
        self.assertIn("catch let limit as MarkdownImporter.Limit", reader)

    def test_g05_standalone_markdown_break_matches_the_exporter(self):
        parser = Path("Packages/VeritasKit/Sources/FileParsers/MarkdownImporter.swift").read_text(encoding="utf-8")
        marker = "<!-- pagebreak -->"
        self.assertIn('if line == "' + marker + '"', parser)
        self.assertLess(parser.index("if let fence = openingFence"), parser.index("blocks.append(.pageBreak)"))
        self.assertIn(marker, Path("App/Sources/Editor/DocsExportPayload.swift").read_text(encoding="utf-8"))
        bridge = Path("App/Sources/DocumentIO/DocsMarkdownImportBridge.swift").read_text(encoding="utf-8")
        self.assertIn("block: TextBlock(content: .pageBreak)", bridge)
        self.assertIn("staged.parsed.pageBreakCount", bridge)

    def test_g05_frontmatter_is_bounded_and_keeps_one_block_per_line(self):
        source = Path("Packages/VeritasKit/Sources/FileParsers/MarkdownImporter.swift").read_text(encoding="utf-8")
        section = source[source.index("if lines.first =="):source.index("while i < lines.count")]
        self.assertIn("closeIdx < maxBlocks, closeIdx < runBudget", section)
        self.assertIn("for row in 0...closeIdx", section)
        self.assertIn("text: lines[row], code: true", section)
        self.assertIn("runBudget -= 1", section)
        self.assertNotIn(".joined(", section)

    def test_g05_markdown_roundtrip_uses_equal_width_code_delimiters(self):
        parser = Path("Packages/VeritasKit/Sources/FileParsers/MarkdownImporter.swift").read_text(encoding="utf-8")
        self.assertIn("lastTick[end - offset] = offset", parser)
        self.assertIn("if after - close == width", parser)
        self.assertIn("body.dropFirst().dropLast()", parser)
        self.assertIn("buffer.append(contentsOf: chars[i..<start])", parser)
        bridge = Path("App/Sources/DocumentIO/DocsMarkdownImportBridge.swift").read_text(encoding="utf-8")
        self.assertIn("DocsInlineCode.font(from:", bridge)
        view = Path("App/Sources/Editor/DocsExportPayload.swift").read_text(encoding="utf-8")
        self.assertIn("pending += text", view)

    def test_g05_inline_markup_uses_scoped_emphasis_and_safe_delimiters(self):
        view = Path("App/Sources/Editor/DocsExportPayload.swift").read_text(encoding="utf-8")
        block = view[view.index("private func inlineText"):view.index("func text(_ style:")]
        self.assertIn("source.emphasis(for: id", block)
        self.assertIn("DocsExportBuilder.escapeHTML(text)", block)
        self.assertIn("count: longest + 1", block)
        self.assertIn("guard style != .plain", block)
        self.assertNotIn("attrs[.link]", block)
        self.assertIn("style: style, skip: 2", view)

    def test_g05_scoped_print_and_rtf_keep_code_without_transferring_attributes(self):
        root = Path("App/Sources/Editor")
        source = (root / "DocsExportSource.swift").read_text(encoding="utf-8")
        emphasis = source[source.index("func emphasis("):source.index("struct DocsExportRows")]
        self.assertIn("textSlices[id]", emphasis)
        self.assertIn("original.contains(.traitMonoSpace)", emphasis)
        self.assertIn("symbolicTraits.union(emphasis)", emphasis)
        self.assertNotIn("target.addAttributes(attrs", emphasis)
        self.assertIn("source.emphasis(", (root / "DocsExportSheet.swift").read_text(encoding="utf-8"))
        payload = (root / "DocsExportPayload.swift").read_text(encoding="utf-8")
        self.assertIn("case .codeBlock, .equationBlock:", payload)
        self.assertIn("source.emphasis(", payload)

    def test_g05_preview_positions_are_validated_before_sampling_or_insertion(self):
        source = Path("App/Sources/DocumentIO/CollectionExportRenderer.swift").read_text(encoding="utf-8")
        self.assertLess(source.index("try checkedPlacement($0"), source.index("CollectionPreview.load(keys"))
        self.assertIn("zip(links, placements)", source)
        insert = source[source.index("static func insertingPreviews"):]
        self.assertLess(insert.index("original.rangeOfComposedCharacterSequence"), insert.index("insertions.reversed()"))
        self.assertNotIn("min(max(0, index)", insert)

    def test_g05_manage_preview_rechecks_saved_revisions_and_live_owner(self):
        root = Path("App/Sources")
        renderer = (root / "DocumentIO/CollectionExportRenderer.swift").read_text(encoding="utf-8")
        block = renderer[renderer.index("static func noteData"):renderer.index("static func insertingPreviews")]
        self.assertEqual(block.count("CollectionPreview.load(keys,"), 2)
        self.assertLess(block.index("sample.exportRevision != nil"), block.index("let rendered:"))
        self.assertLess(block.index("guard latest == previews"), block.index("return rendered"))
        sheet = (root / "Library/CollectionExportSheet.swift").read_text(encoding="utf-8")
        self.assertEqual(sheet.count("guard noteIsCurrent(note)"), 2)
        self.assertIn("hasOriginal && note == captured", (root / "Editor/CollectionPlacementSheet.swift").read_text(encoding="utf-8"))

    def test_g05_collection_delivery_revalidates_render_and_generation(self):
        renderer = Path("App/Sources/DocumentIO/CollectionExportRenderer.swift").read_text(encoding="utf-8")
        checked = renderer[renderer.index("static func checkedData"):renderer.index("static func data(")]
        self.assertEqual(checked.count("try await store.load("), 2)
        self.assertLess(checked.index("saved == item"), checked.index("let bytes ="))
        self.assertLess(checked.index("let bytes ="), checked.rindex("try await store.load("))
        sheet = Path("App/Sources/Library/CollectionExportSheet.swift").read_text(encoding="utf-8")
        self.assertIn("generation = nil; dismiss()", sheet)
        self.assertIn("guard generation == ticket else { return }", sheet)
        self.assertIn("CollectionExportRenderer.checkedData", sheet)

    def test_g05_bounded_previews_filter_before_taking_three_lanes(self):
        source = Path("App/Sources/Library/CollectionTablePresentation.swift").read_text(encoding="utf-8")
        targets = source[source.index("struct DocsCollectionTargets"):source.index("struct DocsCollectionViewOption")]
        self.assertIn("result.visibleGroups(in: view).prefix(3)", targets)
        self.assertIn("recordIDs = columnsShown.map", targets)
        self.assertIn("columns = columnsShown.map", targets)
        sample = source[source.index("static func sample(_ item:"):source.index("struct CollectionPreviewCache")]
        self.assertLess(sample.index("result.visibleGroups(in: view)"), sample.index("for group in groups.prefix(3)"))
        self.assertIn("visibleCount = ids.count", sample)
        self.assertNotIn("result.groups.prefix(3)", sample)

    def test_g05_saved_view_export_and_doc_preview_share_board_visibility(self):
        model = Path("Packages/VeritasKit/Sources/DocumentModel")
        rule = (model / "CollectionViewEvaluator.swift").read_text(encoding="utf-8")
        for term in ["guard view.layout == .kanban", "docsHiddenLanes", "docsHideUnassignedLane"]:
            self.assertIn(term, rule)
        for path in [model / "CollectionExport.swift", Path("App/Sources/Editor/DocsExportSource.swift")]:
            source = path.read_text(encoding="utf-8")
            self.assertLess(source.index("for group in result.visibleGroups(in: view)"),
                            source.index("for row in group.rows where seen.insert"))
        self.assertIn("result.visibleGroups(in: view)", Path("App/Sources/Library/CollectionTablePresentation.swift").read_text(encoding="utf-8"))

    def test_g05_direct_selection_takes_priority_over_the_hidden_text_caret(self):
        view = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        export = view[view.index("private func reviewDocsExport"):view.index("private var exportItems")]
        steps = ["if directLayout != nil || !directSelection.isEmpty", "DocsExportSource.selectedBlocks(",
                 "closeDirect()", "exportSource = source", "return\n        }", "textFlushBox.currentSelection?()"]
        positions = []
        for step in steps:
            positions.append(export.index(step, positions[-1] if positions else 0))
        bar = view[view.index("private func directBar"):view.index("private func selectedDirectBlockLines")]
        self.assertIn("reviewDocsExport()", bar)
        self.assertIn("ids == directSelection", bar)
        self.assertIn("directLayout?.id == layout.id", bar)

    def test_g05_selected_breaks_keep_their_own_label_before_the_cut(self):
        source = Path("App/Sources/Editor/DocsExportSource.swift").read_text(encoding="utf-8")
        block = source[source.index("case .pageBreak:"):source.index("case .whiteboard(")]
        keys = ["if !text.isEmpty", "selected.append(.line(text: text, blockID: block.id",
                "selected.append(.pageBreak(blockID: block.id))"]
        order = [block.index(k) for k in keys]
        self.assertEqual(order, sorted(order))
        self.assertIn("for row in flow.visible", source)

    def test_g04_full_screen_fixture_uses_the_owning_test_window(self):
        tests = Path("Regression/iOS/DocsInsertionWorkflowTests.swift").read_text(encoding="utf-8")
        self.assertIn("weak var presentationWindow: UIWindow?", tests)
        self.assertIn("run.presentationWindow = window", tests)
        fixture = tests[tests.index("private func sheet(in body:"):tests.index("private func enterTitle")]
        self.assertIn("window.rootViewController?.presentedViewController", fixture)
        self.assertNotIn("body.window?.rootViewController?.presentedViewController", fixture)
        workflow = tests[tests.index("func testCodeAndFormulaAtEndOfBlankDoc"):tests.index("func testCancelledTableChooser")]
        for dimension in ("width", "height"):
            self.assertIn(f"form.bounds.{dimension}, window.bounds.{dimension}", workflow)
        self.assertIn("try await verify(run, body", workflow)

    def test_g04_label_code_commands_only_after_matching(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        options = source[source.index("private var availableCommands:"):source.index("private var insertOptions:")]
        self.assertLess(options.index("TextDocSlashOption.filtered"), options.index("classicToolbars ? options : options.map"))
        self.assertIn("modernSourceLabel", options)
        commands = Path("App/Sources/Editor/DocsInsert.swift").read_text(encoding="utf-8")
        self.assertIn('case .code: label = "Insert Code Block"', commands)
        self.assertIn('case .monospaced: label = "Code"', commands)

    def test_g04_inline_code_uses_a_literal_span_in_every_modern_entry(self):
        root = Path("App/Sources/Editor")
        view = (root / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        handler = view[view.index("case .toggleInlineCode:"):view.index("case .setFontFamily(let family):")]
        for key in ["sel.length == 0", "attrs[.attachment] == nil", "registerAttributedSnapshotUndo",
                    "DocsInlineCode.font", 'familyName == "Menlo"']:
            self.assertIn(key, handler)
        self.assertNotIn("lineScopeRange", handler)
        for file in ["DocsStylePanel.swift", "DocsInsert.swift", "TextDocumentEditorView.swift"]:
            self.assertIn(".toggleInlineCode", (root / file).read_text(encoding="utf-8"))
        self.assertIn("DocsInlineCode.font(from: font)", (root / "DocsWriting.swift").read_text(encoding="utf-8"))

    def test_g04_toolbar_retains_extra_commands_outside_reference_action_group(self):
        source = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        menu = source[source.index("private var codeOptions:"):source.index("var body: some View", source.index("private var codeOptions:"))]
        for item in ['Toggle("Wrap Lines"', "Preview Highlighted Code", 'Button(DocsStrings.label("Cancel")', "Remove Code Block",
                     "Custom ID preserved", "Custom theme uses Auto colors"]:
            self.assertIn(item, menu)
        actions = source[source.index("ToolbarItemGroup(placement: .topBarTrailing)"):source.index("struct DocsEquationPreview")]
        keys = ["DocsSyntaxPicker(themes: true", "DocsSyntaxPicker(themes: false", "UIPasteboard.general.string = source",
                "save(.code(saveOptions.legacy, source))"]
        offsets = [actions.index(key) for key in keys]
        self.assertEqual(offsets, sorted(offsets))
        self.assertNotIn("confirmRemoval = true", actions)

    def test_g04_equation_preview_tracks_appearance_and_input(self):
        source = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        view = source[source.index("struct DocsEquationEditorSheet"):source.index("private struct DocsCodePreviewTextView")]
        self.assertNotIn("TextContentRenderer.equation(", view)
        self.assertIn(".onChange(of: source, initial: true)", view)
        self.assertIn(".onChange(of: scheme)", view)
        self.assertIn("current.renderedSource ?? source", view)
        self.assertIn("save(.equation(source))", view)

    def test_g04_equation_snippets_use_the_live_selection(self):
        source = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        view = source[source.index("struct DocsEquationEditorSheet"):source.index("private struct DocsCodePreviewTextView")]
        self.assertNotIn("source +=", view)
        self.assertIn("snippetInput.insert(token, expected: source)", view)
        bridge = source[source.index("final class DocsEquationInput"):source.index("enum DocsSketchPage")]
        for key in ["weak var editor: UITextView?", "editor.window != nil", "editor.markedTextRange == nil",
                    "editor.textStorage.string.utf8.elementsEqual(expected.utf8)", "selection: editor.selectedRange",
                    "editor.insertText(token)", "input.editor = view"]:
            self.assertIn(key, bridge)

    def test_g04_existing_source_write_precedes_history_and_dismissal(self):
        view = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        block = view[view.index("let checkedSource = DocsSourcePresentation"):view.index("private func handleShortcut")]
        steps = ["guard ownsActivePane", "DocsSourcePresentation.matches(blocks[i].content, request.content)",
                 "blocks[i].content = content", "if updated.richBodyRTFData == nil", "try DocsInsertionBody(",
                 "try persistInsertion(updated)", "commitStructuredEdit(updated, focus: id, prepared: body, operation: request.id)"]
        positions = [block.index(item) for item in steps]
        self.assertEqual(positions, sorted(positions))

    def test_g04_editor_saves_raw_options_until_user_changes_choice(self):
        view = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        editor = view[view.index("struct DocsCodeSaveOptions"):view.index("struct DocsEquationEditorSheet")]
        for key in ["sameLanguage ? originalLanguage", "sameTheme ? originalTheme",
                    "save(.code(saveOptions.legacy, source))", "value == nil ? nil : saveOptions",
                    "onSaveWithMetadata(value, options?.languageID, options?.themeID)"]:
            self.assertIn(key, editor)

    def test_g04_indentation_is_local_to_the_live_code_editor(self):
        source = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        editor = source[source.index("private final class DocsActiveLineTextView"):source.index("override func unmarkText")]
        self.assertIn("guard isFirstResponder, isEditable, markedTextRange == nil", editor)
        self.assertEqual(editor.count("#selector(changeIndent(_:"), 2)
        self.assertEqual(source.count("DocsCodeIndent.edit("), 1)
        self.assertIn("replace(range, withText: edit.replacement)", editor)
        self.assertIn("selectedRange = edit.selection", editor)

    def test_g04_code_preview_keeps_the_live_editor(self):
        source = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        view = source[source.index("struct DocsCodeEditorSheet"):source.index("struct DocsEquationEditorSheet")]
        self.assertEqual(view.count("DocsSynchronizedCodeEditor("), 1)
        self.assertNotIn("if showPreview {", view)
        self.assertIn("preview: showPreview", view)
        session = source[source.index("final class DocsCodePreviewSession"):source.index("private final class DocsCodeContainerView")]
        self.assertNotIn("editor.text =", session)
        self.assertIn("editor.selectedRange = original.selection", session)
        self.assertIn("if original.focused, editor.window != nil", session)

    def test_g04_full_screen_editors_share_insertion_and_dismissal_ownership(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn(".fullScreenCover(item: advancedPresentation(fullScreen: true))", source)
        self.assertIn(".fullScreenCover(isPresented: pickerPresentation(fullScreen: true)", source)
        self.assertEqual(source.count("onDismiss: dismissedInsertPicker"), 2)
        modal = source[source.index("private var insertPickerContent"):source.index("private var editorWithBlocks")]
        inline = source[source.index("private func inlineTitle"):source.index("private func parentPosition")]
        for presentation in (modal, inline):
            self.assertEqual(presentation.count("insertionObserver?.presented(picker)"), 1)
        self.assertEqual(source.count("insertionObserver?.presented(picker)"), 2)
        dismissal = source[source.index("private func dismissedInsertPicker"):source.index("private var insertPickerContent")]
        self.assertLess(dismissal.index("request.id == dismissed"), dismissal.index("restoreCancelledSlash"))

    def test_g04_code_menu_matches_every_reference_label_and_preserves_source(self):
        import re
        model = Path("Packages/VeritasKit/Sources/DocumentModel/DocsCodeCatalog.swift").read_text(encoding="utf-8")
        expected = ("Plain text|Ada|Bash|C++|C#|CSS|Dart|Dockerfile|Go|Groovy|Haskell|HTML|Java|JavaScript|JSON|Julia|Kotlin|Lua|Markdown|Matlab|Objective-C|Perl|PHP|Prolog|Python|R|Ruby|Rust|Scala|Shell|SQL|Swift|TypeScript|Visual Basic.NET|XML|Yaml|Other|"
                    "Auto|Atom One|Aura|BBEdit|Darcula|Dracula|GitHub Dark|GitHub Light|Gruvbox Dark|Gruvbox Light|Material Dark|Material Light|Noctis Lilac|Nord|Sublime|Tokyo Night|Tokyo Night Day|Tokyo Night Storm|VS Code Dark")
        self.assertEqual(re.findall(r'\.init\(id: "[^"]+", displayName: "([^"]+)"', model), expected.split("|"))
        view = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        menu = view[view.index("struct DocsSyntaxPicker"):view.index("struct DocsCodeEditorSheet")]
        self.assertIn("proxy.scrollTo(selection, anchor: .center)", menu)
        self.assertIn("palette.keyword", menu)
        self.assertNotIn("source =", menu)

    def test_g03_sketch_changes_require_live_ownership_and_durable_removal(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        save = source[source.index("private func saveSketch"):source.index("private func removeSketch")]
        self.assertLess(save.index("flushForNavigation?() == true"), save.index("let original = editingSketch"))
        self.assertIn("list.filter({ $0.id == existingID }) == [original]", save)
        edit = source[source.index("private func removeSketch"):source.index("private func removeLinkCard")]
        steps = ["ownsActivePane", "flushForNavigation?() == true", "list.filter({ $0.id == target.id }) == [target]",
                 "projection.owned + projection.unassigned", "try persistInsertion(updated)",
                 "pushDocUndo(alreadyFlushed: true)", "document = updated", "onSaveDocument(updated)"]
        offsets = [edit.index(step) for step in steps]
        self.assertEqual(offsets, sorted(offsets))
        self.assertNotIn("removeItem", edit)

    def test_g03_sketch_preview_loads_a_checked_file_once_per_request(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        card = source[source.index("struct DocsSketchCardView"):source.index("struct DocsSketchSheet")]
        self.assertLess(card.index("validateAsset"), card.index("return .empty"))
        self.assertIn("Task.detached(priority: .utility)", card)
        self.assertIn("!Task.isCancelled, request == key", card)
        self.assertIn("result.0 == request", card)
        self.assertIn("Retry sketch preview", card)
        editor_body = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertEqual(editor_body.count("DocsExportFiles.localAsset(sketch.drawingFilename"), 2)

    def test_g03_sketch_card_and_editor_use_the_same_paper_and_aspect(self):
        source = Path("App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        card = source[source.index("struct DocsSketchCardView"):source.index("struct DocsSketchSheet")]
        sheet = source[source.index("struct DocsSketchSheet"):source.index("private struct DocsSketchPaper")]
        paper = source[source.index("private struct DocsSketchPaper"):source.index("private struct DocsSketchCanvas")]
        for component in (card, sheet):
            self.assertIn("DocsSketchPaper(background:", component)
            self.assertIn("DocsSketchPage.scale(for:", component)
        self.assertIn("background == .grid", paper)
        self.assertIn("background == .lined", paper)
        self.assertEqual(paper.count(".color(.black.opacity("), 2)

    def test_g03_sketch_uses_one_stable_page_in_full_screen(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        for marker in [".fullScreenCover(item: $editingSketch)", ".fullScreenCover(item: $sketchTicket,",
                       "canvasSize: CGSize(width: sketch.canvasWidth, height: sketch.canvasHeight)"]:
            self.assertIn(marker, source)
        sketch = (editor / "DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        stage = sketch[sketch.index("struct DocsSketchSheet"):sketch.index("// MARK: - M6c")]
        self.assertIn("canvas.isScrollEnabled = false", stage)
        self.assertIn(".frame(width: canvasSize.width, height: canvasSize.height)", stage)
        self.assertEqual(stage.count("PKCanvasView()"), 1)
        self.assertNotIn("drawing.transform", stage)

    def test_g03_player_completion_and_failed_starts_preserve_the_active_clock(self):
        source = Path("App/Sources/AudioSync/AudioSyncManager.swift").read_text(encoding="utf-8")
        play = source[source.index("public func playOrPause"):source.index("public func seek")]
        self.assertLess(play.index("if Self.recordingOwner != nil"), play.index("try session.setCategory(.playback, mode: .default)"))
        self.assertLess(play.index("guard newPlayer.play()"), play.index("self.player = newPlayer"))
        self.assertIn("guard player.play()", play)
        finish = source[source.index("func audioPlayerDidFinishPlaying"):]
        for part in ("ObjectIdentifier(current) == completed", "!current.isPlaying", "!self.isRecording"):
            self.assertLess(finish.index(part), finish.index("self.stopTimer()"))

    def test_g03_recorder_uses_an_unused_path_before_start_or_failed_start_cleanup(self):
        source = Path("App/Sources/AudioSync/AudioSyncManager.swift").read_text(encoding="utf-8")
        self.assertIn("record || FileManager.default.fileExists(atPath: candidate.path)", source)
        start = source[source.index("public func startRecording"):source.index("public func stopRecording")]
        self.assertLess(start.index("Self.takeURL"), start.index("AVAudioRecorder(url: url"))
        self.assertLess(start.index("Self.takeURL"), start.index("removeItem(at: url)"))

    def test_g03_editor_exit_and_swaps_preserve_private_drafts_and_recording_owner(self):
        host = Path("App/Sources/Editor/NoteEditorView.swift").read_text(encoding="utf-8")
        exit_path = host[host.index("private func dismissPrimaryEditor"):host.index("private func swapPrimaryAndSecondaryDocuments")]
        self.assertLess(exit_path.index("privateBoards.keys.first"), exit_path.index("audioManager.stopRecording()"))
        self.assertLess(exit_path.index("recordingBelongs(to:"), exit_path.index("audioManager.stopRecording()"))
        self.assertIn("mutateDocument(for: owner)", exit_path)
        self.assertIn("privateBoards.map { ($0.key.opposite, $0.value) }", host)
        self.assertIn("guard privateBoards[side] == nil else { return false }", host)
        self.assertGreaterEqual(host.count("canReplacePane(.secondary)"), 2)
        self.assertGreaterEqual(host.count("canReplacePane(.primary)"), 2)

    def test_g03_board_back_only_stops_owned_audio_and_promotes_before_staging(self):
        host = Path("App/Sources/Editor/NoteEditorView.swift").read_text(encoding="utf-8")
        toggle = host[host.index("private func toggleAudioRecording(for role"):host.index("private func togglePencilEraser")]
        self.assertIn("effectiveDocument(for: role).id", toggle)
        back = host[host.index("private func returnFromPrivateBoard"):host.index("private func openEmbeddedBoard")]
        self.assertLess(back.index("audioManager.records(in: directory)"), back.index("audioManager.stopRecording()"))
        self.assertLess(back.index("try DocsRecordSession.prepareBoardAudio"), back.index("DocsPrivateBoardStore.commit"))
        self.assertIn("session.initialTrackIDs", back)

    def test_g03_pane_audio_capture_cannot_stop_a_peer_recording(self):
        editor = Path("App/Sources/Editor")
        audio = (editor.parent / "AudioSync/AudioSyncManager.swift").read_text(encoding="utf-8")
        toggle = audio[audio.index("func toggleRecording"):audio.index("func startRecording")]
        self.assertLess(toggle.index("guard records(in: assetDirectory)"), toggle.index("return stopRecording()"))
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("guard ownsRecording, let track = audioManager.stopRecording()", text)
        self.assertIn("if let recordSession { return recordSession.hasCapture }", text)
        canvas = (editor / "VeritasCanvasPaneActions.swift").read_text(encoding="utf-8")
        self.assertIn("guard audioManager.records(in: assetDirectory) else { return }", canvas)
        self.assertIn("guard !audioManager.isRecording || audioManager.records(in: assetDirectory)", canvas)

    def test_g03_transcription_and_remove_revalidate_after_selection(self):
        source = Path("App/Sources/Editor/NoteEditorView.swift").read_text(encoding="utf-8")
        action = source[source.index("struct AudioRecordingsSheet: View"):]
        after = action[action.index("await audioManager.transcribeOnDevice"):action.index('.navigationTitle("Audio & Transcript")')]
        self.assertLess(after.index("!segs.isEmpty"), after.index("document.audioTracks[live].transcriptSegments"))
        self.assertEqual(after.count("let live = target.index(in: document)"), 2)
        self.assertIn("transcriptionRequest == request", after)
        self.assertIn("document.audioTracks.remove(at: live)\n                                onSave()", after)
        self.assertIn(".onDisappear { transcriptionRequest = nil }", action)

    def test_g03_board_sheets_and_tools_edit_the_visible_draft_in_either_pane(self):
        source = Path("App/Sources/Editor/NoteEditorView.swift").read_text(encoding="utf-8")
        sheets = source[source.index("private func attachSecondarySheets"):source.index(".sheet(isPresented: $showPDFImportPicker)", source.index("private func attachSecondarySheets"))]
        self.assertIn("privateBoards[targetRole]?.entry.id", sheets)
        self.assertIn("privateBoardBinding(role: targetRole, fallback: ordinary)", sheets)
        self.assertIn("session.entry.id == boardID", sheets)
        self.assertEqual(sheets.count("saveTarget()"), 2)
        self.assertIn("document: targetDocBinding", sheets)
        mutations = source[source.index("private func mutateDocument"):source.index("private func insertPickedImage")]
        self.assertLess(mutations.index("if var session = privateBoards[role]"), mutations.index("mutate(&session.draft)"))
        self.assertLess(mutations.index("guard recordBoardReturn == nil"), mutations.index("mutate(&document)"))

    def test_g03_board_navigation_flushes_text_and_checks_the_invoking_placement_before_writes(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertEqual(source.count("openBoardPlacement(target, block: id)"), 2)
        action = source[source.index("private func openBoardPlacement"):source.index("private func embedBoard")]
        self.assertLess(action.index("flushForNavigation?() == true"), action.index("openBoard(target, source)"))
        host = (editor / "NoteEditorView.swift").read_text(encoding="utf-8")
        back = host[host.index("private func returnFromPrivateBoard"):host.index("private func openEmbeddedBoard")]
        self.assertLess(back.index("DocsPrivateBoardStore.hasPlacement"), back.index("DocsPrivateBoardStore.commit"))
        self.assertIn("DocsPrivateBoardStore.hasPlacement", (editor / "DocsRecordPage.swift").read_text(encoding="utf-8"))

    def test_g03_record_board_picker_matches_the_private_only_record_schema(self):
        editor = Path("App/Sources/Editor")
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertEqual(text.count("recordSession == nil, !store.isRecordDraft"), 2)
        picker = (editor / "TextBoardViews.swift").read_text(encoding="utf-8")
        self.assertLess(picker.index("if !store.isRecordDraft"), picker.index('Section("Choose an Existing Whiteboard")'))
        self.assertLess(picker.index("id == nil || !store.isRecordDraft"), picker.index("try commit(id, title)"))
        self.assertIn('Button("Remove Reference"', picker)

    def test_g03_board_empty_prompt_does_not_mask_pending_or_failed_previews(self):
        source = Path("App/Sources/Editor/DocsPrivateBoardStore.swift").read_text(encoding="utf-8")
        card = source[source.index("struct DocsPrivateBoardCard"):]
        for token in ("guard case .empty? = state", "Self.startPrompt(for: currentRender", "if startPrompt == nil",
                      'Button("Retry preview")', '"Last saved preview"', "previewKey == key"):
            self.assertIn(token, card)
        self.assertNotIn("Tap to open private whiteboard", card)

    def test_docs_reused_images_are_verified_before_publication(self):
        text = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        verified = "try DocsPrivateBoardStore.importVerifiedAssetData("
        for destination in ["style?.backgroundFilename", "style.coverFilename", "style.backdropFilename"]:
            self.assertIn(destination + " = " + verified + "asset.data", text)
        for start, end, data in [
            ("guard let image = PDFAndExportManager.downsampledImage(at: url, maxPixelEdge: 2048)",
             "guard filename != target", "asset.data"),
            ("case .images, .preparedPhotos:", "updated.images.append(", "asset.data"),
            ("private func appendExcerpt(", "let imgObj = VeritasImageObject(", "imgBytes"),
        ]:
            offset = text.index(start)
            self.assertIn(verified + data, text[offset:text.index(end, offset)])
        markup = text[text.index("let idx = DocsPhotoRows.editableIndex(of: target, in: document.images)"):]
        self.assertIn("try DocsPrivateBoardStore.verifyAssetData(data, filename: stored, store: store)",
                      markup[:markup.index("guard filename != target.markupFilename")])

    def test_g03_copied_board_uses_manifest_identity_without_relaxing_record_checks(self):
        editor = Path("App/Sources/Editor")
        store = (editor / "DocsPrivateBoardStore.swift").read_text(encoding="utf-8")
        self.assertIn("draft.id = entry.id", store)
        commit = store[store.index("static func commit("):store.index("static func renderPreviewPNG")]
        for check in ["draft.id == entry.id", "boards[index] == entry", "expectedRevision < Int.max",
                      "DocsPrivateBoardError.duplicateBoardID"]:
            self.assertLess(commit.index(check), commit.index("importDeduplicatedAssetDataOrThrow"))
        host = (editor / "NoteEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("editorDraft(for: entry, parent: origin", host)
        self.assertIn("session.entry.id == updated.id", host)
        self.assertIn("guard board.id == id", (editor / "DocsRecordPage.swift").read_text(encoding="utf-8"))

    def test_g03_modern_board_uses_the_checked_parent_insertion_and_keeps_linking(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("directBoards: !classicToolbars", source)
        self.assertIn("option.editorRoute(modern: !classicToolbars)", source)
        body = source[source.index("case .board(let id, let title):"):source.index("case .task(let draft, let remove):")]
        for token in ["DocsPrivateBoardStore.stageNew", "try addCard(.whiteboard(entry.id))",
                      "updated.docsPrivateBoards =", "board.isPrivateDocBoard != true"]:
            self.assertIn(token, body)
        self.assertNotIn("openBoard?(", body)

    def test_g02_markup_rejects_invalid_size_and_waits_for_the_note_save(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        save = source[source.index("private func saveImageMarkup"):source.index("private func updateImageCaption")]
        order = ["markupImageTarget == target", "flushForNavigation", "DocsPhotoRows.editableIndex",
                 "canvasSize.width.isFinite", "importDeduplicatedAssetDataOrThrow", "guard filename !=",
                 "var updated = document", "try persistInsertion(updated)", "pushDocUndo(alreadyFlushed: true)",
                 "document = updated", "onSaveDocument(updated)", "showToast("]
        offsets = [save.index(step) for step in order]
        self.assertEqual(offsets, sorted(offsets))
        self.assertNotIn("document.images[idx].markupFilename = filename", save)

    def test_g02_markup_retains_the_authored_canvas_and_transforms_only_the_view(self):
        editor = Path("App/Sources/Editor")
        media = (editor / "DocsMediaAndLinks.swift").read_text(encoding="utf-8")
        sheet = media[media.index("struct DocsImageMarkupSheet"):media.index("private struct DocsMarkupCanvas")]
        for token in ("if lastCanvasSize == .zero", "authored: lastCanvasSize, fitted: fitted",
                      ".frame(width: coordinates.width, height: coordinates.height)",
                      ".scaleEffect(x: fitted.width / max(1, coordinates.width)"):
            self.assertIn(token, sheet)
        self.assertNotIn("drawing.transform", sheet)
        self.assertIn("authored: CGSize(width: target.markupCanvasWidth", (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8"))

    def test_g02_photo_caption_and_delete_reject_stale_or_locked_controls(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn(".disabled(!classicToolbars && imgObj.isLocked)", source)
        self.assertIn("ownsActivePane && DocsPhotoRows.editableIndex(of: imgObj", source)
        self.assertIn("presenting: captionImageTarget", source)
        edit = source[source.index("private func updateImageCaption"):source.index("private func mediaTicket")]
        self.assertLess(edit.index("DocsPhotoRows.editableIndex"), edit.index("try persistInsertion(updated)"))
        self.assertLess(edit.index("try persistInsertion(updated)"), edit.index("pushDocUndo(alreadyFlushed: true)"))

    def test_g02_file_edits_persist_before_changing_history_or_publishing(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        edit = source[source.index("private func editAttachedFile"):source.index("private func addRichLinkCard")]
        checks = ["ownsActivePane", "flushForNavigation", "projection.owned + projection.unassigned",
                  "try edit.applying", "guard revised != files", "try persistInsertion(updated)",
                  "pushDocUndo(alreadyFlushed: true)", "document = updated", "onSaveDocument(updated)"]
        indices = [edit.index(check) for check in checks]
        self.assertEqual(indices, sorted(indices))
        self.assertIn("presenting: renameFileTarget", source)

    def test_g02_file_layout_is_local_to_the_pane_and_resets_with_the_document(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("@State private var fileLayouts = [UUID: DocsFileLayout]()", source)
        self.assertIn("fileLayouts[file.id] ?? .compact", source)
        self.assertIn("mediaHeights = [:]\n        fileLayouts = [:]", source)
        self.assertNotIn("DocsFileLayout", Path("Packages/VeritasKit/Sources/DocumentModel/DocsMediaAndLinks.swift").read_text(encoding="utf-8"))

    def test_g02_attachment_preview_is_separate_from_retry_and_menu(self):
        media = Path("App/Sources/Editor/DocsMediaAndLinks.swift").read_text(encoding="utf-8")
        card = media[media.index("private struct DocsFileThumbnail"):media.index("struct DocsPreviewAudio")]
        for token in ("QLThumbnailGenerator.Request", "guard !Task.isCancelled", ".id(previewURL)",
                      "Button(action: openPreview)", "if let fileURL = previewURL", 'Button(DocsStrings.label("Retry"), action: onRetry)'):
            self.assertIn(token, card)
        self.assertNotIn(".onTapGesture", card)
        self.assertNotIn("Data(contentsOf:", card)

    def test_g02_live_text_revalidates_the_body_after_resuming(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        live = source[source.index("private func liveTextBody"):source.index("case .browse(let expanded):", source.index("private func liveTextBody"))]
        for check in ["!audioManager.isRecording", "target.boundary == nil", "target.selection.length == 0",
                      "canResumeBody(body)", "body.canPerformAction(#selector(UIResponder.captureTextFromCamera(_:))",
                      "liveTextBody(for: target) === body"]:
            self.assertIn(check, live)
        self.assertLess(live.index("resumeBody(body"), live.rindex("validateInsertion(target)"))
        self.assertLess(live.rindex("validateInsertion(target)"), live.index("body.captureTextFromCamera(nil)"))
        self.assertNotIn("UIPasteboard", live)

    def test_g02_camera_is_explicit_and_uses_the_checked_image_insertion_path(self):
        editor = Path("App/Sources/Editor")
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("camera: !classicToolbars && !audioManager.isRecording", text)
        picker = (editor / "DocsInsertPicker.swift").read_text(encoding="utf-8")
        self.assertIn("DocsCameraStep(commit: { try commit(.images([$0])) }", picker)
        self.assertIn("AVCaptureDevice.requestAccess(for: .video)", picker)
        self.assertIn("controller.delegate = nil", picker)
        self.assertNotIn("UIImageWriteToSavedPhotosAlbum", picker)
        self.assertIn("NSCameraUsageDescription", Path("App/Info.plist").read_text(encoding="utf-8"))

    def test_g02_link_reload_owns_one_cancellable_request_per_card_and_editor(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        reload = source[source.index("private func cancelLinkReloads"):source.index("private func turnLinkCardIntoText")]
        self.assertEqual(reload.count("ticket.accepts(presentation: linkReloads[id]?.ticket.id"), 2)
        self.assertIn("if linkReloads[id]?.ticket.id == ticket.id", reload)
        self.assertLess(reload.index("list.firstIndex(of: card)"), reload.index("pushDocUndo()"))
        self.assertIn("!Task.isCancelled, ownsActivePane", reload)
        self.assertIn("cards?.contains(request.card) != true", source)
        self.assertGreaterEqual(source.count("cancelLinkReloads()"), 4)

    def test_g02_link_reload_limits_the_stream_before_collecting_the_response(self):
        text = Path("App/Sources/Editor/DocsMediaAndLinks.swift").read_text(encoding="utf-8")
        fetch = text[text.index("enum DocsMetadataFetcher"):text.index("struct DocsImageStylePopover")]
        for part in ["session.bytes(for: request)", "payload.count == maximumBytes", "session.invalidateAndCancel()",
                     "try Task.checkCancellation()", "URLSessionConfiguration.ephemeral", "timeoutIntervalForResource = 8"]:
            self.assertIn(part, fetch)
        self.assertNotIn(".data(for:", fetch)
        self.assertNotIn("URLSession.shared", fetch)

    def test_g02_quick_look_cannot_reopen_a_previous_player(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        section = source[source.index("private func openFileQuickLook"):source.index("private func renameAttachedFile")]
        self.assertIn("quickLookTarget == nil", section)
        self.assertIn("document.docsFiles?.contains(file) == true", section)
        self.assertIn("active: audioManager.activeTrackURL", section)
        self.assertIn("time: audioManager.clock.currentTimeSeconds", section)
        self.assertNotIn("seekTo:", section)
        self.assertIn("returnFromPanel(.preview)", section)

    def test_g02_file_availability_and_share_actions_are_bound_to_the_current_source(self):
        editor = Path("App/Sources/Editor")
        media = (editor / "DocsMediaAndLinks.swift").read_text(encoding="utf-8")
        self.assertIn("if let result, result.0 == check", media)
        self.assertIn("DocsExportFiles.assetLocation(filename, directory: directory)", media)
        self.assertIn("DocsExportFiles.localAsset(filename, directory: directory)", media)
        self.assertIn("properties.isRegularFile == true, properties.isSymbolicLink != true", media)
        self.assertIn("if let url, availability == .loaded || availability == .unsupportedPlayback", media)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertEqual(text.count("DocsFileProbe(check: DocsFileCheck("), 2)

    def test_g02_media_preview_rechecks_local_identity_after_async_load(self):
        media = Path("App/Sources/Editor/DocsMediaAndLinks.swift").read_text(encoding="utf-8")
        preview = media.split("func inspect() async", 1)[1].split("struct DocsFileProbe", 1)[0]
        self.assertLess(preview.index("guard media"), preview.index("load(.isPlayable)"))
        self.assertLess(preview.index("load(.isPlayable)"), preview.index("let refreshed = inspectLocalFile()"))
        self.assertIn("guard verified == url", preview)
        self.assertLess(preview.index("guard media"), preview.index("DocsExportFiles.fingerprint(url)"))
        self.assertLess(preview.index("DocsExportFiles.fingerprint(url)"), preview.index("load(.isPlayable)"))
        self.assertLess(preview.index("let refreshed = inspectLocalFile()"),
                        preview.index("DocsExportFiles.fingerprint(verified), before == after"))
        self.assertIn("playable == true ? .loaded : .unsupportedPlayback", preview)
        self.assertIn("probe.cancel()", media)
        self.assertIn("guard !Task.isCancelled else { return }", media)

    def test_g02_tapped_photo_lift_is_transient_bounded_and_rendered_once(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        helper = source[source.index("private func liftedPhoto("):source.index("private func photoLanding(")]
        self.assertIn("DocsPhotoRows.liftSize(", helper)
        self.assertIn("DocsImageMarkupOverlay(", helper)
        self.assertIn("cachedDownsampledImage(", helper)
        self.assertNotIn("onSaveDocument", helper)
        self.assertIn("if draft.photoPoint == nil { draft.liftedPhoto = liftedPhoto(image) }", source)
        self.assertIn("!draft.resize, draft.liftedPhoto == nil", source)
        self.assertIn("let point = draft.photoPoint, let preview = draft.liftedPhoto", source)
        self.assertIn("defer { clearImagePreview() }", source)

    def test_g02_selected_photo_drag_revalidates_advertised_edge_before_one_commit(self):
        editor = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        drag = editor[editor.index("private func imageGesture"):editor.index("private func movableImageObjectView")]
        self.assertIn("if !classicToolbars, !resize, image.isAnchored", drag)
        self.assertIn("draft.landing = photoLanding(value.location", drag)
        branch = drag[drag.index("if draft.photoPoint != nil"):drag.index("let i = draft.destination")]
        self.assertIn("guard landing == edge", branch)
        self.assertLess(branch.index("DocsPhotoRows.pair("), branch.index("pushDocUndo()"))
        self.assertEqual(branch.count("pushDocUndo()"), 1)
        self.assertIn("abs(value.translation.height) > abs(value.translation.width)", branch)

    def test_g02_single_photo_lift_uses_one_bounded_snapshot(self):
        source = Path("App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")
        lift = source[source.index("private func lift(_ pick:"):source.index("preview = stack")]
        self.assertIn("pick.count == 1 && pick.objects.first.map", lift)
        self.assertIn("let box = photo ? crop", lift)
        self.assertIn("DocsPhotoRows.liftSize(box.size)", lift)
        self.assertIn("width: size.width / scale, height: size.height / scale", lift)
        self.assertEqual(lift.count("resizableSnapshotView"), 1)

    def test_g02_grouped_drag_indicator_and_drop_share_photo_rule(self):
        editor = Path("App/Sources/Editor")
        view = (editor / "DocsDirectBlocks.swift").read_text(encoding="utf-8")
        self.assertIn("DocsPhotoRows.canPair(dragged, beside: candidate, images: images, visible: visiblePlacements)", view)
        model = (editor / "DocsPhotoRows.swift").read_text(encoding="utf-8")
        self.assertIn("guard canPair(a, beside: b, images: images, visible: visible)", model)
        self.assertIn("guard destination != from else { return nil }", model)
        self.assertIn("edit(.separate, id: dragged", model)
        self.assertIn("members.count + (adding ? 1 : 0) <= maxItemsPerRow", model)

    def test_g02_direct_hit_checks_each_sibling_of_a_three_photo_row(self):
        view = Path("App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")
        hit = view[view.index("private func nearest("):view.index("func hit(_ point:")]
        self.assertIn("while lo < hi", hit)
        self.assertIn("while cursor > 0", hit)
        self.assertIn("guard rows[peer].rect.minY == rows[above].rect.minY else { break }", hit)
        self.assertIn("if rows[peer].rect.contains(point) { return peer }", hit)

    def test_g02_markup_failure_keeps_the_draft_and_never_overwrites_missing_data(self):
        editor = Path("App/Sources/Editor")
        media = (editor / "DocsMediaAndLinks.swift").read_text(encoding="utf-8")
        sheet = media[media.index("struct DocsImageMarkupSheet"):media.index("private struct DocsMarkupCanvas")]
        self.assertNotIn("?? PKDrawing()", sheet)
        self.assertIn("guard reference != nil else { return PKDrawing() }", sheet)
        commit = sheet[sheet.index("try onSave(nil, nil)"):]
        self.assertLess(commit.index("try onSave(drawing.dataRepresentation()"), commit.index("dismiss()"))
        self.assertIn("saveError = error.localizedDescription", commit)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        save = text[text.index("private func saveImageMarkup"):text.index("private func updateImageCaption")]
        self.assertIn("markupFilename == target.markupFilename", save)
        self.assertLess(save.index("importDeduplicatedAssetDataOrThrow"), save.index("try persistInsertion(updated)"))
        self.assertLess(save.index("try persistInsertion(updated)"), save.index("pushDocUndo(alreadyFlushed: true)"))
        self.assertNotIn("catch", save)

    def test_g02_viewer_handoff_waits_for_actual_dismissal(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        view = source[source.index(".fullScreenCover(item: $viewerImageTarget"):source.index('.alert("Rename File"')]
        self.assertIn("onDismiss: finishPhotoViewer", view)
        self.assertNotIn("DispatchQueue.main.async", view)
        self.assertNotIn("?? target", view)
        finish = source[source.index("private func finishPhotoViewer"):source.index("private func setImageDisplayFit")]
        self.assertLess(finish.index("viewerFollowup = nil"), finish.index("switch pending.action"))
        self.assertIn("pending.resolve(in: document, current: insertionOrigin)", finish)

    def test_g02_viewer_zooms_image_and_markup_together_with_consistent_doc_fit(self):
        editor = Path("App/Sources/Editor")
        view = (editor / "DocsMediaAndLinks.swift").read_text(encoding="utf-8")
        viewer = view[view.index("struct DocsImageViewerSheet"):]
        stage = viewer[:viewer.index("MagnificationGesture()")]
        self.assertIn("Image(uiImage: image).resizable().scaledToFit()", stage)
        self.assertIn("canvasSize: markupCanvasSize, isFill: false", stage)
        self.assertLess(stage.index("DocsImageMarkupOverlay"), stage.index(".scaleEffect(effectiveZoom)"))
        self.assertNotIn("scaledToFill", stage)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        for owner in ["liveTarget", "imgObj"]:
            self.assertIn(f"fit: {owner}.displayFit ?? .fill", text)
        self.assertIn("readOnly: docViewMode.isReadOnly || liveTarget.isLocked", text)

    def test_g02_large_image_separates_with_the_same_undo_as_size(self):
        editor = Path("App/Sources/Editor")
        view = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        size = view[view.index("private func setImageDisplaySize"):view.index("private func saveImageMarkup")]
        self.assertEqual(size.count("pushDocUndo()"), 1)
        self.assertLess(size.index("DocsPhotoRows.sizing"), size.index("pushDocUndo()"))
        model = (editor / "DocsPhotoRows.swift").read_text(encoding="utf-8")
        sizing = model[model.index("static func sizing"):model.index("enum Action { case join, swap, separate }")]
        self.assertIn("!images[i].isLocked", sizing)
        self.assertIn("edit(.separate, id: id", sizing)

    def test_g02_pairs_and_trios_share_column_geometry(self):
        source = Path("App/Sources/Editor/DocsPhotoRows.swift").read_text(encoding="utf-8")
        projection = source[source.index("init(_ images:"):source.index("static func pairBatch")]
        self.assertIn("guard width >= 300", projection)
        self.assertNotIn("let lane = (width - gap) / 2", projection)
        self.assertIn("remaining * aspects[i] / weight", projection)
        self.assertIn("height: commonHeight", projection)
        self.assertIn("height + caption($0.0)", projection)

    def test_g02_five_photos_group_in_the_modern_batch_only(self):
        editor = Path("App/Sources/Editor")
        view = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("if !classicToolbars, request.option.kind == .image, count > 1", view)
        self.assertIn("DocsPhotoRows.pairBatch(&updated.images, startingAt: start)", view)
        source = (editor / "DocsPhotoRows.swift").read_text(encoding="utf-8")
        batch = source[source.index("static func pairBatch"):source.index("enum Action { case join, swap, separate }")]
        for part in ["guard images.indices.contains(start)", "batch.count >= 5", "$0.anchorCharIndex == anchor",
                     "!$0.isLocked", "remaining == 5", "images[index].groupID = group", "1.25 * h"]:
            self.assertIn(part, batch)

    def test_g01_backlink_preview_is_bounded_and_revalidates_page_and_owner(self):
        editor = Path("App/Sources/Editor")
        view = (editor / "TextBlockBacklinks.swift").read_text(encoding="utf-8")
        footer = view[view.index("struct DocsBacklinkFooter"):]
        for part in ["preview = Array(found.prefix(3))", "Button(action: showAll)", "DocsBacklinkOwners.valid(",
                     "id.target.noteID == destination, id.target.blockID == page", "open(id.source)"]:
            self.assertIn(part, footer)
        self.assertLess(footer.index("guard valid"), footer.index("open(id.source)"))
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        button = text[text.index("private func backlinkFooter"):text.index("private func backlinkOwners")]
        self.assertIn(".id(TextBlockAddress(noteID: document.id, blockID: page))", button)
        self.assertLess(button.index("flushForNavigation?() == true"), button.index("openBlock?(address)"))

    def test_g01_backlinks_exclude_mounted_docs_and_recheck_before_jump(self):
        editor = Path("App/Sources/Editor")
        view = (editor / "TextBlockBacklinks.swift").read_text(encoding="utf-8")
        self.assertIn("active.filter { !mounted.contains($0.id) }", view)
        self.assertIn("guard let links = rows[card.id] else { failures += 1", view)
        self.assertLess(view.index("if current.mounted.contains(owner)"), view.index("store.loadDocument(id: owner)"))
        self.assertIn("!live().mounted.contains(owner)", view)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("rich: snap.rich,", text)
        self.assertIn("live: { backlinkOwners(page: page) }", text)

    def test_g01_swipe_tray_reuses_commands_and_never_commits_on_drag(self):
        source = Path("App/Sources/Editor/DocsFolderBrowser.swift").read_text(encoding="utf-8")
        self.assertEqual(source.count("rowCommands(note)"), 3)
        self.assertIn(".accessibilityActions", source)
        self.assertIn(".contextMenu", source)
        self.assertIn(".simultaneousGesture(DragGesture", source)
        swipe = source[source.index("private struct DocsFolderSwipe"):]
        self.assertIn("guard pull.horizontal == true", swipe)
        self.assertIn("pull.distance >= width / 2 ? key : nil", swipe)
        self.assertNotIn("pendingTrash", swipe)
        self.assertNotIn("change?(", swipe)

    def test_g01_sidebar_share_reviews_the_exact_owner_and_asset_root(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        methods = source[source.index("private func reviewFolderDoc"):source.index("private func changeFolderDoc")]
        for part in ["note.id == document.id { reviewDocsExport()", "DocsExportSource.folder(note",
                     "source.folderCard.map { store.assetDirectory(for: $0.id) } ?? assetDirectory",
                     "try source.validateFolderDelivery", "!folderMounts(bridge).contains(card.id)",
                     "source.matches(document, origin: insertionOrigin", "exportSource?.id == source.id"]:
            self.assertIn(part, methods)
        self.assertNotIn("UIActivityViewController", methods)
        self.assertNotIn("openRailDocument", methods)

    def test_g01_reviewed_folder_share_checks_full_doc_at_delivery(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "DocsExportSource.swift").read_text(encoding="utf-8")
        self.assertIn("guard note == committed else", source)
        self.assertIn("DocsCapture.snapshot(note)", source)
        sheet = (editor / "DocsExportSheet.swift").read_text(encoding="utf-8")
        backup = sheet[sheet.index("private func prepareBackup"):sheet.index("private func preparePreview")]
        self.assertLess(backup.index("try validateDelivery()"), backup.index("shareURL = url"))
        self.assertIn("removeItem", backup[backup.index("try validateDelivery()"):])
        deliver = sheet[sheet.index("private func deliver()"):sheet.index("// MARK: - Preview Pane")]
        self.assertLess(deliver.index("try validateDelivery()"), deliver.index("switch action"))

    def test_g01_current_doc_star_uses_flushed_live_owner_only(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        method = source[source.index("private func changeFolderDoc"):source.index("private func openRailDocument")]
        live = method[method.index("if note.id == document.id"):method.index("var mounted")]
        for part in ["case .favorite(let enabled)", "lease === bridge.lease", "textFlushBox.flushForNavigation?() == true",
                     "document.id == note.id", "document.isFavorite = enabled", "publish(document)", "refreshRailNotes()"]:
            self.assertIn(part, live)
        self.assertNotIn("loadDocument", live)
        self.assertNotIn("folderPublisher(", live)
        self.assertLess(live.index("flushForNavigation"), live.index("document.isFavorite = enabled"))
        self.assertLess(live.index("document.isFavorite = enabled"), live.index("publish(document)"))

    def test_g01_sidebar_trash_requires_confirmation_and_fresh_pane_ownership(self):
        editor = Path("App/Sources/Editor")
        browser = (editor / "DocsFolderBrowser.swift").read_text(encoding="utf-8")
        self.assertEqual(browser.count("change?(note, .trash)"), 1)
        self.assertIn('Button("Move to Trash", role: .destructive) { change?(note, .trash) }', browser)
        self.assertIn("pendingTrash = note", browser)
        self.assertIn("change?(note, .favorite(!note.isFavorite))", browser)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        method = text[text.index("private func changeFolderDoc"):text.index("private func openRailDocument")]
        for part in ["ownsActivePane", "!docViewMode.isReadOnly", "!railHasDraft", "bridge.session.active == nil",
                     "railFolders.byID[note.id] == note", "mounted.insert(editor.id)"]:
            self.assertIn(part, method)
        self.assertLess(method.index("try folderPublisher"), method.index("$0.forget(note.id)"))

    def test_g01_closed_doc_actions_publish_before_ui_and_index_updates(self):
        source = Path("App/Sources/Editor/DocsFolders.swift").read_text(encoding="utf-8")
        change = source[source.index("enum DocsFolderChange"):source.index("typealias DocsFolderPublisher")]
        for part in ["!mounted.contains(card.id)", "taskEditSnapshot", "firstIndex(of: expected)",
                     "NoteCardSummary(from: note) == expected", "manifest: catalog, expected: snapshot"]:
            self.assertIn(part, change)
        self.assertNotIn("try?", change)
        app = Path("App/VeritasApp.swift").read_text(encoding="utf-8")
        publish = app[app.index("private func publishFolderChange"):app.index("private func syncSummary")]
        self.assertLess(publish.index("try change.publish"), publish.index("manifest.summaries[index] = updated"))
        self.assertLess(publish.index("try change.publish"), publish.index("ocrIndexer.removeNoteIndex"))
        self.assertIn("backupManager.scheduleAutoSync", publish)

    def test_g01_quick_open_excludes_unregistered_pane_docs_from_disk_reads(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        self.assertLess(source.index("DocsQuickIndex.mounted(live(), panes: [primary, secondary]"),
                        source.index("excluding: Set(active.keys)"))
        index = (editor / "DocsQuickIndex.swift").read_text(encoding="utf-8")
        self.assertIn("mounted.contains(card.id) && result[card.id] == nil", index)
        self.assertIn("result[card.id] = Self(skipped: 1)", index)
        self.assertIn("!live.contains(card.id)", index)

    def test_g01_record_snippet_reuses_find_options(self):
        source = Path("App/Sources/Editor/DocsFindRecords.swift").read_text(encoding="utf-8")
        for part in ["options.ranges(in: text, query: query, limit: 1)", "DocsInspectorProjection.occurrenceSnippet(",
                     "for field in fields", "highlighted(hit.snippet)", "highlighted(hit.label)", "Self.snippet(record"]:
            self.assertIn(part, source)

    def test_g01_record_jump_requires_current_scoped_placement(self):
        editor = Path("App/Sources/Editor")
        source = (editor / "DocsFindRecords.swift").read_text(encoding="utf-8")
        self.assertIn("$0.link == link && $0.block == block", source)
        self.assertIn("(0...snapshot.rich.length).contains(offset)", source)
        text = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        start = text.index("openRecord: { block, destination in")
        tap = text[start:text.index("revealBlock(block", start)]
        self.assertIn("blockJump == nil, DocsFindRecords.accepts", tap)
        self.assertIn("snapshot: textFlushBox.snapshot?(), options: findOptions, page: openedPage", tap)

    def test_g01_collection_results_read_once_and_keep_valid_placements_in_order(self):
        source = Path("App/Sources/Editor/DocsFindRecords.swift").read_text(encoding="utf-8")
        self.assertLess(source.index("visited.insert(id).inserted"), source.index("store.collections.load(id: id)"))
        self.assertLess(source.index("placements.filter { $0.accepts(item) }"), source.index("item.records.enumerated()"))
        for guard in ["collection.deletedAt == nil", "collection.id == link.collectionID",
                      "$0.id == link.viewID", "request.placements.flatMap", "failures += placements.count - valid.count"]:
            self.assertIn(guard, source)

    def test_g01_stored_durations_cannot_trap_during_projection(self):
        app = Path("App/Sources/Editor")
        model = (app / "DocsInspectorModel.swift").read_text(encoding="utf-8")
        self.assertIn("guard durationSeconds >= 0", model)
        self.assertIn("Int(exactly: durationSeconds.rounded(.towardZero))", model)
        for source in [model, (app / "NoteEditorView.swift").read_text(encoding="utf-8")]:
            self.assertIn("track.displayWholeSeconds", source)
            self.assertNotIn("Int(track.durationSeconds)", source)

    def test_g01_find_labels_reuse_options_and_include_matching_asset_name(self):
        app = Path("App/Sources/Editor")
        model = (app / "DocsInspectorModel.swift").read_text(encoding="utf-8")
        section = model[model.index("static func highlighted("):model.index("struct FindResult")]
        self.assertIn("options.ranges(in: text, query: query, limit: 64)", section)
        self.assertIn("Range(match, in: text)", section)
        self.assertNotIn("textStorage", section)
        self.assertIn("let name = att.assetFilename", model)
        sidebar = (app / "DocsInspectorSidebar.swift").read_text(encoding="utf-8")
        self.assertIn("highlighted(hit.title", sidebar)
        self.assertIn("highlighted(hit.snippet)", sidebar)

    def test_g01_attachment_tap_uses_live_identity_and_distinct_inline_occurrences(self):
        app = Path("App/Sources/Editor")
        code = (app / "DocsInspectorModel.swift").read_text(encoding="utf-8")
        self.assertNotIn("key.hashValue", code)
        for token in ("range.location - snapshot.index.starts[row]", "fresh.url == item.url",
                      "fresh.objectID == item.objectID", "matches.count == 1"):
            self.assertIn(token, code)
        sidebar = (app / "DocsInspectorSidebar.swift").read_text(encoding="utf-8")
        method = sidebar[sidebar.index("private func activateAttachment"):sidebar.index("private func attachmentRow")]
        self.assertLess(method.index("resolveAttachment(displayed)"), method.index("openLink(url)"))

    def test_g01_source_jumps_require_same_board_and_fresh_match(self):
        app = Path("App/Sources/Editor")
        code = (app / "DocsFind.swift").read_text(encoding="utf-8")
        for token in ("content == old.content", "fresh.revision == shown.revision",
                      "fresh.payloadFilename == shown.payloadFilename", "contains(query, in: text)"):
            self.assertIn(token, code)
        editor = (app / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        jump = editor[editor.index("activateMatch: { id, requested"):editor.index("showTitle: {", editor.index("activateMatch: { id, requested"))]
        self.assertLess(jump.index("findOptions.acceptsSource"), jump.index("closeRail()"))

    def test_g01_workspace_views_consume_the_existing_checked_sheet_route(self):
        app = Path("App/Sources/Editor")
        code = (app / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        route = code[code.index("private func finishFolder()"):code.index("private func prepareTag(")]
        for token in ('railMemory.folderRow = "quick"', "case .all: presentFolder(.all)",
                      "case .starred: presentFolder(.starred)", "case .closed: presentFolder(.recentlyClosed)",
                      "case .newTab: presentFolder(.chooser)"):
            self.assertLess(route.index("origin == bridge.session.origin"), route.index(token))
        self.assertNotIn("perform(.create", route)
        picker = (app / "DocsFolderSheets.swift").read_text(encoding="utf-8")
        self.assertIn("case .starred: candidates = folders.favorites", picker)

    def test_g01_parent_tags_keep_exact_occurrence_routes(self):
        app = Path("App/Sources/Editor")
        index = (app / "DocsQuickIndex.swift").read_text(encoding="utf-8")
        branch = index[index.index("struct DocsTagBranch"):index.index("/// Derived solely from active Docs")]
        for token in ('parent + "/"', "location.key == parent || location.key.hasPrefix(prefix)", "hits.append(row)",
                      "if includeChildren", "prefix(depth + 1)"):
            self.assertIn(token, branch)
        self.assertNotIn("DocsTagLocation(", branch)
        quick = (app / "DocsQuickOpen.swift").read_text(encoding="utf-8")
        for token in ("DocsTagBranch(currentTag", "tagPath.append(branch.name)", "tagPath.removeLast()", "try choose(row.target)"):
            self.assertIn(token, quick)

    def test_g01_outline_rejects_stale_offset_and_closes_only_on_success(self):
        code = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        route = code[code.index("jumpToHeading: { item in"):code.index("jumpToBlock: { id, editTask in")]
        self.assertNotIn("scrollToCharLocation", route)
        self.assertLess(route.index("outlineTarget(item.id"), route.index("enterPage(target.id"))
        self.assertLess(route.index("blockJump?.address.blockID == target.id"), route.index("showOutlinePanel = false"))

    def test_g01_relocate_find_before_dismissing_sidebar(self):
        app = Path("App/Sources/Editor")
        editor = (app / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        jump = editor[editor.index("activateMatch: { id, requested"):editor.index("showTitle: {", editor.index("activateMatch: { id, requested"))]
        self.assertLess(jump.index("findOptions.relocated"), jump.index("closeRail()"))
        self.assertIn("highlightRange: highlight", jump)
        code = (app / "DocsFind.swift").read_text(encoding="utf-8")
        for token in ("previous.noteID == current.noteID", "utf16.elementsEqual", "after.location + offset",
                      "index: current.index, page: page).contains(result)"):
            self.assertIn(token, code)

    def test_f04_inbox_restore_preflights_conflicts_identities_and_content(self):
        code = Path("Packages/VeritasKit/Sources/DocumentModel/TaskInbox.swift").read_text(encoding="utf-8")
        restore = code[code.index("static func inspectRestore("):code.index("static func inspect(")]
        self.assertLess(restore.index("localOwners.isEmpty"), restore.index("try inspect("))
        self.assertIn("local.isEmpty || local == incoming", restore)
        self.assertLess(restore.index("== taskIDs"), restore.index("try CollectionRecordBody("))
        self.assertIn("throw Failure.invalidContents", restore)

    def test_f04_owner_resolution_is_independent_from_title_and_never_writes(self):
        code = Path("Packages/VeritasKit/Sources/DocumentModel/TaskInbox.swift").read_text(encoding="utf-8")
        for token in ("registrations.count <= 1", "candidates.count <= 1", "registration.libraryID == libraryID",
                      "!ordinaryIDs.contains", "owner.id == registration.ownerID", "owner.dailyDate == nil",
                      "TextTaskRow.checkedRows", "ids.count == rows.count", "throw Failure.missingOwner"):
            self.assertIn(token, code)
        for token in (".title", "UUID()", "saveDocument", "saveManifest", "UserDefaults", "FileManager"):
            self.assertNotIn(token, code)

    def test_s01_all_conditional_storage_dispositions_are_explicit(self):
        register = Path("progress/docs-storage-compatibility.md").read_text(encoding="utf-8")
        expected = {1, 9, 10, 15, 16, 17, 20, 21, 24, 32, 33, 37, 48, 54, 65, 66, 69, 71, 110, 130, 131,
                    132, 134, 136, 137, 140, 144, 146, 147, 150, 154, 156}
        ids = []
        for line in register.splitlines():
            cells = [s.strip() for s in line.split("|")]
            if len(cells) == 5 and cells[1].split(" · ")[0].isdigit():
                ids.append(int(cells[1].split(" · ")[0]))
                self.assertTrue(cells[2] and cells[3])
        self.assertEqual(set(ids), expected)
        self.assertEqual(len(ids), len(expected))

    def test_s01_task_compatibility_preserves_existing_owner_and_alert_checks(self):
        tests = Path("Packages/VeritasKit/Tests/VeritasKitTests/DocsStorageCompatibilityTests.swift").read_text(encoding="utf-8")
        for token in ("TextBlockReminder.pending(actual + actual", "store.taskEditSnapshot(for: [doc.id, doc.id])",
                      "card.deletedAt = Date()", "store.scheduleSaveDocument(other", "store.flushPendingSavesOrThrow()"):
            self.assertIn(token, tests)
        register = Path("progress/docs-storage-compatibility.md").read_text(encoding="utf-8")
        for identifier in (1, 9, 10, 15, 16, 17, 20, 21):
            self.assertIn(f"| {identifier} ·", register)

    def test_s01_collection_matrix_covers_both_transports_and_stale_drafts(self):
        code = Path("Packages/VeritasKit/Tests/VeritasKitTests/DocsStorageCompatibilityTests.swift").read_text(encoding="utf-8")
        for token in ("source.duplicate(", "source.trash(", "target.restore(", "target.restoreLegacyBackupFiles(",
                      "folder.restore(", ".staleRevision(original.id)", "currentSchemaVersion + 1",
                      "CocoaError(.fileWriteNoPermission)", "previous.restore(into: recovery"):
            self.assertIn(token, code)

    def test_s01_old_writer_and_recovery_evidence_is_registered(self):
        tests = Path("Packages/VeritasKit/Tests/VeritasKitTests/DocsStorageCompatibilityTests.swift").read_text(encoding="utf-8")
        for token in ("struct LegacyTask: Codable", "struct LegacyManifest: Codable", 'XCTAssertNil(fields["managedInbox"])',
                      "store.loadManifestOrBootstrap()", "temporaryDirectory", "XCTAssertEqual(try Data(contentsOf: url), original)"):
            self.assertIn(token, tests)
        register = Path("progress/docs-storage-compatibility.md").read_text(encoding="utf-8")
        for token in ("9d71ffe", "recoverManifestFromNotesLocked", "prepareSingleFileCloudBackup", "cleanUpUnusedAssets",
                      "Block new managed-owner writes"):
            self.assertIn(token, register)

    def test_f03_creation_keeps_clear_and_shares_task_date_rules(self):
        view = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        commit = view[view.index("private func addTask("):view.index("private func updateOwners(")]
        self.assertNotIn("payload.details.scheduled =", commit)
        for token in ("draft.day.date() != nil", "details: details.atStoragePrecision", "try Task.checkCancellation()"):
            self.assertIn(token, commit)
        sheet = view[view.index("private struct DocsCalendarTaskSheet"):]
        for token in ("TextBlockTask(scheduled: day.date())", "DocsTaskTiming.date(picked, for: field)",
                      "DocsTaskTiming.date(date, for: field)", "guard enabled else { value.wrappedValue = nil",
                      "No schedule.", ".disabled(saving)"):
            self.assertIn(token, sheet)

    def test_f03_daily_external_projection_uses_live_sources_and_never_edits_them(self):
        app = Path("App/Sources/Editor")
        code = (app / "DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        linked = code[code.index("struct DocsDailyLinkedTasks"):code.index("struct DocsDailyTasksCard")]
        for token in ("$0.id != owner", "cards.removeValue(forKey: card.id)", "DocsTaskScan.read(",
                      "DocsPlannedTask.ordered", "DocsPlannedTask.carried", "DocsPlannedTask.completed",
                      "guard !Task.isCancelled", "try reveal(item.row)"):
            self.assertIn(token, linked)
        for token in ("saveDocument", "editOwners", "TaskWorkspace.toggle"):
            self.assertNotIn(token, linked)
        editor = (app / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        call = editor[editor.index("DocsDailyLinkedTasks("):editor.index("private var titleField:")]
        for token in ("snapshots: { planningOwners }", "!bridge.lease.retired", "refreshRailNotes(preparingQuick: true)",
                      "try openPlannedTask(row)"):
            self.assertIn(token, call)

    def test_f03_calendar_drag_is_local_and_needs_explicit_confirmation(self):
        view = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        drag = view[view.index("private struct CalendarDrag"):view.index("private struct CalendarDrop")]
        self.assertIn(".visibility(.ownProcess)", drag)
        self.assertNotIn("title", drag)
        drop = view[view.index(".dropDestination(for: CalendarDrag"):view.index(".id(day)")]
        for token in ("items.count == 1", "item.generation == generation", "item.origin == selectedDay",
                      "!$0.completed", "dropped = CalendarDrop"):
            self.assertIn(token, drop)
        self.assertNotIn("updateOwners", drop)
        confirm = view[view.index("private func confirmDrop"):view.index("private func toggle(")]
        self.assertLess(confirm.index("proposal.drag.generation == generation"), confirm.index("try updateOwners"))
        self.assertLess(confirm.index("try updateOwners"), confirm.index("selectedDay = proposal.target"))

    def test_f03_date_picker_preserves_classic_and_uses_the_same_day_url(self):
        app = Path("App/Sources/Editor")
        picker = (app / "DocsInsertPicker.swift").read_text(encoding="utf-8")
        self.assertIn('Toggle("Include Time"', picker)
        self.assertIn("includeTime: timedDates && includeTime", picker)
        editor = (app / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("timedDates: !classicToolbars", editor)
        self.assertIn("DocsDayLink.command(date, includeTime: includeTime)", editor)
        self.assertIn("DocsDayLink.command(Date())", editor)

    def test_f03_source_jump_does_not_write_legacy_documents(self):
        code = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        jump = code[code.index("private func openTask("):code.index("private struct DailyThumbnail")]
        for token in ("card.deletedAt == nil", "card.dailyDate == row.dailyDate",
                      "try DocsTaskWorkspace.locate(row", "openTaskSource(doc, address)", "try browseTask(row)"):
            self.assertIn(token, jump)
        self.assertNotIn("saveDocument", jump)
        self.assertNotIn("updateOwners", jump)

    def test_f03_day_thumbnail_has_bounded_decoding_and_no_second_note_load(self):
        app = Path("App/Sources/Editor")
        code = (app / "DocsCalendarView.swift").read_text(encoding="utf-8")
        thumb = code[code.index("private struct DailyThumbnail"):code.index("private struct CalendarReviewSheet")]
        for token in ("Task.detached", "kCGImageSourceThumbnailMaxPixelSize: 192", "!Task.isCancelled", "DocsPageLayout.crop"):
            self.assertIn(token, thumb)
        for token in ("loadDocument", "UIImage(contentsOfFile", "saveDocument"):
            self.assertNotIn(token, thumb)
        plan = (app / "DocsPlanning.swift").read_text(encoding="utf-8")
        self.assertIn("remindersOnly || includeTitles ? nil : DocsDailyPreview", plan)

    def test_f03_calendar_restores_only_its_source_pane_and_does_not_recreate_notes(self):
        app = Path("App/Sources/Editor")
        code = (app / "DocsCalendarView.swift").read_text(encoding="utf-8")
        self.assertIn("live: planningOwners, pane: railBridge?.role", (app / "TextDocumentEditorView.swift").read_text(encoding="utf-8"))
        for token in ("case nil: return $homeReturn", "case .primary: return $primaryReturn",
                      "case .secondary: return $secondaryReturn", "proxy.scrollTo(day", ".id(day)"):
            self.assertIn(token, code)
        restore = code[code.index("private func restoreDay"):code.index("private var calendarList")]
        self.assertLess(restore.index("returnDay.wrappedValue = Data()"), restore.index("selectedDay = day"))
        for token in ("store.", "request =", "DailyNoteWorkflow"):
            self.assertNotIn(token, restore)
        jump = code[code.index("private func openTask("):code.index("private struct CalendarReviewSheet")]
        self.assertLess(jump.index("openTaskSource(doc, address)"), jump.index("rememberAndDismiss()"))

    def test_f03_day_reschedule_changes_only_validated_schedule_metadata(self):
        app = Path("App/Sources/Editor")
        code = (app / "DocsPlanning.swift").read_text(encoding="utf-8")
        body = code[code.index("static func reschedule("):code.index("static func retime(")]
        self.assertLess(body.index("rows.allSatisfy"), body.index("details.scheduled = date"))
        for token in ("details.due =", "details.reminder =", "TextBlockRTF.saving", "saveDocument("):
            self.assertNotIn(token, body)
        view = (app / "DocsCalendarView.swift").read_text(encoding="utf-8")
        self.assertIn("rescheduling && target?.date() == nil", view)
        self.assertIn("DocsTaskWorkspace.reschedule(tasks, to: target", view)

    def test_f03_calendar_group_changes_freeze_date_and_apply_one_transaction(self):
        code = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        for token in ("canEditTasks && showTasks && !isLoadingTasks && scan.failed == 0",
                      "DocsPlannedTask.ordered(on: day, rows: scan.rows)", "review?.id == session.id",
                      "DocsPlannedTask.on(session.day, rows: rows)", "valid.count == rows.count",
                      "tasks.filter { selection.contains($0.id) }", "TextTaskDraft.setting(true, rows: tasks"):
            self.assertIn(token, code)
        sheet = code[code.index(".sheet(item: $review)"):code.index(".sheet(item: $editing)")]
        self.assertEqual(sheet.count("try updateOwners("), 1)
        self.assertLess(sheet.index("try updateOwners("), sheet.index("review = nil"))

    def test_f03_task_editor_is_local_to_calendar_and_rechecks_source(self):
        view = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        form = view[view.index(".sheet(item: $editing)"):view.index(".sheet(item: $composing)")]
        for token in ("DocsTaskDetailsSheet", "try updateOwners([session.row.noteID])", ".interactiveDismissDisabled()"):
            self.assertIn(token, form)
        self.assertLess(form.index("try session.applying"), form.index("editing = nil"))
        for token in ("guard canEditTasks else { openTask(row)", "Button { editHere(item.row) }",
                      "Button { openTask(item.row) }", "editing = try DocsTaskSession(row: row"):
            self.assertIn(token, view)

    def test_f03_home_calendar_toggle_is_separate_from_source_navigation(self):
        code = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        row = code[code.index("private var canEditTasks"):code.index("private func reload()")]
        for token in ("editOwners != nil && browseTask == nil && live.isEmpty", "if canEditTasks",
                      "Button { toggle(item.row) }", "Button { openTask(item.row) }", "DocsTaskWorkspace.toggle",
                      "try updateOwners([row.noteID])", "taskFailure = error.localizedDescription"):
            self.assertIn(token, row)
        self.assertNotIn("dismiss()", row)

    def test_f03_task_timing_popover_targets_one_calendar_instance(self):
        app = Path("App/Sources")
        view = (app / "Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        for token in ("CalendarTaskDateButton(row: item.row)", ".popover(isPresented: $presenting)",
                      "DocsTaskTimingPicker(details: row.details", "try updateOwners([item.row.noteID])",
                      "DocsTaskWorkspace.retime(item.row", "openTask(item.row)"):
            self.assertIn(token, view)
        self.assertIn("DocsTaskWorkspace.retime(row", (app / "Library/TextTaskList.swift").read_text(encoding="utf-8"))

    def test_f03_calendar_existing_owners_use_checked_publication(self):
        app = Path("App/Sources")
        view = (app / "Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        body = view[view.index("private func addTask("):view.index("private func openTask(")]
        self.assertNotIn("store.saveDocument", body)
        self.assertLess(body.index("try capture("), body.index("try updateOwners("))
        self.assertLess(body.index("try editOwners(ids, apply)"), body.index("scan.entries[id] = nil"))
        for token in ("note.dailyDate == expectedDay", "browseTask == nil, live.isEmpty", "Task saved. Could not open"):
            self.assertIn(token, body)
        library = (app / "Library/LibraryRootView.swift").read_text(encoding="utf-8")
        for token in ("editOwners: editCalendarSources", "guard showCalendar, activeDocument == nil",
                      "try publishTaskSources(owners, creating: nil", "guard showTasks, activeDocument == nil"):
            self.assertIn(token, library)

    def test_f03_earlier_tasks_are_read_only_and_unique_to_today(self):
        code = Path("App/Sources/Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        method = code[code.index("static func carried("):code.index("/// Owner Test 25")]
        for token in ("guard day == TextNoteDay(now", "filter: .rollover", "Set(on(day", "seen.insert(row.id)"):
            self.assertIn(token, method)
        self.assertNotIn("scheduled =", method)
        self.assertIn("DocsPlannedTask.carried(to: selectedDay", Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8"))

    def test_f03_calendar_visibility_is_presentation_only(self):
        code = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        menu = code[code.index("private var displayMenu"):code.index("var body: some View")]
        for token in ("$showTasks", "$showNotes", "$showFinished", "$weekStart", "System Default"):
            self.assertIn(token, menu)
        for token in ("request =", "store.", "selectedDay =", "openDaily("):
            self.assertNotIn(token, menu)
        for token in ("calendar: weekCalendar", r".environment(\.calendar, weekCalendar)", "showNotes ? notes",
                      "showTasks ? tasks", "if showFinished { completedWork }", "dayMenu(day, notes: notes)"):
            self.assertIn(token, code)

    def test_f03_day_menu_freezes_target_before_lookup(self):
        code = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        for token in ("request = .open(card.id, day)", "startTask(for: day)", "let currentMatches = index.entries[day]",
                      "request = .create(day, template:", "case .create(let day, let key)", "guard selectedDay == day, writable"):
            self.assertIn(token, code)
        menu = code[code.index("private func dayMenu("):code.index("private func startTask(")]
        self.assertIn("if writable", menu)
        self.assertIn('Button("Create Blank Daily Note"', menu)
        self.assertNotIn("DailyNoteWorkflow.make(", menu)
        action = code[code.index("case .create(let day, let key)"):code.index("private func addTask(")]
        self.assertLess(action.index("DocsDailyPlan.choice"), action.index("DocsDailyPlan.template"))
        self.assertEqual(action.count("DocsDailyPlan.choice"), 2)

    def test_f03_calendar_cards_browse_without_creating(self):
        source = Path("App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        cards = source[source.index("private var dayCards"):source.index("private func selectedContent")]
        for token in ("DocsCalendarWeek(containing: selectedDay", "ForEach(week.days", "selectedDay = day",
                      "week.pending[day]", "daily[day]", "typeSize.isAccessibilitySize", "widthClass == .compact"):
            self.assertIn(token, cards)
        for forbidden in ("store.save", "DailyNoteWorkflow.make", "request = .create", "DocsDailyPlan.template"):
            self.assertNotIn(forbidden, cards)
        for token in ('Button("Create Daily Note"', 'Button("Add Task for ', "plannedTaskButton(item)", "completedWork"):
            self.assertIn(token, source)

    def test_f03_week_uses_civil_calendar_and_schedule_only_completion(self):
        code = Path("App/Sources/Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        week = code[code.index("struct DocsCalendarWeek"):code.index("struct DocsTaskSession")]
        for token in ("calendar.dateInterval(of: .weekOfYear", "cursor.adding(days: 1, zone: zone)",
                      "seen.insert(row.id)", "completed[scheduled", "row.dailyDate, scheduled, due, reminder"):
            self.assertIn(token, week)
        self.assertNotIn("86400", week)

    def test_f02_add_task_key_preserves_editor_entry_and_caret_commands(self):
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        for token in ('keyboardShortcut("t", modifiers: [.control, .command])', "guard canCompose",
                      "!loading && !selecting", "editing == nil && moving == nil && timingID == nil"):
            self.assertIn(token, view)
        editor = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn('input: "e", modifierFlags: [.command, .shift]', editor)
        self.assertIn("case .task: presentBlocks(task: true)", editor)

    def test_f02_inline_badges_have_adaptive_fallbacks_and_distinct_dates(self):
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        label = view[view.index("private func taskLabel"):view.index("private func regularRow")]
        for token in ("ViewThatFits(in: .horizontal)", "VStack(alignment: .leading", 'name: "Scheduled"',
                      '"Overdue" : "Deadline"', 'name: "Reminder"', '.accessibilityLabel(DocsStrings.label(name) + ", " + text)'):
            self.assertIn(token, label)

    def test_f02_rich_titles_are_optional_and_never_replace_source_identity(self):
        app = Path("App/Sources")
        planning = (app / "Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        for token in ("guard title == row.title", "marker.completed == row.completed", "includeTitles: Bool = false", "String(result.characters) == row.title"):
            self.assertIn(token, planning)
        self.assertIn("titles[row.id] ?? AttributedString(row.title)", (app / "Library/TextTaskList.swift").read_text(encoding="utf-8"))

    def test_f02_explicit_new_move_requires_absent_destination(self):
        store = Path("Packages/VeritasKit/Sources/DocumentModel/VeritasLibraryStore.swift").read_text(encoding="utf-8")
        self.assertIn('owners[id] == nil, try noteRevision(id) == "absent"', store)
        self.assertIn("ids.count == 2, ids.last == creating", store)
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        self.assertIn("try update([row.noteID, target.id], creating: target)", view)

    def test_f02_task_transfer_stages_both_owners(self):
        app = Path("App/Sources")
        model = (app / "Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        view = (app / "Library/TextTaskList.swift").read_text(encoding="utf-8")
        for token in ("row.noteID != destination.id", "DocsTaskMutation.extractBlock", "richContent: rich, moving: block", "moved.details == row.details"):
            self.assertIn(token, model)
        self.assertIn("try update([row.noteID, target.id])", view)
        self.assertIn("Existing links to its old location", view)

    def test_f02_duplicate_uses_existing_block_plan(self):
        app = Path("App/Sources")
        model = (app / "Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        for item in ("selected: [address.blockID], action: .duplicate", "copy.pageID == row.pageID", "copy.details == TextBlockTask()"):
            self.assertIn(item, model)
        self.assertIn("try DocsTaskWorkspace.duplicate", (app / "Library/TextTaskList.swift").read_text(encoding="utf-8"))

    def test_f02_bulk_selection_cannot_include_hidden_or_wrong_state_tasks(self):
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        for token in ("!collapsed.contains($0.noteID)", "selection.formIntersection(ids)",
                      "let picked = visible.filter", "picked.filter { !$0.completed }", r"picked.filter(\.completed)",
                      "setCompletion(true, for: open)", "setCompletion(false, for: done)", "selectRows(group.rows)",
                      "try update(Array(byOwner.keys))", "try TextTaskDraft.setting(completed"):
            self.assertIn(token, view)

    def test_f02_batch_validates_before_marker_edits_and_encodes_once(self):
        code = Path("App/Sources/Editor/TextTaskEditor.swift").read_text(encoding="utf-8")
        batch = code[code.index("static func setting("):code.index("struct TextTaskSheet")]
        self.assertLess(batch.index("rows.allSatisfy"), batch.index("replaceMarker(in: rich"))
        self.assertIn("$0.ordinal > $1.ordinal", batch)
        self.assertEqual(batch.count("TextBlockRTF.saving("), 1)

    def test_f02_pin_limit_and_owner_only_presentation(self):
        app = Path("App/Sources")
        self.assertIn("static let limit = 20", (app / "Editor/DocsPlanning.swift").read_text(encoding="utf-8"))
        view = (app / "Library/TextTaskList.swift").read_text(encoding="utf-8")
        self.assertIn('@SceneStorage("veritas.docs.tasks.pinnedSources")', view)
        self.assertIn("includeEmptyFrom: query.isEmpty", view)
        self.assertIn("ForEach(pins.ids", view)

    def test_f02_composer_requires_explicit_source_and_keeps_selection(self):
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        self.assertIn("destinations = result.destinations", view)
        self.assertIn("destinations: destinations, owner: $adding", view)
        form = Path("App/Sources/Editor/DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        self.assertIn('prompt: "Document or daily date"', form)
        self.assertIn("createAndOpen != nil && owner == nil", form)

    def test_f02_independent_task_date_popover(self):
        source = Path("App/Sources/Editor/DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        for token in ('"Tomorrow"', '"Next Week"', '"In 10 min"', "DocsTaskTiming.assigning", "save(nil)", ".datePickerStyle(.graphical)"):
            self.assertIn(token, source)
        self.assertIn("DocsTaskTimingPicker(details: row.details)", Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8"))

    def test_f02_group_plus_and_commit_before_open(self):
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        for token in ("adding = group", "source.dailyDate == group.day", "update([group.id])",
                      "$0.blockID == result.blockID", "onDismiss: finishAdding", "adding == nil"):
            self.assertIn(token, view)
        composer = Path("App/Sources/Editor/DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        self.assertIn('Button("Create & Open")', composer)

    def test_f02_local_details_keep_draft_until_write_and_wait_for_notifications(self):
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        self.assertIn("Button { editHere(row) }", view)
        self.assertIn("editing == nil, !showingAlerts", view)
        self.assertIn("Edit in Document", view)
        form = view[view.index(".sheet(item: $editing"):view.index(".sheet(isPresented: $showingAlerts")]
        self.assertLess(form.index("try session.applying"), form.index("editing = nil"))
        self.assertIn(".interactiveDismissDisabled()", form)

    def test_f02_checkbox_stays_in_list_and_updates_indexes_after_commit(self):
        app = Path("App/Sources/Library")
        view = (app / "TextTaskList.swift").read_text(encoding="utf-8")
        for token in ("Button { toggle(row) }", "DocsTaskWorkspace.toggle", "follow(row, edit: false)", "follow(row, edit: true)"):
            self.assertIn(token, view)
        library = (app / "LibraryRootView.swift").read_text(encoding="utf-8")
        block = library[library.index("private func editTaskSources"):library.index("private func openDailyNote")]
        for token in ("activeDocument == nil", "ocrIndexer.indexEntireDocument(note)", "TextTaskAlerts.shared.changed(note)", "backupManager.scheduleAutoSync"):
            self.assertIn(token, block)

    def test_f02_task_snapshot_does_not_bootstrap_or_flush_other_notes(self):
        store = Path("Packages/VeritasKit/Sources/DocumentModel/VeritasLibraryStore.swift").read_text(encoding="utf-8")
        body = store[store.index("public func taskEditSnapshot"):store.index("public func observeRestoreTarget")]
        for check in ("!isRecordDraft", "pendingManifest == nil", "pendingDocSaves", "cards.count == 1", "card.isTextDocument"):
            self.assertIn(check, body)
        self.assertNotIn("loadManifestOrBootstrap", body)
        self.assertNotIn("flushPendingSaves", body)
        planning = Path("App/Sources/Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        self.assertIn("publishRestoredNotes(owners, manifest: catalog, expected: baseline)", planning)

    def test_f02_filter_strip_preserves_alternate_scopes(self):
        view = Path("App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        for token in ('scope(.scheduledToday, "Today"', "scope(.upcoming", "scope(.all,", "scope(.completed",
                      "Any date today", "TextTaskRow.Filter.allCases", "TextTaskRow.Order.allCases",
                      "accessibilityReduceMotion", "TaskAlertControls(store:", "View Completed Tasks"):
            self.assertIn(token, view)

    def test_f02_source_groups_are_optional_and_id_based(self):
        app = Path("App/Sources")
        self.assertIn(r"Dictionary(grouping: matches, by: \.noteID)", (app / "Editor/DocsPlanning.swift").read_text(encoding="utf-8"))
        view = (app / "Library/TextTaskList.swift").read_text(encoding="utf-8")
        for token in ("order == .note", "collapsed.contains(group.id)", "row.ancestorTitles", "row.origin"):
            self.assertIn(token, view)

    def test_f01_sidebar_and_library_share_checklist_grammar(self):
        for source in ("App/Sources/Editor/DocsInspectorModel.swift",
                       "Packages/VeritasKit/Sources/DocumentModel/TextBlockTask.swift",
                       "Packages/VeritasKit/Sources/DocumentModel/TextBlocks.swift"):
            self.assertIn("TextBlockTask.checklist(", Path(source).read_text(encoding="utf-8"))

    def test_f01_legacy_toggle_replaces_only_marker(self):
        app = Path("App/Sources/Editor")
        code = (app / "DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        toggle = code[code.index("static func toggleTaskCompletion"):code.index("static func appendTask")]
        self.assertIn("TextTaskDraft(rowSnap, recognizeLegacy: true)", toggle)
        self.assertNotIn("draft.editedTitle", toggle)
        self.assertIn("length: prefix.utf16.count", (app / "TextTaskEditor.swift").read_text(encoding="utf-8"))

    def test_f01_no_second_alert_read_on_list_refresh(self):
        app = Path("App/Sources/Library")
        view = (app / "TextTaskList.swift").read_text(encoding="utf-8")
        self.assertNotIn("TextTaskAlerts.shared.refresh(", view)
        self.assertIn("alerts.accept(result, ticket: ticket", view)
        alerts = (app / "TextTaskAlerts.swift").read_text(encoding="utf-8")
        self.assertIn("ticket == revision, scan == nil", alerts)
        self.assertIn("guard ids == activeIDs", alerts)
        self.assertIn("remindersOnly: true", alerts)

    def test_f01_same_nested_task_origin_and_validation(self):
        app = Path("App/Sources")
        for rel in ("Editor/DocsCalendarView.swift", "Library/TextTaskList.swift"):
            self.assertIn("row.origin", (app / rel).read_text(encoding="utf-8"))
        self.assertIn("try TextTaskRow.checkedRows", (app / "Editor/DocsPlanning.swift").read_text(encoding="utf-8"))

    def test_f01_library_task_scan_and_draft_isolation(self):
        app = Path("App/Sources")
        for source in ("Editor/DocsCalendarView.swift", "Library/TextTaskList.swift"):
            self.assertIn("DocsTaskScan.read(summaries, store: store", (app / source).read_text(encoding="utf-8"))
        for source in ("Editor/DocsPlanning.swift", "Library/TextTaskAlerts.swift"):
            self.assertIn("!store.isRecordDraft", (app / source).read_text(encoding="utf-8"))

    def test_e04_search_count_never_replaces_saved_summary(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        cards = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        table = (editor / "DocsCollectionTable.swift").read_text(encoding="utf-8")
        self.assertEqual(cards.count("projection.searchCount(uiState.searchQuery)"), 4)
        self.assertIn("result: projection.result.summaries[field.id]", table)
        self.assertIn("This calculation includes all records", table)
        self.assertIn("This calculation uses the saved filters", table)

    def test_e04_field_route_distinguishes_missing_ids_from_new_fields(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        fields = (editor / "DocsRecordFields.swift").read_text(encoding="utf-8")
        card = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        self.assertEqual(card.count("DocsFieldRouteEditor("), 3)
        self.assertIn("fieldID != nil && field == nil", fields)
        self.assertIn("item.id == sourceOwner, item.revision == sourceRevision", fields)
        self.assertIn("if case .changeField(let next) = edit, next == original", fields)
        self.assertIn("interactiveDismissDisabled(busy || field != original)", fields)
        self.assertIn("External links stay one-way.", fields)

    def test_e04_field_handoff_resolves_unsaved_collection_name(self):
        menu = (Path(__file__).parent.parent / "App/Sources/Editor/DocsCollectionMenus.swift").read_text(encoding="utf-8")
        configure = menu.split("struct DocsConfigureCollectionSheet: View")[1].split("struct DocsPlacementStylePopover")[0]
        self.assertIn("requestField(field)", configure)
        self.assertIn("requestField(nil)", configure)
        self.assertIn("item.id == originalOwner, item.revision == originalRevision", configure)
        self.assertIn('Button("Discard Name Change", role: .destructive)', configure)
        self.assertIn("try await onCommit(.rename(trimmed))\n                if thenEdit { continueToField()", configure)

    def test_e04_outside_view_settings_dismissal_uses_checked_save(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        menu = (editor / "DocsCollectionMenus.swift").read_text(encoding="utf-8")
        self.assertEqual(menu.count("DocsDraftDismissal(dirty: busy || draft.view !="), 4)
        self.assertEqual(menu.count("guard !busy, failure == nil else { return }"), 4)
        self.assertEqual(menu.count('Button(DocsStrings.label("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)'), 6)
        self.assertEqual(menu.count("try draft.preparedOptions(in: item, source:"), 4)
        self.assertIn("ask?()", (editor / "DocsDraftDismissal.swift").read_text(encoding="utf-8"))

    def test_e04_expanded_collection_preserves_reading_mode(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        card = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        expanded = card.split("struct DocsCollectionExpanded: View")[1].split("struct DocsCollectionTool:")[0]
        self.assertNotIn("readOnly: false", expanded)
        self.assertEqual(expanded.count("readOnly: readOnly"), 4)
        self.assertIn("guard !readOnly else { throw CollectionPlacementError.stale }", expanded)
        self.assertIn("guard !readOnly, !working, id != link.viewID", expanded)
        self.assertIn('accessibilityLabel("Search Collection")', expanded)
        self.assertIn('accessibilityLabel("Return to document")', expanded)
        board = (editor / "DocsCollectionBoard.swift").read_text(encoding="utf-8")
        self.assertIn("projection.hiddenLaneCount > 0 && !readOnly", board)
        self.assertEqual(board.count("action: onOpenGroupSettings).disabled(readOnly)"), 2)

    def test_e04_settings_anchor_without_converting_destructive_workflows(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        menus = (editor / "DocsCollectionMenus.swift").read_text(encoding="utf-8")
        card = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        self.assertIn("case .layout, .filter, .sort, .group: return true", menus)
        self.assertEqual(card.count(".popover(item: $options)"), 3)
        self.assertEqual(card.count(".sheet(item: $popover"), 2)
        self.assertEqual(card.count("onOpenGroupSettings: { options = .group }"), 2)

    def test_e04_kanban_prompt_keeps_the_layout_draft_and_cancel_path(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        menu = (editor / "DocsCollectionMenus.swift").read_text(encoding="utf-8")
        self.assertIn("DocsSwitchToKanbanPopover(item: item, view: draft.view", menu)
        self.assertIn("onCancel: { choosingKanban = false }", menu)
        self.assertIn("candidate.preparedOptions(in: item, source: initialView)", menu)
        self.assertIn("if addField { openChoiceEditor() } else { dismiss() }", menu)
        self.assertNotIn("pendingPopover = .switchToKanban", (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8"))

    def test_e04_settings_keep_original_owner_and_revision(self):
        menus = (Path(__file__).parent.parent / "App/Sources/Editor/DocsCollectionMenus.swift").read_text(encoding="utf-8")
        self.assertEqual(menus.count("try draft.preparedOptions(in: item, source:"), 4)
        self.assertIn("item.id == sourceCollectionID, revision == item.revision", menus)
        self.assertIn("source.id == view.id, item.views.contains(source)", menus)
        self.assertIn("guard view != source else { return nil }", menus)

    def test_e03_both_record_audio_commands_consume_request_before_capture(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        body = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        page = (editor / "DocsRecordPage.swift").read_text(encoding="utf-8")
        self.assertEqual(body.count("let token = session.beginCaptureRequest()"), 2)
        self.assertEqual(body.count("session.takeCaptureRequest(token)"), 2)
        self.assertIn("recordSession?.cancelCaptureRequest()\n        recordSession?.flush = nil", body)
        self.assertIn("func finishAudio() throws {\n        cancelCaptureRequest()", page)
        self.assertIn("session?.cancelCaptureRequest()\n        exiting = nil", page)

    def test_e03_record_open_failure_has_retry_and_no_mutating_header(self):
        page = (Path(__file__).parent.parent / "App/Sources/Editor/DocsRecordPage.swift").read_text(encoding="utf-8")
        recovery = page.split("else if failedOpen == draft.record.id {")[1].split('ProgressView("Opening record')[0]
        self.assertIn('Button("Retry", action: openBody)', recovery)
        self.assertIn("request(.cancel)", recovery)
        self.assertNotIn("finish(", recovery)
        self.assertNotIn("header", recovery)
        self.assertIn("failedOpen = draft.record.id", page)

    def test_e03_record_navigation_respects_inner_drafts(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        body = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        page = (editor / "DocsRecordPage.swift").read_text(encoding="utf-8")
        self.assertIn("session.hasEditorDraft = railHasDraft", body)
        self.assertIn("recordSession?.hasEditorDraft = pending", body)
        self.assertIn("!session.hasEditorDraft, delete || session.prepareToLeave()", page)
        self.assertIn("if let session, !session.prepareToLeave()", page)

    def test_e03_nested_draft_cannot_replace_pending_or_inflight_library_sync(self):
        sources = Path(__file__).parent.parent / "App/Sources"
        page = (sources / "Editor/DocsRecordPage.swift").read_text(encoding="utf-8")
        self.assertIn("VeritasLibraryStore(recordDraftDirectory: root)", page)
        backup = (sources / "BackupManager/FilesFolderBackupManager.swift").read_text(encoding="utf-8")
        scheduled = backup.split("public func scheduleAutoSync(", 1)[1]
        sync = backup.split("public func backupLibrary(", 1)[1]
        guard = "guard !store.isRecordDraft else { return }"
        self.assertLess(scheduled.index(guard), scheduled.index("pendingAutoSyncWorkItem?.cancel()"))
        self.assertLess(sync.index(guard), sync.index("resolveBookmarkedURL()"))
        self.assertLess(sync.index(guard), sync.index("pendingResyncStore = store"))
        card = (sources / "Editor/DocsCollectionCard.swift").read_text(encoding="utf-8")
        self.assertIn("backup.scheduleAutoSync(store: store)", card.split("struct DocsCollectionTool: View")[1])

    def test_e03_return_resolves_saved_occurrence_or_reports_hidden_record(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        card = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        self.assertIn("origin.destination(for: row.id, in: projection)", card)
        self.assertIn("Saved outside the visible rows", card)
        self.assertIn("saved(row.id, nil, destination)", card)
        parent = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("if let origin = lastRecord?.origin, address == nil", parent)
        self.assertIn("origin.placementID == target.link.id, origin.viewID == target.link.viewID", parent)

    def test_e03_visible_order_owns_record_navigation(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        card = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        self.assertEqual(card.count("rowOrder: uiState.rowOrder"), 2)
        self.assertIn("origin.navigationSnapshot(in: projection)", card)
        self.assertIn("origin.placementID == link.id, origin.viewID == view.id", card)
        state = (editor / "DocsCollectionInlineStore.swift").read_text(encoding="utf-8")
        self.assertIn("board ? projection.visibleGroups : projection.result.groups", state)
        self.assertIn("seen.insert($0.id).inserted", state)

    def test_e03_title_focus_is_once_per_new_mounted_record(self):
        page = (Path(__file__).parent.parent / "App/Sources/Editor/DocsRecordPage.swift").read_text(encoding="utf-8")
        title = page.split('TextField("Page Title"', 1)[1].split(".contextMenu", 1)[0]
        self.assertIn(".onAppear", title)
        self.assertIn("draft.page.isNew, session?.initial.id == draft.record.id", title)
        self.assertLess(title.index("focusedNewRecord = draft.record.id"), title.index("focus = .title"))
        self.assertEqual(page.count("focus = .title"), 1)

    def test_e02_board_applies_density_after_ignoring_empty_fields(self):
        board = (Path(__file__).parent.parent / "App/Sources/Editor/DocsCollectionBoard.swift").read_text(encoding="utf-8")
        self.assertIn("DocsCardFields(projection.result.fields, record: record, limit: limitFieldSpace ? 2 : nil)", board)
        self.assertNotIn("secondaryFields.prefix", board)
        self.assertIn("fields.hiddenCount", board)
        self.assertIn("choices.count - 2", board)
        self.assertIn("typeSize.isAccessibilitySize", board)
        self.assertIn("accessibilityValue(fields.accessibilitySummary(record: record))", board)
        gallery = (Path(__file__).parent.parent / "App/Sources/Editor/DocsCollectionGallery.swift").read_text(encoding="utf-8")
        summary = gallery.split("func accessibilitySummary(record:", 1)[1].split("return parts.joined", 1)[0]
        self.assertIn("shown.compactMap", summary)
        self.assertIn("field.display(record.values[field.id])", summary)
        self.assertIn("if hiddenCount > 0", summary)

    def test_e02_same_lane_card_position_never_dispatches_status_edit(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        board = (editor / "DocsCollectionBoard.swift").read_text(encoding="utf-8")
        position = board.split("case .position:")[1].split("case .lane:")[0]
        self.assertIn("rowOrder.move", position)
        self.assertNotIn("requestMove", position)
        self.assertIn("payload.session == session", board)
        self.assertIn("source.column != choiceID else { return false }", board)
        self.assertIn("Remove sorting to position cards", board)
        self.assertEqual(board.count("cardPositions(group, rows: rows, index: rowIndex)"), 2)

    def test_e02_board_disables_lifts_in_read_only_and_guide_keeps_lane_height(self):
        src = (Path(__file__).parent.parent / "App/Sources/Editor/DocsCollectionBoard.swift").read_text(encoding="utf-8")
        self.assertIn("DocsBoardLift(enabled: !readOnly", src)
        self.assertIn("if active && !readOnly", src)
        self.assertIn(".overlay(alignment: .bottom)", src)
        self.assertIn("if enabled {\n            content.draggable(payload", src)
        self.assertIn("var session: UUID? = nil", src)
        self.assertIn(".buttonStyle(DocsRecordCardStyle())", src)

    def test_e02_table_lift_is_private_and_drop_only(self):
        import plistlib
        app = Path(__file__).parent.parent / "App"
        table = (app / "Sources/Editor/DocsCollectionTable.swift").read_text(encoding="utf-8")
        self.assertIn("!readOnly && projection.view.configuration.sorts.isEmpty && rows.count > 1", table)
        self.assertIn("from < to ? .bottom : .top", table)
        self.assertIn("items.count == 1, let source = items.first, identity.accepts(source)", table)
        self.assertIn(".visibility(.ownProcess)", table)
        types = plistlib.loads((app / "Info.plist").read_bytes())["UTExportedTypeDeclarations"]
        self.assertEqual(sum(t["UTTypeIdentifier"] == "com.veritas.notes.collection-row" for t in types), 1)

    def test_e02_positioned_row_uses_visible_field_projection(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        table = (editor / "DocsCollectionTable.swift").read_text(encoding="utf-8")
        self.assertIn("private var visibleFields: [CollectionField] { projection.result.fields }", table)
        self.assertIn("let fields = visibleFields", table)
        positioned = table.split("private func positionedRow(", 1)[1].split("private func positionActions(", 1)[0]
        self.assertNotIn("fields: [CollectionField]", positioned.split("-> some View {", 1)[0])
        self.assertIn("dataRow(row, displayNumber: localIndex + 1, fields: visibleFields, extra: extra, groupID: group.id)", positioned)
        self.assertIn("headerRow(fields, extra: extraPerCol)", table)
        self.assertIn("footerRow(fields, extra: extraPerCol)", table)

    def test_e02_placement_scoped_row_actions_suspend_under_sort(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        store = (editor / "DocsCollectionInlineStore.swift").read_text(encoding="utf-8")
        self.assertIn("Scope(projection, group: group.id)", store)
        self.assertIn("projection.view.configuration.sorts.isEmpty, id != target", store)
        table = (editor / "DocsCollectionTable.swift").read_text(encoding="utf-8")
        self.assertIn("Remove sorting to move rows", table)
        self.assertEqual(table.count("positionActions(row, group:"), 2)

    def test_e02_transient_widths_cover_both_presentations_and_all_three_bands(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        table = (editor / "DocsCollectionTable.swift").read_text(encoding="utf-8")
        self.assertEqual(table.count("displayWidth(field, index, extra)"), 3)
        self.assertIn(".updating($resizing)", table)
        self.assertIn(".accessibilityAdjustableAction", table)
        card = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        self.assertEqual(card.count("tableWidths: $uiState.tableWidths"), 2)

    def test_e02_field_menu_retains_revision_and_filter_identity(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        table = (editor / "DocsCollectionTable.swift").read_text(encoding="utf-8")
        self.assertIn("initialField: source.field", table)
        self.assertIn("try await commitEdit(.changeView(next), source.item.revision)", table)
        self.assertIn("draft.setGroupingField(", table)
        self.assertIn("draft.view.configuration.validate(fields: item.fields)", table)
        self.assertIn("CollectionFilterDraft(field: $0)", (editor / "DocsCollectionMenus.swift").read_text(encoding="utf-8"))

    def test_e02_table_cells_save_independently_from_record_navigation(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        table = (editor / "DocsCollectionTable.swift").read_text(encoding="utf-8")
        card = (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8")
        self.assertIn("if opensPage { open() }", table)
        self.assertIn("try await commit(edit, draft.page.item.revision)", table)
        self.assertIn("interactiveDismissDisabled(draft.dirty || saving)", table)
        self.assertEqual(card.count("commitEdit: { edit, revision in try await commit(edit, revision: revision) }"), 2)

    def test_e01_pressed_gallery_card_keeps_selection_control_separate(self):
        gallery = Path(__file__).parent.parent / "App/Sources/Editor/DocsCollectionGallery.swift"
        src = gallery.read_text(encoding="utf-8")
        self.assertIn("enabled && configuration.isPressed", src)
        self.assertIn("pressed && !reduceMotion", src)
        card = src.split("private func card(", 1)[1].split("private func previewArea", 1)[0]
        self.assertIn(".buttonStyle(DocsRecordCardStyle())", card)
        self.assertLess(card.index(".accessibilityHint("), card.index("DocsRecordSelectionButton("))
        self.assertIn(".accessibilityAddTraits(isSelected ? .isSelected : [])", card)
        self.assertIn(".disabled(readOnly)", card)

    def test_e01_gallery_counts_populated_visible_properties_and_extra_choices(self):
        root = Path(__file__).parent.parent
        src = (root / "App/Sources/Editor/DocsCollectionGallery.swift").read_text(encoding="utf-8")
        self.assertIn("DocsCardFields(projection.result.fields, record: record", src)
        self.assertIn("if fields.hiddenCount > 0", src)
        self.assertIn("if choices.count > 3", src)
        self.assertIn(("DocsCollectionsR76Tests", "testCardFieldLimitSkipsEmptyValuesAndKeepsZeroAndFalse"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_e01_preview_crop_and_request_include_decode_size(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        cover = (editor / "DocsRecordCover.swift").read_text(encoding="utf-8")
        gallery = (editor / "DocsCollectionGallery.swift").read_text(encoding="utf-8")
        self.assertIn(".task(id: request)", cover)
        self.assertIn("if loadedRequest == request, let image", cover)
        self.assertEqual(gallery.count("560 : 380, cornerRadius: 0)"), 2)
        self.assertIn(("DocsCollectionsR76Tests", "testGalleryThumbnailRequestFollowsSizeAndImageReplacement"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_e01_gallery_uses_matched_cover_height_and_inset_width(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        gallery = (editor / "DocsCollectionGallery.swift").read_text(encoding="utf-8")
        estimate = (editor / "DocsCollectionPlacement.swift").read_text(encoding="utf-8")
        for src in (gallery, estimate):
            self.assertIn("CGFloat(cardSize.previewHeight)", src)
        self.assertIn("proxy.size.width - (framed ? 24 : 0)", (editor / "DocsCollectionCard.swift").read_text(encoding="utf-8"))
        self.assertIn(("DocsCollectionsR76Tests", "testGalleryMidpointAndExactAdaptiveBoundaries"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_e01_direct_collection_rechecks_ownership_after_async_storage(self):
        root = Path(__file__).parent.parent
        editor = root / "App/Sources/Editor"
        start = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8").split("private func startDirectCollection", 1)[1].split("private func persistInsertion", 1)[0]
        self.assertIn("guard ownsActivePane, insertRequest?.id == request.id", start.split("check: {", 1)[1])
        self.assertIn("guard ownsActivePane, owner == document.id", start)
        self.assertIn(("DocsCollectionsR76Tests", "testDirectCollectionRevalidatesAfterStagingAndRetainsOneRecoverableReceipt"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d03_copy_feedback_after_validation_for_both_command_sources(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        host = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        strip = (editor / "DocsTableBar.swift").read_text(encoding="utf-8")
        panel = (editor / "DocsTableInspector.swift").read_text(encoding="utf-8")
        self.assertIn('Button(DocsStrings.label("Copy Cells")) { perform(.copyCells(cut: false)) }', strip)
        self.assertIn("send(formulas ? .copyCells(cut: false) : .copyValues)", panel)
        scope = host.split("private func tableControls(", 1)[1].split("case .paste:", 1)[0]
        self.assertLess(scope.index("guard valid(table, scope)"), scope.index("case .copyValues:"))
        self.assertEqual(scope.count("reportCellCopy(range,"), 2)
        self.assertIn("showToast(message, atTop: true)", host)
        self.assertIn("if toastID == id { toastMessage = nil }", host)
        self.assertIn("UIAccessibility.post(notification: .announcement, argument: message)", host)

    def test_d03_structured_copy_keeps_bounds_for_rows_without_pages(self):
        root = Path(__file__).parent.parent
        src = (root / "App/Sources/Editor/DocsCellPage.swift").read_text(encoding="utf-8")
        self.assertIn("saved = Payload(owner: owner, generation: UIPasteboard.general.changeCount", src)
        self.assertIn(("DocsCellPageTests", "testFormattedRowWithoutPagesDoesNotPastePartiallyAtTheEdge"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d03_blank_cell_naming_is_shared_and_pane_owned(self):
        root = Path(__file__).parent.parent
        src = (root / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("requestCellPage(liveTable, cell: cleaned)", src)
        self.assertIn("requestCellPage(table, cell: cell)", src)
        self.assertIn("guard cellTitleRequest?.id == request.id, ownsActivePane", src)
        self.assertIn(("DocsCellPageTests", "testInlineCellTitleValidatesTheOriginalTableAndSelection"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d03_cell_creation_defers_navigation_until_open(self):
        root = Path(__file__).parent.parent
        src = (root / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        create = src.split("private func createCellPage(", 1)[1].split("private func copyPageCells(", 1)[0]
        self.assertIn("commitStructuredEdit(updated, focus: nil, prepared: body)", create)
        self.assertNotIn("cellOrigins[", create)
        self.assertIn("if route.current == id { cellOrigins[id] = origin }", src)
        self.assertIn(("DocsCellPageTests", "testNewCellPageCanInstallWithoutTargetingItsHiddenBody"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d02_table_preview_uses_the_pane_paper_and_grid_rules(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        host = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn(r".environment(\.docsTablePaper, DocsTablePaper(background: paperBackgroundColor, foreground: paperForegroundColor))", host)
        src = (editor / "DocsTableFormat.swift").read_text(encoding="utf-8")
        for detail in ("paper.background", "paper.foreground", "paper.header", "DocsGridLayout.ruleWidth"):
            self.assertIn(detail, src)

    def test_d02_formula_completion_help_uses_the_live_caret(self):
        root = Path(__file__).parent.parent
        src = (root / "App/Sources/Editor/DocsFormulaBar.swift").read_text(encoding="utf-8")
        self.assertIn("guard buffer.offersCompletion else { return [] }", src)
        self.assertIn("Text(DocsFormulaHelp.detail(name))", src)
        self.assertIn("proxy.scrollTo(name, anchor: .center)", src)
        self.assertIn(("DocsFormulaTests", "testFunctionHelpCoversThePickerAndRespectsCaretBoundaries"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d02_formula_range_frame_preserves_independent_picks(self):
        root = Path(__file__).parent.parent
        src = (root / "App/Sources/Editor/DocsTableGrid.swift").read_text(encoding="utf-8")
        self.assertIn("layout.formulaBox(session.buffer.pick, in: session.draft.table)", src)
        self.assertIn("accessibilityDifferentiateWithoutColor", src)
        self.assertIn(("DocsFormulaTests", "testRangeUsesOneMeasuredFrameAndSeparatePicksNeverEncloseGaps"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d02_formula_grip_and_source_share_one_row(self):
        root = Path(__file__).parent.parent
        src = (root / "App/Sources/Editor/DocsFormulaBar.swift").read_text(encoding="utf-8")
        self.assertIn("grip(paneSize: paneSize, origin: origin)\n                DocsFormulaField(", src)
        self.assertIn("referenceTools.labelStyle(.iconOnly)", src)
        self.assertIn("ScrollView(.horizontal, showsIndicators: false) { referenceTools }", src)
        self.assertIn(("DocsFormulaTests", "testCompactReferenceControlsRespectPaneAndTextSize"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d01_drag_outline_is_pane_local_and_cleared_with_the_draft(self):
        root = Path(__file__).parent.parent
        editor = (root / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("tableStartFrame = gridLayout(table).startingFrame(top: top, heightLimit: limit)", editor)
        self.assertIn(".offset(y: origin.minY - top)", editor)
        self.assertIn("tableStartFrame = nil", editor.split("private func clearTablePreview()", 1)[1].split("private func tableGesture", 1)[0])
        self.assertIn(("DocsTablesR75Tests", "testTableOriginKeepsTheVisibleWidthAndAnchoredTopDuringPreview"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d01_inspector_matches_three_actions_and_retains_range_and_delete(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        inspector = (editor / "DocsTableInspector.swift").read_text(encoding="utf-8")
        main, selection = inspector.split("private var main: some View", 1)[1].split("private var select: some View", 1)
        self.assertEqual([line.strip().split('"')[1] for line in main.splitlines() if line.strip().startswith("tile(")],
                         ["Edit Table", "Select Cells", "Format"])
        self.assertLess(main.index('row("Clear Cell Contents"'), main.index('row("Delete Table"'))
        self.assertIn("table.docsRemovalMessage", main)
        self.assertIn("send(.mode(mode == .range ? .normal : .range))", selection.split("private var first:", 1)[0])
        self.assertIn('Button(DocsStrings.label("Select Range")', (editor / "DocsTableBar.swift").read_text(encoding="utf-8"))

    def test_d01_grid_inherits_paper_and_owns_default_rules(self):
        root = Path(__file__).parent.parent
        editor = root / "App/Sources/Editor"
        self.assertIn("paper: paperBackgroundColor)", (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8"))
        self.assertIn("layout.rules(row: r, columnCount: table.columns)", (editor / "DocsTableGrid.swift").read_text(encoding="utf-8"))
        self.assertIn(("DocsTablesR75Tests", "testTableRulesFollowResizedColumnsAndDrawEachSharedEdgeOnce"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d01_plain_text_tap_uses_direct_edit_policy(self):
        root = Path(__file__).parent.parent
        editor = (root / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("mode.beginsEditing(table.cell(row: row, col: col), previous: prior", editor)
        self.assertIn(("DocsTablesR75Tests", "testSingleOrdinaryTapEditsWithoutStealingSelectionOrOpeningDestinations"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_d01_new_table_rows_are_measured_separately_from_rails(self):
        root = Path(__file__).parent.parent
        editor = (root / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("DocsGridLayout.insertionHeight(rows: rows, classic: classicToolbars)", editor)
        self.assertIn(("DocsTablesR75Tests", "testNewDocsGridKeepsFortyPointRowsAndSeparateCoordinateSpace"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b06_opening_waits_for_measured_flow_paper(self):
        editor = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn(".onChange(of: ready, initial: true)", editor)
        self.assertIn(("DocsBreakR6Tests", "testOpeningStartsWithContinuousPaperAndKeepsOtherGuttersOpen"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_weekly_review_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "weekly-review":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "weekly-review"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testWeeklyReviewCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_reading_log_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "reading-log":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "reading-log"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testReadingLogCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_daily_plan_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "daily-plan":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "daily-plan"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testDailyPlanCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_project_tracker_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "project-tracker":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "project-tracker"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testProjectTrackerCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_trip_planner_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "trip-planner":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "trip-planner"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testTripPlannerCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_portfolio_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "portfolio":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "portfolio"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testPortfolioCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_household_list_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "household-list":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "household-list"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testHouseholdListCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_catalog_has_twelve_searchable_builtins_and_a_paged_row(self):
        import re
        root = Path(__file__).parent.parent
        gallery = (root / "App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        self.assertIn(".scrollTargetBehavior(.viewAligned)", gallery.split("struct DocsTemplateGallerySheet", 1)[1])
        model = (root / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        keys = re.findall(r'DocsTemplateCardDescriptor\(\s+id: "([^"]+)"', model)
        self.assertEqual(len(set(keys)), 12)
        self.assertEqual(len(set(keys)), len(keys))

    def test_c03_personal_journal_workflow(self):
        source = Path(__file__).parent.parent
        self.assertIn('case "personal-journal":', (source / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8"))
        self.assertIn('id: "personal-journal"', (source / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testPersonalJournalCopiesKeepExamplesSeparate"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_meeting_decision_table(self):
        source = Path(__file__).parent.parent / "App/Sources/Editor/TextContentTemplates.swift"
        self.assertIn('["Decision", "Owner", "Review"]', source.read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testMeetingDecisionsHaveOwnersAndIndependentActions"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_budget_grid_has_the_expected_formula_references(self):
        source = Path(__file__).parent.parent / "App/Sources/Editor/TextContentTemplates.swift"
        budget = source.read_text(encoding="utf-8").split("static func expenseReview(", 1)[1].split("var document:", 1)[0]
        for ref in ("B2-C2", "B3-C3", "B4-C4", "SUM(B2:B4)", "SUM(C2:C4)", "B5-C5"):
            self.assertIn('"=' + ref + '"', budget)
        self.assertIn(("TextTemplateEditorTests", "testModernBudgetRecalculatesAfterAnEditAndHasACleanBlankStart"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_study_dates_are_examples_only(self):
        code = (Path(__file__).parent.parent / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8")
        self.assertIn("case .revision: return Self.revisionWeek(filled: false)", code)
        self.assertIn("start.adding(days: offset)", code)
        self.assertIn(("TextTemplateEditorTests", "testRevisionWeekUsesCivilDatesAndNeverSchedulesAnAlert"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_lab_sample_and_blank_measurements(self):
        code = (Path(__file__).parent.parent / "App/Sources/Editor/TextContentTemplates.swift").read_text(encoding="utf-8")
        self.assertIn("case .lab: return Self.labReport(filled: false)", code)
        self.assertIn('["Trial", "Input (unit)", "Result (unit)"]', code)
        self.assertIn(("TextTemplateEditorTests", "testLabReportHasAnIndependentBlankGridAndIllustrativeResults"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_personal_template_previews_are_read_only(self):
        folder = Path(__file__).parent.parent / "App/Sources/Editor"
        library = (folder / "TextContentTemplates.swift").read_text(encoding="utf-8")
        preview = library.split("static func preview(", 1)[1].split("static func template(", 1)[0]
        self.assertNotIn("importDeduplicatedAsset", preview)
        self.assertIn("source != expected", library)
        self.assertIn("expected: sample.document", (folder / "DocsSourceAndSketch.swift").read_text(encoding="utf-8"))
        self.assertIn(("TextTemplateEditorTests", "testPersonalPreviewRejectsAnEditedOrRetiredSource"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c03_builtins_open_a_preview_before_insertion(self):
        code = (Path(__file__).parent.parent / "App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        card = code.split("private func templateCard(", 1)[1].split("private func document(", 1)[0]
        self.assertIn("sample = DocsTemplateSample(", card)
        self.assertNotIn("try insert(", card)
        self.assertIn("try insert(sample.source(filled: filled))", code)
        self.assertIn(("TextTemplateEditorTests", "testTemplatePreviewPinsTheActualSourceAndAnchorsFormulaRows"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_separator_previews_and_attachments_share_geometry(self):
        source = Path(__file__).parent.parent / "App/Sources/Editor"
        for name in ("DocsStyleGallery.swift", "TextDocumentEditorView.swift"):
            self.assertIn("DocsSeparatorDrawing.draw(", (source / name).read_text(encoding="utf-8"))
        self.assertIn(("DocsPageStyleFocusTests", "testSeparatorSamplesMatchTextKitForAllPageRules"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_illustrations_use_the_existing_cover_draft(self):
        source = Path(__file__).parent.parent / "App/Sources/Editor"
        gallery = (source / "DocsStyleGallery.swift").read_text(encoding="utf-8")
        covers = gallery.split("enum DocsCoverDesign", 1)[1].split("extension TextPageStyle.SeparatorStyle", 1)[0]
        self.assertIn("draft.coverPhoto = render()", covers)
        self.assertNotIn("importDeduplicatedAssetData", covers)
        self.assertIn(("DocsPageStyleFocusTests", "testIllustratedCoversAreBoundedIndependentAndCancelRestoresThePhoto"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_distinct_layouts_in_the_catalog(self):
        import re
        source = (Path(__file__).parent.parent / "App/Sources/Editor/DocsStyleGallery.swift").read_text(encoding="utf-8")
        layouts = {key: (space, wide) for key, space, wide in re.findall(
            r'case "(\w+)": return Layout\(spacing: \.(\w+), wide: (\w+)\)', source)}
        faces = {key: (face, separator) for key, face, separator in re.findall(
            r'DocsPagePreset\(id: "(\w+)".*?face: \.(\w+), separator: \.(\w+)\)', source, re.S)}
        self.assertEqual(set(layouts), set(faces) - {"original"})
        self.assertEqual(len({faces[key] + layout for key, layout in layouts.items()}), 15)
        self.assertIn(("DocsPageStyleFocusTests", "testAllPresetCompositionsAreDistinctWithoutChangingStoredSnapshots"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_cover_and_backdrop_load_ownership(self):
        source = Path(__file__).parent.parent / "App/Sources/Editor"
        panel = (source / "DocsPageStyleDock.swift").read_text(encoding="utf-8")
        self.assertIn("DocsCardPhotoRequest.accepts(pending.id", panel)
        self.assertIn("updated.belongs(to: pageDraft, document: document.id)",
                      (source / "TextDocumentEditorView.swift").read_text(encoding="utf-8"))
        self.assertIn(("DocsPageStyleFocusTests", "testPageStyleDraftRejectsDismissedReopenedAndPeerPhotoResults"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_share_uses_saved_cover_position(self):
        sheet = (Path(__file__).parent.parent / "App/Sources/Editor/DocsExportSheet.swift").read_text(encoding="utf-8")
        self.assertIn("coverStrip(cover, position: document.textPageStyle?.coverPosition", sheet)
        self.assertIn("coverStrip(coverImage, position: document?.textPageStyle?.coverPosition", sheet)
        self.assertIn(("DocsPageStyleFocusTests", "testExportRendersDifferentCoverPixelsForTopAndBottomWithoutStretching"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_export_uses_frozen_paper_color_for_png_and_pdf(self):
        editor = Path(__file__).parent.parent / "App/Sources/Editor"
        sheet = (editor / "DocsExportSheet.swift").read_text(encoding="utf-8")
        self.assertIn(r'option(\.usePageColors)', sheet)
        self.assertIn("let palette = printColors(document, options: options)", sheet)
        self.assertIn("printColors(source.document, options: options).paper.setFill()",
                      (editor / "DocsExportPayload.swift").read_text(encoding="utf-8"))
        self.assertIn(("DocsPageStyleFocusTests", "testPrintColorsHonorTheDraftSnapshotWhitePaperAndDarkOverride"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_gallery_contract_and_all_preset_contrasts(self):
        import re
        source = (Path(__file__).parent.parent / "App/Sources/Editor/DocsStyleGallery.swift").read_text(encoding="utf-8")
        entries = re.findall(r'DocsPagePreset\(id: "([^"]+)".*?documentColorHex: ([^,]+), textColorHex: ([^,]+),', source, re.S)
        self.assertEqual(len(entries), 16)
        self.assertEqual(len({item[0] for item in entries}), 16)

        def luminance(raw):
            rgb = bytes.fromhex(raw.strip('"').lstrip('#'))
            channels = [v / 255 for v in rgb]
            return sum(w * (c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4)
                       for w, c in zip((0.2126, 0.7152, 0.0722), channels))

        for key, paper, ink in entries:
            if key == "original":
                self.assertEqual((paper, ink), ("nil", "nil"))
                continue
            light, dark = sorted((luminance(paper), luminance(ink)), reverse=True)
            self.assertGreaterEqual((light + 0.05) / (dark + 0.05), 4.5, key)
        self.assertIn(("DocsPageStyleFocusTests", "testStudyPlannerAndJournalApplyOnlyToDraftAndPreservePersonalCover"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_gallery_samples_and_saved_search(self):
        gallery = (Path(__file__).parent.parent / "App/Sources/Editor/DocsStyleGallery.swift").read_text(encoding="utf-8")
        self.assertIn("DocsStyleGrid.sample(in: geometry.size)", gallery)
        self.assertIn("DocsSavedStylesPanel(draft: $draft, query: query", gallery)
        self.assertIn(("DocsPageStyleFocusTests", "testStyleGalleryUsesPortraitSamplesAndAccessibleColumns"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c02_repeat_style_skips_document_write(self):
        editor = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        apply = editor.split("private func applyPageStyle(", 1)[1].split("private var topChromeBar", 1)[0]
        self.assertLess(apply.index("guard draft.hasChanges"), apply.index("textFlushBox.flush"))
        self.assertIn(("DocsPageStyleFocusTests", "testRepeatPresetAndResetWithoutChangesAreInert"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b06_printed_photo_frames_follow_anchored_rows(self):
        source = Path(__file__).parent.parent / "App/Sources/Editor"
        for name in ("DocsExportSheet.swift", "TextDocumentEditorView.swift"):
            self.assertIn("DocsPhotoRows.frame(rect:", (source / name).read_text(encoding="utf-8"))
        self.assertIn(("DocsBreakR6Tests", "testPrintedAnchoredFramesFollowResizesAndReserveCaptionSpace"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b06_printed_caption_layout(self):
        pdf = (Path(__file__).parent.parent / "App/Sources/Editor/DocsExportSheet.swift").read_text(encoding="utf-8")
        self.assertIn("ensureSpace(height + 2 * gap + captions.height)", pdf)
        self.assertIn("for label in captions.labels", pdf)
        self.assertIn(("DocsBreakR6Tests", "testPhotoRowReservesPrintedLabelsAndEveryWrappedLine"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b06_page_fit_is_shared_with_export(self):
        pdf = (Path(__file__).parent.parent / "App/Sources/Editor/DocsExportSheet.swift").read_text(encoding="utf-8")
        self.assertIn("page.requiresNextPage(offset: cursorY - verticalMargin, height: height)", pdf)
        self.assertIn(("DocsBreakR6Tests", "testEditorAndPrintableAreasAgreeAtExactFitAndOverflow"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_empty_toggle_uses_child_line_geometry(self):
        self.assertIn(("DocsStructureR73Tests", "testEmptyTogglePromptUsesMeasuredChildAndNeverOverlaysTitleOrPeers"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_toggle_cleanup_protects_hidden_media(self):
        self.assertIn(("DocsStructureR73Tests", "testHiddenMediaOwnerIsNeverATogglePlaceholder"),
                      test_inventory(Path(__file__).parent / "iOS"))
        host = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("owners: DocsPageFlow.mediaOwners(document)", host)

    def test_b05_disclosure_protects_crossing_selection(self):
        self.assertIn(("DocsStructureR73Tests", "testFoldingProtectsSpanningSelectionAndKeepsSiblingCaret"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_navigation_animation_has_pane_scope_coverage(self):
        self.assertIn(("DocsPageTests", "testNavigationTransitionOwnsOnlyTheDocumentViewportAndCancels"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_page_excerpt_has_sibling_and_object_coverage(self):
        self.assertIn(("DocsPageTests", "testPageExcerptIncludesObjectsAndStopsBeforeSibling"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_local_backdrops_have_order_and_filename_coverage(self):
        self.assertIn(("DocsPageTests", "testBackdropChoicesUseLocalSafeOrderedAssetsAndAllLegacyTones"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_pending_backdrop_prevents_early_apply(self):
        card = (Path(__file__).parent.parent / "App/Sources/Editor/DocsPageCard.swift").read_text(encoding="utf-8")
        self.assertIn("private var loading: Bool { request != nil }", card)
        self.assertIn("guard request == nil else { return }", card)
        self.assertIn(("DocsPageTests", "testBackdropRequestRejectsLateCancelledReplacedAndResetResults"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_configurator_handles_short_and_narrow_layouts(self):
        self.assertIn(("DocsPageTests", "testCardControlsShareScrollWhenShortNarrowOrAccessible"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_preview_shape_matrix_is_registered(self):
        self.assertIn(("DocsPageTests", "testEveryCardTreatmentFitsExistingFormatWithoutChangingPageIdentity"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_gallery_keeps_legacy_count_checks(self):
        self.assertIn(("DocsPageTests", "testGalleryUsesOneToThreeOverlappingFramesAndKeepsLegacyCounts"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_card_photos_cover_anchor_ties_and_repeated_files(self):
        self.assertIn(("DocsPageTests", "testCardPhotosUseLiveTextOrderThenPickerOrderIncludingDuplicateAssets"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_card_emoji_coverage_includes_old_slots(self):
        self.assertIn(("DocsPageTests", "testCardEmojiEditingPreservesGraphemesAndLegacySlots"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_page_end_uses_existing_first_input_and_insertion_paths(self):
        host = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("canResumeBody(body) && textFlushBox.focusPageEnd?(target) == true", host)
        focus = host.split("func focusPageEnd(_ page: UUID)", 1)[1].split("private func installBoundary", 1)[0]
        self.assertIn("DocsWritingBoundary.pageEnd", focus)
        self.assertIn("installBoundary(gap, top: top, in: tv)", focus)
        self.assertNotIn("persistInsertion", focus)
        self.assertIn("guard boundary.owner == route.current, boundary.offsets == collectionOffsets", host)

    def test_b05_structured_pages_have_safe_input_boundary_coverage(self):
        self.assertIn(("DocsPageTests", "testStructuredPageReservesFirstInputAfterItsSubtreeWithoutRenamingTitle"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b05_parent_capture_precedes_keyboard_dismissal(self):
        host = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        enter = host.split("private func enterPage(_ id: UUID, fromInspector: Bool, fromCell: Bool = false)", 1)[1].split("private var hasInspectorReturn", 1)[0]
        self.assertLess(enter.index("parentPosition(id"), enter.index("endBodyEditing"))
        self.assertIn("resumeTyping: !fromCell && ownsActivePane", enter)
        self.assertIn("enterPage(id, fromInspector: false, fromCell: true)", host)
        self.assertIn(("DocsBlockOrganizerTests", "testParentReturnRejectsHiddenDeletedAndSplitGraphemeCarets"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_current_list_has_toggle_and_mixed_coverage(self):
        self.assertIn(("DocsWritingTests", "testCaretListIndicatorDistinguishesTogglePlainAndMixedRows"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_style_uses_pending_typing_at_interior_caret(self):
        self.assertIn(("DocsWritingTests", "testStyleAtInteriorCaretUsesPendingTypingAttributesAndRangeUsesText"),
                      test_inventory(Path(__file__).parent / "iOS"))
        host = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("TextDocStyleSnapshot.attributes(in: tv, modern: parent.projectsPages", host)

    def test_b04_quick_highlights_have_preview_command_coverage(self):
        self.assertIn(("DocsWritingTests", "testQuickHighlightPreviewMatchesAppliedCommandOnEachPaper"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_palette_has_matching_and_mixed_selection_checks(self):
        self.assertIn(("DocsWritingTests", "testB04PaletteTracksAppliedColorWithoutMarkingMixedRuns"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_hardware_mentions_require_explicit_selection(self):
        host = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("if menu.canConfirm { inputs.append", host)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04MentionHardwareChoiceLinksExactBlockAndUndoRestoresPrefix"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_mentions_record_only_after_acceptance(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        self.assertIn(("DocsInspectorTests", "testB04RejectedMentionDoesNotPolluteRecents"), inventory)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedMentionDoesNotConsumeLiteralInputOrMail"), inventory)
        self.assertIn(("DocsInspectorTests", "testB04MentionQueryRequiresTypedBoundaryAndKeepsDuplicateTitlesDistinct"), inventory)
        self.assertIn(("DocsInspectorTests", "testRecentMentionCacheDeduplicatesAndCapsAtSix"), inventory)

    def test_b04_clear_keeps_navigation_context(self):
        host = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        clear = host.split("private func clearInsertQuery()", 1)[1].split("private func moveSlashSelection", 1)[0]
        self.assertNotIn("insertNavigation = DocsInsertNavigation()", clear)
        self.assertIn(("DocsInsertTests", "testB04ClearAndBackRestoreIndependentCategoryAndRootPositions"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_slash_suggestions_have_keyboard_and_pane_coverage(self):
        self.assertIn(("DocsInsertTests", "testB04FilteredSuggestionsRespectCaretPaneAndKeyboard"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_plus_menu_validates_captured_target_and_preserves_search(self):
        root = Path(__file__).parent.parent / "App/Sources/Editor"
        host = (root / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        route = host.split("private func choosePlus(", 1)[1].split("private func openInsert(", 1)[0]
        for guard in ("ownsActivePane", "validateInsertion(target)", "runInsert(current, captured: target)",
                      "openInsert(expanded: expanded, captured: target)"):
            self.assertIn(guard, route)
        self.assertIn(("DocsInsertTests", "testB04PlusTreeSeparatesCollectionFromMediaAndOrdinaryTable"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b04_typed_link_preserves_runs_and_undo(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedLinkKeepsLabelRunsAndExcludesUnsupportedSyntax"), inventory)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedLinkDoesNotLeakAndUndoRestoresMarkup"), inventory)

    def test_b04_typed_fences_and_literal_text_have_hosted_checks(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedCodeFencesPreserveSourceAndCancel"), inventory)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04MonospacedTypingStaysLiteral"), inventory)

    def test_b04_typed_break_has_separate_stale_and_durable_checks(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedBreakRejectsSuffixAndStaleRow"), inventory)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedBreakUsesDurableInsertionAndUndo"), inventory)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedBreakFailedWritePreservesLiteral"), inventory)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04TypedToggleUsesInlineTitleAndRestoresOnCancel"), inventory)

    def test_b04_divider_refresh_keeps_peer_attributes_independent(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        self.assertIn(("DocsWritingTests", "testB04DividerRefreshIsLocalAndExplicitRulesSurvivePageStyle"), inventory)
        self.assertIn(("DocsWritingTests", "testEachSeparatorRoundTripsAsOneAttachment"), inventory)
        self.assertIn(("DocsInsertionWorkflowTests", "testB04DividerShortcutsKeepFollowingTextAndUndo"), inventory)

    def test_b04_line_shortcuts_have_hosted_undo_and_prefix_checks(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        for method in ("testB04SpaceCommitsOnlyExactLineShortcuts", "testB04LineShortcutsUndoKeepsNeighborAndCaret"):
            self.assertIn(("DocsInsertionWorkflowTests", method), inventory)

    def test_b04_inline_shortcuts_are_typing_only_and_require_hosted_results(self):
        source = (Path(__file__).parent.parent / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("allowChange(tv, range: range, text: string.string, typing: false)", source)
        self.assertIn("let allowShortcut = typing && parent.projectsPages && !parent.isReadOnly", source)
        checks = source.split("let allowShortcut =", 1)[1].split("if allowShortcut,", 1)[0]
        for guard in ("!TextDocSlashState.literal", "markedTextRange == nil", "ownsLayout(", "!isCaretStrictlyInsideLink"):
            self.assertIn(guard, checks)
        self.assertIn("if allowShortcut,", source.split("let match = DocsInlineShortcut(", 1)[0])
        inventory = test_inventory(Path(__file__).parent / "iOS")
        for method in ("testB04InlineShortcutFencesAndProtectedRuns", "testB04TypedBoldClosesOnceAndUndoRestoresOriginal"):
            self.assertIn(("DocsInsertionWorkflowTests", method), inventory)

    def test_b01_page_geometry_is_shared_by_tile_pickup_and_selection(self):
        editor = Path(__file__).resolve().parents[1] / "App/Sources/Editor"
        host = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        direct = (editor / "DocsDirectBlocks.swift").read_text(encoding="utf-8")
        for source in (host, direct):
            self.assertTrue("flow.previewFrame(at:" in source)
        self.assertNotIn("min(row.rect.width, 252)", host)
        self.assertIn("row.rect.contains(point)", host)
        self.assertIn(("DocsBlockOrganizerTests",
                       "testB01PageSelectionUsesRenderedBoundsAcrossWidthsAndTerminalBlank"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_b01_wrapped_pull_uses_one_measurement(self):
        editor = Path(__file__).resolve().parents[1] / "App/Sources/Editor"
        source = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        begin, drag = source.split("@objc func swipeBlock(", 1)
        self.assertTrue("DocsDirectLayout.contentFrame(tv" in begin)
        self.assertTrue("pullFeedback.show(in: tv, row: start.frame" in drag)
        self.assertIn(("DocsBlockOrganizerTests", "testB01WrappedPullAndFinalBandShareContentFrame"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_c01_formula_keeps_one_source_outside_adaptive_controls(self):
        path = Path(__file__).parent.parent / "App/Sources/Editor/DocsFormulaBar.swift"
        src = path.read_text(encoding="utf-8").split("struct DocsFormulaBar: View", 1)[1]
        self.assertEqual(src.count("DocsFormulaField("), 1)
        self.assertLess(src.index("DocsFormulaField("), src.index("ViewThatFits(in: .vertical)"))
        self.assertIn(("DocsFormulaTests", "testC01FormulaPanelAvoidsVisibleDestinationAndClampsToPane"),
                      test_inventory(Path(__file__).parent / "iOS"))

    def test_pages_backdrop_returns_its_view(self):
        # DS-19, build 343. A multi-statement opaque View helper needs
        # an explicit return unless a result builder supplies it.
        editor = Path(__file__).resolve().parents[1] / "App/Sources/Editor/TextDocumentEditorView.swift"
        source = editor.read_text(encoding="utf-8")
        signature = "private func printLayoutBackdrop("
        prefix, marker, function = source.partition(signature)
        self.assertTrue(marker)
        body = function.split("\n    }", 1)[0]
        if not prefix.rstrip().endswith("@ViewBuilder"):
            self.assertRegex(body, r"(?m)^        return\s+\S")

    def test_table_checks_compile_the_complete_document_model(self):
        root = Path(__file__).resolve().parent
        model = root.parent / "Packages/VeritasKit/Sources/DocumentModel"

        def stage(link, target, target_is_directory=False):
            # Windows may deny symlinks. Keep the actual runner's selection logic.
            if target_is_directory:
                shutil.copytree(target, link)
            else:
                shutil.copyfile(target, link)

        def inspect_package(command, check):
            self.assertTrue(check)
            self.assertEqual(command[:3], ["swift", "test", "--package-path"])
            package = Path(command[3])
            built = package / "Sources/DocumentModel"
            self.assertEqual({p.name for p in model.glob("*.swift")}, {p.name for p in built.glob("*.swift")})
            for name in ("CollectionModel.swift", "VeritasLibraryStore.swift", "LibraryCollectionBackup.swift"):
                self.assertEqual((built / name).read_bytes(), (model / name).read_bytes())
            self.assertTrue((package / "Tests/VeritasKitTests/CollectionDocsRecordTests.swift").is_file())
            self.assertTrue((package / "Tests/VeritasKitTests/MarkdownImporterTests.swift").is_file())
            parsers = model.parent / "FileParsers"
            for name in ("MarkdownImporter.swift", "TextBundleReview.swift"):
                self.assertEqual((package / "Sources/FileParsers" / name).read_bytes(), (parsers / name).read_bytes())

        with patch.object(Path, "symlink_to", stage), patch("subprocess.run", side_effect=inspect_package) as swift:
            runpy.run_path(str(root / "table_tests.py"))
            swift.assert_called_once()

    def test_team_context_requires_links_and_nonempty_briefs(self):
        root = self.before
        (root / "progress").mkdir()
        paths = [f"progress/{name}.md" for name in
                 ("project-context", "decisions", "known-issues", "team-activity", "chat-history")]
        links = [f"[brief]({path})" for path in paths]
        instructions = root / "AGENTS.md"
        instructions.write_text("\n".join(links), encoding="utf-8")
        for path in paths:
            (root / path).write_text("Brief", encoding="utf-8")
        verify_context(root)
        for path, link in zip(paths, links):
            with self.subTest(path=path):
                instructions.write_text("\n".join(links).replace(link, ""), encoding="utf-8")
                with self.assertRaisesRegex(SystemExit, "Missing agent reading link"):
                    verify_context(root)
                instructions.write_text("\n".join(links), encoding="utf-8")
                (root / path).write_text("  ", encoding="utf-8")
                with self.assertRaisesRegex(SystemExit, "Missing or empty team brief"):
                    verify_context(root)
                (root / path).unlink()
                with self.assertRaisesRegex(SystemExit, "Missing or empty team brief"):
                    verify_context(root)
                (root / path).write_text("Brief", encoding="utf-8")

    def test_simulator_repeats_assertion_after_footer_and_preserves_failure(self):
        failure = "CanvasRenderingTests.swift:329: error: " + "0," * 2000 + "Full redraw at step 2"
        script = f"import sys; print({failure!r}, file=sys.stderr); print('footer'); sys.exit(65)"
        log = io.StringIO()
        with redirect_stdout(log), redirect_stderr(log), self.assertRaises(SystemExit) as raised:
            run_tests([sys.executable, "-c", script])
        self.assertEqual(raised.exception.code, 65)
        self.assertIn(failure, log.getvalue())
        tail = log.getvalue().split("footer")[-1]
        self.assertIn("CanvasRenderingTests.swift:329: error:", tail)
        self.assertIn("Full redraw at step 2", tail)
        self.assertLess(len(tail), 1300)
        with redirect_stdout(io.StringIO()):
            run_tests([sys.executable, "-c", "print('passed')"])

    def test_ci_logs_regression_failures_and_preserves_exit_code(self):
        for path in (".circleci/config.yml", ".github/workflows/build-ipa.yml"):
            workflow = Path(path).read_text(encoding="utf-8")
            for command in ("python3 Regression/check.py --ci", "python3 Regression/simulator.py"):
                with self.subTest(path=path, command=command):
                    step = workflow.split(command, 1)[0].rsplit("name:", 1)[-1]
                    self.assertIn("set -o pipefail", step)
                    self.assertIn(command + ' 2>&1 | tee -a "$LOG_FILE"', workflow)

    def setUp(self):
        storage = tempfile.TemporaryDirectory()
        self.addCleanup(storage.cleanup)
        self.before, self.after = [Path(storage.name) / x for x in ["reference", "candidate"]]
        self.before.mkdir()
        self.after.mkdir()

    def write(self, folder, i, pixels):
        (folder / f"{i}.pgm").write_bytes(b"P5\n4 2\n255\n" + bytes(pixels))

    def test_detect_single_frame_regressions_and_respect_motion(self):
        original = [0, 255, 255, 0, 0, 255, 255, 0]
        for folder in (self.before, self.after):
            for i in range(5):
                self.write(folder, i, original[i:] + original[:i])
        self.assertEqual(compare(self.before, self.after), [])
        for defect in ([255]*8, [0]*8, original, [128]*8, [10]*8):
            self.write(self.after, 2, defect)
            results = compare(self.before, self.after)
            self.assertEqual([r["frame"] for r in results], ["2.pgm"])

    def test_fail_closed_on_missing_or_corrupt_frames(self):
        with self.assertRaises(ValueError):
            compare(self.before, self.after)
        self.write(self.before, 0, [0]*8)
        with self.assertRaises(ValueError):
            compare(self.before, self.after)
        self.write(self.after, 0, [0])
        with self.assertRaises(ValueError):
            compare(self.before, self.after)

    def test_simulator_requires_every_distinct_method(self):
        source = self.before / "Sample.swift"
        source.write_text("final class Sample: XCTestCase {\n func testA() {}\n}\n"
                          "extension Sample {\n func testB() throws {}\n}", encoding="utf-8")
        expected = test_inventory(self.before)
        self.assertEqual(expected, {("Sample", "testA"), ("Sample", "testB")})
        summary = dict(result="Passed", passedTests=2, failedTests=0, skippedTests=0)
        verify_results(summary, expected, expected)
        case = dict(nodeType="Test Case", nodeIdentifier="Sample/testA()", result="Passed")
        repeated = passed_methods({"testNodes": [case, case]})
        self.assertEqual(repeated, {("Sample", "testA")})
        with self.assertRaisesRegex(SystemExit, "testB"):
            verify_results(summary, expected, repeated)
        for change in [dict(result="Failed"), dict(failedTests=1), dict(skippedTests=1), dict(passedTests=1)]:
            with self.subTest(change=change), self.assertRaises(SystemExit):
                verify_results({**summary, **change}, expected, expected)

    def test_inline_actor_test_requires_its_own_result(self):
        (self.before / "Actor.swift").write_text(
            "final class ActorTests: XCTestCase {\n"
            "    func testOrdinary() {}\n"
            "    @MainActor func testInline() async throws {}\n"
            "    // @MainActor func testComment() {}\n"
            "    @MainActor\n    func testSeparate() {}\n}\n", encoding="utf-8")
        expected = test_inventory(self.before)
        self.assertEqual(expected, {("ActorTests", name) for name in
                                    ("testOrdinary", "testInline", "testSeparate")})
        with self.assertRaisesRegex(SystemExit, "testInline"):
            verify_results(dict(result="Passed", passedTests=3), expected,
                           expected - {("ActorTests", "testInline")})

    def test_use_bundle_for_interleaved_simulator_output(self):
        broken = "Test Case '-[VeritasReg\nother output\nressionTests.Sample testA]' passed"
        log = io.StringIO()
        with redirect_stdout(log):
            run_tests([sys.executable, "-c", f"print({broken!r})"])
        self.assertIn(broken, log.getvalue())
        case = dict(nodeType="Test Case", nodeIdentifier="Sample/testA()", result="Passed")
        summary = dict(result="Passed", passedTests=1, failedTests=0, skippedTests=0)
        expected = {("Sample", "testA")}
        for result in ["Passed", "Skipped", "Failed", "Unknown"]:
            node = dict(case, result=result)
            suite = dict(nodeType="Test Suite", result="Passed", children=[node])
            actual = passed_methods({"testNodes": [dict(children=[suite])]})
            if result == "Passed":
                verify_results(summary, expected, actual)
            else:
                with self.assertRaisesRegex(SystemExit, "testA"):
                    verify_results(summary, expected, actual)
        with self.assertRaises(SystemExit):
            passed_methods({"testNodes": [dict(case, nodeIdentifier="testA()")]})

    def test_catalogue_rejects_missing_and_unregistered_docs_cases(self):
        data = (Path(__file__).resolve().parents[1] / "progress/regression-tests.md").read_text(encoding="utf-8")
        for edited, error in [(data.replace("| IX-25 |", "| missing |"), "Missing permanent cases.*IX-25"),
                              (data + "\n| IX-999 | Probe | Expected |\n", "Register permanent cases.*IX-999")]:
            with self.subTest(error=error), patch("check.read", return_value=edited):
                with self.assertRaisesRegex(SystemExit, error):
                    catalogue()

    def test_docs_insertion_workflows_keep_main_actor_isolation(self):
        # Build 326: inserting a test between an annotation and its method
        # silently moved the annotation to the new test.
        folder = Path(__file__).parent / "iOS"
        source = (folder / "DocsInsertionWorkflowTests.swift").read_text(encoding="utf-8")
        methods = {name for suite, name in test_inventory(folder) if suite == "DocsInsertionWorkflowTests"}
        self.assertIn("testThreeParagraphRangeMenuDeleteUndoAndReopen", methods)
        self.assertIn("testQ6BracketWrapAcrossParagraphsPreservesLinkIdentityAndSingleUndo", methods)
        if not re.search(r"(?m)^\s*@MainActor\s+final class DocsInsertionWorkflowTests\b", source):
            isolated = set(re.findall(r"(?m)^\s*@MainActor\s+func\s+(test\w+)\(\)", source))
            self.assertFalse(methods - isolated, f"Missing @MainActor on {sorted(methods - isolated)}")

    def test_r0_each_mounted_reproduction_needs_its_own_result(self):
        # Aggregate counts cannot substitute a successful isolated picker test
        # for the same-session table and Gallery reproduction (Build 328).
        required = {("DocsInsertionWorkflowTests", method) for method in (
            "testR0TableThenGalleryFromMeasuredGapInEmptyBody",
            "testR0TableThenCollectionAmongStyledRepeatedRowsInSecondary",
            "testR0WhiteboardCancelThenCreateInDisposableStore",
            "testR0BreakInRepeatedChildPageBeforeReopening",
        )}
        inventory = test_inventory(Path(__file__).parent / "iOS")
        self.assertFalse(required - inventory)
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for case in required:
            with self.subTest(method=case[1]), self.assertRaisesRegex(SystemExit, case[1]):
                verify_results(summary, inventory, inventory - {case})

    def test_r1_delivery_and_recovery_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = {
            "testR1RejectedPassCannotConsumePendingTableOrStealFirstCell",
            "testR1InstallationChecksBodyAnchorsOwnerAndActiveOperation",
            "testR1EmptyRTFFallbackKeepsNonemptyDraftAndBlocks",
            "testR1BreakNextKeyAndUndoKeepTheLiteralSlash",
            "testR1WidePageUndoesSettingAndQueryTogether",
            "testR1DelayedMediaAndRevealRequireOriginalPaneRouteAndEdit",
            "testR1RevealOnlyScrollsToClearTheOccludedPortion",
        }
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsInsertionWorkflowTests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r2_boundaries_and_command_routes_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        required = {
            "DocsInsertTests": (
                "testR2OrderedCommandFamiliesAcrossCategories",
                "testR2SameOffsetStackSplitsOnlyOnEditAndKeepsUnicode",
                "testR2ReuseRespectsFoldedSubtreesPageDepthAndOccupiedBlanks",
                "testR2PlusStagesOneStableBlankOnlyInCandidate",
            ),
            "DocsInsertionWorkflowTests": (
                "testR2TapBelowGridThenGalleryAndCollectionReturnInBothRoles",
                "testR2KeyboardGapPasteUndoAndReopen",
                "testR2GapPickerCancelPreservesStackAndBeforeTyping",
                "testR2ReturnUsesLeadingLayoutOrPageWithoutArrows",
            ),
        }
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for suite, methods in required.items():
            for method in methods:
                case = (suite, method)
                self.assertIn(case, inventory)
                with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                    verify_results(summary, inventory, inventory - {case})

    def test_r3_block_interactions_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        required = {
            "DocsBlockOrganizerTests": (
                "testB02PullTracksInitialTouchBeforeRecognitionOnBothSides",
                "testB03ReflowKeepsSparseIDsAndRetiresOldGesture",
                "testB03DisappearingPaneReleasesOnlyItsOwnDocsDrag",
                "testB04CaretSwipeChangesOnlyTheActiveParagraphWithinBounds",
                "testB02TrackingSurvivesDriftAndResetsOnFinalReversal",
                "testB02PullFeedbackTracksReversalAndCleansUp",
                "testR3ActiveRowGeometryTrailingReserveAndBandClamping",
                "testR3SwipeBandCoversWrappedLinesAndPaddingWithoutCrossingParagraphs",
                "testR3TrailingCircleHitZoneMatchesPaintedCenterAcrossZoomAndPairs",
                "testR3DirectMultiSelectParentChildDedupSweepReversalAndCancel",
                "testR3DirectInvalidDropTargetsAndSingleUndoGroupMove",
                "testR3SwipeEligibilityProtectsActiveRowEdgesSelectionAndIME",
            ),
            "DocsInsertionWorkflowTests": (
                "testR3ActiveRowTrailingReserveAndReadOnlyClassicStayIsolated",
                "testR3SwipeRecognizerAcceptsInactiveRowWhileAnotherRowIsFocused",
                "testR3SelectionModeMountAndCancelRestoreCleanBodyInBothRoles",
                "testR3TrailingGripAndEditMenuActionsWorkWithKeyboardOpen",
            ),
        }
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for suite, methods in required.items():
            for method in methods:
                case = (suite, method)
                self.assertIn(case, inventory)
                with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                    verify_results(summary, inventory, inventory - {case})

    def test_r4_private_board_isolation_requires_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR4StageNewCreatesAssetOnlyWithoutLibraryNoteOrSummary",
            "testR4LoadPayloadNeverFallsThroughToSameIDLibraryBoard",
            "testR4CommitRejectsStaleRevisionMissingEntryAndFutureSchema",
            "testR4CommitIncrementsRevisionAndUpdatesNestedAssetRefs",
            "testR4PortableArchiveBundlesAndRemapsPrivateBoardAssets",
            "testR4StandaloneBoardAndLegacyLinkStayCompletelyUnaffected",
            "testR4StoreBlocksDirectLibraryWriteAndRetainsPrivateAssets",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsPrivateBoardHostedTests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r5_collections_presentation_requires_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR5SuggestedViewNamesAvoidCaseInsensitiveCollisions",
            "testR5DuplicateConflictChecksTrimmedCaseInsensitiveNames",
            "testR5PlacementLocalViewOrderDropsDeletedAndAppendsNewViews",
            "testR5PlacementStyleRoundTripsViewOrderCalculationVisibilityAndTabs",
            "testR5GallerySizingUsesActualAdaptiveColumnsAndTableHidesFooter",
            "testR5PlacementStyleRejectsDuplicateViewOrderIDs",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsCollectionR5Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_task_date_and_daily_preview_boundaries(self):
        editor = Path("App/Sources/Editor")
        dates = (editor / "DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        self.assertEqual(dates.count("DocsTaskTiming.initialDate(for: field, calendar: calendar)"), 2)
        self.assertGreaterEqual(dates.count("DocsTaskTiming.date(picked, for: field, calendar: calendar)"), 2)
        plan = (editor / "DocsPlanning.swift").read_text(encoding="utf-8")
        preview = plan.split("struct DocsDailyPreview", 1)[1].split("struct DocsTaskScan", 1)[0]
        for token in (r'"\n"', r'"\r"', r'"\r\n"', r'"\u{2029}"', "prefix(256)", "prefix(120)",
                      "blocks[index].depth == 0", "omittingEmptySubsequences: false"):
            self.assertIn(token, preview)

    def test_break_flow_keeps_its_owner_and_bounds_the_following_line(self):
        source = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("isPageBreak: content == .pageBreak", source)
        self.assertIn("isPageBreak: object.isPageBreak", source)
        self.assertLess(source.index("reserveBreak(object.charIndex, rect.maxY)"), source.index("exclude(rect)"))
        self.assertIn("breaks[mid].anchor < index", source)
        self.assertIn("invalidateFollowingLine(after: first.anchor)", source)
        self.assertIn("through: bottom - tv.textContainerInset.top", source)
        self.assertLess(source.index("sheetContainer?.resetBreaks()"), source.index("sheetContainer?.reserveBreak("))

    def test_r6_page_breaks_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR6SheetStrideMatchesUSLetterAndGap",
            "testR6ResolvedHeightSnapsWithoutPhantomBlankSheets",
            "testR6PDFSectionsCoalesceLeadingAndConsecutiveBreaks",
            "testR6MarkdownAndHTMLUseUnambiguousPageBreakMarkers",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsBreakR6Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r71_navigation_search_tags_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR71RailDockBoundaryAt779And780And781",
            "testR71ReconcileResetsStaleFindMatchWhenQueryIsBlank",
            "testR71DuplicateTitleStaleNavigationAndSameNameTagIsolation",
            "testR71EmptyDocAndAncestorTitlesFormatCleanlyInRecordsAndBacklinks",
            "testR71InlineTagExclusionsAndUnicodeOrdering",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsNavigationR71Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r72_writing_and_style_panel_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR72ContrastClampsExtendedSRGBWithoutNaN",
            "testR72InsertionRejectsStaleSlashWithSuffixOrChangedEdit",
            "testR72AllFiveRuleVariantsStayDistinctAndStripTokens",
            "testR72IndentingMiddleLinkedNumberedListPreservesLinkAndRenumbers",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsWritingR72Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r73_pages_cards_and_structure_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR73ZeroHeightRowAndInvalidZoomRejectDropSafely",
            "testR73DuplicateTitleThreeLevelRouteAndMovedParentReconcileByID",
            "testR73DuplicateSubtreeRemapsInternalLinksAndRetainsExternalURLs",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsStructureR73Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r74_styles_templates_and_modes_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR74TitleTiersUseGraphemeClustersIncludingEmoji",
            "testR74SavedStyleStripsPhotosRejectsDuplicatesAndCleansDefaultAndOverrides",
            "testR74TemplateInsertionRemapsInternalLinksAndPreservesNeighbors",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsStylesR74Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r75_tables_formulas_and_cell_slash_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR75FormulaRangeAndCellsEvaluate60And44AndLowercaseInsert",
            "testR75AllThirteenCellSlashCommandsAndEdgeGuards",
            "testR75CellSlashSuffixPreservedForFormulaSeedAndApplyTraitMaterializesSparse",
            "testR75SummaryFooterDoesNotAlterDataDimensionsOrFormulaRefs",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsTablesR75Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r76_collections_records_and_sizing_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR76GallerySizingRespectsAccessibilitySingleColumnAndRowCounts",
            "testR76FilteredSummaryMatches45AndAllNumericSum70",
            "testR76InlineCacheRejectsStaleGenerationAndRecordDuplicateRemapsSelfLink",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsCollectionsR76Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r77_media_sketches_and_private_boards_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR77SameAssetIndependentPlacementsStackNarrowAndProtectLockedPeer",
            "testR77MetadataFetchRejectsNonWebSchemes",
            "testR77PrivateAndStandaloneSameTitleBoardsStayDistinctOnDuplicate",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsMediaR77Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r78_tasks_calendar_daily_and_quick_entry_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR78SameTitleTasksOrderDeterministicallyAcrossInputPermutations",
            "testR78LiveEditOverridesStaleScanAndPreservesCivilDayBadges",
            "testR78ExtractBlockAndCaptureRejectStaleOrInvalidInputs",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsPlanningR78Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r79_code_and_math_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR79CodePreservesWhitespaceSlashEmojiAcrossHighlightChanges",
            "testR79MalformedEquationThrowsAndPreservesRecoverableSource",
            "testR79MarkdownExportUsesDynamicCodeFencesAndRawEquationDelimiters",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsSourceAndMathR79Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r710_import_export_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR710PreviewLimitsMatch20Records8FieldsAnd160Characters",
            "testR710DuplicateTitlesAndMissingOwnerNeverBroadenScope",
            "testR710PrivateBoardLabelAndLetterA4PageSizes",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsExportR710Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_r711_input_a11y_split_and_perf_require_individual_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        methods = (
            "testR711QuickTapRejectsStaggeredFiveFingerAndMovedChords",
            "testR711NavigationTransactionRejectsStaleOwnerAndNeverMutatesPeer",
            "testR711RailLayoutDockedThresholdAndBounds",
        )
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in methods:
            case = ("DocsAccessibilityAndSplitR711Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_phase1_requires_individual_history_file_and_export_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for suite, methods in {
            "DocsInsertionWorkflowTests": (
                "testPhase1DismissedSlashStaysLiteralUntilNewToken",
                "testPhase1FileCallbackAndDismissalEachWinOnce",
                "testPhase1FilePickAndReadFailureThroughDelegate",
                "testPhase1HistoryKeepsNewestMixedSuffixWithinBothLimits",
                "testPhase1ImmediateTextAndBoldRedoInBothRoles",
                "testPhase1TableAndTypingBranchPreservesDocumentOrder",
                "testFileSlashCancelPreservesQueryAndNoDiskWrite",
            ),
            "DocsScopedExportTests": (
                "testDisjointPayloadAndStaleRequests",
                "testSavedFilterAndUnrelatedProjectionAreIsolated",
                "testArchiveInventoryAndOfflineReopenInDisposableStore",
                "testDeniedAssetWritesCannotPassReadBack",
            ),
        }.items():
            for method in methods:
                case = (suite, method)
                self.assertIn(case, inventory)
                with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                    verify_results(summary, inventory, inventory - {case})

    def test_phase2_requires_individual_writing_and_command_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for suite, methods in {
            "DocsBreakR6Tests": (
                "testPhase2SheetFitAndPairUseOneExclusion",
                "testPhase2BreakLandingRequiresAnEditableFollowingRow",
            ),
            "DocsInsertTests": (
                "testPageWidthAndCellCommandRanking",
                "testSlashReservationBelowTableAndCodeLiteral",
                "testStylePageContinuesOutsideChildAndReusesBlank",
            ),
            "DocsWritingR72Tests": (
                "testPhase2ReflowUsesStableBlockAndOnlyRevealsObscuredCaret",
                "testPhase2PasteRespectsPaperRichRunsAndMatchingStyle",
                "testPhase2SelectionAndPaletteStayInsideTheirOwner",
                "testPhase2StyleRolesAndNestedListExit",
            ),
            "DocsWritingTests": ("testStylePaletteMountsWithoutChangingItsTarget",),
        }.items():
            for method in methods:
                case = (suite, method)
                self.assertIn(case, inventory)
                with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                    verify_results(summary, inventory, inventory - {case})

    def test_phase3_requires_individual_toggle_and_drag_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for suite, methods in {
            "DocsStructureR73Tests": (
                "testPhase3ToggleStatesGuidesPlaceholderAndAtomicRemoval",
                "testPhase3FoldPreservesNestedDisclosureAndMotionReversal",
            ),
            "DocsBlockOrganizerTests": (
                "testPhase3SweepBridgesGapsAndOmitsMiddleRow",
                "testPhase3IndentedGuideAndPhotoBesidePairingRules",
                "testPhase3DirectRouteOwnershipAndNoOpDrop",
            ),
        }.items():
            for method in methods:
                case = (suite, method)
                self.assertIn(case, inventory)
                with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                    verify_results(summary, inventory, inventory - {case})

    def test_phase4_requires_individual_navigation_and_page_surface_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for suite, methods in {
            "DocsNavigationR71Tests": (
                "testPhase4HeadingIdentitySurvivesRenameAndReorder",
                "testPhase4PinnedJumpResolvesAfterReflowAndRejectsStaleOwner",
                "testPhase4FindSeparatesDuplicateOccurrencesWithContextSnippets",
            ),
            "DocsStructureR73Tests": (
                "testPhase4UnifiedPageEntryRouteCoversChildAndCellReturn",
            ),
            "DocsStylesR74Tests": (
                "testPhase4DraftCancelAndLegacyResetPreserveDocument",
            ),
            "DocsInsertionWorkflowTests": (
                "testThreeNestedPagesUseLiveChildAndDistinctIDs",
                "testPageTwiceWithChildTypingAndReopen",
            ),
        }.items():
            for method in methods:
                case = (suite, method)
                self.assertIn(case, inventory)
                with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                    verify_results(summary, inventory, inventory - {case})

    def test_phase5_requires_individual_table_and_formula_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in (
            "testPhase5GridVisibleMenuBoundsAndAdaptiveSelectionTint",
            "testPhase5StructureMovePreservesRangeAndApplyGridPreservesSummaries",
            "testPhase5FormulaClampAndRowMovePreservesReferences",
            "testPhase5FormatCurrencyFillCopyClearAndFontCodeSync",
            "testPhase5CellSlashPageRouteAndCopyIsolation",
        ):
            case = ("DocsTablesR75Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_phase6_requires_individual_collection_and_record_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in (
            "testPhase6DirectCollectionCreationAndPendingInspection",
            "testPhase6PlacementLocalViewOrderAndIndependentViews",
            "testPhase6LegacyRecordBodyCompatibilityAndFutureSchemaRejection",
            "testPhase6RecordOriginRoundTripAndFilteredOutState",
            "testPhase6SummaryScopesAndBlueMiraPrivacyAcrossExports",
            "testPhase6CollectionSizingForZeroOneThreeFourItemsAndAddTile",
        ):
            case = ("DocsCollectionsR76Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_phase7_requires_individual_media_and_private_board_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in (
            "testPhase7OrderedPhotoBatchLoaderRespectsConcurrencyAndSelectionOrder",
            "testPhase7ThreePhotoRowAspectRatioAndSeparateLeavesPair",
            "testPhase7FileAvailabilityStatesAndSafeDisplayRename",
            "testPhase7PrivateBoardPreviewBoundsIncludeRotatedSquareAndKeepPreviousOnEmptyFlagFalse",
            "testPhase7PrivateBoardParentOnlySearchMatchesSameTitleBoardWithoutLibraryLeak",
        ):
            case = ("DocsMediaR77Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_phase8_requires_individual_planning_and_completed_results(self):
        root = Path(__file__).resolve().parents[1]
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in (
            "testPhase8DayTaskDestinationResolvesWithoutTemplateLookupOrImplicitDaily",
            "testPhase8CompletedTasksShareDayRuleAndIncludeUnscheduled",
            "testPhase8DailyTaskCountMatchesCompletedAndOpenPartitions",
        ):
            case = ("DocsPlanningR78Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

        planning = (root / "App/Sources/Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        calendar = (root / "App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        quick = (root / "App/Sources/Editor/DocsQuickEntry.swift").read_text(encoding="utf-8")
        sidebar = (root / "App/Sources/Editor/DocsInspectorSidebar.swift").read_text(encoding="utf-8")
        task_list = (root / "App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        editor = (root / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        contract = (root / "progress/docs-planning-contract.md").read_text(encoding="utf-8")
        for needle, text, label in (
            ("var requiresTemplateLookup: Bool", planning, "DocsDayTaskDestination.requiresTemplateLookup"),
            ("static func completed(", planning, "DocsPlannedTask.completed"),
            ("static func allCompleted(", planning, "DocsPlannedTask.allCompleted"),
            ("DocsTaskDestinationResolver.validate(", calendar, "DocsCalendarView pre-template validation"),
            ("guard let scheduled = row.details.scheduled, TextNoteDay(scheduled, zone: zone) == day", planning, "Test 25 scheduled recovery"),
            ("Completed tasks scheduled for \\(selectedDay.key)", calendar, "DocsCalendarView day completed section"),
            ("View All Completed Tasks", calendar, "DocsCalendarView all completed section"),
            ("isSelectedPageMissing", quick, "DocsQuickEntry stale page guard"),
            ('Label("Owner:', quick, "DocsQuickEntry explicit owner label"),
            ("Open (\\(openItems.count))", sidebar, "DocsInspectorSidebar Open tab count"),
            ("Completed (\\(completedItems.count))", sidebar, "DocsInspectorSidebar Completed tab count"),
            ("View Completed Tasks", task_list, "TextTaskList View Completed Tasks link"),
            ("Show in Document", task_list, "TextTaskList Show in Document label"),
            ("TaskCompletionNotice", editor, "TextDocumentEditorView completion undo banner"),
            ("View completed", editor, "TextDocumentEditorView View completed action"),
            ("Proposal only (not enabled)", contract, "docs-planning-contract unenabled new schema"),
        ):
            self.assertIn(needle, text, f"Missing Phase 08 invariant: {label}")

    def test_phase11_requires_both_responder_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in ("testPhase11CachedKeysFollowResponderAcrossPaneSwitch",
                       "testPhase11SlashAndFocusEscapeRespectCompositionAndInterruption"):
            case = ("TextKeyboardHistoryTests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_audit_followup_needs_distinct_hosted_receipts(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for case in (
            ("DocsInsertTests", "testAuditEachCommandFamilyHasDistinctIdentityAndCategoryRecovery"),
            ("DocsStructureR73Tests", "testAuditFoldInterruptionStopsDisplayLinkAndKeepsText"),
            ("DocsScopedExportTests", "testFolderPreparesAllRequiredAssetsBeforePublishingNotes"),
            ("DocsScopedExportTests", "testPrintGroupsOnlyContiguousPhotosAtOneAnchor"),
            ("DocsScopedExportTests", "testAuditArchiveRejectsFutureIncompleteAndCorruptSources"),
            ("DocsPrivateBoardHostedTests", "testAuditLegacyBoardRemapsNestedFilenameWithoutChangingLiteralTitle"),
            ("DocsSourceAndMathR79Tests", "testMarkdownFullGridRetainsOrderAndLastCell"),
            ("DocsWritingR72Tests", "testAuditCustomInkAndMixedHeadingReturn"),
        ):
            self.assertIn(case, inventory)
            with self.subTest(case=case), self.assertRaisesRegex(SystemExit, case[1]):
                verify_results(summary, inventory, inventory - {case})

    def test_phase11_requires_archive_restart_result(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        case = ("DocsScopedExportTests", "testPhase11RawDocumentToArchiveAndRestartKeepsCodeIdentity")
        self.assertIn(case, inventory)
        with self.assertRaisesRegex(SystemExit, case[1]):
            verify_results(summary, inventory, inventory - {case})

    def test_phase10_requires_individual_output_and_recovery_results(self):
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in (
            "testPhase10ReviewRefusesStaleRowsAndHiddenFilenames",
            "testPhase10TrailingBreakAndTallGridKeepLastPrintedLine",
            "testPhase10PreviewBytesAndCopyUseOnlyAcceptedScope",
            "testPhase10BundleRejectsShortAndMislabeledFiles",
            "testPhase10VerifiedArchiveRecoversAndKeepsEqualTitlePriorCopy",
            "testPhase10ArchiveRejectsFutureSchemaAndDanglingBoard",
            "testPhase10CapEdgesAndSameValuesWithNewRevision",
            "testPhase10PrivateBoardSurvivesIsolatedRestartEditAndReexport",
        ):
            case = ("DocsScopedExportTests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

    def test_phase9_requires_individual_code_math_and_markdown_results(self):
        root = Path(__file__).resolve().parents[1]
        inventory = test_inventory(Path(__file__).parent / "iOS")
        summary = dict(result="Passed", passedTests=len(inventory), failedTests=0, skippedTests=0)
        for method in (
            "testPhase9CodeLanguageAndThemeCatalogMatchAll37And19Entries",
            "testPhase9UnknownCodeLanguageAndThemeRoundTripAndFallback",
            "testPhase9EquationRecoveryPreservesValidSourceAndDynamicFences",
            "testPhase9MarkdownImportStagesEditableDocWithoutFetchingAssets",
        ):
            case = ("DocsSourceAndMathR79Tests", method)
            self.assertIn(case, inventory)
            with self.subTest(method=method), self.assertRaisesRegex(SystemExit, method):
                verify_results(summary, inventory, inventory - {case})

        catalog = (root / "Packages/VeritasKit/Sources/DocumentModel/DocsCodeCatalog.swift").read_text(encoding="utf-8")
        md_parser = (root / "Packages/VeritasKit/Sources/FileParsers/MarkdownImporter.swift").read_text(encoding="utf-8")
        source_ui = (root / "App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        md_bridge = (root / "App/Sources/DocumentIO/DocsMarkdownImportBridge.swift").read_text(encoding="utf-8")
        editor = (root / "App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        contract = (root / "progress/docs-mermaid-and-code-contract.md").read_text(encoding="utf-8")
        for needle, text, label in (
            ('"Visual Basic.NET"', catalog, "DocsCodeLanguage exact CSV label"),
            ('"Tokyo Night Storm"', catalog, "DocsCodeTheme exact CSV label"),
            ('"Darcula"', catalog, "DocsCodeTheme Darcula"),
            ('"Dracula"', catalog, "DocsCodeTheme Dracula"),
            ("sanitizedFence", catalog, "DocsCodeLanguage fence sanitizer"),
            ("isMarkdownExtension", md_parser, "MarkdownImporter extension check"),
            ("offline import", md_parser, "MarkdownImporter offline image guard"),
            ("DocsSynchronizedCodeEditor", source_ui, "Synchronized wrapped code gutter"),
            ("Last valid preview", source_ui, "Equation last valid preview badge"),
            ("DocsMarkdownImportSheet", md_bridge, "Isolated Docs Markdown import sheet"),
            ("DocsPendingInstallationRetryBanner", editor, "Pending insertion retry banner"),
            ("Import Markdown…", editor, "Modern Docs Markdown import menu item"),
            ("Proposal only (NOT enabled)", contract, "Mermaid unenabled proposal boundary"),
        ):
            self.assertIn(needle, text, f"Missing Phase 09 invariant: {label}")

    def test_docs_acceptance_inventory(self):
        expected = test_inventory(Path(__file__).parent / "iOS")
        for method in ("testCoverOnlyConsumesMatchingFinalLineFromSlash",
                       "testTabsKeepCompactAndAccessibilityMenu"):
            self.assertIn(("DocsRowsAndMediaTests", method), expected)
        for name in ["DocsPageTests", "DocsBlockOrganizerTests", "DocsInsertTests",
                     "DocsOpeningTests", "DocsTableTests", "DocsAcceptanceTests", "DocsInsertionWorkflowTests",
                     "TextStressTests", "TextStorageIntegrationTests", "TextKeyboardHistoryTests",
                     "DocsNavigationRailTests", "DocsFoldersTests", "DocsNavigationStateTests",
                     "DocsQuickOpenTests", "DocsPlanningTests", "DocsWritingRetrievalTests",
                     "DocsRowsAndMediaTests", "DocsScopedExportTests", "DocsProjectWorkflowTests"]:
            self.assertIn(name, {suite for suite, _ in expected})

    def test_break_gutter_has_no_idle_scissors_and_exposes_selection_actions(self):
        source = Path("App/Sources/Editor/TextBoardViews.swift").read_text(encoding="utf-8")
        card = source.split("struct TextBreakCard: View", 1)[1]
        self.assertNotIn("scissors", card)
        self.assertNotIn("Menu", card)
        self.assertNotIn("Image(systemName", card)
        self.assertIn('.accessibilityLabel("Page break")', card)
        self.assertIn(".accessibilityAction { select() }", card)
        self.assertIn('.accessibilityAction(named: Text("Remove page break")) { remove() }', card)
        self.assertIn("allowsHitTesting(false)", card)
        editor = Path("App/Sources/Editor/TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("select: { _ = selectInlineReturning(blockID: id) }", editor)

    def test_require_compatible_ipad(self):
        device = dict(name="iPad Pro", isAvailable=True, state="Shutdown", udid="ipad")
        choices = {"runtime.iOS-16-4": [device], "runtime.iOS-26-1": [
            dict(device, name="iPhone", udid="phone"), dict(device, isAvailable=False)]}
        with self.assertRaises(SystemExit):
            choose_ipad(choices)
        choices["runtime.iOS-17-5"] = [device]
        self.assertEqual(choose_ipad(choices), "ipad")

    def test_missing_handover_blocks_code_not_docs(self):
        for path in ("App/Sources/New.swift", "Packages/Library.swift", "project.yml"):
            with self.assertRaises(SystemExit):
                verify_report([path], {"LS-10"})
        verify_report(["Regression/README.md"], set())
