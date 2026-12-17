// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

@MainActor @Observable
final class PanCohortState {
    let cohort: PanCohort
    var displaySelection: (() -> Void)?
    var selectedID: Int?
    var sampleFilter = ""
    var callFilter = CallFilter.all
    var position = ""
    var inputError: String?
    fileprivate private(set) var window: CohortWindow?
    fileprivate private(set) var rows = [SiteSummary]()
    fileprivate private(set) var continuation: Int?
    fileprivate var requestID = UUID()
    private(set) var loadError: String?
    private(set) var loaded = false
    var visibleSiteCount: Int { rows.count }
    fileprivate var selection: SiteSummary? { rows.first { $0.id == selectedID } }
    var selectedSite: PanCohort.Site? { selection?.site }

    enum CallFilter: String, CaseIterable, Sendable {
        case all = "All samples"
        case anyAlternate = "Any alternate allele"
        case alternate = "Complete with alternate"
        case partialAlternate = "Partial with alternate"
        case reference = "Reference only"
        case partial = "Partial"
        case missing = "Missing"

        func includes(_ call: PanCohort.Call) -> Bool {
            switch self {
            case .all: true
            case .anyAlternate: call.hasAlternate
            case .partialAlternate: !call.isComplete && call.hasAlternate
            default: self == Self.classify(call)
            }
        }

        static func classify(_ call: PanCohort.Call) -> Self {
            guard call.isComplete else {
                return call.gt.utf8.contains(where: { (48...57).contains($0) }) ? .partial : .missing
            }
            return call.hasAlternate ? .alternate : .reference
        }
    }

    init(_ cohort: PanCohort) {
        self.cohort = cohort
        if let first = cohort.contigs.first {
            navigate(contig: first.name, start: first.first)
        }
    }

    func navigate(contig: String, start: Int, span: Int = 1000) {
        guard start > 0, (1...1_000_000).contains(span),
              let track = cohort.contigs.first(where: { $0.name == contig }) else {
            inputError = "Choose a listed contig and enter a positive, one-based position."
            return
        }
        position = String(start)
        inputError = nil
        let next = CohortWindow(track: track, start: start, span: span)
        if window == next && loadError == nil {
            selectedID = rows.first?.id
            return
        }
        requestID = UUID()
        window = next
        loaded = false
        loadError = nil
        selectedID = nil
        continuation = nil
        rows = []
    }

    fileprivate func submit() {
        guard let window else { return }
        let text = position.trimmingCharacters(in: .whitespacesAndNewlines)
        let colon = text.lastIndex(of: ":")
        let contig = colon.map { String(text[..<$0]) } ?? window.track.name
        let number = colon.map { String(text[text.index(after: $0)...]) } ?? text
        let parts = number.split(separator: ",", omittingEmptySubsequences: false)
        guard !number.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              parts.count == 1 || (parts[0].count <= 3 && parts.dropFirst().allSatisfy { $0.count == 3 }),
              let start = Int(parts.joined(separator: "")) else {
            inputError = "Enter a start position or contig:position. VCF bases start at 1."
            return
        }
        navigate(contig: contig, start: start, span: window.span)
    }

    fileprivate func load(_ request: CohortWindow, id: UUID) async {
        guard !loaded, window == request, requestID == id else { return }
        loadError = nil
        do {
            let result = try await request.fetch(cohort)
            guard !Task.isCancelled, requestID == id else { return }
            rows = result.rows
            continuation = result.next
            selectedID = rows.first?.id
            loaded = true
        } catch {
            guard !Task.isCancelled, requestID == id else { return }
            loadError = error.localizedDescription
        }
    }

    fileprivate func select(_ id: Int?) {
        guard let id, rows.contains(where: { $0.id == id }) else { return }
        selectedID = id
        displaySelection?()
    }
}

private struct SiteSummary: Identifiable, Sendable {
    let site: PanCohort.Site
    let called: Int
    let alternate: Int
    let partialAlternate: Int
    var id: Int { site.id }
}

private struct CohortWindow: Hashable, Sendable {
    let track: PanCohort.Contig
    let start: Int
    let span: Int
    var end: Int { start + min(span - 1, Int.max - start) }

    @concurrent func fetch(_ cohort: PanCohort) async throws -> (rows: [SiteSummary], next: Int?) {
        try Task.checkCancellation()
        // One record of look-ahead fits inside the IO query budget, even in a large cohort.
        let limit = min(501, 2_000_000 / max(1, cohort.samples.count))
        let sites = try cohort.query(contig: track.name, start: start, end: end, limit: limit)
        let summaries = try sites.prefix(limit - 1).map { site in
            try Task.checkCancellation()
            var called = 0, alternate = 0, partialAlternate = 0
            for call in site.calls {
                guard call.isComplete else {
                    if call.hasAlternate { partialAlternate += 1 }
                    continue
                }
                called += 1
                if call.hasAlternate { alternate += 1 }
            }
            return SiteSummary(site: site, called: called, alternate: alternate, partialAlternate: partialAlternate)
        }
        return (summaries, sites.count == limit ? sites.last?.pos : nil)
    }
}

private struct ContigSearch: Sendable {
    let name: String
    @concurrent func results(_ cohort: PanCohort) async throws -> [PanCohort.Contig] {
        if !name.isEmpty { try await Task.sleep(for: .milliseconds(90)) }
        var hits = [PanCohort.Contig]()
        for (offset, contig) in cohort.contigs.enumerated() {
            if offset.isMultiple(of: 256) { try Task.checkCancellation() }
            if name.isEmpty || contig.name.localizedCaseInsensitiveContains(name) {
                hits.append(contig)
                if hits.count > 200 { break }
            }
        }
        return hits
    }
}

private struct SampleRequest: Hashable, Sendable {
    let id: Int
    let search: String
    let filter: PanCohortState.CallFilter

    @concurrent func matches(_ site: PanCohort.Site, in cohort: PanCohort) async throws -> [Int] {
        if !search.isEmpty { try await Task.sleep(for: .milliseconds(90)) }
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let genotype = needle.prefix(3).uppercased() == "GT=" ? String(needle.dropFirst(3)) : nil
        return try site.calls.indices.filter { index in
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            let call = site.calls[index]
            guard cohort.samples.indices.contains(index), filter.includes(call) else { return false }
            if let genotype { return call.gt == genotype }
            return needle.isEmpty || cohort.samples[index].localizedCaseInsensitiveContains(needle) || call.gt == needle
        }
    }
}

@MainActor
struct PanCohortView: View {
    let model: PanCohortState?
    let pane: PanPane

    var body: some View {
        Group {
            if let model {
                CohortPane(model: model, pane: pane).id(ObjectIdentifier(model))
            } else {
                ProgressView("Opening variants…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

@MainActor
private struct CohortPane: View {
    @Bindable var model: PanCohortState
    let pane: PanPane
    @State private var findingContig = false
    @State private var contigSearch = ""
    @State private var contigHits = [PanCohort.Contig]()
    @State private var samplePage = 0
    @State private var sampleResult: (request: SampleRequest, indices: [Int])?
    private var bodyFont: Font { ContentTypographyModel.shared.font(for: .body) }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }
    private var code: Font { ContentTypographyModel.shared.font(for: .monospaced) }
    private var cohort: PanCohort { model.cohort }

    var body: some View {
        Group {
            if let window = model.window {
                switch pane {
                case .inspector:
                    inspector(window)
                case .content:
                    content(window)
                case .combined:
                    HStack(spacing: 0) {
                        content(window)
                        Divider()
                        inspector(window).frame(width: 285)
                    }
                case .sidebar: EmptyView()
                }
            } else {
                ContentUnavailableView("No variant records", systemImage: "list.bullet")
            }
        }.font(bodyFont)
    }

    private func content(_ window: CohortWindow) -> some View {
        let requestID = model.requestID
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Cohort variants").font(heading)
                    Spacer(minLength: 4)
                    Text("\(cohort.count) \(cohort.count == 1 ? "record" : "records") · \(cohort.samples.count) \(cohort.samples.count == 1 ? "sample" : "samples")")
                        .font(detail).foregroundStyle(.secondary)
                }
                navigation(window)
                if let error = model.inputError {
                    Label(error, systemImage: "exclamationmark.triangle").font(detail)
                }
                Text("Enter a position or contig:position. Check the source assembly. Only variant starts in this window are shown (1-based).")
                    .font(detail).foregroundStyle(.secondary)
            }.padding(12)
            Divider()
            if let error = model.loadError {
                VStack {
                    Text(error)
                    Button("Try Again") { model.requestID = UUID() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.loaded {
                ProgressView("Reading variants…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                overview(window)
                if model.rows.isEmpty {
                    ContentUnavailableView {
                        Label("No variant starts in this window", systemImage: "magnifyingglass")
                    } description: {
                        Text("This contig has recorded positions from \(window.track.first) to \(window.track.last).")
                    } actions: {
                        Button("Go to First Record") {
                            model.navigate(contig: window.track.name, start: window.track.first, span: window.span)
                        }
                    }
                } else {
                    table
                }
            }
        }
        .task(id: requestID) { await model.load(window, id: requestID) }
    }

    private func navigation(_ window: CohortWindow) -> some View {
        HStack(spacing: 6) {
            Button { findingContig = true } label: {
                HStack(spacing: 4) {
                    Text(verbatim: window.track.name).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.caption)
                }
            }
            .frame(maxWidth: 160, alignment: .leading)
            .help("Choose contig · " + window.track.name)
            .accessibilityLabel("Choose contig, " + window.track.name)
            .popover(isPresented: $findingContig) { contigChooser(window) }
            Text("Start").font(detail)
            TextField("Position", text: $model.position)
                .textFieldStyle(.roundedBorder).frame(minWidth: 65, maxWidth: 130)
                .accessibilityLabel("One-based VCF start position")
                .help("Enter a position or contig:position and press Return")
                .onSubmit { model.submit() }
            Button("Go") { model.submit() }
            Spacer(minLength: 0)
            Picker("Window", selection: Binding(get: { window.span }, set: {
                model.navigate(contig: window.track.name, start: window.start, span: $0)
            })) {
                ForEach([1, 100, 1000, 10_000, 100_000, 1_000_000], id: \.self) { span in
                    Text(span < 1000 ? "\(span) bp" : span == 1_000_000 ? "1 Mb" : "\(span / 1000) kb").tag(span)
                }
            }.labelsHidden().fixedSize().help("Window width in reference bases")
            Button("Previous window", systemImage: "chevron.left") {
                model.navigate(contig: window.track.name, start: max(1, window.start - window.span), span: window.span)
            }.labelStyle(.iconOnly).disabled(window.start == 1).help("Previous window")
            Button("Next window", systemImage: "chevron.right") {
                if window.end < Int.max {
                    model.navigate(contig: window.track.name, start: window.end + 1, span: window.span)
                }
            }.labelStyle(.iconOnly).disabled(window.end >= window.track.last).help("Next window")
        }
    }

    private func contigChooser(_ window: CohortWindow) -> some View {
        VStack {
            TextField("Find a contig", text: $contigSearch).textFieldStyle(.roundedBorder)
            List(contigHits.prefix(200), id: \.name) { track in
                Button {
                    model.navigate(contig: track.name, start: track.first, span: window.span)
                    findingContig = false
                    contigSearch = ""
                } label: {
                    HStack {
                        Text(verbatim: track.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("\(track.count) \(track.count == 1 ? "record" : "records")").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(track.name)
            }.listStyle(.plain)
            if contigHits.count > 200 {
                Text("First 200 matches. Type more to narrow the list.").font(detail)
            }
        }.padding(12).frame(width: 310, height: 320)
            .task(id: contigSearch) { [contigSearch] in
                contigHits = []
                let query = ContigSearch(name: contigSearch)
                guard let hits = try? await query.results(cohort), !Task.isCancelled, contigSearch == self.contigSearch else { return }
                contigHits = hits
            }
    }

    private func overview(_ window: CohortWindow) -> some View {
        let positions = model.rows.map { $0.site.pos }
        let selected = model.selectedSite?.pos
        let width = max(1, window.end - window.start)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: "\(window.track.name) · \(window.start.formatted())–\(window.end.formatted()) bp")
                    .font(heading).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Text(model.continuation == nil ? "\(positions.count) shown" : "First \(positions.count) shown")
            }
            if !positions.isEmpty {
                Canvas { context, size in
                    let scale = max(0, size.width - 8) / CGFloat(width)
                    let y = size.height * 0.5
                    var line = Path()
                    line.move(to: CGPoint(x: 4, y: y))
                    line.addLine(to: CGPoint(x: size.width - 4, y: y))
                    context.stroke(line, with: .color(.secondary.opacity(0.45)), lineWidth: 1)
                    var marks = Path()
                    for position in positions {
                        let x = 4 + CGFloat(position - window.start) * scale
                        marks.move(to: CGPoint(x: x, y: y - 6))
                        marks.addLine(to: CGPoint(x: x, y: y + 6))
                    }
                    context.stroke(marks, with: .color(.secondary), lineWidth: 1.5)
                    if let selected {
                        let x = 4 + CGFloat(selected - window.start) * scale
                        context.fill(Path(CGRect(x: x - 1.5, y: 3, width: 3, height: size.height - 6)),
                                     with: .color(.accentColor))
                        context.fill(Path(ellipseIn: CGRect(x: x - 4, y: 0, width: 8, height: 8)), with: .color(.accentColor))
                    }
                }
                .frame(height: 27)
                .accessibilityLabel("Start positions of displayed records")
                .accessibilityValue(selected.map { "Selected position \($0)" } ?? "No selection")
                .help("Ticks mark displayed starts at reference scale. Multiple records can share a position.")
            }
            if let position = model.continuation {
                if position > window.start {
                    HStack {
                        Text("More records from \(position) bp. Shared positions may repeat.")
                        Spacer()
                        Button("Continue") { model.navigate(contig: window.track.name, start: position, span: window.span) }
                    }
                } else {
                    Text("More than \(positions.count) records share this start. Only the first \(positions.count) can be displayed.")
                }
            }
        }
        .font(detail).padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var table: some View {
        VStack(spacing: 0) {
            Divider()
            GeometryReader { geometry in
                let factor = ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 13) / 13
                let roomy = geometry.size.width > 575 * factor
                VStack(spacing: 0) {
                    columns(nil, factor: factor, roomy: roomy)
                        .font(heading).padding(.vertical, 6)
                        .background(Color(nsColor: .controlBackgroundColor))
                    Divider()
                    ScrollViewReader { reader in
                        List(model.rows, selection: Binding<Int?>(get: { model.selectedID }, set: { model.select($0) })) { row in
                            columns(row, factor: factor, roomy: roomy)
                                .tag(row.id).listRowInsets(EdgeInsets())
                        }
                        .listStyle(.plain).alternatingRowBackgrounds(.enabled)
                        .environment(\.defaultMinListRowHeight, 24 * factor)
                        .accessibilityLabel("Variants by VCF start position")
                        .onChange(of: model.selectedID) { if let id = model.selectedID { reader.scrollTo(id) } }
                    }
                }
            }
            Divider()
            Text("Called counts complete genotypes. Nonref counts those with an alternate allele. A dash means no complete calls. A + marks additional partial calls with an alternate allele.")
                .font(detail).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
    }

    private func columns(_ row: SiteSummary?, factor: CGFloat, roomy: Bool) -> some View {
        let site = row?.site
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(verbatim: site?.pos.formatted() ?? "POS")
                    .monospacedDigit().frame(width: 106 * factor, alignment: .trailing)
                field(site?.ref, title: "REF")
                field(site?.alt, title: "ALT")
                if roomy {
                    field(site?.filter, title: "FILTER")
                    Text(verbatim: row?.called.formatted() ?? "Called")
                        .monospacedDigit().frame(width: 65 * factor, alignment: .trailing)
                    Text(verbatim: row.map { ($0.called == 0 ? "—" : $0.alternate.formatted()) + ($0.partialAlternate > 0 ? " +" : "") } ?? "Nonref")
                        .monospacedDigit().frame(width: 65 * factor, alignment: .trailing)
                }
            }
            if !roomy, let row {
                if row.partialAlternate > 0 {
                    Text("Partial calls with alternate alleles (\(row.partialAlternate))").font(detail)
                }
                Text("Filter \(short(row.site.filter)) · \(row.called) called · \(row.called == 0 ? "—" : row.alternate.formatted()) nonref")
                    .font(detail).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 10).padding(.vertical, roomy ? 1 : 5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func field(_ value: String?, title: String) -> some View {
        Text(verbatim: value.map(short) ?? title)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(value.map(short) ?? title)
    }

    private func short(_ text: String) -> String {
        text.utf8.count <= 160 ? text : String(text.prefix(140)) + "…"
    }

    private func inspector(_ window: CohortWindow) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label("Selected variant", systemImage: "scope").font(heading)
                if let row = model.selection {
                    let site = row.site
                    Text(verbatim: window.track.name + ":" + String(site.pos))
                        .font(code).textSelection(.enabled)
                    if site.name != "." { value("ID", site.name) }
                    value("Reference (0)", site.ref)
                    value("Alternate (1, 2, …)", site.alt == "." ? "None listed" : site.alt)
                    value("Filter", site.filter == "." ? "Unspecified" : site.filter)
                    if site.info != "." {
                        DisclosureGroup("VCF information") {
                            Text(verbatim: short(site.info)).font(detail).textSelection(.enabled)
                        }
                    }
                    if [site.name, site.ref, site.alt, site.filter, site.info].contains(where: { $0.utf8.count > 160 }) {
                        Text("Long fields end in an ellipsis. Refer to the source VCF for their full values.")
                            .font(detail).foregroundStyle(.secondary)
                    }
                    Divider()
                    Text("All samples").font(heading)
                    value("Complete", "\(row.called) of \(site.calls.count)")
                    value("Complete with alternate", row.called == 0 ? "—" : row.alternate.formatted())
                    value("Reference only", row.called == 0 ? "—" : (row.called - row.alternate).formatted())
                    let partial = site.calls.filter { PanCohortState.CallFilter.classify($0) == .partial }
                    let altPartial = row.partialAlternate
                    value("Partial", "\(partial.count)")
                    value("Missing", "\(site.calls.count - row.called - partial.count)")
                    if altPartial > 0 {
                        Text("Partial calls with an alternate allele (\(altPartial)) are excluded from complete counts.")
                            .font(detail).foregroundStyle(.secondary)
                    }
                    Divider()
                    sampleList(site)
                } else {
                    Text("Select a variant row to inspect sample genotypes.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }

    private func value(_ label: String, _ text: String) -> some View {
        InspectorKeyValueRow(label, value: short(text), font: bodyFont)
    }

    private func sampleList(_ site: PanCohort.Site) -> some View {
        let request = SampleRequest(id: site.id, search: model.sampleFilter, filter: model.callFilter)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Sample genotypes (GT)").font(heading)
            Text("0 means reference. 1, 2, … follow the alternate list. A dot marks a missing allele.")
            Text("A vertical bar (|) marks phasing. A slash (/) means unphased. PS identifies a phase set within a sample.")
            TextField("Sample name or GT=0/1", text: $model.sampleFilter)
                .textFieldStyle(.roundedBorder).font(bodyFont)
                .accessibilityLabel("Find a sample by name or exact genotype")
                .help("Use GT= followed by the exact genotype, including allele order and separators, to search only genotypes.")
            Picker("Show", selection: $model.callFilter) {
                ForEach(PanCohortState.CallFilter.allCases, id: \.self) { kind in
                    Text(verbatim: kind.rawValue).tag(kind)
                }
            }.font(bodyFont)
            if let result = sampleResult, result.request == request {
                sampleRows(site, indices: result.indices)
            } else {
                ProgressView("Finding samples…").controlSize(.small)
            }
        }
        .font(detail)
        .task(id: request) {
            guard let indices = try? await request.matches(site, in: cohort), !Task.isCancelled,
                  model.selectedID == request.id, model.sampleFilter == request.search, model.callFilter == request.filter else { return }
            samplePage = 0
            sampleResult = (request, indices)
        }
    }

    @ViewBuilder private func sampleRows(_ site: PanCohort.Site, indices: [Int]) -> some View {
        if indices.isEmpty {
            Text("No matches. Try All samples or clear the search.").foregroundStyle(.secondary)
        } else {
            let start = min(samplePage, (indices.count - 1) / 30) * 30
            let end = min(indices.count, start + 30)
            HStack {
                Text(indices.count == 1 ? "1 match" : "\(start + 1)–\(end) of \(indices.count) matches").monospacedDigit()
                Spacer()
                if indices.count > 30 {
                    Button("Previous samples", systemImage: "chevron.left") { samplePage -= 1 }.disabled(start == 0)
                    Button("Next samples", systemImage: "chevron.right") { samplePage += 1 }.disabled(end == indices.count)
                }
            }.labelStyle(.iconOnly)
            ForEach(indices[start..<end], id: \.self) { index in
                let call = site.calls[index]
                let kind = PanCohortState.CallFilter.classify(call)
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: cohort.samples[index]).font(bodyFont)
                        Spacer(minLength: 5)
                        Text(verbatim: call.gt).font(code)
                    }
                    Text(verbatim: (kind == .partial && call.hasAlternate ? "Partial with alternate" : kind.rawValue) + (call.phaseSet.map { " · PS " + short($0) } ?? ""))
                        .foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine).textSelection(.enabled)
            }
        }
    }
}
