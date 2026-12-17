// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

@MainActor
struct PangenomeGraphInspector: View {
    let graph: GFAGraph
    let snapshot: PangenomeGraphSnapshot
    let totals: PangenomeGraphTotals?
    @Binding var selection: PanSelection
    var isLocal = false
    @State private var allVisits = false
    @State private var countHelp = false
    @State private var page = 0
    private let pageSize = 20

    private var segment: GFASegment? { graph.segment(snapshot.focus.id) }
    private var occurrences: [GFAOccurrence] { graph.occurrences(of: snapshot.focus.id) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !graph.paths.isEmpty {
                    support
                    if let index = snapshot.key.pathIndex, let step = snapshot.key.stepIndex {
                        Divider()
                        anchor(graph.paths[index], step: step)
                    }
                    Divider()
                } else if !snapshot.references.isEmpty {
                    references
                    Divider()
                }
                Label("Segment", systemImage: "square").font(.headline)
                Text(verbatim: snapshot.focus.label)
                    .font(.title3.monospaced().weight(.semibold)).textSelection(.enabled)
                if snapshot.key.pathIndex == nil {
                    Button("Flip Segment", systemImage: "arrow.left.arrow.right") {
                        var updated = snapshot.key
                        updated.segmentReverse.toggle()
                        updated.branch = nil
                        selection = updated
                    }
                    .controlSize(.small)
                    .help("Show the opposite strand without reversing recorded paths.")
                }
                if let segment {
                    HStack {
                        Text(snapshot.focus.reverse ? "Reverse" : "Forward")
                        Spacer()
                        Text(segment.length.map { "\($0) bp" } ?? "Length unknown")
                            .monospacedDigit()
                    }.foregroundStyle(.secondary)
                    if let bases = snapshot.bases { sequence(bases) }
                    else {
                        Text("Sequence unavailable").font(.callout)
                            .help("The GFA file must supply this segment’s bases to display its sequence.")
                    }
                    if let stable = segment.stableInterval {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Reported stable interval").font(.headline)
                            Text(verbatim: stable.name).textSelection(.enabled)
                            Text("Bases \(stable.range.lowerBound + 1)–\(stable.range.upperBound) · rank \(stable.rank)")
                                .monospacedDigit().textSelection(.enabled)
                        }
                    }
                    tags(segment.tags)
                }
                if !graph.paths.isEmpty {
                    Divider()
                    visits
                }
                if !isLocal && !graph.headerTags.isEmpty {
                    Divider()
                    Text("GFA header").font(.headline)
                    tags(graph.headerTags)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .onChange(of: snapshot.key) { page = 0; allVisits = false }
    }

    @ViewBuilder
    private func localEvidence(_ e: PangenomeGraphSnapshot.Evidence) -> some View {
        if let branch = snapshot.key.branch {
            Text(verbatim: snapshot.focus.label + " → " + branch.label).monospaced().textSelection(.enabled)
            Text(verbatim: result(e.either, among: e.eitherEligible, both: true)).fontWeight(.semibold)
        } else {
            Text(verbatim: snapshot.focus.label).monospaced()
            Text("Either direction · \(labelCounts(e.either))").fontWeight(.semibold)
        }
        matchingNames(e.nonReferenceMatches)
        if !e.referenceMatches.isEmpty {
            Text("Matching references").fontWeight(.medium)
            matchingNames(e.referenceMatches)
        }
        if e.opposite.records > 0 {
            Text("Local records · \(e.exact.records) as shown, \(e.opposite.records) reverse complement")
                .font(.callout).monospacedDigit()
                .help("Opposite visits are read as reverse complements. Direction alone cannot establish an inversion.")
        }
    }

    private typealias Counts = PangenomeGraphSnapshot.Counts

    private var support: some View {
        let evidence = snapshot.evidence
        return VStack(alignment: .leading, spacing: 6) {
            supportHeading
            if isLocal {
                localEvidence(evidence)
            } else if let branch = snapshot.key.branch {
                Text(verbatim: snapshot.focus.label + " → " + branch.label)
                    .font(.body.monospaced().weight(.semibold)).textSelection(.enabled)
                Text(verbatim: result(evidence.exact, among: evidence.eligible))
                    .fontWeight(.semibold).monospacedDigit()
                matchingNames(evidence.matchingHaplotypes)
                unnamed(evidence.exact.unnamed)
                reverseJunction(branch)
            } else {
                Text(verbatim: snapshot.focus.label).font(.body.monospaced().weight(.semibold))
                Text(verbatim: result(evidence.exact, among: nil))
                    .fontWeight(.semibold).monospacedDigit()
                matchingNames(evidence.matchingHaplotypes)
                unnamed(evidence.exact.unnamed)
                if evidence.eligible.samples > 0 {
                    Text("With a next step · \(labelCounts(evidence.eligible))")
                        .font(.callout).monospacedDigit()
                }
            }
            if evidence.repeatedRecords > 0 {
                Label("Repeated segment · copy uncertain", systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .help("A record may follow several branches. Repeated visits can make copies hard to distinguish.")
            }
            if !isLocal { references }
            recordDetails
        }
    }

    private var supportHeading: some View {
        let branch = snapshot.key.branch != nil
        return HStack {
            Label(branch ? "Branch support" : "Segment visits",
                  systemImage: branch ? "point.3.connected.trianglepath.dotted" : "list.bullet.rectangle")
                .font(.headline)
            Spacer(minLength: 4)
            Button("About visit counts", systemImage: "info.circle") { countHelp.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("How visits, samples and haplotypes are counted")
                .popover(isPresented: $countHelp) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("About visit counts").fontWeight(.semibold)
                        Text("A visit is one pass through the selected segment. A record can visit it several times and take different branches.")
                        Text("Sample and haplotype counts use distinct labels. References are counted separately. Branch totals include only labels with a recorded next step in the indicated direction. Ends and jumps are excluded.")
                        Text("Opposite visits use the reverse complement. Direction alone cannot establish an inversion.")
                        Text("These counts cannot estimate population frequency. A missing match may reflect a gap or incomplete coverage.")
                    }.font(.body).frame(width: 320, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).padding()
                }
        }
    }

    private func labelCounts(_ hits: Counts) -> String {
        let phases = hits.haplotypes - hits.referenceHaplotypes
        let samples = hits.samples - hits.referenceSamples
        var parts = [String]()
        if samples > 0 {
            parts.append("\(phases) haplotype\(phases == 1 ? "" : "s") from \(samples) mapped sample\(samples == 1 ? "" : "s")")
        }
        if hits.referenceSamples > 0 {
            parts.append("\(hits.referenceSamples) declared reference\(hits.referenceSamples == 1 ? "" : "s")")
        }
        return parts.isEmpty ? "No mapped samples" : parts.joined(separator: " and ")
    }

    private func result(_ hits: Counts, among total: Counts?, both: Bool = false) -> String {
        let direction = both ? "Either direction" : "This direction"
        if let total {
            if total.records == 0 { return direction + " · No recorded next step" }
            if total.samples == 0 {
                return direction + (hits.records == 0 ? " · No matches" : " · No sample IDs")
            }
            var parts = [String]()
            let samples = total.samples - total.referenceSamples
            let phases = total.haplotypes - total.referenceHaplotypes
            if samples > 0 {
                if phases > 0 {
                    parts.append("\(hits.haplotypes - hits.referenceHaplotypes) of \(phases) haplotype\(phases == 1 ? "" : "s")")
                }
                parts.append("\(hits.samples - hits.referenceSamples) of \(samples) mapped sample\(samples == 1 ? "" : "s")")
            }
            if total.referenceSamples > 0 {
                parts.append("\(hits.referenceSamples) of \(total.referenceSamples) reference\(total.referenceSamples == 1 ? "" : "s")")
            }
            return direction + " · " + parts.joined(separator: " · ")
        }
        if hits.records == 0 { return direction + " · No visits" }
        if hits.samples == 0 { return direction + " · No sample IDs" }
        return direction + " · " + labelCounts(hits)
    }

    @ViewBuilder
    private func matchingNames(_ names: [String]) -> some View {
        if !names.isEmpty {
            let labels = names.prefix(6).map { String($0.prefix(64)) + ($0.count > 64 ? "…" : "") }
            Text(verbatim: labels.joined(separator: ", ") + (names.count > 6 ? " …" : ""))
                .textSelection(.enabled).font(.callout)
        }
    }

    @ViewBuilder
    private func unnamed(_ count: Int) -> some View {
        if count > 0 {
            Text(count == 1 ? "1 matching record lacks a sample ID." : "\(count) matching records lack sample IDs.")
                .font(.callout)
        }
    }

    private func reverseJunction(_ branch: GFAStep) -> some View {
        let e = snapshot.evidence
        let reversePair = branch.displayed(reverse: true).label + " → " + snapshot.focus.displayed(reverse: true).label
        return VStack(alignment: .leading, spacing: 4) {
            Text("Reverse complement").fontWeight(.semibold)
            Text(verbatim: reversePair).font(.callout.monospaced()).textSelection(.enabled)
            Text(verbatim: result(e.opposite, among: e.oppositeEligible)).monospacedDigit()
            if branch == snapshot.focus.displayed(reverse: true) {
                Text("Same junction in both directions").font(.caption).foregroundStyle(.secondary)
                    .help("Both directions describe the same observations.")
            }
            matchingNames(e.oppositeHaplotypes)
            unnamed(e.opposite.unnamed)
            if e.oppositeEligible.records > 0 {
                Text("Either direction · counted once").fontWeight(.semibold)
                Text(verbatim: result(e.either, among: e.eitherEligible, both: true)).monospacedDigit()
            }
        }.font(.callout)
    }

    private var references: some View {
        VStack(alignment: .leading, spacing: 3) {
            if snapshot.references.isEmpty {
                Text("No reference names declared.").foregroundStyle(.secondary)
            } else {
                Text(isLocal ? "Declared references" : "File references · GFA RS").fontWeight(.semibold)
                Text(verbatim: snapshot.references.prefix(4).joined(separator: " · ")
                     + (snapshot.references.count > 4 ? " …" : ""))
                    .textSelection(.enabled)
            }
        }.font(.callout)
    }

    private var recordDetails: some View {
        let e = snapshot.evidence
        return DisclosureGroup("Record details") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Shown direction · \(e.exact.records) records, \(snapshot.matches.count) matching visits")
                if snapshot.key.branch != nil {
                    Text("Reverse complement · \(e.opposite.records) records")
                    Text("Either direction · \(e.either.records) distinct records")
                }
                Text("Repeated visits to this segment · \(e.repeatedRecords) records")
                if isLocal {
                    Text("Each record is a local walk fragment. A path can leave this region and return more than once.")
                } else {
                    Text("The graph and evidence TSV use the shown direction. Each walk fragment is a separate record.")
                }
                if let totals {
                    Text("\(isLocal ? "Loaded region" : "Whole file") · \(graph.paths.count) records, \(totals.mappedSummary), \(totals.unmapped) records without sample IDs")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .monospacedDigit().padding(.top, 4)
        }.font(.callout)
    }

    @ViewBuilder
    private func anchor(_ path: GFAPath, step: Int) -> some View {
        Label("Following", systemImage: "pin.fill").font(.headline)
        VStack(alignment: .leading, spacing: 5) {
            if let info = path.gbzOrigin {
                Text(verbatim: path.comparisonLabel).fontWeight(.semibold).textSelection(.enabled)
                Text("Archive path \(info.pathIndex) · fragment \(info.fragment)").font(.callout)
                if info.clippedLeft || info.clippedRight {
                    Text(info.clippedLeft && info.clippedRight ? "Clipped at both ends" :
                         info.clippedLeft ? "Clipped at start" : "Clipped at end")
                        .font(.callout).help("The recorded path continues beyond the indicated edges of the loaded region.")
                } else {
                    Text("Both ends recorded here").font(.callout)
                }
            } else {
                Text(verbatim: path.id).fontWeight(.semibold).textSelection(.enabled)
            }
            if let sample = path.sample { Text("Sample · \(sample)").textSelection(.enabled) }
            if let haplotype = path.haplotype { Text("Haplotype · \(haplotype)") }
            if let contig = path.contig { Text("Contig · \(contig)").textSelection(.enabled) }
            if snapshot.key.branch != nil && !snapshot.followingTakesBranch(on: path, step: step) {
                Text("Outside selected branch").font(.callout)
            }
            Text("\(isLocal ? "Local step" : "Source step") \(step + 1) of \(path.steps.count)")
            if let base = snapshot.contigBase(on: path) {
                Text("Step start · contig base \(base)").fontWeight(.semibold).monospacedDigit()
                    .help("First base of this step on the recorded contig.")
            }
            if let offset = snapshot.offset {
                Text("Local start · base \(UInt64(offset) + 1)").monospacedDigit()
            }
            if path.isWalk {
                if let start = path.start {
                    Text("Walk offset · \(start) (0-based)").monospacedDigit()
                } else {
                    Text("Walk offset unknown. Contig position unavailable.").font(.callout)
                }
            }
            if let issue = path.issue {
                Label(issue, systemImage: "exclamationmark.triangle").font(.callout)
            } else if let bases = snapshot.anchorBases {
                Text(snapshot.key.reverse ? "Reverse complement" : "Path sequence")
                    .font(.caption).foregroundStyle(.secondary)
                sequence(bases)
            }
            tags(path.tags)
        }
    }

    private var visits: some View {
        let records = allVisits ? occurrences : snapshot.matches
        let last = max(0, (records.count - 1) / pageSize)
        let offset = min(last, page) * pageSize
        return VStack(alignment: .leading, spacing: 6) {
            Text("Visits").font(.headline).help("Choose a visit to follow its path.")
            if occurrences.count != snapshot.matches.count {
                Picker("Visit filter", selection: $allVisits) {
                    Text("Exact · \(snapshot.matches.count)").tag(false)
                    Text("All · \(occurrences.count)").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                    .onChange(of: allVisits) { page = 0 }
            } else {
                Text("\(records.count) exact \(records.count == 1 ? "visit" : "visits")")
            }
            ForEach(records.dropFirst(offset).prefix(pageSize), id: \.self) { visit in
                let path = graph.paths[visit.pathIndex]
                let step = path.steps[visit.stepIndex].displayed(reverse: snapshot.key.reverse)
                let active = snapshot.key.pathIndex == visit.pathIndex && snapshot.key.stepIndex == visit.stepIndex
                Button {
                    selection = PanSelection(
                        pathIndex: visit.pathIndex, stepIndex: visit.stepIndex, segmentID: step.id,
                        reverse: snapshot.key.reverse, branch: allVisits ? nil : snapshot.key.branch
                    )
                } label: {
                    HStack {
                        if active { Image(systemName: "pin.fill") }
                        Text(verbatim: path.id).lineLimit(1).truncationMode(path.isWalk ? .tail : .middle)
                        Spacer()
                        Text("\(step.label) · \(visit.stepIndex + 1)").monospacedDigit()
                    }
                    .padding(6)
                    .background(active ? Color.accentColor.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(path.id) · step \(visit.stepIndex + 1)")
                .accessibilityLabel("\(path.id), step \(visit.stepIndex + 1), \(step.label)")
                .accessibilityHint("Follow this recorded path at the selected step.")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            if last > 0 {
                HStack {
                    Button("Previous visits", systemImage: "chevron.left") { page -= 1 }.disabled(page == 0)
                    Text("Page \(min(page, last) + 1) of \(last + 1)").font(.caption)
                    Button("Next visits", systemImage: "chevron.right") { page += 1 }.disabled(page >= last)
                }.labelStyle(.iconOnly)
            }
        }
    }

    private func sequence(_ bases: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: String(bases.prefix(120)))
                .font(.body.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if bases.utf8.count > 120 {
                Text("First 120 bases").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func tags(_ items: [String]) -> some View {
        if !items.isEmpty {
            Text(verbatim: items.prefix(10).map { String($0.prefix(160)) + ($0.utf8.count > 160 ? "…" : "") }
                .joined(separator: "\n"))
                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            if items.count > 10 { Text("First 10 tags").font(.caption) }
        }
    }
}
