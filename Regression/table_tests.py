"""Run the shared Collection and table models and real XLSX import path without an Apple UI target."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
import sys
from zipfile import ZipFile, ZIP_DEFLATED

regression = Path(__file__).resolve().parent
kit = regression.parent / "Packages/VeritasKit"


def workbook(path):
    with ZipFile(path, "w", ZIP_DEFLATED) as archive:
        archive.writestr("xl/workbook.xml", """<workbook xmlns:r="urn:relationships"><sheets>
            <sheet name="Sparse" r:id="rId1"/><sheet name="Paged" r:id="rId2"/>
            <sheet name="Single" r:id="rId3"/></sheets></workbook>""")
        archive.writestr("xl/_rels/workbook.xml.rels", """<Relationships>
            <Relationship Id="rId1" Target="worksheets/first.xml"/>
            <Relationship Id="rId2" Target="/xl/worksheets/second.xml"/>
            <Relationship Id="rId3" Target="worksheets/third.xml"/></Relationships>""")
        archive.writestr("xl/sharedStrings.xml", "<sst><si><t>=B2*C2</t></si></sst>")
        archive.writestr("xl/worksheets/first.xml", """<worksheet><sheetData>
            <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><t>=1+2</t></is></c></row>
            <row r="2"><c r="B2"><v>3</v></c><c r="C2"><v>10</v></c>
              <c r="D2"><f>B2*C2</f><v>30</v></c><c r="E2"><f>B2*C2</f></c>
              <c r="F2" t="str"><f>"Hi"</f></c><c r="G2"><f>UNSUPPORTED(B2)</f><v>19</v></c></row>
            <row r="4"><c r="A4"><f>SUM(D2:E2)</f><v>0</v></c>
              <c r="B4"><f>G2+1</f></c><c r="C4"><f t="shared" si="1"/><v>21</v></c>
              <c r="D4" t="b"><f>B2&gt;1</f></c><c r="E4" t="e"><f>1/0</f><v>#DIV/0!</v></c>
              <c r="F4"><f>Sheet2!A1</f></c></row></sheetData></worksheet>""")
        archive.writestr("xl/worksheets/second.xml", """<worksheet><sheetData>
            <row r="1"><c r="A1"><v>1</v></c></row>
            <row r="29"><c r="A29"><v>30</v></c></row>
            <row r="30"><c r="A30"><v>5</v></c><c r="B30"><f>A30+A1</f></c>
              <c r="C30"><f>A29+A30</f><v>35</v></c><c r="D30"><f>SUM(A1:A30)</f></c></row>
            <row r="31"><c r="A31"><v>6</v></c><c r="B31"><f>SUM(A30:A31)</f></c></row>
            </sheetData></worksheet>""")
        archive.writestr("xl/worksheets/third.xml",
                         "<worksheet><sheetData><row><c><f>3+4</f></c></row></sheetData></worksheet>")


def out_of_bounds(path):
    with ZipFile(path, "w") as archive:
        archive.writestr("xl/workbook.xml", '<workbook><sheets><sheet name="Oversize"/></sheets></workbook>')
        archive.writestr("xl/worksheets/sheet1.xml", """<worksheet><sheetData>
            <row r="1"><c r="A1"><v>5</v></c></row>
            <row r="4001"><c r="A4001"><f>A1*2</f></c></row></sheetData></worksheet>""")


with TemporaryDirectory() as directory:
    root = Path(directory)
    (root / "Package.swift").write_text("""// swift-tools-version: 5.9
import PackageDescription
#if os(Linux)
let packages: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0")]
let crypto: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
#else
let packages: [Package.Dependency] = []
let crypto: [Target.Dependency] = []
#endif
let package = Package(name: "TableChecks", platforms: [.iOS(.v17), .macOS(.v14)], dependencies: packages, targets: [
    .target(name: "DocumentModel", dependencies: crypto),
    .target(name: "FileParsers", dependencies: [.target(name: "Compression", condition: .when(platforms: [.linux]))]),
    .systemLibrary(name: "Compression"),
    .target(name: "Veritas", dependencies: ["FileParsers", "DocumentModel"]),
    .testTarget(name: "VeritasKitTests", dependencies: ["DocumentModel", "Veritas", "FileParsers"],
                resources: [.copy("Workbook.xlsx"), .copy("Oversize.xlsx")])
])
""", encoding="utf-8")
    for path, patterns in [
        # Compile the complete VeritasKit model target, including the backup extension.
        # Rich Collection records and their tests depend on the real asset store.
        ("Sources/DocumentModel", ["*.swift"]),
        ("Sources/FileParsers", ["MarkdownImporter.swift", "TextBundleReview.swift", "ParsedContent.swift", "PlainTextImporter.swift", "XLSXParser.swift", "ZipArchiveReader.swift",
                                 "XMLTreeBuilder.swift"]),
        ("Tests/VeritasKitTests", ["Collection*Tests.swift", "DocsCodeCatalogTests.swift", "DocsExportTests.swift", "DocsMediaAndLinksTests.swift", "DocsPrivateBoardTests.swift", "DocsSourceAndSketchTests.swift", "MarkdownImporterTests.swift", "Table*Tests.swift", "TextBlock*Tests.swift", "TextPageStyleTests.swift"]),
    ]:
        (root / path).mkdir(parents=True)
        for pattern in patterns:
            for source in (kit / path).glob(pattern):
                (root / path / source.name).symlink_to(source)
    (root / "Sources/Compression").symlink_to(regression / "Linux/Compression", target_is_directory=True)
    (root / "Sources/Veritas").mkdir()
    importer = regression.parent / "App/Sources/DocumentIO/SpreadsheetTableImporter.swift"
    presentation = regression.parent / "App/Sources/Library/CollectionTablePresentation.swift"
    for source in (importer, presentation):
        (root / "Sources/Veritas" / source.name).symlink_to(source)
    tests = root / "Tests/VeritasKitTests"
    (tests / "WorkbookTests.swift").symlink_to(regression / "WorkbookTests.swift")
    (tests / "CollectionPresentationTests.swift").symlink_to(regression / "iOS/CollectionPresentationTests.swift")
    workbook(tests / "Workbook.xlsx")
    out_of_bounds(tests / "Oversize.xlsx")
    subprocess.run(["swift", "test", "--package-path", directory, "-j", "4", *sys.argv[1:]], check=True)
