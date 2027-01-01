from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiP1PortableTests(unittest.TestCase):
    def test_b01_indented_band_and_object_geometry_guards(self):
        root = Path(__file__).resolve().parent.parent
        organizer = (root / "App/Sources/Editor/DocsBlockOrganizer.swift").read_text(encoding="utf-8")
        direct = (root / "App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")

        band_src = organizer.split("static func band(", 1)[1].split("/// Trailing circle", 1)[0]
        self.assertIn("paneWidth.isFinite, sidebarInset.isFinite", band_src)
        self.assertIn("let safeSidebarInset = max(0, sidebarInset)", band_src)
        self.assertIn("let remainingPaneWidth = max(0, paneWidth - safeSidebarInset - clampedX * zoom)", band_src)
        self.assertIn("paneWidth: remainingPaneWidth", band_src)
        self.assertIn("let iconCenter = circleCenter(in: visibleRow, zoom: zoom)", band_src)

        init_src = direct.split("init(session: DocsBlockSession", 1)[1].split("@MainActor static func measure(", 1)[0]
        self.assertNotIn("CGRect(x: 0, y: top, width: rect.width", init_src)
        self.assertIn("CGRect(x: rect.minX, y: top, width: rect.width, height: card.height)", init_src)
        self.assertIn("CGRect(x: rect.minX, y: top, width: rect.width, height: item.height)", init_src)
        self.assertIn("box.width > 0, box.height > 0", init_src)

        frame_src = direct.split("if flow.previews.contains(i) {", 1)[1].split("var bounds = CGRect.null", 1)[0]
        self.assertIn("if (line.isNull || line.isEmpty || !line.minY.isFinite)", frame_src)
        self.assertIn("body.caretRect(for: pos)", frame_src)

    def test_b02_pull_safety_and_circle_precedes_edge_guard(self):
        root = Path(__file__).resolve().parent.parent
        direct = (root / "App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")

        tracking_src = direct.split("mutating func update(_ delta: CGPoint, zoom: CGFloat)", 1)[1].split("final class DocsPullFeedback", 1)[0]
        self.assertIn("delta.x.isFinite, delta.y.isFinite, zoom.isFinite, zoom > 0", tracking_src)
        self.assertIn("abs(box.height - row.height) <= tolerance", tracking_src)
        self.assertNotIn("box.height == row.height", tracking_src)
        self.assertIn("if self?.settling === view { self?.settling = nil }", direct)

        should_begin = direct.split("final class Surface: UIView", 1)[1].split("override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {", 1)[1].split("shouldBeRequiredToFailBy", 1)[0]
        self.assertLess(
            should_begin.index("DocsActiveRowGeometry.hitsCircle("),
            should_begin.index("if isPull(gestureRecognizer)"),
        )
        drag_began = direct.split("@objc func drag(_ gesture: UIGestureRecognizer)", 1)[1].split("case .changed:", 1)[0]
        self.assertIn("if isPull(gesture) && !hitsTrailingCircle", drag_began)

    def test_b03_layout_reads_local_index_before_rows_are_initialized(self):
        source = (Path(__file__).resolve().parent.parent / "App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")
        setup = source.split("init(session: DocsBlockSession, note: VeritasDocument, text: [CGRect]", 1)[1].split("rows = list", 1)[0]
        self.assertLess(setup.index("let source = snapshot.index"), setup.index("source.end(of: i) == i + 1"))
        self.assertNotRegex(setup, r"(?<![\w.])(?:self\.)?index\s*\.")

    def test_b03_sole_photo_sibling_nearest_sweep_lane_and_autoscroll(self):
        root = Path(__file__).resolve().parent.parent
        direct = (root / "App/Sources/Editor/DocsDirectBlocks.swift").read_text(encoding="utf-8")

        self.assertIn("private let solePhotoByBlock: [UUID: UUID]", direct)
        self.assertIn("func soleImageID(for pick: Pick) -> UUID?", direct)
        self.assertIn("if let draggedID = soleImageID(for: pick)", direct)
        self.assertIn("let barX = max(0, min(max(0, stageWidth - 3 / zoom), (trailing ? rect.maxX : rect.minX) - 1.5 / zoom))", direct)
        self.assertIn("let draggedID = liftedPick.flatMap({ model.soleImageID(for: $0) })", direct)
        nearest_src = direct.split("private func nearest(", 1)[1].split("func hit(_ point:", 1)[0]
        self.assertIn("func closestForward(from start: Int) -> Int", nearest_src)
        self.assertIn("var bestPeer = above", nearest_src)
        self.assertIn("if dx < bestDistanceX", nearest_src)
        self.assertIn("let below = closestForward(from: lo)", nearest_src)
        sweep_src = direct.split("func sweepRow(at point: CGPoint)", 1)[1].split("func entrySelection(", 1)[0]
        self.assertIn("let laneMaxX = max(row.rect.maxX, columnWidth ?? row.rect.maxX)", sweep_src)
        tick_src = direct.split("@objc private func tick(_ link: CADisplayLink)", 1)[1].split("private func track()", 1)[0]
        self.assertIn("guard viewport.height > 0, point.x >= viewport.minX, point.x <= viewport.maxX else { return }", tick_src)
        self.assertIn("guard edge > 0 else { return }", tick_src)
        self.assertIn("let speed = max(-edge, min(edge, rawSpeed))", tick_src)
        self.assertIn("let maxY = max(minY,", tick_src)

    def test_b02_nonfinite_point_inputs_resolve_to_cgfloat(self):
        source = (Path(__file__).parent / "iOS/GeminiP1GeometryTests.swift").read_text(encoding="utf-8")
        for value in ("CGFloat.nan", "CGFloat.infinity"):
            self.assertIn(value, source)
        self.assertNotRegex(source, r"CGPoint\([^)]*:\s*-?\.(?:nan|infinity)\b")

    def test_gemini_p1_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        source = (ios_dir / "GeminiP1GeometryTests.swift").read_text(encoding="utf-8")
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", source)))
        self.assertGreaterEqual(len(declared), 3)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiP1GeometryTests", method), inventory)
