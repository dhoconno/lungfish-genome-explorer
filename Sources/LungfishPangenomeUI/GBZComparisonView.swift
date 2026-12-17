// SPDX-License-Identifier: MIT
import SwiftUI
import LungfishKit

struct GBZComparisonTools: View {
    let map: GBZCohortMap
    @Bindable var session: GBZCohortSession
    @State private var finding = false
    @State private var search = ""
    var body: some View {
        Button { finding.toggle() } label: {
            ViewThatFits(in: .horizontal) {
                Label("Find haplotype", systemImage: "magnifyingglass").fixedSize()
                Image(systemName: "magnifyingglass")
            }
        }
            .accessibilityLabel("Find haplotype")
            .help("Choose a haplotype to inspect or pin beside the reference")
            .popover(isPresented: $finding) {
                VStack(alignment: .leading) {
                    TextField("Find haplotype", text: $search)
                    ScrollView {
                        VStack {
                            ForEach(map.members.filter { search.isEmpty || $0.id.localizedStandardContains(search) }) { m in
                                HStack {
                                    Button(m.id) {
                                        session.selectedID = m.id
                                        session.selectedBlock = nil
                                        finding = false
                                    }.buttonStyle(.link)
                                    Spacer()
                                    if !m.isReference { GBZPinButton(id: m.id, session: session) }
                                }
                            }
                        }
                    }
                }.frame(width: 268, height: 280).padding()
            }
        if map.canCompareGenes {
            ViewThatFits(in: .horizontal) {
                orderPicker.labelsHidden().fixedSize()
                Menu { orderPicker } label: {
                    Label("Row order", systemImage: "arrow.up.arrow.down")
                }.labelStyle(.iconOnly).fixedSize()
            }.help("Order rows by name or by candidate labels shared across genes")
        }
        let otherCount = map.members.count - 1
        let count = otherCount == 1 ? "Reference + 1 haplotype" : "Reference + \(otherCount) haplotypes"
        ViewThatFits(in: .horizontal) {
            Text(count).fixedSize()
            Text("Ref + \(otherCount)").fixedSize()
        }.foregroundStyle(.secondary).accessibilityLabel(count)
        if map.limited || session.comparison?.limited == true {
            ViewThatFits(in: .horizontal) {
                Label("Limited · Some results incomplete", systemImage: "exclamationmark.triangle").fixedSize()
                Label("Limited", systemImage: "exclamationmark.triangle").fixedSize()
                Image(systemName: "exclamationmark.triangle")
            }.help("Limited · Some results incomplete").accessibilityLabel("Limited · Some results incomplete")
        }
    }

    private var orderPicker: some View {
        Picker("Row order", selection: $session.sortByGroup) {
            Text("Name").tag(false)
            Text("Shared candidates").tag(true)
        }
    }
}

private struct GBZPinButton: View {
    let id: String
    let session: GBZCohortSession

    var body: some View {
        let pinned = session.pinned.contains(id)
        let full = session.pinned.count >= 2 && !pinned
        Button {
            if pinned { session.pinned.removeAll { $0 == id } }
            else if !full { session.pinned.append(id) }
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .frame(width: 22, height: 20).contentShape(Rectangle())
        }.buttonStyle(.borderless).disabled(full)
            .accessibilityLabel((pinned ? "Unpin " : "Pin ") + id)
            .help(full ? "Unpin a haplotype to choose another" : pinned ? "Unpin " + id : "Keep " + id + " beside the reference")
    }
}

struct GBZComparisonView: View {
    let map: GBZCohortMap
    let comparison: GBZComparison
    let session: GBZCohortSession
    let scale: GBZScale
    let interact: (GBZPanSurface.Input) -> Void
    @State private var hovered: String?
    @FocusState private var focusedRow: String?
    @State private var showsKey = false
    private var fixed: [Int] {
        let reference = map.members.indices.filter { map.members[$0].isReference }
        let pins = session.pinned.compactMap { id in
            map.members.firstIndex(where: { !$0.isReference && $0.id == id })
        }
        return reference + pins
    }

    private var scrolling: [Int] {
        let indices = map.members.indices.filter { !map.members[$0].isReference && !session.pinned.contains(map.members[$0].id) }
        guard session.sortByGroup && map.canCompareGenes else { return indices }
        return indices.sorted {
            let a = map.members[$0], b = map.members[$1]
            return (a.consensus?.group ?? "~", a.id) < (b.consensus?.group ?? "~", b.id)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let left = min(240, max(154, geo.size.width * 0.24))
            let minimum = max(20, ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 19))
            let rowHeight = min(34, max(minimum, (geo.size.height - 58) / CGFloat(max(1,map.members.count))))
            let freeze = Self.canFreeze(height: geo.size.height, rowHeight: rowHeight, fixed: fixed.count)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text("Haplotype").fontWeight(.medium).frame(width: left, alignment: .leading)
                    ruler
                }.frame(height: 26)
                ForEach(freeze ? fixed : [], id: \.self) { i in
                    row(i, width: left).frame(height: rowHeight)
                }
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(freeze ? scrolling : fixed + scrolling, id: \.self) { i in
                                row(i, width: left).frame(height: rowHeight).id(map.members[i].id)
                            }
                        }
                    }.onChange(of: session.selectedID) {
                        if let id = session.selectedID { proxy.scrollTo(id) }
                    }
                }
                Divider()
                legend(plotWidth: geo.size.width - left - 6)
            }
        }
    }

    /// Leave space for the ruler, key and two scrollable rows. In short
    /// windows pins keep their order and scroll together with the reference.
    static func canFreeze(height: CGFloat, rowHeight: CGFloat, fixed: Int) -> Bool {
        height >= 62 + CGFloat(fixed + 2) * rowHeight
    }

    private func legend(plotWidth: CGFloat) -> some View {
        let unit = plotWidth / CGFloat(scale.range.count)
        let narrow = comparison.blocks.contains { block in
            guard block.range.overlaps(scale.range) else { return false }
            let width = CGFloat(block.range.count) * unit - 0.7
            if width >= 16 { return false }
            return block.cells.indices.contains { i in
                if block.evidence.indices.contains(i), block.evidence[i].symbol != nil { return width < 11 }
                switch block.cells[i] {
                case .same: return false
                case .alternative(let id): return width < (id > 9 ? 16 : 9)
                default: return width < 9
                }
            }
        }
        return HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { routeKeys; positionKeys }.fixedSize()
                HStack(spacing: 10) { routeKeys; moreKey }.fixedSize()
                moreKey
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                Text("Numbers apply within one column")
                if narrow { Text("Zoom in to see marks") }
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
        }.frame(minHeight: 30)
    }

    private var moreKey: some View {
        Button("Key", systemImage: "list.bullet") { showsKey.toggle() }
            .controlSize(.small)
            .popover(isPresented: $showsKey) {
                VStack(alignment: .leading, spacing: 8) {
                    routeKeys
                    positionKeys
                    Text("A repeated boundary can occur anywhere on this haplotype.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding().fixedSize()
            }
    }

    @ViewBuilder private var routeKeys: some View {
        key(color(.same), "", "Matches reference")
        key(color(.alternative(1)), "1", "Different route")
        key(color(.multiple), "×", "Repeated boundary")
        key(color(.unresolved), "·", "Unresolved", outline: true)
    }

    private var bridgeTint: Color { .purple.opacity(0.34) }

    @ViewBuilder private var positionKeys: some View {
        key(bridgeTint, "↷", "Skips")
        key(bridgeTint, "≠", "Other route")
        Text("↶ Reversed")
        Text("↗ Check placement")
    }

    private func key(_ tint: Color, _ mark: String, _ name: String, outline: Bool = false) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 15, height: 14)
                .overlay {
                    if outline { RoundedRectangle(cornerRadius: 2).stroke(Color.secondary, lineWidth: 0.8) }
                    Text(mark).font(.system(size: 11, weight: .semibold))
                }.accessibilityHidden(true)
            Text(name)
        }
    }

    private func row(_ index: Int, width: CGFloat) -> some View {
        let member = map.members[index]
        let selected = session.selectedID == member.id
        return HStack(spacing: 6) {
            HStack(spacing: 3) {
                if member.isReference {
                    Image(systemName: "scope").frame(width: 22).accessibilityLabel("Reference")
                } else { GBZPinButton(id: member.id, session: session) }
                Button {
                    session.selectedID = member.id
                    session.selectedBlock = nil
                    focusedRow = member.id
                } label: {
                    Text(verbatim: member.id).lineLimit(1).truncationMode(.middle)
                        .fontWeight(member.isReference || selected ? .semibold : .regular)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Inspect " + member.id)
                if member.isReference, member.id != "Reference" {
                    Text("Reference").font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                if member.copies.count > 1 {
                    Text("×\(member.copies.count)").help("Exact visits to the selected feature across all fragments")
                }
                if member.trace?.bypass == true || member.crossings.contains(where: \.bypass) {
                    Image(systemName: "arrow.turn.up.right").foregroundStyle(.purple)
                        .accessibilityLabel("Bypass").help("A recorded path skips the selected feature’s graph nodes")
                }
                if !member.isReference, session.sortByGroup && map.canCompareGenes, let summary = member.consensus {
                    Text(summary.group).foregroundStyle(.secondary).lineLimit(1).help(summary.group)
                }
            }.frame(width: width)
            strip(index)
        }
        .background(selected ? Color.accentColor.opacity(0.15) : hovered == member.id ? Color.secondary.opacity(0.09) : .clear)
        .onHover { active in hovered = active ? member.id : nil }
    }

    private func offset(_ base: Int, _ w: CGFloat) -> CGFloat {
        CGFloat(base - scale.range.lowerBound) / CGFloat(scale.range.count) * w
    }

    private var ruler: some View {
        Canvas { context, size in
            if let span = map.feature, span.overlaps(scale.range) {
                let x = offset(span.lowerBound, size.width)
                let end = offset(span.upperBound + 1, size.width)
                context.fill(Path(CGRect(x: x, y: 21, width: max(2,end-x), height: 4)), with: .color(.accentColor))
            }
            let ticks = max(1,min(scale.range.count - 1, Int(size.width / 135)))
            for i in 0...ticks where i == 0 || scale.range.count > 1 {
                let f = Double(i) / Double(ticks)
                let text = Text(verbatim: scale.base(at: f).formatted()).font(.system(size: 11, design: .monospaced))
                context.draw(text, at: CGPoint(x: f * size.width, y: 12), anchor: i == 0 ? .leading : i == ticks ? .trailing : .center)
            }
        }.overlay { GBZPanSurface(inset: 0, receive: interact) }
            .accessibilityLabel("Reference positions \(scale.range.lowerBound) to \(scale.range.upperBound)")
    }

    private func color(_ cell: GBZComparison.Cell) -> Color {
        switch cell {
        case .same: .secondary.opacity(0.34)
        case .alternative: .blue.opacity(0.48)
        case .multiple: .orange.opacity(0.46)
        case .unresolved: .secondary.opacity(0.075)
        }
    }

    private func strip(_ i: Int) -> some View {
        let blocks = comparison.blocks
        let member = map.members[i]
        let index = session.selectedBlock
        return Canvas { context, size in
            for (n,b) in blocks.enumerated() {
                let evidence = b.evidence.indices.contains(i) ? b.evidence[i] : nil
                let linked = evidence?.columns ?? n..<(n + 1)
                guard linked.lowerBound == n else { continue }
                let start = offset(b.range.lowerBound,size.width)
                let end = offset(blocks[linked.upperBound - 1].range.upperBound+1,size.width)
                guard end > 0, start < size.width else { continue }
                let rect = CGRect(x: start, y: 1, width: max(1,end-start-0.7), height: max(1,size.height-2))
                let cell = b.cells[i]
                let path = Path(roundedRect: rect, cornerRadius: 1.5)
                let detour = evidence?.bridge != nil || evidence?.symbol == "↷"
                context.fill(path, with: .color(detour ? bridgeTint : color(cell)))
                if cell == .unresolved && !detour {
                    context.stroke(path, with: .color(.secondary), lineWidth: 0.8)
                }
                var mark: String
                switch cell {
                case .same: mark = ""
                case .alternative(let id): mark = String(id)
                case .multiple: mark = "×"
                case .unresolved: mark = "·"
                }
                if let symbol = evidence?.symbol {
                    if case .alternative = cell, rect.width >= CGFloat(14 + mark.count * 7) {
                        mark += symbol
                    } else {
                        mark = symbol
                    }
                }
                let required: CGFloat = evidence?.symbol != nil ? 11 : (mark.count > 1 ? 16 : 9)
                if !mark.isEmpty && rect.width >= required {
                    let glyph = Text(verbatim: mark)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.primary)
                    context.draw(glyph, at: CGPoint(x: rect.midX, y: rect.midY))
                } else if !mark.isEmpty && rect.width >= 3 {
                    // Retain a visible cue even where the full mark cannot fit.
                    let dash = CGRect(x: rect.minX + 0.5, y: rect.midY - 0.75,
                                      width: rect.width - 1, height: 1.5)
                    context.fill(Path(dash), with: .color(.primary.opacity(0.8)))
                }
                if let index, linked.contains(index) { context.stroke(path, with: .color(.primary), lineWidth: member.id == session.selectedID ? 2 : 0.65) }
            }
        }.overlay {
            GBZPanSurface(inset: 0, passVertical: true) { action in
                if case .tap(let x) = action {
                    let base = scale.base(at: x)
                    focusedRow = member.id
                    session.selectedID = member.id
                    session.selectedBlock = blocks.firstIndex { $0.range.contains(base) }
                } else { interact(action) }
            }
        }
        .focusable()
        .focused($focusedRow, equals: member.id)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else {
                return .ignored
            }
            if press.key == .leftArrow || press.key == .rightArrow {
                step(member.id, forward: press.key == .rightArrow)
            } else {
                moveRow(i, down: press.key == .downArrow)
            }
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(member.id)
        .accessibilityValue(spokenResult(i))
        .accessibilityHint("Adjust to inspect blocks. Use the arrow keys to change rows or blocks.")
        .accessibilityAddTraits(member.id == session.selectedID ? .isSelected : [])
        .help("Select a block or use arrow keys to inspect its route and position.")
        .accessibilityAdjustableAction { direction in
            step(member.id, forward: direction == .increment)
        }
    }

    private func moveRow(_ i: Int, down: Bool) {
        let order = fixed + scrolling
        guard let current = order.firstIndex(of: i) else { return }
        let next = current + (down ? 1 : -1)
        guard order.indices.contains(next) else { return }
        let id = map.members[order[next]].id
        session.selectedID = id
        focusedRow = id
    }

    private func step(_ id: String, forward: Bool) {
        let count = comparison.blocks.count
        guard count > 0 else { return }
        let index = session.selectedID == id ? session.selectedBlock : nil
        let next = forward ? (index ?? -1) + 1 : (index ?? count) - 1
        session.selectedID = id
        session.selectedBlock = max(0, min(count - 1, next))
    }

    private func spokenResult(_ i: Int) -> String {
        let blocks = comparison.blocks
        guard session.selectedID == map.members[i].id,
              let n = session.selectedBlock, blocks.indices.contains(n) else {
            return rowSummary(i)
        }
        let block = blocks[n]
        let evidence = block.evidence.indices.contains(i) ? block.evidence[i] : nil
        let outcome: String
        switch block.cells[i] {
        case .same: outcome = "Matches reference"
        case .alternative(let id): outcome = "Different route \(id)"
        case .multiple: outcome = "Repeated boundary on this haplotype"
        case .unresolved: outcome = "Unresolved"
        }
        var parts = ["Block \(n + 1) of \(blocks.count)"]
        if evidence?.bridge == nil { parts.append(outcome) }
        switch evidence?.symbol {
        case "↷": parts.append("Skips reference sequence")
        case "≠": parts.append("Other route across blocks")
        case "↶": parts.append("Check direction")
        case "↗": parts.append("Check placement")
        default: break
        }
        parts.append("Reference \(block.range.lowerBound) through \(block.range.upperBound)")
        if let note = evidence?.note { parts.append(note) }
        return parts.joined(separator: ". ")
    }

    // A bridge is one observation over several unresolved blocks. Count the
    // observation once and keep the per-block outcomes independent.
    private func rowSummary(_ i: Int) -> String {
        var same = 0, different = 0, repeated = 0, unresolved = 0, skips = 0, detours = 0
        for (index, block) in comparison.blocks.enumerated() {
            switch block.cells[i] {
            case .same: same += 1
            case .alternative: different += 1
            case .multiple: repeated += 1
            case .unresolved: unresolved += 1
            }
            guard block.evidence.indices.contains(i) else { continue }
            let evidence = block.evidence[i]
            if let columns = evidence.columns, columns.lowerBound != index { continue }
            if evidence.symbol == "↷" { skips += 1 }
            if evidence.symbol == "≠" { detours += 1 }
        }
        var parts = ["\(comparison.blocks.count) blocks", "\(same) matching", "\(different) different"]
        if repeated > 0 { parts.append("\(repeated) with repeated boundaries") }
        if unresolved > 0 { parts.append("\(unresolved) unresolved") }
        if skips > 0 { parts.append("\(skips) skips") }
        if detours > 0 { parts.append("\(detours) other routes across blocks") }
        return parts.joined(separator: ", ")
    }
}
