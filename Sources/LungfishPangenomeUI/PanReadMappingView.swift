// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

/// The Read Mapping screen shows saved results for this graph.
@MainActor
struct PanReadMappingView: View {
    @Bindable var model: PangenomeWorkspace
    private var state: PanReadMappingState { model.readMappings }
    private var bodyFont: Font { ContentTypographyModel.shared.font(for: .body) }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    var body: some View {
        VStack(spacing: 0) {
            if let entry = state.selection, let graph = model.gbzState, state.failure == nil {
                HStack(spacing: 8) {
                    Picker("Result", selection: Binding(get: { state.selection?.folder }, set: {
                        state.selected = $0
                    })) {
                        ForEach(state.listing.entries) { item in
                            Text(verbatim: Self.title(item.record)).tag(Optional(item.folder))
                        }
                    }
                    .labelsHidden().controlSize(.small).frame(minWidth: 72, maxWidth: 370).layoutPriority(-1)
                    Spacer(minLength: 0)
                    Picker("Read mapping view", selection: Binding(
                        get: { entry.record.pileupIndexed != false && state.alignments },
                        set: { state.alignments = $0 }
                    )) {
                        Text("Summary").tag(false)
                        Text("Alignments").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .disabled(entry.record.pileupIndexed == false)
                    refresh
                }.controlSize(.small).padding(.horizontal, 9).padding(.vertical, 6)
                Divider()
                if state.alignments && entry.record.pileupIndexed != false {
                    PanPileupViewer(graph: graph, state: state.pileup, entry: entry)
                        .id(ObjectIdentifier(state.pileup))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            PanReadMappingSummary(record: entry.record)
                            notes(state.listing)
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { results }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(bodyFont)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var refresh: some View {
            Button("Refresh", systemImage: "arrow.clockwise") { model.reloadMappings() }
                .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(state.loading)
                .help("Look again for saved results in this project's Analyses folder.")
    }

    @ViewBuilder private var results: some View {
        let listing = state.listing
        HStack(alignment: .firstTextBaseline) {
            Text("Results for this graph").font(heading).accessibilityAddTraits(.isHeader)
            Spacer()
            if state.loading { ProgressView().controlSize(.small) }
            refresh
        }
        if let failure = state.failure {
            Label(failure, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
        } else if listing.entries.isEmpty && !state.loading {
            VStack(alignment: .leading, spacing: 8) {
                Text("No read mappings for this graph yet.")
                Text("Select reads in the sidebar, then choose Tools > Mapping > Map Reads to Pangenome…")
                    .font(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        notes(listing)
    }

    @ViewBuilder private func notes(_ listing: PanReadMappingCatalog.Listing<PanReadMappingRecord>) -> some View {
        if listing.otherGraphs > 0 {
            Text("\(listing.otherGraphs.formatted()) saved \(listing.otherGraphs == 1 ? "result was" : "results were") made from a different graph and \(listing.otherGraphs == 1 ? "is" : "are") not shown.")
                .font(detail).foregroundStyle(.secondary)
        }
        if !listing.unreadable.isEmpty {
            DisclosureGroup("\(listing.unreadable.count.formatted()) \(listing.unreadable.count == 1 ? "folder" : "folders") in Analyses could not be read") {
                ForEach(listing.unreadable) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.folder.lastPathComponent).font(detail.weight(.semibold))
                        Text(verbatim: item.reason).font(detail).textSelection(.enabled)
                    }
                }
            }.font(detail)
        }
    }

    static func title(_ record: PanReadMappingRecord) -> String {
        record.sample + " · " + PanMapRequest.presetLabel(record.preset) + " · "
            + record.createdAt.formatted(date: .abbreviated, time: .shortened)
    }
}

/// The counts for one saved mapping. Reads, alignments and chromosome copies stay in separate sections.
@MainActor
struct PanReadMappingSummary: View {
    let record: PanReadMappingRecord
    @State private var order = [KeyPathComparator(\PanReadEvidenceDisplay.Copy.name)]
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    var body: some View {
        let display = PanReadEvidenceDisplay(record.summary, mappedOnly: record.omittedUnmapped != nil)
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: PanReadMappingView.title(record)).font(.headline)
            if record.pileupIndexed == false {
                Label("This run exceeded the alignment viewer’s limits. The summary, alignments.gaf and evidence.tsv are complete.",
                      systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if record.pairing == .singleEndFallback {
                Label("Giraffe fell back to single-end mapping. Interpret the two ends independently.",
                      systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
            } else if record.pairing == .pairedInput {
                Text("Paired input. Each end counts separately.").font(detail)
            }
            section("Reads and alignments", [display.records, display.secondary, display.mapped, display.unmapped])
            section("How mapped alignments match the recorded paths", display.pathMatches + [display.clipped])
            Text(PanReadEvidenceDisplay.caution).font(detail).fixedSize(horizontal: false, vertical: true)
            copies(display)
            about
        }
    }

    private func section(_ title: String, _ lines: [PanReadEvidenceDisplay.Line]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(heading).accessibilityAddTraits(.isHeader)
            ForEach(lines) { line in
                HStack(spacing: 12) {
                    Text(line.label)
                    Spacer(minLength: 8)
                    Text(line.count.formatted()).monospacedDigit()
                    Text(line.share ?? "").foregroundStyle(.secondary)
                        .frame(minWidth: 96, alignment: .leading)
                }
                .frame(maxWidth: 460)
                .help(line.help)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.label)
                .accessibilityValue(line.count.formatted() + (line.share.map { ", " + $0 } ?? ""))
                .accessibilityHint(line.help)
            }
        }
    }

    @ViewBuilder private func copies(_ display: PanReadEvidenceDisplay) -> some View {
        let rows = PanReadEvidenceDisplay.Copy.ordered(display.copies).sorted(using: order)
        VStack(alignment: .leading, spacing: 6) {
            Text("Chromosome copies").font(heading).accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text("No mapped alignment matched a recorded path of any copy.").foregroundStyle(.secondary)
            } else {
                Table(rows, sortOrder: $order) {
                    TableColumn("Chromosome copy", value: \.name) { row in
                        Text(verbatim: row.name).accessibilityLabel(row.spoken)
                    }
                    TableColumn("Only this copy", value: \.exclusive) { row in
                        Text(row.exclusive.formatted()).monospacedDigit()
                            .help("Mapped alignments whose whole path matches this copy and no other.")
                    }
                    TableColumn("This and other copies", value: \.shared) { row in
                        Text(row.shared.formatted()).monospacedDigit()
                            .help("Mapped alignments whose whole path matches this copy and at least one other.")
                    }
                }
                .frame(height: min(CGFloat(rows.count + 1) * 28 + 8, 380))
                .accessibilityLabel("Chromosome copies, \(rows.count) rows")
            }
            Text(PanReadEvidenceDisplay.sharedCaution).font(detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var about: some View {
        DisclosureGroup("Reads, recorded paths and chromosome copies") {
            VStack(alignment: .leading, spacing: 6) {
                Text("A read is one sequenced end of a fragment. Each pair contributes two reads.")
                Text("A recorded path is the route one chromosome copy takes through the graph. It can pass the same segment more than once.")
                Text("Each row groups all paths with the same sample and copy label. A missing row cannot establish that a copy is absent.")
            }
            .font(detail).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
        .font(detail)
    }
}
