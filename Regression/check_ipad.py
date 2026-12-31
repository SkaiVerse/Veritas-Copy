"""Validate the built application metadata before staging the unsigned IPA."""
from pathlib import Path
import plistlib
import sys


def check(path):
    with Path(path).open("rb") as handle:
        info = plistlib.load(handle)
    family = info.get("UIDeviceFamily")
    if info.get("CFBundleIdentifier") != "com.veritas.notes" or family != [2]:
        raise SystemExit(f"Expected Veritas for iPad only. Found {info.get('CFBundleIdentifier')}, UIDeviceFamily={family!r}")
    print("Verified Veritas iPad-only device family [2]")


if __name__ == "__main__":
    check(sys.argv[1])
