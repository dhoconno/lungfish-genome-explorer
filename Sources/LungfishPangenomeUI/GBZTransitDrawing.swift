// SPDX-License-Identifier: MIT

import SwiftUI

/// All screen coordinates are relative to the visible reference, including
/// during a gesture when only part of the last solved interval is available.
struct GBZTransitDrawing {
    let plan: GBZTransitPlan
    let view: GBZScale
    let selected: Int?
    let ruler: GBZRuler?
    let base: Int
    let hover: CGPoint?

    private struct Bend {
        var start: CGFloat
        var end: CGFloat
        var count: Int
    }

    @MainActor
    func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let lines = plan.walk.lines
        guard size.width > 0, size.height > 24, !lines.isEmpty else { return }
        let unit = size.width / CGFloat(view.range.count)
        let row = (size.height - 24) / CGFloat(lines.count)
        let origin = CGFloat(plan.walk.range.lowerBound - view.range.lowerBound) * unit
        let left = max(0, origin)
        let right = min(size.width, origin + CGFloat(plan.walk.range.count) * unit)
        axis(&context, size, unit)
        guard right > left else { return }
        var plot = context
        plot.clip(to: Path(CGRect(x: left, y: 24, width: right - left, height: size.height - 24)))
        var tip: String?
        for i in lines.indices {
            let top = 24 + CGFloat(i) * row
            let y = top + row * 0.56
            let tint = GBZTransitView.color(lines[i], reference: i == 0)
            let active = selected == i
            let over = hover.map { $0.y >= top && $0.y < top + row && $0.x >= left && $0.x <= right } ?? false
            if active || over {
                plot.fill(Path(CGRect(x: left, y: top, width: right - left, height: row)),
                          with: .color(tint.opacity(active ? 0.10 : 0.05)))
            }
            let opacity = selected == nil || active || over ? 1.0 : 0.32
            let thickness = min(row * 0.2, active ? 4.2 : 2.8)
            let lift = min(12, row * 0.31)
            var bends = [Bend]()
            var nearest: CGFloat = 5
            let minimum: CGFloat = min(15, max(3, unit))
            for (j, region) in plan.detours[i].enumerated() {
                let a = origin + CGFloat(region.lowerBound) * unit
                let b = origin + CGFloat(region.upperBound) * unit
                if a > right { break }
                guard b >= left, region.isEmpty || (b > left && a < right) else { continue }
                // Snap hover to an actual event, never the sum of a cluster.
                if over, let point = hover {
                    let distance = max(0, max(a - point.x, point.x - b))
                    if distance < nearest {
                        nearest = distance
                        let start = plan.walk.range.lowerBound + region.lowerBound
                        let position = region.isEmpty ? "After " + (start - 1).formatted() : start.formatted()
                        let alt = plan.lengths[i][j]
                        tip = position + "  ·  " + region.count.formatted() + " → " + alt.formatted() + " bp"
                    }
                }
                let extra = max(0, minimum - (b - a)) / 2
                let start = a - extra, end = b + extra
                if let previous = bends.last, start <= previous.end + 2 {
                    bends[bends.count - 1].end = max(previous.end, end)
                    bends[bends.count - 1].count += 1
                } else {
                    bends.append(Bend(start: start, end: end, count: 1))
                }
            }
            var rail = Path()
            rail.move(to: CGPoint(x: min(left, bends.first?.start ?? left), y: y))
            var stations = Path()
            var guides = Path()
            for bend in bends {
                let length = bend.end - bend.start
                let rise = min(lift, max(3, length * 0.65))
                let run = min(rise * 1.2, length * 0.4)
                let a = bend.start, b = bend.end
                guides.move(to: CGPoint(x: a, y: y))
                guides.addLine(to: CGPoint(x: b, y: y))
                rail.addLine(to: CGPoint(x: a, y: y))
                rail.addCurve(to: CGPoint(x: a + run, y: y - rise),
                              control1: CGPoint(x: a + 0.4 * run, y: y),
                              control2: CGPoint(x: a + 0.6 * run, y: y - rise))
                rail.addLine(to: CGPoint(x: b - run, y: y - rise))
                rail.addCurve(to: CGPoint(x: b, y: y),
                              control1: CGPoint(x: b - 0.4 * run, y: y - rise),
                              control2: CGPoint(x: b - 0.6 * run, y: y))
                if length > 17, row > 13, bend.count == 1 {
                    for x in [a, b] {
                        stations.addEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
                    }
                }
            }
            rail.addLine(to: CGPoint(x: max(right, bends.last?.end ?? right), y: y))
            plot.stroke(guides, with: .color(tint.opacity(0.24 * opacity)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            plot.stroke(rail, with: .color(tint.opacity(opacity)),
                        style: StrokeStyle(lineWidth: thickness, lineCap: .round, lineJoin: .round))
            plot.fill(stations, with: .color(Color(nsColor: .textBackgroundColor)))
            plot.stroke(stations, with: .color(tint.opacity(opacity)), lineWidth: 1.7)
        }
        if view.range.contains(base) {
            let x = CGFloat(view.center(of: base)) * size.width
            plot.fill(Path(CGRect(x: x - 0.75, y: 24, width: 1.5, height: size.height - 24)), with: .color(.accentColor))
        }
        if let point = hover, point.x >= left, point.x < right, point.y >= 24 {
            let position = view.base(at: Double(point.x / size.width))
            let label = tip ?? position.formatted()
            let text = context.resolve(Text(verbatim: label).font(.caption.monospacedDigit()))
            let measure = text.measure(in: CGSize(width: size.width - 12, height: 32))
            let width = min(size.width, measure.width + 12), height = measure.height + 6
            let x = max(0, min(point.x - width / 2, size.width - width))
            let y = point.y > height + 14 ? point.y - height - 10 : point.y + 10
            let box = CGRect(x: x, y: y, width: width, height: height)
            let bubble = Path(roundedRect: box, cornerRadius: 5)
            context.fill(bubble, with: .color(Color(nsColor: .textBackgroundColor)))
            context.stroke(bubble, with: .color(.secondary.opacity(0.5)), lineWidth: 0.7)
            context.draw(text, in: box.insetBy(dx: 6, dy: 3))
        }
    }

    private func axis(_ context: inout GraphicsContext, _ size: CGSize, _ unit: CGFloat) {
        if unit >= 12, let ruler, ruler.range.contains(view.range.lowerBound), ruler.range.contains(view.range.upperBound) {
            for i in view.range {
                guard let letter = ruler.context(at: i)?.base else { continue }
                let x = CGFloat(view.center(of: i)) * size.width
                let text = Text(verbatim: letter).font(.callout.monospaced().bold())
                    .foregroundColor(i == base ? .accentColor : .primary)
                context.draw(text, at: CGPoint(x: x, y: 12))
            }
        } else {
            let count = min(view.range.count, max(1, Int(size.width / 108)))
            for i in 0..<count {
                let coordinate = view.base(at: (Double(i) + 0.5) / Double(count))
                let x = CGFloat(view.center(of: coordinate)) * size.width
                let text = Text(verbatim: coordinate.formatted()).font(.caption.monospacedDigit()).foregroundColor(.secondary)
                context.draw(text, at: CGPoint(x: x, y: 10))
                context.fill(Path(CGRect(x: x, y: 18, width: 1, height: 5)), with: .color(.secondary))
            }
        }
        context.fill(Path(CGRect(x: 0, y: 23, width: size.width, height: 1)), with: .color(.secondary.opacity(0.3)))
    }
}
