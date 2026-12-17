// SPDX-License-Identifier: MIT
import LungfishIO
import LungfishKit
import SwiftUI

/// Block results refer to one reference interval. Window crossings and full
/// feature matches span different regions and must retain their own labels.
@MainActor
struct GBZComparisonInspector: View {
    let model: GBZState
    let map: GBZCohortMap
    let memberIndex: Int
    @State private var showingLoci = false

    private var session: GBZCohortSession { model.cohort }
    private var member: GBZCohortMap.Member { map.members[memberIndex] }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }
    private var hasFeature: Bool { model.genes.selected?.track == model.track }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    session.selectedBlock = nil
                    session.selectedID = nil
                } label: {
                    Label(hasFeature ? "Back to feature" : "Back to selection", systemImage: "chevron.left")
                }
                .buttonStyle(.link).controlSize(.small)
                Text(verbatim: member.id).font(heading).textSelection(.enabled)
                Text("Reference · \(model.track.reference)").font(detail).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if map.limited || session.comparison?.limited == true {
                    Label("Search limited · results may be incomplete", systemImage: "exclamationmark.triangle")
                        .font(detail)
                }
                block
                if let span = map.feature, let feature = session.ready?.feature, feature.range == span {
                    Divider()
                    featureEvidence(feature)
                }
                Divider()
                placement
                Button("Inspect locations…") { showingLoci = true }
                    .controlSize(.small)
                    .help("View annotations and recorded walks on this haplotype")
                    .popover(isPresented: $showingLoci) {
                        GBZMemberDetails(model: model, map: map, member: member)
                    }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: session.ready) { showingLoci = false }
    }

    @ViewBuilder private var block: some View {
        if let selected = session.selectedBlock, let comparison = session.comparison,
           comparison.blocks.indices.contains(selected) {
            let interval = comparison.blocks[selected]
            if interval.cells.indices.contains(memberIndex) {
                Divider()
                Text("Reference block").font(heading)
                Text(verbatim: coordinates(model.track.contig, interval.range))
                    .font(detail).monospacedDigit().textSelection(.enabled)
                let info = interval.evidence.indices.contains(memberIndex) ? interval.evidence[memberIndex] : nil
                if info?.columns == nil { classification(interval.cells[memberIndex]) }
                if let info, let symbol = info.symbol {
                    Label(symbol == "↷" ? "Skips reference bases" : symbol == "≠" ? "Alternate route" :
                          symbol == "↶" ? "Direction change" : "Check placement", systemImage: "arrow.triangle.branch")
                }
                if let note = info?.note { Text(note).font(detail).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
    }

    @ViewBuilder private func classification(_ cell: GBZComparison.Cell) -> some View {
        switch cell {
        case .same:
            Label("Matches reference walk", systemImage: "equal")
                .help("The oriented graph steps between the shared boundaries match.")
        case .alternative(let number):
            Label("Alternative \(number)", systemImage: "arrow.triangle.branch")
            Text("Numbers apply only within this block.").font(detail).foregroundStyle(.secondary)
        case .multiple:
            Label("Repeated anchor", systemImage: "square.on.square")
            Text("A boundary was visited more than once across this haplotype’s fragments.").font(detail).foregroundStyle(.secondary)
        case .unresolved:
            Label("Unresolved", systemImage: "questionmark.circle")
            Text("No reliable walk for this block.").font(detail).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func featureEvidence(_ feature: GBZGeneHit) -> some View {
        Text(verbatim: feature.name).font(heading).textSelection(.enabled)
        LabeledContent("Exact feature walks", value: member.copies.count.formatted())
            .help("Complete oriented segment matches, including repeat visits on all fragments.")
        if let labels = member.labels {
            let related = labels.filter(\.related).count
            LabeledContent("Matching annotations", value: (labels.count - related).formatted())
            if related > 0 { LabeledContent("Related labels", value: related.formatted()) }
        } else {
            LabeledContent("Annotations", value: "Unavailable")
        }
        if member.trace?.bypass == true || member.crossings.contains(where: { $0.bypass }) {
            Label("Bypasses feature nodes", systemImage: "arrow.turn.up.right")
            Text("A bypass alone cannot establish deletion.").font(detail).foregroundStyle(.secondary)
        } else if member.copies.isEmpty || member.labels?.allSatisfy(\.related) == true {
            Text("Missing matches cannot establish absence.").font(detail).foregroundStyle(.secondary)
        } else if member.copies.count > 1 || (member.labels?.count ?? 0) > 1 {
            Text("Repeat counts alone cannot establish copy number.").font(detail).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var placement: some View {
        Text("Window placement").font(heading)
        if let trace = member.trace {
            LabeledContent("Direction", value: trace.reverse ? "Reverse" : "Forward")
                .help("The direction of the displayed fragment relative to the reference.")
            Text(verbatim: coordinates(map.contigs[trace.path], trace.source))
                .font(detail).monospacedDigit().textSelection(.enabled)
                .help("Anchor span on the selected haplotype, in its own coordinates.")
        } else {
            Label("Unplaced", systemImage: "questionmark.circle")
            Text("Too few ordered anchors.").font(detail).foregroundStyle(.secondary)
        }
        LabeledContent("Window crossings", value: member.crossings.count.formatted())
            .help("Paired visits to the window boundaries on a single fragment. Repeats count separately.")
    }

    private func coordinates(_ contig: String, _ span: ClosedRange<Int>) -> String {
        contig + " " + span.lowerBound.formatted() + "–" + span.upperBound.formatted()
    }
}
