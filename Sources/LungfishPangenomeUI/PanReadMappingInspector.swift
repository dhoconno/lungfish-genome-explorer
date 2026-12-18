// SPDX-License-Identifier: MIT

import AppKit
import LungfishIO
import LungfishKit
import SwiftUI

/// The Inspector while the Read Mapping screen is showing: where the selected
/// result came from and which of its files are present. It opens no file.
@MainActor
struct PanReadMappingInspector: View {
    @Bindable var model: PangenomeWorkspace
    private var bodyFont: Font { ContentTypographyModel.shared.font(for: .body) }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    var body: some View {
        let state = model.readMappings.pileup
        if model.readMappings.alignments, state.selected == nil,
           let graph = model.gbzState, let feature = graph.genes.selected,
           let place = state.place, feature.track == place.track, feature.range.overlaps(place.range),
           graph.genes.reference == place.track.reference {
            GBZGeneInspector(model: graph, genes: graph.genes, gene: feature, alignment: state)
                .font(bodyFont).background(Color(nsColor: .textBackgroundColor))
        } else {
            mapping
        }
    }

    private var mapping: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                @Bindable var pileup = model.readMappings.pileup
                if model.readMappings.alignments, let entry = model.readMappings.selection,
                   pileup.shows(entry.folder), let layout = pileup.layout, let row = pileup.selectedRow {
                    PanPileupInspector(index: layout.index, row: row, sample: entry.record.sample,
                                       copyFilter: $pileup.filter.copy)
                    Divider()
                }
                Text("Read mapping").font(heading).accessibilityAddTraits(.isHeader)
                if let entry = model.readMappings.selection {
                    details(entry)
                } else {
                    Text("Choose a result, or map reads to see its source here.")
                        .font(detail).foregroundStyle(.secondary)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(bodyFont)
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder private func details(_ entry: PanReadMappingCatalog.Entry<PanReadMappingRecord>) -> some View {
        let record = entry.record
        row("Sample", record.sample)
        row("Read type", PanMapRequest.presetLabel(record.preset))
        row("Created", record.createdAt.formatted(date: .abbreviated, time: .standard))
        row("vg version", record.vgVersion)
        row("Graph", "Matches this graph")
        if record.omittedUnmapped != nil {
            row("Saved alignments", "All mapped reads")
                .help("The summary also counts the unmapped ends omitted from the GAF and evidence table.")
        }
        row("Folder", entry.folder.lastPathComponent)
        Divider()
        Text("Files").font(heading).accessibilityAddTraits(.isHeader)
        if entry.record.pileupIndexed == false {
            Text("Alignment viewer unavailable for this result size.").foregroundStyle(.secondary)
        }
        ForEach(entry.files, id: \.name) { file in
            Label {
                HStack {
                    Text(verbatim: file.name)
                    Spacer(minLength: 6)
                    Text(file.present ? "Present" : "Missing").foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: file.present ? "checkmark.circle" : "xmark.circle")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(file.name + ", " + (file.present ? "present" : "missing"))
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.folder]) }
            .help("Show the result folder in Finder. Its files stay in the project.")
        Divider()
        Text("Graph SHA-256").font(heading)
        Text(verbatim: record.graphSHA256).font(.caption.monospaced()).textSelection(.enabled)
    }

    private func row(_ title: String, _ value: String) -> some View {
        InspectorKeyValueRow(title, value: value, font: bodyFont)
    }
}
