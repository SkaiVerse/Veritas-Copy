import json
from pathlib import Path
import re
import unittest
from simulator import test_inventory

LANGUAGES = set("en de es fr hu it ja ko pl pt-BR vi zh-Hans zh-Hant".split())
INDEXED_FMT_RE = re.compile(r"%([1-9]\d*\$(?:@|lld))")


def _no_duplicate_keys(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise AssertionError(f"Duplicate JSON key: {key}")
        obj[key] = value
    return obj


def _extract_format_signature(text):
    cleaned = text.replace("%%", "")
    tokens = INDEXED_FMT_RE.findall(cleaned)
    leftover = INDEXED_FMT_RE.sub("", cleaned)
    if "%" in leftover:
        raise AssertionError(f"Unexpected unindexed or malformed format specifier in: {text!r}")
    indices = sorted(int(token.split("$", 1)[0]) for token in tokens)
    if indices and indices != list(range(1, len(indices) + 1)):
        raise AssertionError(f"Non-contiguous format placeholder indices {indices} in: {text!r}")
    return sorted(tokens)


def _decode_swift_string(raw):
    out = []
    i = 0
    while i < len(raw):
        ch = raw[i]
        if ch == "\\" and i + 1 < len(raw):
            nxt = raw[i + 1]
            if nxt in ('"', "\\", "'"):
                out.append(nxt)
            elif nxt == "n":
                out.append("\n")
            elif nxt == "t":
                out.append("\t")
            else:
                out.append(raw[i:i + 2])
            i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def _extract_docs_label_keys(text):
    """Extract all string literals from the first argument of every DocsStrings.label(...) call,
    including ternary expressions and escaped quotes."""
    keys = set()
    needle = "DocsStrings.label("
    idx = 0
    while True:
        start = text.find(needle, idx)
        if start < 0:
            break
        pos = start + len(needle)
        depth = 1
        in_first_arg = True
        while pos < len(text) and depth > 0:
            ch = text[pos]
            if ch == '"':
                end = pos + 1
                while end < len(text):
                    if text[end] == "\\" and end + 1 < len(text):
                        end += 2
                    elif text[end] == '"':
                        break
                    else:
                        end += 1
                if in_first_arg:
                    keys.add(_decode_swift_string(text[pos + 1:end]))
                pos = end + 1
                continue
            if ch == "/" and pos + 1 < len(text) and text[pos + 1] == "/":
                nl = text.find("\n", pos)
                pos = len(text) if nl < 0 else nl + 1
                continue
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            elif ch == "," and depth == 1:
                in_first_arg = False
            pos += 1
        idx = pos
    return keys


def _braced_block_after(text, marker):
    start = text.index(marker)
    brace = text.index("{", start + len(marker))
    depth = 0
    pos = brace
    while pos < len(text):
        ch = text[pos]
        if ch == '"':
            pos += 1
            while pos < len(text):
                if text[pos] == "\\" and pos + 1 < len(text):
                    pos += 2
                elif text[pos] == '"':
                    pos += 1
                    break
                else:
                    pos += 1
            continue
        if ch == "/" and pos + 1 < len(text) and text[pos + 1] == "/":
            nl = text.find("\n", pos)
            pos = len(text) if nl < 0 else nl + 1
            continue
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return brace, pos + 1
        pos += 1
    raise AssertionError(f"Unclosed block after {marker!r}")


class DocsTemplatePresentationPortableTests(unittest.TestCase):
    def test_gallery_uses_shared_presentation_state_and_protects_feedback(self):
        root = Path(__file__).resolve().parent.parent
        helper = (root / "App/Sources/Editor/DocsTemplatePresentation.swift").read_text(encoding="utf-8")
        source = (root / "App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        m6c = source.split("// MARK: - M6c", 1)[1]
        gallery = source.split("struct DocsTemplateGallerySheet", 1)[1]
        preview = source.split("private struct DocsTemplatePreview", 1)[1].split("private struct DocsTemplateThumbnail", 1)[0]

        self.assertIn("enum DocsTemplatePresentation", helper)
        self.assertIn("DocsTemplatePresentation.galleryState(", gallery)
        self.assertIn("DocsTemplatePresentation.sortSources(", gallery)
        self.assertIn("DocsTemplatePresentation.personalDisplayTitle(", gallery)
        self.assertIn("DocsTemplatePresentation.errorMessage(for:", gallery)
        self.assertIn("DocsTemplatePresentation.shouldRefreshAfterError(", helper)
        self.assertIn("case .fail(let failure, let shouldRefresh)", gallery)
        self.assertIn("DocsTemplatePresentation.hasFormulas(in:", preview)
        self.assertIn("DocsTemplatePresentation.assetCountsLabel(", preview)
        self.assertIn("DocsTemplatePresentation.previewNavigationTitle(", preview)
        self.assertIn("previewLoad.complete(", gallery)
        self.assertIn("previewLoad.start(sourceID:", gallery)
        self.assertIn("previewLoad.cancel()", gallery)
        self.assertIn(".task(id: previewLoad.active) { [request = previewLoad.active] in", gallery)
        self.assertIn("guard !Task.isCancelled, let request, previewLoad.active == request", gallery)
        self.assertIn("guard sample === candidate", gallery)
        self.assertNotIn("if loading == id { loading = nil }", gallery)
        self.assertNotIn("defer { if loading == id", gallery)
        self.assertIn('DocsStrings.label("Preview")', gallery)
        self.assertNotIn('Text("Use")', m6c)
        self.assertNotIn("Some Text Notes could not be read.", m6c)
        self.assertNotIn(".uppercased()", m6c)
        self.assertIn(".textCase(.uppercase)", gallery)
        self.assertIn('DocsStrings.label("Clear Search")', gallery)
        self.assertIn("case .emptyLibrary:", gallery)
        self.assertIn("case .incomplete(let count):", gallery)
        self.assertIn("case .noMatches:", gallery)
        self.assertNotIn("case .allReadsFailed:", gallery)
        self.assertNotIn("allReadsFailed", helper)
        self.assertIn("readFailureCount == 0", helper)
        self.assertIn(".task(id: scanAttempt) { [attempt = scanAttempt] in", gallery)
        self.assertIn("scanAttempt == attempt", gallery)

        # Ensure sortSources preserves baseline raw-title localizedStandardCompare ordering.
        sort_start, sort_end = _braced_block_after(helper, "static func sortSources(")
        sort_fn = helper[sort_start:sort_end]
        sort_sig = helper[helper.index("static func sortSources("):sort_start]
        self.assertNotIn("bundle:", sort_sig)
        self.assertNotIn("locale:", sort_sig)
        self.assertIn(".localizedStandardCompare(", sort_fn)
        self.assertIn(".orderedSame", sort_fn)
        self.assertIn("lhs.id.uuidString < rhs.id.uuidString", sort_fn)
        self.assertNotIn("personalDisplayTitle(", sort_fn)
        self.assertNotIn(".widthInsensitive", sort_fn)
        self.assertNotIn(".forcedOrdering", sort_fn)

        # Ensure filterBuiltIns deduplicates by descriptor ID using a Set.
        fb_start, fb_end = _braced_block_after(helper, "static func filterBuiltIns(")
        filter_fn = helper[fb_start:fb_end]
        self.assertIn("Set<String>", filter_fn)
        self.assertIn(".insert(item.id).inserted", filter_fn)
        self.assertIn(".diacriticInsensitive", helper)
        self.assertIn(".widthInsensitive", helper)
        self.assertIn("DocsTemplatePresentation.cardWidth(", gallery)
        self.assertIn("DocsTemplatePresentation.cardLineLimit(", gallery)
        self.assertIn("DocsTemplatePresentation.showsShelfScrollIndicators(", gallery)
        self.assertIn("ViewThatFits(in: .horizontal)", gallery)
        self.assertIn(".accessibilityAddTraits(.isHeader)", gallery)
        self.assertIn(".accessibilityAddTraits(row.heading ? .isHeader : [])", preview)
        self.assertIn('DocsStrings.label("Empty cell")', preview)
        self.assertIn('DocsStrings.label("Header row")', preview)
        self.assertIn("onStaleSource:", gallery)
        self.assertIn("DocsTemplatePresentation.stalePreviewDecision(", gallery)
        self.assertIn("context: .designation", gallery)
        self.assertIn("context: .preview", gallery)
        self.assertIn(".disabled(inserting || destinationStale)", preview)
        self.assertIn("guard decision.shouldExit else { return }", gallery)
        self.assertIn("guard !inserting, !destinationStale else { return }", preview)
        self.assertNotIn("result: .failure(", gallery)
        self.assertIn("DocsTemplatePreviewLoadResult<VeritasDocument>.failure(error)", gallery)
        self.assertNotIn("onStale: refreshPersonalSources", gallery)

        # Ensure source validation and destination insertion errors stay strictly separated.
        task_start, task_end = _braced_block_after(preview, ".task(id: inserting)")
        task_block = preview[task_start:task_end]
        catches = task_block.split("} catch {")
        self.assertEqual(len(catches), 3, "Expected separate source and insertion catch blocks")
        self.assertIn("context: .source", catches[1])
        self.assertIn("onStaleSource(sample, outcome.message)", catches[1])
        self.assertIn("context: .insertion", catches[2])
        self.assertNotIn("onStaleSource", catches[2])
        self.assertIn("destinationStale = outcome.disableRetry", catches[2])
        button_action = preview.split("guard !inserting, !destinationStale else { return }", 1)[1].split("} label:", 1)[0]
        _, personal_branch_end = _braced_block_after(button_action, "if sample.document.isContentTemplate == true")
        else_start, else_end = _braced_block_after(button_action[personal_branch_end:], "else")
        built_in_branch = button_action[personal_branch_end + else_start:personal_branch_end + else_end]
        self.assertIn("context: .insertion", built_in_branch)
        self.assertIn("destinationStale = outcome.disableRetry", built_in_branch)
        self.assertNotIn("onStaleSource", built_in_branch)

        self.assertIn("table.hasHeaderRow && row == 0", preview)
        self.assertIn(".accessibilityAddTraits(isHeaderRow ? .isHeader : [])", preview)
        self.assertIn(".accessibilityHidden(previewLoad.isLoading)", gallery)
        self.assertLess(gallery.index(".accessibilityHidden(previewLoad.isLoading)"), gallery.index(".overlay {"))
        self.assertIn(".accessibilityAddTraits(.isModal)", gallery)
        self.assertIn("onCancel: { dismiss() }", gallery)

        # Ensure the truncated-table caption sits strictly after the closing brace of ScrollView(.horizontal).
        grid = preview.split("private func previewGrid(", 1)[1]
        _, scroll_end = _braced_block_after(grid, "ScrollView(.horizontal)")
        self.assertNotIn("Preview shows up to 12 rows", grid[:scroll_end])
        self.assertIn("Preview shows up to 12 rows", grid[scroll_end:])

    def test_template_catalog_entries_and_placeholders_cover_all_locales(self):
        root = Path(__file__).resolve().parent.parent
        raw_catalog = json.loads(
            (root / "App/Docs.xcstrings").read_text(encoding="utf-8"),
            object_pairs_hook=_no_duplicate_keys,
        )
        self.assertEqual(raw_catalog.get("sourceLanguage"), "en")
        catalog = raw_catalog["strings"]
        model = (root / "Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        helper = (root / "App/Sources/Editor/DocsTemplatePresentation.swift").read_text(encoding="utf-8")
        source = (root / "App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        m6c = source.split("// MARK: - M6c", 1)[1]

        categories = re.findall(r'case \w+ = "([^"]+)"', model.split("public enum DocsTemplateCategory", 1)[1].split("}", 1)[0])
        self.assertEqual(len(categories), 3)

        descriptors = list(re.finditer(
            r'DocsTemplateCardDescriptor\(\s*id:\s*"([^"]+)",\s*title:\s*"([^"]+)",\s*category:\s*\.\w+,\s*summary:\s*"([^"]+)",\s*previewLines:\s*\[([^\]]+)\]',
            model
        ))
        self.assertEqual(len(descriptors), 12)
        descriptor_keys = set(categories)
        for match in descriptors:
            descriptor_keys.add(match.group(2))
            descriptor_keys.add(match.group(3))
            descriptor_keys.update(re.findall(r'"([^"]+)"', match.group(4)))

        code_keys = _extract_docs_label_keys(helper) | _extract_docs_label_keys(m6c)
        for expected_key in (
            "Inserting…",
            "Insert Example",
            "Use Template",
            "Stop Using as Template",
            "Use This Note as Template",
            "No loaded saved templates match your search.",
            "Could not finish checking saved templates.",
        ):
            self.assertIn(expected_key, code_keys)

        required = descriptor_keys | code_keys
        missing = sorted(required - set(catalog))
        self.assertEqual(missing, [], f"Missing App/Docs.xcstrings keys: {missing}")

        for key in sorted(required):
            item = catalog[key]
            self.assertEqual(item.get("extractionState"), "manual", key)
            entry = item["localizations"]
            self.assertEqual(set(entry), LANGUAGES, key)
            self.assertEqual(entry["en"]["stringUnit"]["value"], key, key)
            expected_tokens = _extract_format_signature(key)
            for lang, payload in entry.items():
                self.assertEqual(set(payload.keys()), {"stringUnit"}, f"{key} [{lang}]")
                unit = payload["stringUnit"]
                self.assertEqual(unit.get("state"), "translated", f"{key} [{lang}]")
                value = unit["value"]
                self.assertTrue(value.strip(), f"{key} [{lang}] empty")
                self.assertEqual(_extract_format_signature(value), expected_tokens, f"{key} [{lang}] placeholder mismatch")

    def test_native_template_presentation_suite_is_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        source = (ios_dir / "DocsTemplatePresentationTests.swift").read_text(encoding="utf-8")
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", source)))
        self.assertGreaterEqual(len(declared), 10)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("DocsTemplatePresentationTests", method), inventory)

        # G20: previewNavigationTitle rejects empty/whitespace displayTitle overrides.
        helper = (Path(__file__).resolve().parent.parent / "App/Sources/Editor/DocsTemplatePresentation.swift").read_text(encoding="utf-8")
        self.assertIn("!displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty", helper)
