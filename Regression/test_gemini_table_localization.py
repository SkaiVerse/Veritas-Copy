import json
from pathlib import Path
import re
import unittest

LOCALES = {
    "en", "de", "es", "fr", "hu", "it", "ja", "ko", "pl", "pt-BR", "vi", "zh-Hans", "zh-Hant"
}

EXISTING_TABLE_KEYS = ["Back", "Bold", "Cancel", "Done", "Select Block"]

NEW_TABLE_KEYS = [
    "Select Range",
    "Copy Cells",
    "1 represents 100%.",
    "Add Column",
    "Add Row",
    "All Cells",
    "All Rows",
    "Apply",
    "At least two data rows required.",
    "Automatic",
    "Calculate",
    "Calculate Selection",
    "Cell Format",
    "Cell Style",
    "Cell fill",
    "Cell formatting",
    "Changing currency does not convert amounts.",
    "Clear Cell Formatting",
    "Clear Cell Style",
    "Clear Contents",
    "Clear Selection",
    "Clear the formula before creating a page.",
    "Clipboard",
    "Close",
    "Column",
    "Column Summary Footer",
    "Convert Table to Collection…",
    "Copy Formulas",
    "Copy Values",
    "Custom…",
    "Cycle alignment",
    "Delete Table",
    "Discard",
    "Discard table formatting?",
    "Duplicate Table",
    "Edit formula",
    "Equalize All Columns",
    "Format",
    "From Here",
    "Group Thousands",
    "Header Column",
    "Header Row",
    "Insert Column",
    "Insert Row",
    "Insert row or column",
    "Keep Editing",
    "Keep First Row Fixed",
    "Mixed",
    "No pages in this document",
    "None",
    "Reset Column Size",
    "Reset Column Width",
    "Reset Table Appearance",
    "Select Cells",
    "Select Table",
    "Select a single column or cell.",
    "Selected cell preview",
    "Selection changed or locked. Reopen Format.",
    "Sort",
    "Style",
    "Write Below",
]

EXPECTED_COUNTS = {
    "App/Sources/Editor/DocsTableBar.swift": 53,
    "App/Sources/Editor/DocsTableFormat.swift": 35,
    "App/Sources/Editor/DocsTableInspector.swift": 31,
    "App/Sources/Editor/DocsFormulaBar.swift": 19,
    "App/Sources/Editor/DocsTableGrid.swift": 1,
}

BATCH07_C3_KEYS = [
    "All functions", "Alternating Row Color", "Apply formula", "Calculating…",
    "Cancel formula", "Cell Fill Color", "Cell Formatting", "Center",
    "Copy formula source", "Currency", "Custom Color", "Default Font",
    "Discard this formula draft?", "Font", "Grid Color", "Header Color",
    "Imported formula", "Justified", "Move formula panel", "Number",
    "Off", "On", "Percent", "Plain Text", "Replace", "Replace Excel formula?",
    "Reset position", "Separate reference grid", "Summary row",
    "Table changed or locked. Copy and reopen.", "Text Color",
    "This replaces the original expression and its cached result.", "Underline",
]

BATCH07_BAR_KEYS = [
    "Above", "Ascending", "Average", "Below", "Count", "Descending",
    "Done selecting", "Edit cell", "Finish table editing", "Left",
    "Lock Table", "Locked", "Maximum", "Median", "Minimum", "Mode",
    "Nonempty", "Open page", "Product", "Right", "Select Column",
    "Select Row", "Sum", "Table", "Tap a value to copy", "Unlock Table", "Unlocked",
]

BATCH07_INSPECTOR_KEYS = [
    "Actions",
    "Add Content",
    "Cell",
    "Column Width & Table Style",
    "Confirm",
    "Copy",
    "Cut",
    "Edit Table",
    "Finish Selecting Range",
    "Header",
    "Insert Column Left",
    "Insert Formula",
    "Insert Row Above",
    "Link to Page",
    "Open Page",
    "Page",
    "Paste",
    "Paste requires a rectangle",
    "Remove from Cell",
    "Removes the entire table. You can undo this.",
    "Row",
    "Select Range",
    "Sort Ascending (1, 2, 3…)",
    "Sort Descending (3, 2, 1…)",
    "Table Style",
    "Text",
    "Values and formulas stay in place.",
]

# Verified exact format/control pairings that must stay wrapped and destructive where required.
EXPECTED_WRAPPED_CONTROLS = {
    "App/Sources/Editor/DocsTableBar.swift": [
        'Button(DocsStrings.label("Select Table"))',
        'Button(DocsStrings.label("Select Block"))',
        'Button(DocsStrings.label("All Cells"))',
        'Button(DocsStrings.label("Write Below"))',
        '.accessibilityLabel(DocsStrings.label("Cell formatting"))',
        'Button(DocsStrings.label("Insert Row"))',
        'Button(DocsStrings.label("Insert Column"))',
        '.accessibilityLabel(DocsStrings.label("Insert row or column"))',
        'Label(DocsStrings.label("Style"), systemImage: "paintbrush")',
        'Button(DocsStrings.label("Format"), systemImage: "number")',
        'Button(DocsStrings.label("Add Row"), systemImage: "plus")',
        'Button(DocsStrings.label("Add Column"), systemImage: "plus")',
        '.accessibilityLabel(DocsStrings.label("Delete Table"))',
        'Button(DocsStrings.label("Select Cells"), systemImage:',
        'Button(DocsStrings.label("Clear Selection"))',
        'Button(DocsStrings.label("Done"))',
        '.accessibilityLabel(DocsStrings.label("Edit formula"))',
        'Button(DocsStrings.label("Automatic"))',
        'Button(DocsStrings.label("Custom…"))',
        '.accessibilityLabel(DocsStrings.label("Cell fill"))',
        '.accessibilityLabel(DocsStrings.label("Bold"))',
        '.accessibilityLabel(DocsStrings.label("Cycle alignment"))',
        'Button(DocsStrings.label("Duplicate Table"))',
        'Button(DocsStrings.label("Convert Table to Collection…"))',
        'Button(DocsStrings.label("Delete Table"), role: .destructive, action: requestTableRemoval)',
        'Button(DocsStrings.label("Copy Values"))',
        'Button(DocsStrings.label("Copy Formulas"))',
        'Button(DocsStrings.label("Clear Cell Formatting"))',
        'Button(DocsStrings.label("Clear Contents"), role: .destructive)',
        'Label(DocsStrings.label("Clipboard"), systemImage: "doc.on.clipboard")',
        'Button(DocsStrings.label("Reset Column Width"))',
        'Button(DocsStrings.label("Equalize All Columns"))',
        'Menu(DocsStrings.label("Sort"))',
        'Text(DocsStrings.label("Select a single column or cell."))',
        'Text(DocsStrings.label("At least two data rows required."))',
        'Section(DocsStrings.label("All Rows"))',
        'Section(DocsStrings.label("Keep First Row Fixed"))',
        'Button(DocsStrings.label("Calculate Selection"))',
        'Section(DocsStrings.label("From Here"))',
        'Menu(DocsStrings.label("Column Summary Footer"))',
        'Label(DocsStrings.label("None"), systemImage: "checkmark")',
        'Text(DocsStrings.label("None"))',
        'Label(DocsStrings.label("Calculate"), systemImage: "sum")',
        'Button(DocsStrings.label("Cancel"), role: .cancel)',
    ],
    "App/Sources/Editor/DocsTableFormat.swift": [
        '.accessibilityLabel(DocsStrings.label("Back"))',
        '.accessibilityLabel(DocsStrings.label("Close"))',
        'Label(DocsStrings.label("Selection changed or locked. Reopen Format."), systemImage: "lock")',
        'Button(DocsStrings.label("Cancel"), action: cancel).keyboardShortcut(.cancelAction)',
        'Button(DocsStrings.label("Apply"))',
        '.confirmationDialog(DocsStrings.label("Discard table formatting?"), isPresented: $discard, titleVisibility: .visible)',
        'Button(DocsStrings.label("Discard"), role: .destructive, action: cancel)',
        'Button(DocsStrings.label("Keep Editing"), role: .cancel)',
        '.accessibilityLabel(DocsStrings.label("Selected cell preview"))',
        'Text(DocsStrings.label("Cell Format"))',
        'Text(DocsStrings.label("Cell Style"))',
        'Button(DocsStrings.label("Clear Cell Style"))',
        'Text(DocsStrings.label("Mixed"))',
        'Toggle(DocsStrings.label("Group Thousands"), isOn:',
        'Button(DocsStrings.label("Cancel"))',
        'Text(DocsStrings.label("Changing currency does not convert amounts."))',
        'Text(DocsStrings.label("1 represents 100%."))',
        'Label(DocsStrings.label("Header Row"), systemImage:',
        'Label(DocsStrings.label("Header Column"), systemImage:',
        'Button(DocsStrings.label("Reset Table Appearance"))',
        'Picker(DocsStrings.label("Column"), selection: $column)',
        'Button(DocsStrings.label("Reset Column Size"))',
        'Button(DocsStrings.label("Equalize All Columns"))',
        'Button(DocsStrings.label("Automatic"))',
    ],
    "App/Sources/Editor/DocsTableInspector.swift": [
        'Button(DocsStrings.label("Cancel"), role: .cancel)',
        '.accessibilityLabel(DocsStrings.label("Back"))',
        '.accessibilityLabel(DocsStrings.label("Close"))',
        'Text(DocsStrings.label("No pages in this document"))',
        'Text(DocsStrings.label("Clear the formula before creating a page."))',
        'Text(DocsStrings.label("Select a single column or cell."))',
        'Toggle(DocsStrings.label("Keep First Row Fixed"), isOn:',
    ],
    "App/Sources/Editor/DocsFormulaBar.swift": [
        '.accessibilityLabel(DocsStrings.label("Cancel formula"))',
        '.accessibilityLabel(DocsStrings.label("Apply formula"))',
        '.accessibilityLabel(DocsStrings.label("Move formula panel"))',
        '.accessibilityLabel(DocsStrings.label("Copy formula source"))',
        'Button(DocsStrings.label("Replace"), role: .destructive, action: save)',
    ],
    "App/Sources/Editor/DocsTableGrid.swift": [
        '.accessibilityLabel(DocsStrings.label("Summary row"))',
    ],
}

WRAP_RE = re.compile(r'DocsStrings\.label\("((?:\\.|[^"\\])*)"\)')
PLACEHOLDER_RE = re.compile(r"%(?:\d+\$)?[+#0\- ]*\d*(?:\.\d+)?(?:ll|l|h)?[@dDuUxXoOfeEgGcCsSp]")


def _reject_duplicate_keys(pairs):
    out = {}
    for key, value in pairs:
        if key in out:
            raise AssertionError(f"Duplicate JSON key: {key}")
        out[key] = value
    return out


class GeminiTableLocalizationTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(__file__).resolve().parent.parent
        raw = (self.root / "App/Docs.xcstrings").read_bytes()
        # Git stores LF and may check out CRLF on Windows (text=auto).
        self.assertNotIn(b"\r", raw.replace(b"\r\n", b""), "Unexpected bare CR")
        self.assertGreater(raw.count(b"\n"), 0)
        self.assertIn(raw.count(b"\r\n"), (0, raw.count(b"\n")), "Mixed line endings")
        self.catalog = json.loads(raw.decode("utf-8"), object_pairs_hook=_reject_duplicate_keys)
        self.strings = self.catalog["strings"]

    def test_table_catalog_keys_cover_all_13_locales_and_preserve_schema(self):
        self.assertEqual(self.catalog["sourceLanguage"], "en")
        all_keys = EXISTING_TABLE_KEYS + NEW_TABLE_KEYS + BATCH07_INSPECTOR_KEYS + BATCH07_BAR_KEYS + BATCH07_C3_KEYS
        self.assertEqual(len(NEW_TABLE_KEYS), 61)
        self.assertEqual(len(set(NEW_TABLE_KEYS)), 61)
        self.assertEqual(len(BATCH07_INSPECTOR_KEYS), 27)
        self.assertEqual(len(BATCH07_BAR_KEYS), 27)
        self.assertEqual(len(BATCH07_C3_KEYS), 33)
        self.assertGreaterEqual(len(self.strings), 313)

        for key in all_keys:
            self.assertIn(key, self.strings, f"Missing catalog key: {key!r}")
            entry = self.strings[key]
            self.assertEqual(entry.get("extractionState"), "manual", key)
            locs = entry["localizations"]
            self.assertEqual(set(locs.keys()), LOCALES, key)
            self.assertEqual(locs["en"]["stringUnit"]["value"], key, key)
            en_placeholders = sorted(PLACEHOLDER_RE.findall(key.replace("%%", "")))
            en_digits = re.findall(r"\d+%?", key)
            for loc in LOCALES:
                self.assertEqual(set(locs[loc].keys()), {"stringUnit"}, f"{key}/{loc}")
                unit = locs[loc]["stringUnit"]
                self.assertEqual(unit.get("state"), "translated", f"{key}/{loc}")
                val = unit["value"]
                self.assertTrue(val.strip(), f"Empty translation for {key}/{loc}")
                self.assertEqual(val, val.strip(), f"Leading/trailing whitespace for {key}/{loc}")
                self.assertEqual(sorted(PLACEHOLDER_RE.findall(val.replace("%%", ""))), en_placeholders, f"{key}/{loc}")
                if key.endswith("…"):
                    self.assertTrue(val.endswith("…"), f"Missing ellipsis for {key}/{loc}: {val}")
                if key.endswith("?"):
                    self.assertTrue(val.endswith(("?", "？")), f"Missing question mark for {key}/{loc}: {val}")
                if key.endswith("."):
                    self.assertTrue(val.endswith((".", "。", "．")), f"Missing period for {key}/{loc}: {val}")
                compact = re.sub(r"[\s\u00a0]+", "", val)
                for tok in en_digits:
                    self.assertIn(tok, compact, f"Missing token {tok} for {key}/{loc}: {val}")
                if loc != "en" and key in NEW_TABLE_KEYS and key not in {"Format", "Style"}:
                    self.assertNotEqual(val, key, f"Untranslated English fallback for {key}/{loc}")
                if loc != "en" and key in BATCH07_INSPECTOR_KEYS:
                    cognates = {"Actions": {"fr"}, "Page": {"fr"}, "Text": {"de"}}
                    if loc not in cognates.get(key, set()):
                        self.assertNotEqual(val, key, f"Untranslated English fallback for {key}/{loc}")
                if loc != "en" and key in BATCH07_BAR_KEYS:
                    cognates = {
                        "Maximum": {"de", "fr", "hu"},
                        "Median": {"de", "pl"},
                        "Minimum": {"de", "fr", "hu", "pl"},
                        "Mode": {"fr"},
                    }
                    if loc not in cognates.get(key, set()):
                        self.assertNotEqual(val, key, f"Untranslated English fallback for {key}/{loc}")
                if loc != "en" and key in BATCH07_C3_KEYS:
                    cognates = {"Font": {"it"}}
                    if loc not in cognates.get(key, set()):
                        self.assertNotEqual(val, key, f"Untranslated English fallback for {key}/{loc}")

    def test_clear_vs_delete_and_row_vs_column_stay_distinct(self):
        for loc in LOCALES:
            clear_contents = self.strings["Clear Contents"]["localizations"][loc]["stringUnit"]["value"]
            delete_table = self.strings["Delete Table"]["localizations"][loc]["stringUnit"]["value"]
            self.assertNotEqual(clear_contents, delete_table, loc)
            add_row = self.strings["Add Row"]["localizations"][loc]["stringUnit"]["value"]
            add_col = self.strings["Add Column"]["localizations"][loc]["stringUnit"]["value"]
            self.assertNotEqual(add_row, add_col, loc)
            hdr_row = self.strings["Header Row"]["localizations"][loc]["stringUnit"]["value"]
            hdr_col = self.strings["Header Column"]["localizations"][loc]["stringUnit"]["value"]
            self.assertNotEqual(hdr_row, hdr_col, loc)

    def test_table_files_wrap_expected_fixed_controls_and_preserve_pins(self):
        used_keys = set()
        total_wrapped = 0
        for rel, expected_count in EXPECTED_COUNTS.items():
            src = (self.root / rel).read_text(encoding="utf-8")
            keys = [json.loads(f'"{m}"') for m in WRAP_RE.findall(src)]
            self.assertEqual(len(keys), expected_count, rel)
            total_wrapped += len(keys)
            for key in keys:
                self.assertIn(key, self.strings, f"{rel}: missing key {key!r}")
                used_keys.add(key)
            for snippet in EXPECTED_WRAPPED_CONTROLS[rel]:
                self.assertIn(snippet, src, f"{rel}: missing {snippet}")

        self.assertEqual(total_wrapped, sum(EXPECTED_COUNTS.values()))
        self.assertTrue(set(EXISTING_TABLE_KEYS + NEW_TABLE_KEYS).issubset(used_keys))
        self.assertTrue(used_keys.issubset(set(EXISTING_TABLE_KEYS + NEW_TABLE_KEYS + BATCH07_INSPECTOR_KEYS + BATCH07_BAR_KEYS + BATCH07_C3_KEYS)))

        bar = (self.root / "App/Sources/Editor/DocsTableBar.swift").read_text(encoding="utf-8")
        # Preserve action routes, icon toggle and non-destructive copy intent.
        self.assertIn('Button(DocsStrings.label("Select Range"), systemImage: mode == .range ? "checkmark.rectangle" : "rectangle.dashed")', bar)
        self.assertIn('Button(DocsStrings.label("Copy Cells")) { perform(.copyCells(cut: false)) }', bar)
        self.assertNotIn('Button("Select Range"', bar)
        self.assertNotIn('Button("Copy Cells"', bar)

        inspector = (self.root / "App/Sources/Editor/DocsTableInspector.swift").read_text(encoding="utf-8")
        main = inspector.split("private var main: some View", 1)[1].split("private var select: some View", 1)[0]
        self.assertEqual(
            [line.strip().split('"')[1] for line in main.splitlines() if line.strip().startswith("tile(")],
            ["Edit Table", "Select Cells", "Format"],
        )
        self.assertLess(main.index('row("Clear Cell Contents"'), main.index('row("Delete Table"'))
