// SPDX-License-Identifier: MIT
import LungfishIO
import LungfishKit
import SwiftUI

/// Ends whose complete walk fits each copy, projected onto the same guide as the pileup.
@MainActor
struct PanPileupCopies: View {
    let layout: PanPileupLayout
    @Bindable var state: PanPileupState
    @Binding var expanded: Bool
    let gutter: CGFloat
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { expanded.toggle() } label: {
                    Label("\(layout.byCopy.count) haplotypes", systemImage: expanded ? "chevron.down" : "chevron.right")
                }.buttonStyle(.plain).fontWeight(.medium)
                Spacer()
                if let id = state.selected {
                    let ids = layout.index.reads[id].compatible
                    Text(ids.map { "\($0.count) compatible" } ?? "Unresolved")
                    Button("Clear selection") { state.selected = nil }.buttonStyle(.link)
                } else {
                    Text("Compatible reads on guide").foregroundStyle(.secondary)
                }
                Image(systemName: "info.circle").help("Select a row to filter reads. A read can match multiple haplotypes. Never sum rows for depth. Empty rows do not prove absence.")
            }.padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color(nsColor: .controlBackgroundColor))
            if expanded {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(layout.byCopy.indices, id: \.self) { id in track(id) }
                    }
                }.frame(height: height)
            }
        }.font(ContentTypographyModel.shared.font(for: .detail))
    }

    private func track(_ id: Int) -> some View {
        let name = layout.index.copies[id].displayName
        let active = state.filter.copy == id
        let match = state.selected.map { layout.index.reads[$0].compatible?.contains(id) == true } ?? false
        let count = layout.byCopy[id].count
        let support = count == 1 ? "1 compatible read end" : "\(count.formatted()) compatible read ends"
        return Button { state.filter.copy = active ? nil : id } label: {
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "checkmark")
                        .opacity(match || active ? 1 : 0)
                    Text(verbatim: gutter < 150 ? name.replacingOccurrences(of: " · copy ", with: " · ") : name).truncationMode(.middle).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }.padding(.horizontal, 6).frame(width: gutter)
                Canvas { context, size in
                    let range = layout.window.range
                    let unit = size.width / CGFloat(range.count)
                    for band in layout.bands[id] {
                        let rect = CGRect(x: CGFloat(band.bases.lowerBound - range.lowerBound) * unit,
                                          y: 3, width: max(1, CGFloat(band.bases.count) * unit), height: 11)
                        context.fill(Path(rect), with: .color(.accentColor.opacity(1 - pow(0.52, Double(band.layers)))))
                    }
                    if match, let row = state.selectedRow, !row.ambiguous {
                        for segment in row.segments {
                            let rect = CGRect(x: CGFloat(segment.bases.lowerBound - range.lowerBound) * unit,
                                              y: 2, width: max(2, CGFloat(segment.bases.count) * unit), height: 13)
                            context.fill(Path(rect), with: .color(.orange))
                        }
                    }
                }
            }
            .frame(height: 17).contentShape(Rectangle())
            .background(active || match ? Color.accentColor.opacity(0.13) : Color.primary.opacity(id.isMultiple(of: 2) ? 0.035 : 0))
        }
        .buttonStyle(.plain).accessibilityLabel(name)
        .accessibilityValue("\(support) excluding repeats" + (match ? ", matches selected read" : "") + (active ? ", filtering" : ""))
        .accessibilityHint(active ? "Clear the copy filter" : "Filter to reads compatible with this haplotype")
        .help(name + " · \(support), excluding repeats. Click to " + (active ? "clear the filter." : "filter reads."))
    }
}
