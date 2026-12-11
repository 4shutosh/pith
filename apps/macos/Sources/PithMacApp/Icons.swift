import PithMacCore
import SwiftUI

struct SidebarToggleIcon: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: 1, y: 2, width: size.width - 2, height: size.height - 4)
            let outline = Path(roundedRect: rect, cornerRadius: 2.5)
            context.stroke(outline, with: .foreground, lineWidth: 1.25)

            var divider = Path()
            let splitX = rect.minX + 4.5
            divider.move(to: CGPoint(x: splitX, y: rect.minY))
            divider.addLine(to: CGPoint(x: splitX, y: rect.maxY))
            context.stroke(divider, with: .foreground, lineWidth: 1.25)
        }
        .frame(width: 15, height: 15)
    }
}

struct TodayIcon: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: 1.5, y: 1.5, width: size.width - 3, height: size.height - 3)
            context.stroke(Path(roundedRect: rect, cornerRadius: 2.5), with: .foreground, lineWidth: 1.25)

            var bar = Path()
            bar.move(to: CGPoint(x: rect.minX, y: rect.minY + 3.2))
            bar.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + 3.2))
            context.stroke(bar, with: .foreground, lineWidth: 1.1)

            let dot = CGRect(x: size.width / 2 - 1.25, y: rect.minY + 5.75, width: 2.5, height: 2.5)
            context.fill(Path(ellipseIn: dot), with: .foreground)
        }
        .frame(width: 14, height: 14)
    }
}

struct SearchIcon: View {
    var size: CGFloat = 14

    var body: some View {
        Canvas { context, canvasSize in
            let diameter = canvasSize.width * 0.62
            let circle = CGRect(x: 1.5, y: 1.5, width: diameter, height: diameter)
            context.stroke(Path(ellipseIn: circle), with: .foreground, lineWidth: 1.25)

            var handle = Path()
            let start = CGPoint(x: circle.maxX - 1.2, y: circle.maxY - 1.2)
            let end = CGPoint(x: canvasSize.width - 1.5, y: canvasSize.height - 1.5)
            handle.move(to: start)
            handle.addLine(to: end)
            context.stroke(
                handle,
                with: .foreground,
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
            )
        }
        .frame(width: size, height: size)
    }
}

struct PlusIcon: View {
    var body: some View {
        Canvas { context, size in
            let mid = size.width / 2
            var path = Path()
            path.move(to: CGPoint(x: mid, y: 2.5))
            path.addLine(to: CGPoint(x: mid, y: size.height - 2.5))
            path.move(to: CGPoint(x: 2.5, y: mid))
            path.addLine(to: CGPoint(x: size.width - 2.5, y: mid))
            context.stroke(
                path,
                with: .foreground,
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
            )
        }
        .frame(width: 13, height: 13)
    }
}

struct ChevronIcon: View {
    let expanded: Bool

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            path.move(to: CGPoint(x: 3.5, y: 2))
            path.addLine(to: CGPoint(x: 6.5, y: 5))
            path.addLine(to: CGPoint(x: 3.5, y: 8))
            context.stroke(
                path,
                with: .foreground,
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: 10, height: 10)
        .rotationEffect(.degrees(expanded ? 90 : 0))
        .animation(Motion.morph, value: expanded)
    }
}

struct TaskMark: View {
    let status: TaskStatus
    var progress: Double = 0
    var style: TaskMarkStyle = .arc
    @State private var checkDrawn: CGFloat = 1

    static let size: CGFloat = 14
    private static let ringInset: CGFloat = 1.3
    private static let ringWidth: CGFloat = 1.25

    var body: some View {
        ZStack {
            switch status {
            case .todo:
                Circle()
                    .inset(by: Self.ringInset)
                    .stroke(lineWidth: Self.ringWidth)
            case .doing:
                if style == .gauge {
                    gauge
                } else {
                    arc
                }
            case .waiting:
                Circle()
                    .inset(by: Self.ringInset)
                    .stroke(style: StrokeStyle(lineWidth: Self.ringWidth, dash: [2.1, 1.9]))
                PauseBars()
                    .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            case .done:
                ZStack {
                    Circle()
                        .inset(by: 0.6)
                        .fill()
                    CheckStroke()
                        .trim(from: 0, to: checkDrawn)
                        .stroke(style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            case .canceled:
                Circle()
                    .inset(by: Self.ringInset)
                    .stroke(lineWidth: Self.ringWidth)
                CancelSlash()
                    .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }
        }
        .frame(width: Self.size, height: Self.size)
        .onChange(of: status) { next in
            guard next == .done else { return }
            checkDrawn = 0
            withAnimation(Motion.morph) { checkDrawn = 1 }
        }
    }

    private var arc: some View {
        ZStack {
            Circle()
                .inset(by: Self.ringInset)
                .stroke(lineWidth: 1.6)
                .opacity(0.28)
            ProgressArc(progress: max(progress, 0.08))
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .animation(Motion.morph, value: progress)
        }
    }

    private var gauge: some View {
        ZStack {
            Circle()
                .inset(by: Self.ringInset)
                .stroke(lineWidth: Self.ringWidth)
            Circle()
                .inset(by: 2.6)
                .fill()
                .opacity(0.16)
            ProgressWedge(progress: max(progress, 0.2))
                .inset(by: 2.6)
                .fill()
                .animation(Motion.morph, value: progress)
        }
    }
}

private struct ProgressArc: Shape {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 1.3
        let radius = min(rect.width, rect.height) / 2 - inset
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * min(progress, 1)),
            clockwise: false
        )
        return path
    }
}

private struct ProgressWedge: InsettableShape {
    var progress: Double
    var insetAmount: CGFloat = 0

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2 - insetAmount
        let center = CGPoint(x: rect.midX, y: rect.midY)
        guard progress < 1 else {
            return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        var path = Path()
        path.move(to: center)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * progress),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> ProgressWedge {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

private struct CheckStroke: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 14
        var path = Path()
        path.move(to: CGPoint(x: 4.25 * unit, y: 7.35 * unit))
        path.addLine(to: CGPoint(x: 6.15 * unit, y: 9.2 * unit))
        path.addLine(to: CGPoint(x: 9.85 * unit, y: 5.15 * unit))
        return path
    }
}

private struct PauseBars: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 14
        var path = Path()
        path.move(to: CGPoint(x: 5.9 * unit, y: 5.2 * unit))
        path.addLine(to: CGPoint(x: 5.9 * unit, y: 8.8 * unit))
        path.move(to: CGPoint(x: 8.1 * unit, y: 5.2 * unit))
        path.addLine(to: CGPoint(x: 8.1 * unit, y: 8.8 * unit))
        return path
    }
}

private struct CancelSlash: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 14
        var path = Path()
        path.move(to: CGPoint(x: 4.9 * unit, y: 9.1 * unit))
        path.addLine(to: CGPoint(x: 9.1 * unit, y: 4.9 * unit))
        return path
    }
}

struct StarIcon: View {
    let filled: Bool

    var body: some View {
        Canvas { context, size in
            let cx = size.width / 2
            let cy = size.height / 2 + 0.5
            let outer = size.width * 0.44
            let inner = outer * 0.44
            var path = Path()
            for i in 0..<10 {
                let angle = (Double(i) * .pi / 5) - .pi / 2
                let r = i.isMultiple(of: 2) ? outer : inner
                let pt = CGPoint(x: cx + CGFloat(cos(angle)) * r, y: cy + CGFloat(sin(angle)) * r)
                if i == 0 {
                    path.move(to: pt)
                } else {
                    path.addLine(to: pt)
                }
            }
            path.closeSubpath()
            if filled {
                context.fill(path, with: .foreground)
            } else {
                context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            }
        }
        .frame(width: 14, height: 14)
    }
}

struct SunIcon: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let core = CGRect(x: center.x - 2.75, y: center.y - 2.75, width: 5.5, height: 5.5)
            context.stroke(Path(ellipseIn: core), with: .foreground, lineWidth: 1.25)
            var rays = Path()
            for step in 0..<8 {
                let angle = Double(step) * .pi / 4
                let inner = 4.6
                let outer = 6.2
                rays.move(to: CGPoint(x: center.x + inner * cos(angle), y: center.y + inner * sin(angle)))
                rays.addLine(to: CGPoint(x: center.x + outer * cos(angle), y: center.y + outer * sin(angle)))
            }
            context.stroke(rays, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
        .frame(width: 15, height: 15)
    }
}

struct MoonIcon: View {
    var body: some View {
        Canvas { context, size in
            let disc = CGRect(x: 2, y: 2, width: size.width - 4, height: size.height - 4)
            let bite = disc.offsetBy(dx: 4, dy: -3)
            context.clip(to: Path(ellipseIn: bite), options: .inverse)
            context.fill(Path(ellipseIn: disc), with: .foreground)
        }
        .frame(width: 15, height: 15)
    }
}

struct HashIcon: View {
    var body: some View {
        Canvas { context, _ in
            var path = Path()
            path.move(to: CGPoint(x: 5.6, y: 2.5))
            path.addLine(to: CGPoint(x: 4.6, y: 11.5))
            path.move(to: CGPoint(x: 9.6, y: 2.5))
            path.addLine(to: CGPoint(x: 8.6, y: 11.5))
            path.move(to: CGPoint(x: 2.6, y: 5.3))
            path.addLine(to: CGPoint(x: 11.8, y: 5.3))
            path.move(to: CGPoint(x: 2.2, y: 8.9))
            path.addLine(to: CGPoint(x: 11.4, y: 8.9))
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
        .frame(width: 14, height: 14)
    }
}

struct SyncIcon: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = size.width * 0.34
            var arcs = Path()
            arcs.addArc(center: center, radius: radius, startAngle: .degrees(-150), endAngle: .degrees(-20), clockwise: false)
            arcs.move(to: CGPoint(x: center.x + radius * cos(-20 * .pi / 180) - 2.6, y: center.y + radius * sin(-20 * .pi / 180) - 0.6))
            arcs.addLine(to: CGPoint(x: center.x + radius * cos(-20 * .pi / 180), y: center.y + radius * sin(-20 * .pi / 180)))
            arcs.addLine(to: CGPoint(x: center.x + radius * cos(-20 * .pi / 180) - 0.5, y: center.y + radius * sin(-20 * .pi / 180) - 2.6))

            arcs.move(to: CGPoint(x: center.x + radius * cos(30 * .pi / 180), y: center.y + radius * sin(30 * .pi / 180)))
            arcs.addArc(center: center, radius: radius, startAngle: .degrees(30), endAngle: .degrees(160), clockwise: false)
            arcs.move(to: CGPoint(x: center.x + radius * cos(160 * .pi / 180) + 2.6, y: center.y + radius * sin(160 * .pi / 180) + 0.6))
            arcs.addLine(to: CGPoint(x: center.x + radius * cos(160 * .pi / 180), y: center.y + radius * sin(160 * .pi / 180)))
            arcs.addLine(to: CGPoint(x: center.x + radius * cos(160 * .pi / 180) + 0.5, y: center.y + radius * sin(160 * .pi / 180) + 2.6))

            context.stroke(arcs, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 15, height: 15)
    }
}

struct InProgressIcon: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: 1.5, y: 1.5, width: size.width - 3, height: size.height - 3)
            context.stroke(Path(ellipseIn: rect), with: .foreground, lineWidth: 1.2)
            var wedge = Path()
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            wedge.move(to: center)
            wedge.addArc(center: center, radius: 3.6, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            wedge.closeSubpath()
            context.fill(wedge, with: .foreground)
        }
        .frame(width: 14, height: 14)
    }
}

struct PagesIcon: View {
    var body: some View {
        Canvas { context, size in
            let ys: [CGFloat] = [3.5, 7, 10.5]
            let widths: [CGFloat] = [10, 10, 6.5]
            for (y, width) in zip(ys, widths) {
                var line = Path()
                line.move(to: CGPoint(x: 2, y: y))
                line.addLine(to: CGPoint(x: 2 + width, y: y))
                context.stroke(
                    line,
                    with: .foreground,
                    style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
                )
            }
        }
        .frame(width: 14, height: 14)
    }
}

struct ClockIcon: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: 1.5, y: 1.5, width: size.width - 3, height: size.height - 3)
            context.stroke(Path(ellipseIn: rect), with: .foreground, lineWidth: 1.2)
            var hands = Path()
            hands.move(to: CGPoint(x: rect.midX, y: rect.minY + 3))
            hands.addLine(to: CGPoint(x: rect.midX, y: rect.midY))
            hands.addLine(to: CGPoint(x: rect.midX + 2.5, y: rect.midY + 1.5))
            context.stroke(hands, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 14, height: 14)
    }
}

struct CheckIcon: View {
    var body: some View {
        Canvas { context, _ in
            var path = Path()
            path.move(to: CGPoint(x: 3, y: 7.5))
            path.addLine(to: CGPoint(x: 6, y: 10.5))
            path.addLine(to: CGPoint(x: 11, y: 4))
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 14, height: 14)
    }
}

struct ClearIcon: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .foreground)
            var cross = Path()
            let inset = size.width * 0.33
            cross.move(to: CGPoint(x: inset, y: inset))
            cross.addLine(to: CGPoint(x: size.width - inset, y: size.height - inset))
            cross.move(to: CGPoint(x: size.width - inset, y: inset))
            cross.addLine(to: CGPoint(x: inset, y: size.height - inset))
            context.blendMode = .destinationOut
            context.stroke(cross, with: .color(.black), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
        }
        .frame(width: 13, height: 13)
    }
}

struct KeyboardIcon: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: 1, y: 2.5, width: size.width - 2, height: size.height - 5)
            context.stroke(Path(roundedRect: rect, cornerRadius: 2.5), with: .foreground, lineWidth: 1.25)

            let dotPositions: [(CGFloat, CGFloat)] = [
                (4, 5.5), (7, 5.5), (10, 5.5),
                (4, 8), (10, 8),
            ]
            for (x, y) in dotPositions {
                let dot = CGRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3)
                context.fill(Path(ellipseIn: dot), with: .foreground)
            }
            var space = Path()
            space.move(to: CGPoint(x: 5.5, y: 8.8))
            space.addLine(to: CGPoint(x: 8.5, y: 8.8))
            context.stroke(space, with: .foreground, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        }
        .frame(width: 14, height: 14)
    }
}

struct SettingsIcon: View {
    var body: some View {
        Canvas { context, size in
            let rows: [(CGFloat, CGFloat)] = [(3.5, 4.5), (7, 9.5), (10.5, 6)]
            for (y, knobX) in rows {
                var line = Path()
                line.move(to: CGPoint(x: 1.5, y: y))
                line.addLine(to: CGPoint(x: size.width - 1.5, y: y))
                context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                let knob = CGRect(x: knobX - 1.6, y: y - 1.6, width: 3.2, height: 3.2)
                context.blendMode = .destinationOut
                context.fill(Path(ellipseIn: knob), with: .foreground)
                context.blendMode = .normal
                context.stroke(Path(ellipseIn: knob), with: .foreground, lineWidth: 1.2)
            }
        }
        .frame(width: 14, height: 14)
    }
}


struct PageIcon: View {
    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 2.5
            let right = size.width - 2.5
            let top: CGFloat = 1.5
            let bottom = size.height - 1.5
            let fold: CGFloat = 3.5
            var outline = Path()
            outline.move(to: CGPoint(x: left, y: top))
            outline.addLine(to: CGPoint(x: right - fold, y: top))
            outline.addLine(to: CGPoint(x: right, y: top + fold))
            outline.addLine(to: CGPoint(x: right, y: bottom))
            outline.addLine(to: CGPoint(x: left, y: bottom))
            outline.closeSubpath()
            context.stroke(outline, with: .foreground, style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            var corner = Path()
            corner.move(to: CGPoint(x: right - fold, y: top))
            corner.addLine(to: CGPoint(x: right - fold, y: top + fold))
            corner.addLine(to: CGPoint(x: right, y: top + fold))
            context.stroke(corner, with: .foreground, style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
        }
        .frame(width: 14, height: 14)
    }
}

struct CommandIcon: View {
    var body: some View {
        Canvas { context, size in
            var chevron = Path()
            chevron.move(to: CGPoint(x: 2.5, y: 3.5))
            chevron.addLine(to: CGPoint(x: 6.5, y: size.height / 2))
            chevron.addLine(to: CGPoint(x: 2.5, y: size.height - 3.5))
            var line = Path()
            line.move(to: CGPoint(x: 8, y: size.height - 3.5))
            line.addLine(to: CGPoint(x: size.width - 2, y: size.height - 3.5))
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            context.stroke(chevron, with: .foreground, style: style)
            context.stroke(line, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct MoreIcon: View {
    var body: some View {
        Canvas { context, size in
            for x in [3.0, 7.0, 11.0] {
                let dot = CGRect(x: x - 1.1, y: size.height / 2 - 1.1, width: 2.2, height: 2.2)
                context.fill(Path(ellipseIn: dot), with: .foreground)
            }
        }
        .frame(width: 14, height: 14)
    }
}

private func chainLoopsPath() -> Path {
    var path = Path()
    path.move(to: CGPoint(x: 4.8, y: 6.4))
    path.addLine(to: CGPoint(x: 3.3, y: 7.9))
    path.addCurve(
        to: CGPoint(x: 6.1, y: 10.7),
        control1: CGPoint(x: 2.1, y: 9.1),
        control2: CGPoint(x: 4.9, y: 11.9)
    )
    path.addLine(to: CGPoint(x: 7.6, y: 9.2))
    path.move(to: CGPoint(x: 9.2, y: 7.6))
    path.addLine(to: CGPoint(x: 10.7, y: 6.1))
    path.addCurve(
        to: CGPoint(x: 7.9, y: 3.3),
        control1: CGPoint(x: 11.9, y: 4.9),
        control2: CGPoint(x: 9.1, y: 2.1)
    )
    path.addLine(to: CGPoint(x: 6.4, y: 4.8))
    return path
}

struct LinkIcon: View {
    var body: some View {
        Canvas { context, _ in
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            var path = chainLoopsPath()
            path.move(to: CGPoint(x: 5.5, y: 8.5))
            path.addLine(to: CGPoint(x: 8.5, y: 5.5))
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct UnlinkedIcon: View {
    var body: some View {
        Canvas { context, _ in
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            var path = chainLoopsPath()
            path.move(to: CGPoint(x: 2.5, y: 2.5))
            path.addLine(to: CGPoint(x: 11.5, y: 11.5))
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct FoldAllIcon: View {
    var body: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            var path = Path()
            path.move(to: CGPoint(x: 4.25, y: 5.5))
            path.addLine(to: CGPoint(x: 7.0, y: 2.75))
            path.addLine(to: CGPoint(x: 9.75, y: 5.5))
            path.move(to: CGPoint(x: 4.25, y: 8.5))
            path.addLine(to: CGPoint(x: 7.0, y: 11.25))
            path.addLine(to: CGPoint(x: 9.75, y: 8.5))
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct RenameIcon: View {
    var body: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            var path = Path()
            path.move(to: CGPoint(x: 9.6, y: 2.4))
            path.addLine(to: CGPoint(x: 11.6, y: 4.4))
            path.addLine(to: CGPoint(x: 5.0, y: 11.0))
            path.addLine(to: CGPoint(x: 2.4, y: 11.6))
            path.addLine(to: CGPoint(x: 3.0, y: 9.0))
            path.closeSubpath()
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct CopyIcon: View {
    var body: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            let front = RoundedRectangle(cornerRadius: 1.5).path(in: CGRect(x: 4.5, y: 4.5, width: 7.0, height: 7.0))
            context.stroke(front, with: .foreground, style: style)
            var back = Path()
            back.move(to: CGPoint(x: 2.5, y: 9.0))
            back.addLine(to: CGPoint(x: 2.5, y: 3.5))
            back.addCurve(
                to: CGPoint(x: 3.5, y: 2.5),
                control1: CGPoint(x: 2.5, y: 2.9),
                control2: CGPoint(x: 2.9, y: 2.5)
            )
            back.addLine(to: CGPoint(x: 9.0, y: 2.5))
            context.stroke(back, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct ExportIcon: View {
    var body: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            var arrow = Path()
            arrow.move(to: CGPoint(x: 7.0, y: 2.25))
            arrow.addLine(to: CGPoint(x: 7.0, y: 8.75))
            arrow.move(to: CGPoint(x: 4.5, y: 4.75))
            arrow.addLine(to: CGPoint(x: 7.0, y: 2.25))
            arrow.addLine(to: CGPoint(x: 9.5, y: 4.75))
            context.stroke(arrow, with: .foreground, style: style)

            var tray = Path()
            tray.move(to: CGPoint(x: 2.5, y: 9.25))
            tray.addLine(to: CGPoint(x: 2.5, y: 11.0))
            tray.addCurve(
                to: CGPoint(x: 3.5, y: 12.0),
                control1: CGPoint(x: 2.5, y: 11.6),
                control2: CGPoint(x: 2.9, y: 12.0)
            )
            tray.addLine(to: CGPoint(x: 10.5, y: 12.0))
            tray.addCurve(
                to: CGPoint(x: 11.5, y: 11.0),
                control1: CGPoint(x: 11.1, y: 12.0),
                control2: CGPoint(x: 11.5, y: 11.6)
            )
            tray.addLine(to: CGPoint(x: 11.5, y: 9.25))
            context.stroke(tray, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct TrashIcon: View {
    var body: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            var path = Path()
            path.move(to: CGPoint(x: 2.5, y: 4.0))
            path.addLine(to: CGPoint(x: 11.5, y: 4.0))
            path.move(to: CGPoint(x: 5.25, y: 4.0))
            path.addLine(to: CGPoint(x: 5.25, y: 2.75))
            path.addCurve(
                to: CGPoint(x: 6.0, y: 2.0),
                control1: CGPoint(x: 5.25, y: 2.3),
                control2: CGPoint(x: 5.55, y: 2.0)
            )
            path.addLine(to: CGPoint(x: 8.0, y: 2.0))
            path.addCurve(
                to: CGPoint(x: 8.75, y: 2.75),
                control1: CGPoint(x: 8.45, y: 2.0),
                control2: CGPoint(x: 8.75, y: 2.3)
            )
            path.addLine(to: CGPoint(x: 8.75, y: 4.0))
            path.move(to: CGPoint(x: 3.75, y: 4.0))
            path.addLine(to: CGPoint(x: 4.4, y: 11.2))
            path.addCurve(
                to: CGPoint(x: 5.3, y: 12.0),
                control1: CGPoint(x: 4.45, y: 11.65),
                control2: CGPoint(x: 4.85, y: 12.0)
            )
            path.addLine(to: CGPoint(x: 8.7, y: 12.0))
            path.addCurve(
                to: CGPoint(x: 9.6, y: 11.2),
                control1: CGPoint(x: 9.15, y: 12.0),
                control2: CGPoint(x: 9.55, y: 11.65)
            )
            path.addLine(to: CGPoint(x: 10.25, y: 4.0))
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct OutlineBulletsIcon: View {
    var body: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round)
            for y in [3.5, 7.0, 10.5] {
                let dot = CGRect(x: 2.0, y: y - 0.9, width: 1.8, height: 1.8)
                context.fill(Path(ellipseIn: dot), with: .foreground)
                var line = Path()
                line.move(to: CGPoint(x: 5.5, y: y))
                line.addLine(to: CGPoint(x: 12.0, y: y))
                context.stroke(line, with: .foreground, style: style)
            }
        }
        .frame(width: 14, height: 14)
    }
}

struct TocIcon: View {
    var body: some View {
        Canvas { context, _ in
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round)
            var path = Path()
            path.move(to: CGPoint(x: 2.25, y: 3.5))
            path.addLine(to: CGPoint(x: 11.75, y: 3.5))
            path.move(to: CGPoint(x: 4.5, y: 7.0))
            path.addLine(to: CGPoint(x: 11.75, y: 7.0))
            path.move(to: CGPoint(x: 4.5, y: 10.5))
            path.addLine(to: CGPoint(x: 9.75, y: 10.5))
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct TreeIcon: View {
    var body: some View {
        Canvas { context, size in
            let mid = size.width / 2
            let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)

            var canopy = Path()
            canopy.move(to: CGPoint(x: mid, y: 1.3))
            canopy.addLine(to: CGPoint(x: size.width - 3.3, y: 5.7))
            canopy.addLine(to: CGPoint(x: size.width - 4.8, y: 5.7))
            canopy.addLine(to: CGPoint(x: size.width - 1.9, y: 10.0))
            canopy.addLine(to: CGPoint(x: 1.9, y: 10.0))
            canopy.addLine(to: CGPoint(x: 4.8, y: 5.7))
            canopy.addLine(to: CGPoint(x: 3.3, y: 5.7))
            canopy.closeSubpath()
            context.stroke(canopy, with: .foreground, style: style)

            var trunk = Path()
            trunk.move(to: CGPoint(x: mid, y: 10.0))
            trunk.addLine(to: CGPoint(x: mid, y: size.height - 1.2))
            context.stroke(trunk, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct SplitIcon: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(x: 1, y: 2, width: size.width - 2, height: size.height - 4)
            context.stroke(Path(roundedRect: rect, cornerRadius: 2.5), with: .foreground, lineWidth: 1.25)
            var divider = Path()
            divider.move(to: CGPoint(x: rect.midX, y: rect.minY))
            divider.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            context.stroke(divider, with: .foreground, lineWidth: 1.25)
        }
        .frame(width: 15, height: 15)
    }
}

struct PaneExpandIcon: View {
    let expanded: Bool

    var body: some View {
        Canvas { context, size in
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            let mid = size.width / 2
            var path = Path()
            if expanded {
                let lo: CGFloat = 2.25
                let hi = size.width - lo
                let gap: CGFloat = 1.25
                let arm: CGFloat = 3.25
                let tr = CGPoint(x: mid + gap, y: mid - gap)
                path.move(to: CGPoint(x: hi, y: lo))
                path.addLine(to: tr)
                path.move(to: CGPoint(x: tr.x, y: tr.y - arm))
                path.addLine(to: tr)
                path.addLine(to: CGPoint(x: tr.x + arm, y: tr.y))

                let bl = CGPoint(x: mid - gap, y: mid + gap)
                path.move(to: CGPoint(x: lo, y: hi))
                path.addLine(to: bl)
                path.move(to: CGPoint(x: bl.x - arm, y: bl.y))
                path.addLine(to: bl)
                path.addLine(to: CGPoint(x: bl.x, y: bl.y + arm))
            } else {
                let lo: CGFloat = 2.5
                let hi = size.width - lo
                let arm: CGFloat = 3.5
                let reach: CGFloat = 3.75
                path.move(to: CGPoint(x: hi - arm, y: lo))
                path.addLine(to: CGPoint(x: hi, y: lo))
                path.addLine(to: CGPoint(x: hi, y: lo + arm))
                path.move(to: CGPoint(x: hi, y: lo))
                path.addLine(to: CGPoint(x: hi - reach, y: lo + reach))

                path.move(to: CGPoint(x: lo + arm, y: hi))
                path.addLine(to: CGPoint(x: lo, y: hi))
                path.addLine(to: CGPoint(x: lo, y: hi - arm))
                path.move(to: CGPoint(x: lo, y: hi))
                path.addLine(to: CGPoint(x: lo + reach, y: hi - reach))
            }
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct DetachPaneIcon: View {
    var body: some View {
        Canvas { context, _ in
            let style = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            var path = Path()
            path.move(to: CGPoint(x: 6.5, y: 2.5))
            path.addLine(to: CGPoint(x: 3.5, y: 2.5))
            path.addCurve(
                to: CGPoint(x: 2.5, y: 3.5),
                control1: CGPoint(x: 2.9, y: 2.5),
                control2: CGPoint(x: 2.5, y: 2.9)
            )
            path.addLine(to: CGPoint(x: 2.5, y: 10.5))
            path.addCurve(
                to: CGPoint(x: 3.5, y: 11.5),
                control1: CGPoint(x: 2.5, y: 11.1),
                control2: CGPoint(x: 2.9, y: 11.5)
            )
            path.addLine(to: CGPoint(x: 10.5, y: 11.5))
            path.addCurve(
                to: CGPoint(x: 11.5, y: 10.5),
                control1: CGPoint(x: 11.1, y: 11.5),
                control2: CGPoint(x: 11.5, y: 11.1)
            )
            path.addLine(to: CGPoint(x: 11.5, y: 7.5))
            path.move(to: CGPoint(x: 8.5, y: 2.5))
            path.addLine(to: CGPoint(x: 11.5, y: 2.5))
            path.addLine(to: CGPoint(x: 11.5, y: 5.5))
            path.move(to: CGPoint(x: 11.5, y: 2.5))
            path.addLine(to: CGPoint(x: 6.75, y: 7.25))
            context.stroke(path, with: .foreground, style: style)
        }
        .frame(width: 14, height: 14)
    }
}

struct CloseIcon: View {
    var body: some View {
        Canvas { context, size in
            let inset = size.width * 0.3
            var cross = Path()
            cross.move(to: CGPoint(x: inset, y: inset))
            cross.addLine(to: CGPoint(x: size.width - inset, y: size.height - inset))
            cross.move(to: CGPoint(x: size.width - inset, y: inset))
            cross.addLine(to: CGPoint(x: inset, y: size.height - inset))
            context.stroke(cross, with: .foreground, style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
        }
        .frame(width: 14, height: 14)
    }
}

struct PaneMapIcon: View {
    let layout: PaneLayout
    let focused: UUID
    let isMaximized: Bool

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            for frame in layout.frames(in: bounds) {
                let cell = Path(roundedRect: frame.rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 1)
                let lit = isMaximized || frame.id == focused
                context.opacity = lit ? 1 : 0.4
                context.fill(cell, with: .foreground)
            }
        }
        .frame(width: 16, height: 12)
        .accessibilityHidden(true)
    }
}
