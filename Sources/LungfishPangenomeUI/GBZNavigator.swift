// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

/// The overview and detail share one-based inclusive coordinates. A continuous
/// drag updates this small view alone. Only its final destination starts IO.
struct GBZScale: Equatable, Sendable {
    let bounds: ClosedRange<Int>
    let range: ClosedRange<Int>

    init(_ bounds: ClosedRange<Int>, width: Int, anchor: Int, fraction: Double = 0.5) {
        self.bounds = bounds
        let delta = min(bounds.count, max(1, width)) - 1
        let offset = Self.cell(fraction, count: delta + 1)
        let first = min(bounds.upperBound - delta, max(bounds.lowerBound, anchor - offset))
        range = first...(first + delta)
    }

    var extent: GBZExtent { GBZExtent(first: range.lowerBound, last: range.upperBound) }

    // A letter occupies one complete cell. Every gesture and the marker
    // must use this same coordinate map, even when one base fills the plot.
    private static func cell(_ x: Double, count: Int) -> Int {
        guard x.isFinite, x > 0 else { return 0 }
        guard x < 1 else { return count - 1 }
        return min(count - 1, Int(Double(count) * x))
    }

    func base(at x: Double) -> Int { range.lowerBound + Self.cell(x, count: range.count) }

    func center(of base: Int) -> Double {
        (Double(min(range.upperBound, max(range.lowerBound, base)) - range.lowerBound) + 0.5) / Double(range.count)
    }

    func zoom(by factor: Double, at fraction: Double) -> Self {
        guard factor.isFinite, factor > 0, fraction.isFinite else { return self }
        let span = min(Double(bounds.count), max(1, Double(range.count) / factor))
        return Self(bounds, width: Int(span.rounded()), anchor: base(at: fraction), fraction: fraction)
    }

    func shifted(_ fraction: Double) -> Self {
        guard fraction.isFinite else { return self }
        let lo = bounds.lowerBound - range.lowerBound
        let hi = bounds.upperBound - range.upperBound
        let delta = (Double(range.count) * fraction).rounded()
        let amount = delta <= Double(lo) ? lo : delta >= Double(hi) ? hi : Int(delta)
        let start = range.lowerBound + amount
        return Self(bounds, width: range.count, anchor: start, fraction: 0)
    }
}

struct GBZProfile: Sendable {
    let spans: [PanGBZ.IndexedSpan]

    /// Approximate the mean steps per kb among bases with complete checkpoint
    /// intervals. Missing density, missing coverage and zero have distinct meanings.
    struct Bin {
        var covered = 0
        var measured = 0
        var steps = 0.0
        var density: Double? { measured > 0 ? steps * 1000 / Double(measured) : nil }
    }

    func bins(_ range: ClosedRange<Int>, count: Int) -> [Bin] {
        let n = min(range.count, max(1, min(count, 4096)))
        let width = range.count
        return accumulate(range, n: n) { i in
            range.lowerBound + (width / n) * i + ((width % n) * i) / n
        }
    }

    /// Anchor at base one so panning never moves bin boundaries. Only the
    /// two edge bins may be partial. No allocation scales with base count.
    func destination(_ base: Int, forward: Bool) -> Int? {
        if forward { return spans.first { $0.range.upperBound >= base }.map { max(base, $0.range.lowerBound) } }
        return spans.last { $0.range.lowerBound <= base }.map { min(base, $0.range.upperBound) }
    }

    func fixed(_ range: ClosedRange<Int>, width: Int) -> [Bin] {
        guard range.lowerBound > 0, width > 0 else { return [] }
        let start = (range.lowerBound - 1) / width
        let n = (range.upperBound - 1) / width - start + 1
        guard n <= 100_000 else { return [] }
        return accumulate(range, n: n) { i in
            if i == n { return range.upperBound + 1 }
            return (start + i) * width + 1
        }
    }

    private func accumulate(_ range: ClosedRange<Int>, n: Int, edge: (Int) -> Int) -> [Bin] {
        var result = Array(repeating: Bin(), count: n)
        var index = 0
        for span in spans where span.range.overlaps(range) {
            let starts = span.starts
            var low = 0, high = starts.count
            while low + 1 < high {
                let mid = (low + high) / 2
                if starts[mid] <= range.lowerBound { low = mid } else { high = mid }
            }
            for i in low..<starts.count {
                let a = starts[i]
                if a > range.upperBound { break }
                let complete = i + 1 < starts.count
                let b = complete ? starts[i + 1] : span.range.upperBound + 1
                var cursor = max(a, range.lowerBound)
                while cursor < b && index < n {
                    let end = edge(index + 1)
                    if cursor >= end { index += 1; continue }
                    let stop = min(b, end)
                    let bases = stop - cursor
                    result[index].covered += bases
                    if complete {
                        result[index].measured += bases
                        result[index].steps += Double(bases) * Double(PanGBZ.IndexedSpan.stepStride) / Double(b - a)
                    }
                    cursor = stop
                }
            }
        }
        return result
    }
}

struct GBZScan: Hashable {
    let track: PanGBZ.Track
    let range: ClosedRange<Int>

    /// Count the entire anchored bin even if only its edge is on screen.
    static func covering(_ visible: ClosedRange<Int>, in track: ClosedRange<Int>, bin: Int) -> ClosedRange<Int> {
        guard bin > 0 else { return visible }
        let first = (visible.lowerBound - 1) / bin * bin + 1
        let last = ((visible.upperBound - 1) / bin + 1) * bin
        return max(track.lowerBound, first)...min(track.upperBound, last)
    }
}

struct GBZNavigator: View {
    let model: GBZState
    var compact = false
    var slim = false
    @State private var profile: GBZProfile?
    @State private var source: PanGBZ.Track?
    private var scan: GBZScan? { model.referenceRead?.key }
    @State private var failedScan: GBZScan?
    @State private var failure: String?
    @State private var gesture: GBZScale?
    @State private var pivot: Int?
    @State private var help = false
    @State private var expansion: Bool?
    private var expanded: Bool { expansion ?? !compact }
    @State private var hover: Double?
    private var bounds: ClosedRange<Int> { model.trackBounds }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }
    private var scale: GBZScale {
        let r = model.overviewRange ?? bounds
        return GBZScale(bounds, width: r.count, anchor: r.lowerBound, fraction: 0)
    }

    var body: some View {
        let current = gesture ?? scale
        let range = current.range
        let track = model.track
        let aligned = model.binWidth
        let bin = aligned > 0 && range.count >= aligned * 2 ? aligned : 0
        let settled = scale.range
        let settledBin = aligned > 0 && settled.count >= aligned * 2 ? aligned : 0
        let request = GBZScan(track: track, range: GBZScan.covering(settled, in: bounds, bin: settledBin))
        let strip = scan == request && range == settled ? model.referenceRead?.data : nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Button {
                    expansion = !expanded
                    hover = nil
                } label: {
                    Label("Overview", systemImage: expanded ? "chevron.down" : "chevron.right").fontWeight(.semibold)
                }.buttonStyle(.plain).fixedSize().help(expanded ? "Collapse overview" : "Show overview")
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if !slim {
                    Text("\(range.lowerBound)–\(range.upperBound)").monospacedDigit().lineLimit(1)
                        .help("Visible reference interval in bases. Graph routes are local to the selected position.")
                }
                Button("About the overview", systemImage: "info.circle") { help.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .popover(isPresented: $help) {
                        Text("Drag or scroll to pan. Click to inspect a base. Pinch or Option-scroll to zoom. Fit restores the chromosome.\n\nChoose 25 kb or 100 kb bins to compare neighboring intervals. Fixed bins start at base 1. Edge bars use complete bins clipped to the indexed track. Bars show log density per recorded kb. Zooming inside two bins reveals finer detail. Blank stretches have no recorded reference.\n\nFor intervals spanning up to 1 Mb including edge bins, LGE counts reference steps with more than one recorded next segment. Each split is marked at the last base before the choice. A repeated step can contribute at several positions. Wider views estimate reference segments per kb from checkpoints, with a logarithmic scale. Neither measure gives haplotype frequency or variant count.")
                            .frame(width: 326, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding()
                    }
                Spacer(minLength: 2)
                Picker("Bins", selection: Binding(get: { aligned }, set: { model.showBins($0) })) {
                    Text("Auto bins").tag(0)
                    Text("25 kb bins").tag(25_000).disabled(bounds.count < 50_000)
                    Text("100 kb bins").tag(100_000).disabled(bounds.count < 200_000)
                }.labelsHidden().fixedSize().help("Compare adjacent bins starting at reference base 1. Zoom in for individual splits.")
                controls(range)
            }.controlSize(.small)
            if expanded {
                plot(current, strip: strip, bin: bin)
                    .help("Drag to pan. Pinch or Option-scroll to zoom. Click to inspect a base.")
                HStack(spacing: 6) {
                    if let strip, strip.recorded == 0 {
                        Text("No recorded reference here")
                    } else if let strip {
                        Text(strip.splits.count.formatted() + " splits · " + strip.recorded.formatted() + " recorded bp" +
                             (range.count <= 80 ? "" : " · splits/kb · log") + (bin > 0 ? " · full bins" : ""))
                            .help("Exact reference positions with two or more observed outgoing destinations in this interval.")
                    } else if let failure, failedScan == request, gesture == nil {
                        Text(verbatim: failure).foregroundStyle(.secondary)
                    } else {
                        Text(request.range.count <= 1_000_000 && gesture == nil ? "Reading reference…" : "Estimated segments/kb · log")
                    }
                    Spacer(minLength: 3)
                    if aligned > 0 && bin == 0 && hover == nil && range.contains(model.position) {
                        Text("Bins hidden at this width")
                    } else if !range.contains(model.position), gesture == nil {
                        Button("Show selected base") { model.preset(range.count) }.buttonStyle(.link)
                    } else if let hover, gesture == nil {
                        let base = current.base(at: hover)
                        Text(verbatim: annotation(at: base, range: range, strip: strip, bin: bin))
                    } else if gesture != nil {
                        Text("Preview · \(range.count.formatted()) bp")
                    }
                }.monospacedDigit().lineLimit(1).foregroundStyle(.secondary)
                GBZGeneLane(model: model, range: settled, compact: compact, preview: gesture != nil)
            } else if compact {
                GBZGeneLane(model: model, range: settled, compact: true, preview: gesture != nil)
            }
        }.font(detail).padding(.horizontal, 14).padding(.vertical, compact ? 3 : 6)
            .onChange(of: model.position) {
                if let range = model.overviewRange, !range.contains(model.position) {
                    model.overviewRange = GBZScale(bounds, width: range.count, anchor: model.position).range
                }
            }
            .task(id: track) {
                gesture = nil
                pivot = nil
                do {
                    let indexed = try await model.archive.referenceProfile(for: track)
                    guard track == model.track, !Task.isCancelled else { return }
                    profile = GBZProfile(spans: indexed)
                    source = track
                    model.transitProfile = (track, GBZProfile(spans: indexed))
                } catch {
                    if !Task.isCancelled { model.inputError = "Overview unavailable. " + error.localizedDescription }
                }
            }
            .task(id: request) {
                guard request.range.count <= 1_000_000, scan != request else { return }
                failedScan = nil
                do {
                    try await Task.sleep(for: .milliseconds(55))
                    let output = try await model.archive.referenceStrip(for: track, range: request.range)
                    try Task.checkCancellation()
                    model.referenceRead = (request, output)
                    failure = nil
                } catch {
                    if !Task.isCancelled {
                        failedScan = request
                        failure = "Estimate only · " + error.localizedDescription
                    }
                }
            }
    }

    @ViewBuilder private func controls(_ range: ClosedRange<Int>) -> some View {
        Menu {
            ForEach([10_000_000, 1_000_000, 100_000, 25_000, 5000, 1000, 100, 10, 1], id: \.self) { width in
                Button("View " + Self.label(width)) { model.preset(width) }.disabled(width > bounds.count)
            }
        } label: { Text("View " + Self.label(range.count)) }
        .fixedSize().help("Set the width of the overview around the selected base")
        if slim {
            Menu {
                overviewButtons(range)
            } label: { Label("Overview navigation", systemImage: "ellipsis.circle") }
                .labelStyle(.iconOnly).fixedSize()
        } else {
            overviewButtons(range)
        }
    }

    @ViewBuilder private func overviewButtons(_ range: ClosedRange<Int>) -> some View {
        if range != bounds {
            Button("Previous overview", systemImage: "chevron.left") { apply(scale.shifted(-0.75)) }
                .labelStyle(.iconOnly).disabled(range.lowerBound == bounds.lowerBound)
            Button("Next overview", systemImage: "chevron.right") { apply(scale.shifted(0.75)) }
                .labelStyle(.iconOnly).disabled(range.upperBound == bounds.upperBound)
        }
        Button("Zoom out", systemImage: "minus.magnifyingglass") { resize(0.2) }
            .labelStyle(.iconOnly).disabled(range == bounds).help("Show a wider interval")
        Button("Zoom in", systemImage: "plus.magnifyingglass") { resize(5) }
            .labelStyle(.iconOnly).disabled(range.count <= 1).help("Zoom around the selected base")
        Button("Fit") { model.fit() }
            .disabled(range == bounds && model.transitFit).help("Show the entire contig")
    }

    static func label(_ width: Int) -> String {
        if width >= 1_000_000 { return (Double(width) / 1_000_000).formatted(.number.precision(.fractionLength(0...2))) + " Mb" }
        if width.isMultiple(of: 1000) { return (width / 1000).formatted() + " kb" }
        return width.formatted() + " bp"
    }

    private func annotation(at base: Int, range: ClosedRange<Int>, strip: PanGBZ.ReferenceStrip?, bin: Int) -> String {
        if let profile, source == model.track, !profile.spans.contains(where: { $0.range.contains(base) }) {
            return "No recorded reference at " + base.formatted()
        }
        guard bin > 0, let strip else { return "Base " + base.formatted() }
        let start = (base - 1) / bin * bin + 1
        let portion = max(start, strip.range.lowerBound)...min(start + bin - 1, strip.range.upperBound)
        let count = strip.splits.lazy.filter { portion.contains($0) }.count
        return portion.lowerBound.formatted() + "–" + portion.upperBound.formatted() + " · " + count.formatted() + " splits"
    }

    private func resize(_ factor: Double) {
        let anchor = scale.range.contains(model.position) ? model.position : scale.base(at: 0.5)
        let updated = scale.zoom(by: factor, at: scale.center(of: anchor))
        apply(updated, focus: anchor)
    }

    private func apply(_ new: GBZScale, focus: Int? = nil) {
        let target = focus ?? new.base(at: 0.5)
        if new.range.count <= 5000, !recorded(target) { return }
        model.frame(new.range, focus: target)
    }

    private func recorded(_ base: Int) -> Bool {
        if source == model.track, let profile, !profile.spans.contains(where: { $0.range.contains(base) }) {
            model.inputError = "No recorded reference at " + base.formatted() + ". Choose a point on the baseline."
            return false
        }
        return true
    }

    private func choose(_ base: Int) {
        guard recorded(base) else { return }
        if model.page?.ruler.range.contains(base) == true { model.focus(base) }
        else { model.open(model.track, at: base, span: model.span) }
    }

    private func handle(_ input: GBZPanSurface.Input) {
        switch input {
        case let .tap(fraction): choose(scale.base(at: fraction))
        case let .pan(fraction):
            pivot = nil
            gesture = scale.shifted(fraction)
        case let .zoom(factor, anchor):
            let x = min(1, max(0, anchor))
            pivot = scale.base(at: x)
            gesture = scale.zoom(by: factor, at: x)
        case .finish:
            if let gesture, gesture.range != scale.range { apply(gesture, focus: pivot) }
            gesture = nil
            pivot = nil
        case .cancel:
            gesture = nil
            pivot = nil
        }
    }

    private func plot(_ view: GBZScale, strip: PanGBZ.ReferenceStrip?, bin: Int) -> some View {
        let base = pivot ?? model.position
        let marker = view.center(of: base)
        let detailSpan = model.span
        let letters = view.range.count <= 80 && gesture == nil ? model.page?.ruler : nil
        return GeometryReader { geo in
            let width = max(1, geo.size.width)
            ZStack(alignment: .topLeading) {
                GBZProfileBars(profile: source == model.track ? profile : nil, range: view.range,
                               track: bounds, strip: strip, bin: bin, ruler: letters, selected: base)
                if view.range.contains(base) {
                    let x = marker * width
                    let window = min(width, max(4, width * Double(detailSpan) / Double(view.range.count)))
                    if view.range.count > detailSpan {
                        Rectangle().fill(Color.accentColor.opacity(0.18)).frame(width: window)
                            .offset(x: min(width - window, max(0, x - window / 2)))
                    }
                    if letters == nil {
                        Rectangle().fill(Color.accentColor).frame(width: 2).offset(x: min(width - 2, x))
                    }
                    Circle().fill(Color.accentColor).frame(width: 7, height: 7).offset(x: x - 3.5)
                }
                GBZPanSurface(inset: 0, receive: handle)
            }.clipped().contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case let .active(point) = phase { hover = min(1, max(0, point.x / width)) }
                    else { hover = nil }
                }
        }
        .frame(height: 40)
        .help("Drag or scroll to pan. Pinch or Option-scroll to zoom. Click to inspect a base.")
        .accessibilityElement()
        .accessibilityLabel("Reference overview")
        .accessibilityValue("\(model.track.contig), \(view.range.lowerBound) to \(view.range.upperBound), base \(base)")
        .accessibilityAdjustableAction { direction in
            let step = max(1, view.range.count / 20)
            let target = min(bounds.upperBound, max(bounds.lowerBound, base + (direction == .increment ? step : -step)))
            if let profile, source == model.track,
               let landed = profile.destination(target, forward: direction == .increment) {
                choose(landed)
                if landed != target { model.inputError = "Skipped a reference gap to " + landed.formatted() + "." }
            } else { choose(target) }
        }
    }
}

struct GBZProfileBars: View {
    let profile: GBZProfile?
    let range: ClosedRange<Int>
    let track: ClosedRange<Int>
    let strip: PanGBZ.ReferenceStrip?
    let bin: Int
    let ruler: GBZRuler?
    let selected: Int

    var body: some View {
        Canvas { context, size in
            guard let profile else { return }
            let width = size.width / CGFloat(range.count)
            var mask = Path()
            for span in profile.spans where span.range.overlaps(range) {
                let part = span.range.clamped(to: range)
                let a = CGFloat(part.lowerBound - range.lowerBound) * width
                mask.addRect(CGRect(x: a, y: 0, width: CGFloat(part.count) * width, height: size.height))
            }
            context.clip(to: mask)
            context.fill(Path(CGRect(x: 0, y: size.height - 3, width: size.width, height: 3)),
                         with: .color(.primary.opacity(0.72)))
            if let ruler, width >= 11, ruler.range.lowerBound <= range.lowerBound, ruler.range.upperBound >= range.upperBound {
                for position in range {
                    guard let base = ruler.context(at: position)?.base else { continue }
                    let x = (CGFloat(position - range.lowerBound) + 0.5) * width
                    let letter = Text(verbatim: base).font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundColor(position == selected ? .accentColor : .primary)
                    context.draw(letter, at: CGPoint(x: x, y: size.height / 2))
                    if ruler.splits.contains(position) {
                        context.fill(Path(CGRect(x: x - 3, y: size.height - 8, width: 6, height: 3)),
                                     with: .color(.accentColor))
                    }
                }
                return
            }
            // Exact split positions, reduced to screen columns or aligned
            // bins. Density uses recorded bases, excluding gaps.
            var bars = Path()
            if let strip {
                let first = range.lowerBound
                let stride = bin > 0 ? bin : max(1, Int(ceil(Double(range.count) / max(1, size.width / 3))))
                let origin = bin > 0 ? ((first - 1) / stride) * stride + 1 : first
                let n = (range.upperBound - origin) / stride + 1
                var counts = Array(repeating: 0, count: n)
                for split in strip.splits { counts[(split - origin) / stride] += 1 }
                for i in counts.indices where counts[i] > 0 {
                    let start = max(strip.range.lowerBound, origin + i * stride)
                    let end = min(strip.range.upperBound, origin + (i + 1) * stride - 1)
                    let recorded = profile.spans.reduce(0) { total, span in
                        total + max(0, min(end, span.range.upperBound) - max(start, span.range.lowerBound) + 1)
                    }
                    guard recorded > 0 else { continue }
                    let h = (size.height - 8) * log1p(1000 * Double(counts[i]) / Double(recorded)) / log(1001.0)
                    let x = CGFloat(start - first) * width
                    let w = CGFloat(end - start + 1) * width
                    bars.addRect(CGRect(x: x, y: size.height - h - 3, width: max(1, w - (w > 5 ? 1 : 0)), height: h))
                }
                context.fill(bars, with: .color(.accentColor.opacity(0.64)))
            } else {
                let aligned = bin > 0 && range.count / bin < 99_999
                let expanded = GBZScan.covering(range, in: track, bin: bin)
                let bins = aligned ? profile.fixed(expanded, width: bin) : profile.bins(range, count: max(1, Int(size.width / 2)))
                for (i, item) in bins.enumerated() {
                    guard let density = item.density else { continue }
                    let h = (size.height - 7) * min(1, log1p(density) / log(1001.0))
                    let a = aligned ? i * bin - (range.lowerBound - 1) % bin : Int(Double(i) * Double(range.count) / Double(bins.count))
                    let b = aligned ? a + bin : Int(Double(i + 1) * Double(range.count) / Double(bins.count))
                    bars.addRect(CGRect(x: CGFloat(a) * width, y: size.height - 3 - h,
                                        width: CGFloat(b - a) * width, height: h))
                }
                context.fill(bars, with: .color(.secondary.opacity(0.78)))
            }
        }
    }
}
