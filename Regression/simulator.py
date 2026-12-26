"""Run the hosted XCTest bundle on an installed iPad simulator after XcodeGen."""
from collections import deque
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def choose_ipad(devices):
    candidates = []
    for runtime, entries in devices.items():
        match = re.search(r"\.iOS-([0-9-]+)$", runtime)
        if not match:
            continue
        version = tuple(map(int, match[1].split("-")))
        for device in entries:
            if (version >= (17,) and device.get("isAvailable") and
                    device["name"].startswith("iPad")):
                candidates.append((version, device["state"] == "Booted", device["udid"]))
    if not candidates:
        raise SystemExit("No available iPad simulator for iOS 17+. Simulator checks unverified.")
    return max(candidates)[2]


def test_inventory(folder):
    """Hosted suites currently use one XCTestCase per file, including extensions."""
    expected = set()
    for path in sorted(folder.glob("*.swift")):
        source = path.read_text(encoding="utf-8")
        methods = re.findall(r"^[ \t]*(?:@MainActor[ \t]+)?func[ \t]+(test\w+)\(\)", source, re.MULTILINE)
        if not methods:
            continue
        classes = re.findall(r"\bclass (\w+)\s*:\s*XCTestCase\b", source)
        if len(classes) != 1:
            raise SystemExit(f"Cannot identify hosted test suite in {path}")
        expected.update((classes[0], method) for method in methods)
    if not expected:
        raise SystemExit("No hosted XCTest cases found")
    return expected


def passed_methods(report):
    """The test bundle keeps case identities intact even if console writers interleave."""
    passed = set()
    nodes = list(report["testNodes"])
    while nodes:
        node = nodes.pop()
        nodes.extend(node.get("children", []))
        if node.get("nodeType") != "Test Case" or node.get("result") != "Passed":
            continue
        identifier = node.get("nodeIdentifier", "")
        parts = identifier.split("/")
        if len(parts) < 2:
            raise SystemExit(f"Missing suite or method in hosted test identifier: {identifier!r}")
        suite = parts[-2].split(".")[-1]
        method = parts[-1].removesuffix("()")
        passed.add((suite, method))
    return passed


def verify_results(summary, expected, passed):
    missing = sorted(expected - passed)
    if (missing or summary.get("passedTests", 0) < len(expected) or
            summary.get("failedTests") or summary.get("skippedTests") or
            summary.get("result") != "Passed"):
        raise SystemExit(f"Missing, skipped or failing simulator checks: {missing}. Summary: {summary}")


def run_tests(command):
    # Keep the full live log, but repeat diagnostics after xcodebuild's footer.
    errors = deque(maxlen=10)
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, encoding="utf-8", errors="replace") as process:
        for line in process.stdout:
            print(line, end="", flush=True)
            if ": error:" in line or line.startswith("error:"):
                message = line.strip()
                errors.append(message if len(message) <= 1200 else message[:800] + " ... " + message[-380:])
        status = process.wait()
    if status:
        print(f"xcodebuild failed (exit {status})", *errors, sep="\n", file=sys.stderr)
        raise SystemExit(status)


def main():
    listing = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
    udid = choose_ipad(json.loads(listing)["devices"])
    artifacts = Path("build/artifacts")
    artifacts.mkdir(exist_ok=True, parents=True)
    expected = test_inventory(Path(__file__).parent / "iOS")
    for configuration in ("Debug", "Release"):
        directory = Path(tempfile.mkdtemp(prefix=configuration + "-", dir=artifacts))
        result = directory / "Tests.xcresult"
        print("Simulator:", udid, configuration, "Results:", result, flush=True)
        run_tests([
            "xcodebuild", "test", "-project", "Veritas.xcodeproj", "-scheme", "Veritas",
            "-configuration", configuration, "-destination", "platform=iOS Simulator,id=" + udid,
            "-derivedDataPath", "build/RegressionDerivedData", "-resultBundlePath", str(result),
            "-parallel-testing-enabled", "NO", "-only-testing:VeritasRegressionTests",
            "ENABLE_TESTABILITY=YES", "CODE_SIGNING_ALLOWED=NO"
        ])
        summary = json.loads(subprocess.check_output([
            "xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result)
        ]))
        report = json.loads(subprocess.check_output([
            "xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(result)
        ]))
        verify_results(summary, expected, passed_methods(report))
        print(f"{configuration} verified {len(expected)} distinct hosted XCTest methods", flush=True)
        if configuration == "Release":
            subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
                            "--output-path", str(directory / "attachments")], check=True)


if __name__ == "__main__":
    main()
