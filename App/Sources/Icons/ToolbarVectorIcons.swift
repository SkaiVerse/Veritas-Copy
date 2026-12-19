import SwiftUI

/// Crisp outline vector icons for the floating toolbars and Apple Pencil squeeze palette.
/// Pen, Pencil, and Highlighter render from custom template assets; all sibling icons match their ~1.3pt stroke weight and ~21pt visual height inside a uniform 24x24 frame.
public enum ToolbarVectorIcon: View {
    case pen
    case ballpoint
    case fountain
    case pencil
    case highlighter
    case eraser
    case lasso
    case shapes
    case pageManager
    case textBox
    case insertMedia
    case ruler
    case compass
    case pointer
    case tape
    case insertSpace
    case insertColumnSpace
    case panHand
    case alignment
    case audioMic
    case settingsGear

    public var body: some View {
        iconContent
            .frame(width: 24, height: 24, alignment: .center)
    }

    @ViewBuilder
    private var iconContent: some View {
        switch self {
        case .pen:
            Image("ToolPenIcon")
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 23, height: 23)

        case .ballpoint, .fountain:
            // Use the same diagonal and template tint as ToolPenIcon.
            Canvas { context, _ in
                context.translateBy(x: 12, y: 12)
                context.rotate(by: .degrees(45))
                context.translateBy(x: -12, y: -12)
                let outline = StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round)
                var p = Path()
                func line(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat) {
                    p.move(to: CGPoint(x: x, y: y))
                    p.addLine(to: CGPoint(x: endX, y: endY))
                }
                if self == .ballpoint {
                    // Retractable button, pocket clip, ribbed grip and ball.
                    p.addRoundedRect(in: CGRect(x: 9.4, y: 2, width: 5.2, height: 17),
                                     cornerSize: CGSize(width: 1, height: 1))
                    line(10.6, 2, 10.6, -0.7)
                    line(10.6, -0.7, 13.4, -0.7)
                    line(13.4, -0.7, 13.4, 2)
                    line(14.6, 4, 17, 4)
                    line(17, 4, 17, 10)
                    line(9.4, 13, 14.6, 13)
                    line(9.4, 16, 14.6, 16)
                    line(9.8, 19, 12, 23.6)
                    line(14.2, 19, 12, 23.6)
                    line(12, 23.6, 12, 25)
                } else {
                    // Short capped barrel and a flared, split fountain nib.
                    p.addRoundedRect(in: CGRect(x: 8.5, y: -0.6, width: 7, height: 12),
                                     cornerSize: CGSize(width: 1.6, height: 1.6))
                    line(8.5, 8.4, 15.5, 8.4)
                    p.move(to: CGPoint(x: 10, y: 11.4))
                    p.addQuadCurve(to: CGPoint(x: 7.1, y: 17), control: CGPoint(x: 10, y: 14.4))
                    p.addLine(to: CGPoint(x: 12, y: 25))
                    p.addLine(to: CGPoint(x: 16.9, y: 17))
                    p.addQuadCurve(to: CGPoint(x: 14, y: 11.4), control: CGPoint(x: 14, y: 14.4))
                    p.closeSubpath()
                    p.addEllipse(in: CGRect(x: 10.85, y: 16.1, width: 2.3, height: 2.3))
                    line(12, 18.4, 12, 25)
                }
                context.stroke(p, with: .foreground, style: outline)
            }

        case .pencil:
            Image("ToolPencilIcon")
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 23, height: 23)

        case .highlighter:
            Image("ToolHighlighterIcon")
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 24, height: 22)

        case .eraser:
            // Angled eraser outline + crisp dashed swipe trace matched to 1.32pt stroke and ~21pt height
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                ctx.drawLayer { layer in
                    layer.translateBy(x: w * 0.44, y: h * 0.44)
                    layer.rotate(by: .degrees(-42))
                    let body = CGRect(x: -9.2, y: -5.0, width: 18.4, height: 10.0)
                    let p = Path(roundedRect: body, cornerRadius: 2.2)
                    layer.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round))
                    var split = Path()
                    split.move(to: CGPoint(x: -0.6, y: -5.0))
                    split.addLine(to: CGPoint(x: -0.6, y: 5.0))
                    layer.stroke(split, with: .foreground, style: StrokeStyle(lineWidth: 1.25))
                }
                var dash = Path()
                dash.move(to: CGPoint(x: w * 0.42, y: h * 0.88))
                dash.addLine(to: CGPoint(x: w * 0.92, y: h * 0.88))
                ctx.stroke(dash, with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round, dash: [3.2, 2.5]))
            }
            .frame(width: 24, height: 24)

        case .lasso:
            Image(systemName: "lasso")
                .font(.system(size: 19.5, weight: .light))

        case .shapes:
            // Overlapping circle + rounded square filling 20x20 inside 24x24 with clean knockout
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let circle = Path(ellipseIn: CGRect(x: w * 0.09, y: h * 0.09, width: w * 0.50, height: h * 0.50))
                let square = Path(roundedRect: CGRect(x: w * 0.39, y: h * 0.39, width: w * 0.52, height: h * 0.52), cornerRadius: 2.4)
                ctx.drawLayer { layer in
                    layer.stroke(circle, with: .foreground, style: StrokeStyle(lineWidth: 1.32))
                    layer.blendMode = .clear
                    layer.fill(square, with: .color(.black))
                }
                ctx.stroke(square, with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineJoin: .round))
            }
            .frame(width: 24, height: 24)

        case .pageManager:
            Image(systemName: "doc.text")
                .font(.system(size: 19.5, weight: .light))

        case .textBox:
            Text("Tt")
                .font(.system(size: 21.5, weight: .light, design: .rounded))

        case .insertMedia:
            Image(systemName: "plus.circle")
                .font(.system(size: 20, weight: .light))

        case .ruler:
            // Angled ruler outline with tick marks matching 21pt height and 1.32pt stroke weight
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                ctx.drawLayer { layer in
                    layer.translateBy(x: w * 0.50, y: h * 0.50)
                    layer.rotate(by: .degrees(-45))
                    let body = CGRect(x: -10.5, y: -4.1, width: 21.0, height: 8.2)
                    layer.stroke(Path(roundedRect: body, cornerRadius: 1.8), with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round))
                    var ticks = Path()
                    for i in 0..<5 {
                        let x = body.minX + body.width * (0.18 + CGFloat(i) * 0.16)
                        let tickH: CGFloat = (i % 2 == 0) ? 3.8 : 2.5
                        ticks.move(to: CGPoint(x: x, y: body.maxY))
                        ticks.addLine(to: CGPoint(x: x, y: body.maxY - tickH))
                    }
                    layer.stroke(ticks, with: .foreground, style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
                }
            }
            .frame(width: 24, height: 24)

        case .compass:
            // Drafting compass matching 24x24 / 1.32pt outline weight
            Canvas { ctx, size in
                let topX = size.width * 0.5
                var p = Path()
                // Top handle
                p.move(to: CGPoint(x: topX, y: 2.2))
                p.addLine(to: CGPoint(x: topX, y: 4.6))
                // Pivot ring
                p.addEllipse(in: CGRect(x: topX - 2.3, y: 4.6, width: 4.6, height: 4.6))
                // Left leg to needle tip
                p.move(to: CGPoint(x: topX - 1.5, y: 8.8))
                p.addLine(to: CGPoint(x: 6.0, y: 20.8))
                // Right leg to pencil tip
                p.move(to: CGPoint(x: topX + 1.5, y: 8.8))
                p.addLine(to: CGPoint(x: 18.0, y: 20.8))
                // Cross-brace arc
                p.move(to: CGPoint(x: 8.4, y: 14.8))
                p.addQuadCurve(to: CGPoint(x: 15.6, y: 14.8), control: CGPoint(x: topX, y: 16.4))
                ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 24, height: 24)

        case .pointer:
            // Clean 8-ray starburst laser icon (~20.5pt diameter)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2)), with: .foreground)
                var rays = Path()
                for i in 0..<8 {
                    let angle = CGFloat(i) * (.pi / 4.0)
                    let inner: CGFloat = 3.7
                    let outer: CGFloat = (i % 2 == 0) ? 10.2 : 8.0
                    rays.move(to: CGPoint(x: c.x + cos(angle) * inner, y: c.y + sin(angle) * inner))
                    rays.addLine(to: CGPoint(x: c.x + cos(angle) * outer, y: c.y + sin(angle) * outer))
                }
                ctx.stroke(rays, with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round))
            }
            .frame(width: 24, height: 24)

        case .tape:
            // Angled active-recall masking tape strip (~21pt height) with diagonal hatch marks
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                ctx.drawLayer { layer in
                    layer.translateBy(x: w * 0.5, y: h * 0.5)
                    layer.rotate(by: .degrees(-42))
                    let strip = CGRect(x: -10.5, y: -4.1, width: 21.0, height: 8.2)
                    layer.stroke(Path(roundedRect: strip, cornerRadius: 1.8), with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round))
                    var hatches = Path()
                    for x in [-5.0, 0.0, 5.0] {
                        hatches.move(to: CGPoint(x: x - 1.6, y: 3.9))
                        hatches.addLine(to: CGPoint(x: x + 1.6, y: -3.9))
                    }
                    layer.stroke(hatches, with: .foreground, style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
                }
            }
            .frame(width: 24, height: 24)

        case .panHand:
            Image(systemName: "hand.raised")
                .font(.system(size: 19.5, weight: .light))

        case .insertSpace:
            // Two horizontal rails with a vertical double arrow between them —
            // the "open / close a gap" insert-space glyph.
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let style = StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round)
                var rails = Path()
                rails.move(to: CGPoint(x: w * 0.16, y: h * 0.24))
                rails.addLine(to: CGPoint(x: w * 0.84, y: h * 0.24))
                rails.move(to: CGPoint(x: w * 0.16, y: h * 0.76))
                rails.addLine(to: CGPoint(x: w * 0.84, y: h * 0.76))
                ctx.stroke(rails, with: .foreground, style: style)

                let midX = w * 0.5
                var arrow = Path()
                arrow.move(to: CGPoint(x: midX, y: h * 0.35))
                arrow.addLine(to: CGPoint(x: midX, y: h * 0.65))
                // Up head
                arrow.move(to: CGPoint(x: midX - 2.6, y: h * 0.44))
                arrow.addLine(to: CGPoint(x: midX, y: h * 0.35))
                arrow.addLine(to: CGPoint(x: midX + 2.6, y: h * 0.44))
                // Down head
                arrow.move(to: CGPoint(x: midX - 2.6, y: h * 0.56))
                arrow.addLine(to: CGPoint(x: midX, y: h * 0.65))
                arrow.addLine(to: CGPoint(x: midX + 2.6, y: h * 0.56))
                ctx.stroke(arrow, with: .foreground, style: style)
            }
            .frame(width: 24, height: 24)

        case .insertColumnSpace:
            // Two vertical rails with a horizontal double arrow between them — the column
            // counterpart of `.insertSpace`, matching the reference tools panel.
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                let style = StrokeStyle(lineWidth: 1.32, lineCap: .round, lineJoin: .round)
                var rails = Path()
                rails.move(to: CGPoint(x: w * 0.24, y: h * 0.16))
                rails.addLine(to: CGPoint(x: w * 0.24, y: h * 0.84))
                rails.move(to: CGPoint(x: w * 0.76, y: h * 0.16))
                rails.addLine(to: CGPoint(x: w * 0.76, y: h * 0.84))
                ctx.stroke(rails, with: .foreground, style: style)

                let midY = h * 0.5
                var arrow = Path()
                arrow.move(to: CGPoint(x: w * 0.35, y: midY))
                arrow.addLine(to: CGPoint(x: w * 0.65, y: midY))
                // Left head
                arrow.move(to: CGPoint(x: w * 0.44, y: midY - 2.6))
                arrow.addLine(to: CGPoint(x: w * 0.35, y: midY))
                arrow.addLine(to: CGPoint(x: w * 0.44, y: midY + 2.6))
                // Right head
                arrow.move(to: CGPoint(x: w * 0.56, y: midY - 2.6))
                arrow.addLine(to: CGPoint(x: w * 0.65, y: midY))
                arrow.addLine(to: CGPoint(x: w * 0.56, y: midY + 2.6))
                ctx.stroke(arrow, with: .foreground, style: style)
            }
            .frame(width: 24, height: 24)

        case .alignment:
            // Center alignment axis with two differently sized elements flanking it.
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                var axis = Path()
                axis.move(to: CGPoint(x: w * 0.5, y: h * 0.08))
                axis.addLine(to: CGPoint(x: w * 0.5, y: h * 0.92))
                ctx.stroke(axis, with: .foreground, style: StrokeStyle(lineWidth: 1.32, lineCap: .round))
                ctx.stroke(
                    Path(roundedRect: CGRect(x: w * 0.12, y: h * 0.32, width: w * 0.26, height: h * 0.36), cornerRadius: 2),
                    with: .foreground,
                    style: StrokeStyle(lineWidth: 1.32)
                )
                ctx.stroke(
                    Path(roundedRect: CGRect(x: w * 0.62, y: h * 0.14, width: w * 0.26, height: h * 0.72), cornerRadius: 2),
                    with: .foreground,
                    style: StrokeStyle(lineWidth: 1.32)
                )
            }
            .frame(width: 24, height: 24)

        case .audioMic:
            Image(systemName: "mic")
                .font(.system(size: 19.5, weight: .light))

        case .settingsGear:
            Image(systemName: "gearshape")
                .font(.system(size: 19.5, weight: .light))
        }
    }
}
