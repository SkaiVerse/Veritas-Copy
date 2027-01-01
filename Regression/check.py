"""Portable safety checks, or --full for a local macOS run including Xcode."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
COUNTS = dict(FL=18, IN=16, ER=18, SH=15, GU=10, LS=20, CH=13, AR=13, NV=13,
              UN=12, EL=12, BK=16, PF=31, TB=21, CL=119, BL=17, TK=29, AC=20, WD=18, IX=30, IT=21, KA=10, ST=7, DS=26, BM=25, DI=23, DT=27, DA=6)


def run(*args):
    print("+", *args, flush=True)
    subprocess.run(args, check=True)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def read(name):
    return Path(name).read_text(encoding="utf-8")


def verify_context(root):
    instructions = (root / "AGENTS.md").read_text(encoding="utf-8")
    for name in ("project-context", "decisions", "known-issues", "team-activity", "chat-history"):
        path = f"progress/{name}.md"
        require(f"]({path})" in instructions, "Missing agent reading link: " + path)
        brief = root / path
        require(brief.is_file() and brief.read_text(encoding="utf-8").strip(),
                "Missing or empty team brief: " + path)


def catalogue():
    verify_context(ROOT)
    cases = re.findall(r"^\| ([A-Z]{2}-\d{2,}) \| ([^|\n]+) \| ([^|\n]+) \|$",
                       read("progress/regression-tests.md"), re.MULTILINE)
    ids = set()
    for case, action, expected in cases:
        require(case not in ids and action.strip() and expected.strip(), "Invalid case " + case)
        ids.add(case)
    required = {f"{group}-{i:02d}" for group, n in COUNTS.items() for i in range(1, n+1)}
    require(not required - ids, f"Missing permanent cases {sorted(required-ids)}")
    require(not ids - required, f"Register permanent cases in COUNTS: {sorted(ids-required)}")
    for path in ["AGENTS.md", "progress/handover.md", "Regression/README.md"]:
        require("regression-tests.md" in read(path), "Missing catalogue link in " + path)
    for path in [".circleci/config.yml", ".github/workflows/build-ipa.yml"]:
        workflow = read(path)
        tasks = ["Regression/check.py --ci", "swift test --package-path Packages/VeritasKit",
                 "xcodegen generate", "Regression/simulator.py", "Build Unsigned iPadOS .app"]
        positions = [workflow.index(task) for task in tasks]
        require(positions == sorted(positions), "Check CI ordering in " + path)
    require("VeritasRegressionTests" in read("project.yml"), "Missing XCTest target")
    for path, minimum in [("Regression/iOS/CanvasRenderingTests.swift", 4),
                          ("Packages/VeritasKit/Tests/VeritasKitTests/CanvasRegressionTests.swift", 4)]:
        source = read(path)
        require(len(re.findall(r"func test\w+\(", source)) >= minimum and "XCTSkip" not in source,
                "Missing regression tests in " + path)
    print(f"{len(ids)} catalogue entries present (inventory only).", flush=True)
    return ids


def verify_report(paths, ids):
    impact = [p for p in paths if p.startswith(("App/", "Packages/", "Regression/"))
              or p == "project.yml"]
    if not any(not p.endswith(".md") for p in impact):
        return
    require("progress/handover.md" in paths, "Missing handover for code changes: " + str(impact[:4]))
    latest = read("progress/handover.md").split("### ", 2)
    require(len(latest) >= 2 and any(case in latest[1] for case in ids),
            "Record relevant case IDs under the newest ### handover heading")


def changed_in_ci():
    # GitHub supplies the whole push/PR base. CircleCI may provide a previous
    # build SHA. Fall back to the checked-out revision's parent when unavailable.
    base = os.getenv("REGRESSION_BASE") or os.getenv("CIRCLE_PREVIOUS_BUILD_SHA1", "")
    if not re.fullmatch(r"[0-9a-fA-F]{40}", base) or set(base) == {"0"} or subprocess.run(
            ["git", "cat-file", "-e", base + "^{commit}"], stderr=subprocess.DEVNULL).returncode:
        base = "HEAD^"
    print("Handover comparison base:", base, flush=True)
    return subprocess.check_output(["git", "diff", "--no-renames", "--name-only", base, "HEAD"],
                                   text=True).splitlines()


def main():
    os.chdir(ROOT)
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--full", action="store_true")
    mode.add_argument("--ci", action="store_true", help="Apple suites run separately in CI")
    args = parser.parse_args()
    ids = catalogue()
    run(sys.executable, "-B", "-m", "unittest", "discover", "-s", "Regression", "-v")
    if args.ci:
        verify_report(changed_in_ci(), ids)
    else:
        run("git", "diff", "--check", "HEAD")
        status = subprocess.check_output(["git", "status", "--porcelain", "--untracked-files=all"],
                                         text=True)
        print("Review scope including untracked paths:\n" + (status or "clean"))
        paths = [line[3:] for line in status.splitlines()]
        verify_report(paths, ids)
    if args.full:
        for tool in ("swift", "xcodegen", "xcrun", "xcodebuild"):
            require(shutil.which(tool), f"{tool} missing. Apple tests unverified.")
        run("swift", "test", "--package-path", "Packages/VeritasKit")
        run("xcodegen", "generate")
        run(sys.executable, "Regression/simulator.py")
        run("xcodebuild", "build", "-project", "Veritas.xcodeproj", "-scheme", "Veritas",
            "-configuration", "Release", "-destination", "generic/platform=iOS",
            "-derivedDataPath", "build/RegressionRelease", "CODE_SIGNING_ALLOWED=NO")
        run(sys.executable, "Regression/check_ipad.py",
            "build/RegressionRelease/Build/Products/Release-iphoneos/Veritas.app/Info.plist")
    else:
        print("Portable checks only. Apple builds, Swift tests and device checks are separate.")


if __name__ == "__main__":
    main()
