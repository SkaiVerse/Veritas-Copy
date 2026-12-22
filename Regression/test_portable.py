import tempfile
from pathlib import Path
import unittest
from frames import compare
from simulator import choose_ipad
from check import verify_report


class EvidenceTests(unittest.TestCase):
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
