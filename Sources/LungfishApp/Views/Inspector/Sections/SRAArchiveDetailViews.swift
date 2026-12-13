import SwiftUI
import LungfishCore

@MainActor
private func copyArchiveText(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

struct ArchiveColumns<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: label).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 100, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
                content().frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: label).foregroundStyle(.secondary)
                content()
            }
        }
        .font(LungfishInspectorStyle.controlFont)
        .accessibilityElement(children: .contain)
    }
}

struct ArchiveFieldList: View {
    let groups: [SRAArchivePresentation.Group]
    var narrative = false
    let viewRecord: (SRAArchivePresentation.Row) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: narrative ? 12 : 6) {
            ForEach(groups.indices, id: \.self) { index in
                let group = groups[index]
                if narrative || group.conflict || group.needsAttribution {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: group.label).fontWeight(.semibold)
                        if group.conflict {
                            Text("Different values").font(.caption).foregroundStyle(.orange)
                        }
                        values(group, showSource: true)
                    }
                } else {
                    ArchiveColumns(label: group.label) {
                        values(group, showSource: false)
                    }
                }
            }
        }
        .font(LungfishInspectorStyle.controlFont)
    }

    private func values(_ group: SRAArchivePresentation.Group, showSource: Bool) -> some View {
        ForEach(group.values.indices, id: \.self) { index in
            let value = group.values[index]
            if showSource {
                Text(verbatim: value.attribution).font(.caption).foregroundStyle(.secondary)
            }
            ArchivePreview(text: value.text, label: group.label)
                .help(value.attribution)
                .contextActions([
                    .command("Copy Value") { copyArchiveText(value.text) }
                ] + value.sources.map { row in
                    .command("View Record · \(row.title) · \(row.record.accession ?? "Unknown")", id: "\(row.id)") {
                        viewRecord(row)
                    }
                })
        }
    }
}

private struct ArchivePreview: View {
    let text: String
    let label: String
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shortHeight: CGFloat = 0

    private var paragraph: some View {
        Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Selecting a truncated SwiftUI Text can draw over the following rows.
            Group {
                if expanded || (fullHeight > 0 && fullHeight <= shortHeight) {
                    paragraph.textSelection(.enabled)
                } else {
                    paragraph.lineLimit(3)
                }
            }
            .background {
                paragraph.lineLimit(3).hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shortHeight = $0 }
            }
            .background {
                paragraph.hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            }
            if fullHeight > shortHeight {
                Button(expanded ? "Show Less" : "Show More") { expanded.toggle() }
                    .buttonStyle(.link)
                    .accessibilityLabel(expanded ? "Show less of \(label)" : "Show full \(label)")
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            }
        }
    }
}

struct ArchiveRecordList: View {
    let display: SRAArchivePresentation
    @State private var query = ""

    var body: some View {
        let filtered = display.recordGroups(matching: query)
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search archive records", text: $query)
            if filtered.isEmpty {
                Text(query.isEmpty ? "No saved records." : "No matching records.")
                if !query.isEmpty { Button("Clear Search") { query = "" } }
            } else {
                Text("Links open live records. Saved copies work offline.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(filtered, id: \.first?.owner) { records in
                    if let first = records.first {
                        Text(verbatim: first.owner).fontWeight(.semibold).textSelection(.enabled)
                        ForEach(records) { row in
                            ArchiveRecordView(row: row)
                        }
                    }
                }
            }
        }
    }
}

struct ArchiveRecordView: View {
    let row: SRAArchivePresentation.Row
    var revealOriginal = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if let url = SRAArchivePresentation.liveURL(row.record.source) {
                Link(row.title, destination: url)
                    .accessibilityLabel("Open live \(row.title) for \(row.owner)")
                    .contextActions([.command("Copy Link") { copyArchiveText(url.absoluteString) }])
            } else {
                Text(row.title)
            }
            Spacer(minLength: 4)
            Text(row.status).font(.caption).foregroundStyle(.secondary)
        }
        if let raw = row.content?.raw, !raw.isEmpty {
            if revealOriginal {
                original(raw)
            } else {
                DisclosureGroup("Saved \(row.format)") { original(raw) }
                    .accessibilityLabel("Saved \(row.title) for \(row.owner)")
            }
        }
    }

    private func original(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Copy") { copyArchiveText(text) }
                .accessibilityLabel("Copy saved \(row.title) for \(row.owner)")
            Text(verbatim: text).textSelection(.enabled).lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
