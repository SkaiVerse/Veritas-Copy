import SwiftUI

/// Custom vector glyphs for the horizontal Alignment sub-toolbar.
///
/// The whole family is drawn on the same 24×24 design grid as
/// `ToolbarVectorIcon`, so the axis lines (~1.2pt) and solid bars read at the
/// same visual weight as the main toolbar icons. Axes are thin strokes, the
/// objects themselves are solid bars, and the "Align To" anchors use a dotted
/// selection box with corner handles.
public enum AlignmentGlyphIcon: View {
    // Align To anchors
    case alignToSelection
    case alignToKeyObject
    case alignToPage
    // Align axes
    case alignLeft
    case alignHorizontalCenter
    case alignRight
    case alignTop
    case alignVerticalCenter
    case alignBottom
    // Distribute spacing
    case distributeHorizontally
    case distributeVertically

    private static let grid: CGFloat = 24
    private static let axisWidth: CGFloat = 1.2

    public var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / Self.grid
            let origin = CGPoint(
                x: (size.width - Self.grid * scale) / 2,
                y: (size.height - Self.grid * scale) / 2
            )

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
            }

            func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
                CGRect(
                    origin: point(x, y),
                    size: CGSize(width: width * scale, height: height * scale)
                )
            }

            func line(_ from: CGPoint, _ to: CGPoint, _ width: CGFloat) {
                var path = Path()
                path.move(to: from)
                path.addLine(to: to)
                context.stroke(
                    path,
                    with: .foreground,
                    style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round)
                )
            }

            func fillBar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
                context.fill(
                    Path(roundedRect: rect(x, y, width, height), cornerRadius: 1.0 * scale),
                    with: .foreground
                )
            }

            switch self {
            case .alignToSelection:
                drawDottedBox(in: context, rect: rect(2.0, 2.0, 20.0, 20.0), cornerRadius: 2.0, scale: scale)
                drawCornerHandles(in: context, area: rect(2.0, 2.0, 20.0, 20.0), scale: scale)

            case .alignToKeyObject:
                drawDottedBox(in: context, rect: rect(1.8, 1.8, 20.4, 20.4), cornerRadius: 2.0, scale: scale)
                drawCornerHandles(in: context, area: rect(1.8, 1.8, 20.4, 20.4), scale: scale)
                context.stroke(
                    Path(roundedRect: rect(8.0, 8.0, 8.0, 8.0), cornerRadius: 1.2 * scale),
                    with: .foreground,
                    style: StrokeStyle(lineWidth: 1.5 * scale, lineJoin: .round)
                )

            case .alignToPage:
                var page = Path()
                page.move(to: point(4.0, 2.6))
                page.addLine(to: point(14.2, 2.6))
                page.addLine(to: point(19.4, 7.8))
                page.addLine(to: point(19.4, 21.4))
                page.addLine(to: point(4.0, 21.4))
                page.closeSubpath()
                // Draw the solid page and the crosshair in one layer so the
                // crosshair can be knocked out cleanly (reads on light + dark).
                context.drawLayer { layer in
                    layer.fill(page, with: .foreground)
                    layer.blendMode = .clear
                    var cross = Path()
                    let cx: CGFloat = 7.9, cy: CGFloat = 7.2, arm: CGFloat = 2.0
                    cross.move(to: point(cx - arm, cy))
                    cross.addLine(to: point(cx + arm, cy))
                    cross.move(to: point(cx, cy - arm))
                    cross.addLine(to: point(cx, cy + arm))
                    layer.stroke(
                        cross,
                        with: .color(.black),
                        style: StrokeStyle(lineWidth: 1.4 * scale, lineCap: .round)
                    )
                }

            case .alignLeft:
                line(point(3.4, 2.6), point(3.4, 21.4), Self.axisWidth)
                fillBar(3.4, 5.9, 13.4, 4.2)
                fillBar(3.4, 13.9, 8.4, 4.2)

            case .alignHorizontalCenter:
                line(point(12.0, 2.6), point(12.0, 21.4), Self.axisWidth)
                fillBar(4.4, 5.9, 15.2, 4.2)
                fillBar(7.4, 13.9, 9.2, 4.2)

            case .alignRight:
                line(point(20.6, 2.6), point(20.6, 21.4), Self.axisWidth)
                fillBar(7.2, 5.9, 13.4, 4.2)
                fillBar(12.2, 13.9, 8.4, 4.2)

            case .alignTop:
                line(point(2.6, 3.4), point(21.4, 3.4), Self.axisWidth)
                fillBar(7.0, 3.4, 4.2, 13.4)
                fillBar(12.8, 3.4, 4.2, 8.4)

            case .alignVerticalCenter:
                line(point(2.6, 12.0), point(21.4, 12.0), Self.axisWidth)
                fillBar(7.0, 5.3, 4.2, 13.4)
                fillBar(12.8, 7.8, 4.2, 8.4)

            case .alignBottom:
                line(point(2.6, 20.6), point(21.4, 20.6), Self.axisWidth)
                fillBar(7.0, 7.2, 4.2, 13.4)
                fillBar(12.8, 12.2, 4.2, 8.4)

            case .distributeHorizontally:
                fillBar(4.4, 6.6, 4.2, 12.0)
                fillBar(15.4, 6.6, 4.2, 12.0)
                // Measurement bracket spanning the empty gap at the top.
                line(point(8.6, 3.6), point(15.4, 3.6), 1.1)
                line(point(8.6, 3.6), point(8.6, 5.2), 1.1)
                line(point(15.4, 3.6), point(15.4, 5.2), 1.1)

            case .distributeVertically:
                fillBar(5.4, 4.4, 13.2, 4.2)
                fillBar(5.4, 15.4, 13.2, 4.2)
                // I-shaped measurement bracket spanning the gap on the left.
                line(point(2.6, 8.6), point(2.6, 15.4), 1.1)
                line(point(2.6, 8.6), point(4.2, 8.6), 1.1)
                line(point(2.6, 15.4), point(4.2, 15.4), 1.1)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }

    /// Dotted selection bounding box used by the "Align To" anchors.
    private func drawDottedBox(
        in context: GraphicsContext,
        rect: CGRect,
        cornerRadius: CGFloat,
        scale: CGFloat
    ) {
        context.stroke(
            Path(roundedRect: rect, cornerRadius: cornerRadius * scale),
            with: .foreground,
            style: StrokeStyle(
                lineWidth: 1.2 * scale,
                lineCap: .round,
                dash: [2.2 * scale, 2.0 * scale]
            )
        )
    }

    /// Four small solid square handles centred on the dotted box corners,
    /// matching the reference's selection handles.
    private func drawCornerHandles(in context: GraphicsContext, area: CGRect, scale: CGFloat) {
        let handle = 3.6 * scale
        let corners = [
            CGPoint(x: area.minX, y: area.minY),
            CGPoint(x: area.maxX, y: area.minY),
            CGPoint(x: area.minX, y: area.maxY),
            CGPoint(x: area.maxX, y: area.maxY)
        ]
        for corner in corners {
            let handleRect = CGRect(
                x: corner.x - handle / 2,
                y: corner.y - handle / 2,
                width: handle,
                height: handle
            )
            context.fill(
                Path(roundedRect: handleRect, cornerRadius: 0.6 * scale),
                with: .foreground
            )
        }
    }
}
