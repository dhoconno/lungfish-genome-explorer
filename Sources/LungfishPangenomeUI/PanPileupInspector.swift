// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

/// One selected read end and every chromosome copy whose recorded path contains its whole alignment.
/// The host supplies scrolling, padding and the Inspector background.
@MainActor
struct PanPileupInspector: View {
    let index: PanPileupIndex
    let row: PanPileupWindow.Row
    let sample: String
    @Binding var copyFilter: Int?
    @State private var expanded = false

    private static let shortList = 12
    private var bodyFont: Font { ContentTypographyModel.shared.font(for: .body) }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Selected read").font(heading).accessibilityAddTraits(.isHeader)
            if index.reads.indices.contains(row.id) {
                let read = index.reads[row.id]
                Text(verbatim: read.name).font(.caption.monospaced().bold())
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(read.name)
                facts(read)
                Divider()
                compatibility(matches(read))
            } else {
                note("This read is no longer in the loaded result. Select it again.")
            }
            if let copyFilter { filterStatus(copyFilter) }
        }
        .font(bodyFont)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: row.id) { expanded = false }
    }

    // MARK: Placement

    @ViewBuilder private func facts(_ read: PanPileupIndex.Read) -> some View {
        fact("Mapped sample", sample)
        fact("Position in view", position)
        if !row.ambiguous, !row.segments.isEmpty { fact("Direction on guide", direction) }
        fact("Read length", read.length.formatted() + " bp")
        fact("MAPQ", read.mapq == 255 ? "Unavailable" : read.mapq.formatted())
            .help("Confidence in this graph placement, not in which copy the read came from. Unavailable means the file records 255, not a high score.")
        fact("Differences in view", differences(read))
            .help("Compared with the read's own route through the graph, where that route is drawn on this guide.")
        if row.ambiguous {
            Label("The guide or this read repeats a segment, so its place in this view is unclear. It is left out of depth.",
                  systemImage: "exclamationmark.triangle")
                .font(detail).fixedSize(horizontal: false, vertical: true)
        }
        note("One alignment for one read end. A mate is a separate alignment, even if it has the same name.")
    }

    private var position: String {
        if row.ambiguous { return "Unclear (repeated segment)" }
        guard let low = row.segments.map(\.bases.lowerBound).min(),
              let high = row.segments.map(\.bases.upperBound).max() else { return "None" }
        let span = low == high ? low.formatted() : low.formatted() + "–" + high.formatted()
        return row.segments.count == 1 ? span : span + " in \(row.segments.count.formatted()) blocks"
    }

    /// Relative to the guide. A GAF strand is relative to the graph walk, so it is not shown as this direction.
    private var direction: String {
        switch Set(row.segments.map(\.reverse)) {
        case [true]: "Reverse (←)"
        case [false]: "Forward (→)"
        default: "Both. The route turns on this guide."
        }
    }

    private func differences(_ read: PanPileupIndex.Read) -> String {
        guard read.cs != nil else { return "Not recorded" }
        if row.ambiguous { return "Not shown for an unclear place" }
        let insertions = row.edits.filter { $0.label == "+" }.count
        let deletions = row.edits.filter { $0.label == "-" }.count
        let parts = [(row.edits.count - insertions - deletions, "mismatch", "mismatches"),
                     (insertions, "insertion", "insertions"), (deletions, "deletion mark", "deletion marks")]
            .filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.0 == 1 ? $0.1 : $0.2)" }
        return parts.isEmpty ? "None marked" : parts.joined(separator: ", ")
    }

    // MARK: Compatible copies

    /// Nil when the full set is unknown. An index outside `copies` also makes the set unknown,
    /// since dropping it could suggest that the read fits only one copy.
    private func matches(_ read: PanPileupIndex.Read) -> [Int]? {
        guard let ids = read.compatible, ids.allSatisfy({ index.copies.indices.contains($0) }) else { return nil }
        return Set(ids).sorted {
            let a = index.copies[$0], b = index.copies[$1]
            let order = a.sample.localizedStandardCompare(b.sample)
            return order == .orderedSame ? (a.phase, $0) < (b.phase, $1) : order == .orderedAscending
        }
    }

    @ViewBuilder private func compatibility(_ ids: [Int]?) -> some View {
        Text("Compatible chromosome copies").font(heading).accessibilityAddTraits(.isHeader)
        if let ids {
            switch ids.count {
            case 0:
                Text("No complete matching path")
                note("No single recorded path contains the whole alignment. This alone does not show a new haplotype or an error.")
            case 1:
                Text("Matches one copy's path")
                note(PanReadEvidenceDisplay.caution)
            default:
                Text("Matches \(ids.count.formatted()) copies' paths")
                note("The graph path alone cannot tell these copies apart. This is still one alignment, so do not add it once per copy.")
            }
            if !ids.isEmpty {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(expanded ? ids : Array(ids.prefix(Self.shortList)), id: \.self) { copyButton($0) }
                }
                if ids.count > Self.shortList {
                    Button(expanded ? "Show fewer" : "Show all \(ids.count.formatted()) copies") { expanded.toggle() }
                        .buttonStyle(.link).font(detail)
                }
                note("Choose a copy to show only reads that fit its path. Those reads may fit other copies too.")
            }
        } else {
            Text("Could not be checked")
            note("LGE could not establish the full set of matching copies for this alignment.")
        }
        note("These matches do not give a genotype, a phase or a copy number for \(sample).")
    }

    private func copyButton(_ id: Int) -> some View {
        let active = copyFilter == id
        return Button { copyFilter = active ? nil : id } label: {
            HStack(spacing: 6) {
                Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .foregroundStyle(active ? Color.accentColor : .secondary)
                Text(verbatim: name(id)).fontWeight(active ? .semibold : .regular)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(active ? "Show all reads again." : "Show only reads that fit \(name(id)).")
        .accessibilityLabel(name(id))
        .accessibilityHint(active ? "Shows all reads again." : "Shows only reads that fit this copy's path.")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Always visible while a filter is on, including when its copy is not in this read's list.
    private func filterStatus(_ id: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text(verbatim: "Showing only reads that fit " + (index.copies.indices.contains(id) ? name(id) : "an unknown copy"))
                .font(detail).fixedSize(horizontal: false, vertical: true)
            Button("Clear Copy Filter") { copyFilter = nil }.controlSize(.small)
                .help("Show reads whatever copies they fit.")
        }
    }

    /// Copy 0 is a recorded label. Only the graph's reserved value means that no number was recorded.
    private func name(_ id: Int) -> String {
        let copy = index.copies[id]
        return copy.sample + " · " + (copy.phase == Int(UInt32.max) ? "copy not numbered" : "copy \(copy.phase)")
    }

    private func fact(_ title: String, _ value: String) -> some View {
        InspectorKeyValueRow(title, value: value, font: bodyFont)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
