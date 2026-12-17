// SPDX-License-Identifier: MIT
import SwiftUI
import LungfishKit

struct GBZMemberDetails: View {
    let model: GBZState
    let map: GBZCohortMap
    let member: GBZCohortMap.Member
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: member.id).fontWeight(.semibold)
            if let labels = member.labels, !labels.isEmpty {
                Text("Feature evidence · " + member.group).foregroundStyle(.secondary)
            }
            if let summary = member.consensus, summary.count > 0 {
                Text("Across \(summary.count) labelled genes · " + summary.group)
                    .help("Candidates shared by labelled genes in this assembly’s graph fragments")
            }
            if let trace = member.trace {
                Text("\(member.fragments.count) fragments · \(trace.anchors) anchors · \(trace.reverse ? "Reverse" : "Forward")")
                Text("Map anchors · " + map.contigs[trace.path] + " " + coordinates(trace.source))
                    .foregroundStyle(.secondary)
                if trace.bypass { Text("Bypasses reference feature nodes").foregroundStyle(.purple) }
            } else { Text("Unplaced · insufficient ordered anchors") }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if map.feature != nil {
                        if let labels = member.labels {
                            Text("Matching annotations (\(labels.count))").fontWeight(.medium)
                            ForEach(labels.indices, id: \.self) { i in
                                let item = labels[i]
                                let title = item.name + (item.related ? " · related" : "")
                                location(title, item.contig, item.range)
                                if !item.hints.isEmpty {
                                    Text("Candidates · " + item.hints.joined(separator: " / ")).foregroundStyle(.secondary)
                                }
                            }
                        } else { Text("Matching annotations unavailable") }
                        Divider()
                        Text("Exact feature walks (\(member.copies.count))").fontWeight(.medium)
                            .help("Complete signed step matches on all fragments, including repeated occurrences.")
                        visits(member.copies)
                        Divider()
                    }
                    Text("Window crossings (\(member.crossings.count))").fontWeight(.medium)
                        .help("Consecutive compatible boundary visits on one fragment. Repeats count separately.")
                    if member.crossings.isEmpty { Text("No paired boundary visits").foregroundStyle(.secondary) }
                    visits(member.crossings)
                    if map.limited { Text("Search limit reached").foregroundStyle(.secondary) }
                }.padding(.trailing, 7)
            }
        }.font(ContentTypographyModel.shared.font(for: .detail))
            .frame(width: 337, height: 330).padding()
    }

    private func visits(_ list: [GBZCohortEvidence.Span]) -> some View {
        ForEach(list.indices, id: \.self) { i in
            let span = list[i]
            let title = (span.reverse ? "← " : "→ ") + span.range.count.formatted() + " bp" + (span.bypass ? " · Bypass" : "")
            location(title, map.contigs[span.pathIndex], span.range)
        }
    }

    private func coordinates(_ span: ClosedRange<Int>) -> String {
        span.lowerBound.formatted() + "–" + span.upperBound.formatted()
    }

    private func location(_ title: String, _ contig: String, _ span: ClosedRange<Int>) -> some View {
        Button {
            let base = span.lowerBound + (span.count - 1) / 2
            dismiss()
            model.genes.clearGene()
            model.navigate(reference: member.id, contig: contig, position: base)
            model.preset(min(100_000, max(1000, map.range.count)))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                Text(verbatim: contig + " " + coordinates(span)).foregroundStyle(.secondary)
            }
        }.buttonStyle(.link).help("Open this interval on its own assembly")
    }
}
