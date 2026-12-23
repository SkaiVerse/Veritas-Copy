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
    with tempfile.TemporaryDirectory(dir=artifacts) as directory:
        # Use a unique sibling so a rerun never overwrites earlier evidence.
        result = Path(directory).with_suffix(".xcresult")
        print("Simulator:", udid, "Results:", result, flush=True)
        run_tests([
            "xcodebuild", "test", "-project", "Veritas.xcodeproj", "-scheme", "Veritas",
            "-configuration", "Debug", "-destination", "platform=iOS Simulator,id=" + udid,
            "-derivedDataPath", "build/RegressionDerivedData", "-resultBundlePath", str(result),
            "-parallel-testing-enabled", "NO", "-only-testing:VeritasRegressionTests",
            "ENABLE_TESTABILITY=YES", "CODE_SIGNING_ALLOWED=NO"
        ])
        summary = json.loads(subprocess.check_output([
            "xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(result)
        ]))
        if (summary.get("passedTests", 0) < 4 or summary.get("failedTests") or
                summary.get("skippedTests") or summary.get("result") != "Passed"):
            raise SystemExit("Missing, skipped or failing simulator checks: " + str(summary))


if __name__ == "__main__":
    main()
