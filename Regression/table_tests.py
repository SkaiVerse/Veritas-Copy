"""Run the Foundation-only table tests without compiling Apple framework targets."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

kit = Path(__file__).resolve().parents[1] / "Packages/VeritasKit"
with TemporaryDirectory() as directory:
    root = Path(directory)
    (root / "Package.swift").write_text("""// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "TableChecks", targets: [
    .target(name: "DocumentModel"),
    .testTarget(name: "VeritasKitTests", dependencies: ["DocumentModel"])
])
""", encoding="utf-8")
    for path, patterns in [
        ("Sources/DocumentModel", ["Table*.swift", "VeritasDocument.swift", "VeritasPageLayout.swift"]),
        ("Tests/VeritasKitTests", ["Table*Tests.swift"]),
    ]:
        (root / path).mkdir(parents=True)
        for pattern in patterns:
            for source in (kit / path).glob(pattern):
                (root / path / source.name).symlink_to(source)
    subprocess.run(["swift", "test", "--package-path", directory, "-j", "4"], check=True)
