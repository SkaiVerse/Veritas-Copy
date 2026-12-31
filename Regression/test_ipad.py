import plistlib
from pathlib import Path
import tempfile
import unittest

from check_ipad import check


class IPadPackagingTests(unittest.TestCase):
    def test_built_metadata_rejects_universal_iphone_or_missing_family(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "Info.plist"
            for fmt in (plistlib.FMT_BINARY, plistlib.FMT_XML):
                for family in ([2], [1, 2], [1], [], "2", None):
                    data = {"CFBundleIdentifier": "com.veritas.notes"}
                    if family is not None:
                        data["UIDeviceFamily"] = family
                    path.write_bytes(plistlib.dumps(data, fmt=fmt))
                    if family == [2]:
                        check(path)
                    else:
                        with self.assertRaises(SystemExit):
                            check(path)

    def test_explicit_targets_and_both_packaging_gates(self):
        targets = Path("project.yml").read_text(encoding="utf-8").split("\ntargets:\n", 1)[1]
        for target in targets.split("\n  VeritasRegressionTests:\n"):
            base = target.split("    settings:\n      base:\n", 1)[1].split("    dependencies:", 1)[0]
            self.assertIn('        TARGETED_DEVICE_FAMILY: "2"', base)
        for workflow in (".circleci/config.yml", ".github/workflows/build-ipa.yml"):
            src = Path(workflow).read_text(encoding="utf-8")
            guard = src.index('python3 Regression/check_ipad.py "$APP_PATH/Info.plist" || exit 1')
            self.assertLess(src.index("APP_PATH="), guard)
            self.assertLess(guard, src.index('cp -R "$APP_PATH"'))
