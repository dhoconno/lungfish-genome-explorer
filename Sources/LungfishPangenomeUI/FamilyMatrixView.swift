// SPDX-License-Identifier: MIT
import LungfishIO
import LungfishKit
import SwiftUI

struct FamilyQuery: Hashable, Sendable {
    let sample: String
    let family: String
    let threshold: Int
    let coreOnly: Bool
    let sort: Int
    let pinned: [Int]
    let pinnedOnly: Bool

    init(_ state: PanDocument.Session) {
        sample = state.sample
        family = state.family
        threshold = state.threshold
        coreOnly = state.coreOnly
        sort = state.sort
        pinned = state.pinned
        pinnedOnly = state.pinnedOnly
    }

    struct Result: Sendable {
        let query: FamilyQuery
        let rows: [GeneMatrix.Row]
        let columns: [Int]
        let core: Int
        let matches: Int
    }

    func sampleIndices(_ table: GeneMatrix) -> [Int] {
        let pins = Set(pinned)
        return table.samples.indices.filter { index in
            (!pinnedOnly || pins.contains(index)) &&
                (sample.isEmpty || table.samples[index].localizedCaseInsensitiveContains(sample))
        }
    }

    func filter(_ table: GeneMatrix) throws -> Result {
        let pins = Set(pinned)
        let candidates = sampleIndices(table).sorted { left, right in
            if pins.contains(left) != pins.contains(right) { return pins.contains(left) }
            return table.samples[left].localizedStandardCompare(table.samples[right]) == .orderedAscending
        }
        var rows = [GeneMatrix.Row]()
        var count = 0, matches = 0
        for row in table.families.indices {
            if row.isMultiple(of: 128) { try Task.checkCancellation() }
            if !family.isEmpty && !table.families[row].localizedCaseInsensitiveContains(family) { continue }
            let summary = table.summary(row: row, columns: candidates)
            matches += 1
            if summary.core(at: threshold) { count += 1 }
            else if coreOnly { continue }
            rows.append(summary)
        }
        if sort != 0 {
            rows.sort { a, b in
                if sort == 2 && a.frequency != b.frequency { return a.frequency > b.frequency }
                return table.families[a.id].localizedStandardCompare(table.families[b.id]) == .orderedAscending
            }
        }
        return Result(query: self, rows: rows, columns: candidates, core: count, matches: matches)
    }

    @concurrent func load(_ table: GeneMatrix) async throws -> Result {
        try await Task.sleep(for: .milliseconds(90))
        return try filter(table)
    }
}

/// The inspector needs a single family under the current sample filter, even
/// when the center pane is rendering a million-row matrix.
struct FamilyInspection: Hashable, Sendable {
    let id: Int?
    let query: FamilyQuery

    struct Details: Sendable {
        let selection: FamilyInspection
        let row: GeneMatrix.Row
        let total: Int
        let missing: [String]
    }

    @concurrent func load(_ table: GeneMatrix) async -> Details? {
        guard let id, table.families.indices.contains(id),
              query.family.isEmpty || table.families[id].localizedCaseInsensitiveContains(query.family)
        else { return nil }
        let columns = query.sampleIndices(table)
        guard !columns.isEmpty, !Task.isCancelled else { return nil }
        let row = table.summary(row: id, columns: columns)
        guard !query.coreOnly || row.core(at: query.threshold) else { return nil }
        let missing = columns.lazy.filter { table[id, $0] == 2 }.prefix(3).map { table.samples[$0] }
        return Details(selection: self, row: row, total: columns.count, missing: Array(missing))
    }
}

@MainActor
struct FamilyMatrixView: View {
    let table: GeneMatrix
    @Binding var session: PanDocument.Session
    private let pane: PanPane
    private let selectedFamily: Binding<Int?>?
    @State private var localFamily: Int?
    @State private var result: FamilyQuery.Result?
    @State private var details: FamilyInspection.Details?
    @State private var page = 0
    @State private var findSample = ""
    @State private var foundColumn: Int?
    @State private var searchFailed = false

    init(table: GeneMatrix, session: Binding<PanDocument.Session>,
         pane: PanPane = .combined, selectedFamily: Binding<Int?>? = nil) {
        self.table = table
        self._session = session
        self.pane = pane
        self.selectedFamily = selectedFamily
    }

    private var selection: Binding<Int?> { selectedFamily ?? $localFamily }
    private var query: FamilyQuery { FamilyQuery(session) }
    private var inspection: FamilyInspection { FamilyInspection(id: selection.wrappedValue, query: query) }
    private var bodyFont: Font { ContentTypographyModel.shared.font(for: .body) }
    private var headingFont: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }

    var body: some View {
        switch pane {
        case .combined:
            HStack(spacing: 0) {
                content
                Divider()
                inspector.frame(width: 260)
            }
        case .content:
            content
        case .inspector:
            inspector
        case .sidebar:
            EmptyView()
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Family presence").font(.headline)
                    Text("\(table.families.count) \(table.families.count == 1 ? "family" : "families") · \(sampleCount(table.samples.count))")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Picker("Sort", selection: $session.sort) {
                    Text("Input order").tag(0)
                    Text("Family").tag(1)
                    Text("Frequency").tag(2)
                }.fixedSize()
            }.padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            if let result, result.query == query {
                grid(result)
            } else {
                ProgressView("Counting known calls…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: query) { [query] in
            guard let loaded = try? await query.load(table), !Task.isCancelled, self.query == query else { return }
            result = loaded
            page = 0
            foundColumn = nil
            searchFailed = false
            if let id = selection.wrappedValue {
                let visible = table.families.indices.contains(id) && !loaded.columns.isEmpty
                    && (query.family.isEmpty || table.families[id].localizedCaseInsensitiveContains(query.family))
                    && (!query.coreOnly || table.summary(row: id, columns: loaded.columns).core(at: query.threshold))
                if !visible { selection.wrappedValue = nil }
            }
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label("Selected family", systemImage: "square.grid.3x3").font(headingFont)
                if let details, details.selection == inspection {
                    selectedRow(details)
                } else {
                    Text("Select a row to inspect the counts and any missing results.")
                        .foregroundStyle(.secondary)
                }
                Text("Each sample records presence, absence or a missing result. Copy number is unknown.")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                Text("Filter families").font(headingFont)
                TextField("Family name", text: $session.family)
                    .accessibilityLabel("Filter by family name")
                Stepper("Core ≥ \(session.threshold)%", value: $session.threshold, in: 1...100)
                Slider(value: Binding(get: { Double(session.threshold) }, set: { session.threshold = Int($0) }),
                       in: 1...100, step: 1).accessibilityLabel("Minimum core frequency")
                    .accessibilityValue("\(session.threshold)%")
                Toggle("Core families only", isOn: $session.coreOnly)
                Text("A family is core when its frequency meets the threshold among samples with known results.")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                Text("Limit comparison").font(headingFont)
                Text("These filters change the samples used for frequency and core status. Use Find sample above the table to keep totals unchanged.")
                    .font(.callout).foregroundStyle(.secondary)
                TextField("Only names containing…", text: $session.sample)
                    .accessibilityLabel("Filter by sample name")
                Toggle("Pinned only (\(session.pinned.count))", isOn: $session.pinnedOnly)
                    .disabled(session.pinned.isEmpty && !session.pinnedOnly)
                    .help("Include only pinned samples that match the sample name filter.")
                if session.pinned.isEmpty {
                    Text("Click sample names to move them to the front. Turn on Pinned only to compare just those samples.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(session.pinnedOnly
                         ? "Only pins matching the sample filter count toward frequency."
                         : "Pins move columns to the front. Turn on Pinned only to limit the comparison.")
                        .font(.callout).foregroundStyle(.secondary)
                    pinnedSamples
                }
                Divider()
                Button("Reset Filters and Pins") { session = PanDocument.Session() }
            }
            .font(bodyFont)
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: inspection) { [inspection] in
            let loaded = await inspection.load(table)
            guard !Task.isCancelled, inspection == self.inspection else { return }
            details = loaded
        }
    }

    private func selectedRow(_ details: FamilyInspection.Details) -> some View {
        let row = details.row
        let core = row.core(at: session.threshold)
        let frequency = row.callable == 0 ? "Unknown" : row.frequency.formatted(.percent.precision(.fractionLength(1)))
        let missing = details.total - row.callable
        return VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: table.families[row.id]).font(headingFont).textSelection(.enabled)
            InspectorKeyValueRow("Known results", value: "\(row.callable) of \(details.total)", font: bodyFont)
            InspectorKeyValueRow("Present", value: "\(row.present)", font: bodyFont)
            InspectorKeyValueRow("Absent", value: "\(row.callable - row.present)", font: bodyFont)
            InspectorKeyValueRow("Frequency", value: frequency, font: bodyFont)
            InspectorKeyValueRow("Missing", value: "\(missing)", font: bodyFont)
            if missing > 0 {
                let names = details.missing.joined(separator: ", ")
                let remainder = missing > details.missing.count ? " and \(missing - details.missing.count) more" : ""
                Text("Excluded from frequency · \(names)\(remainder)")
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if row.callable == 0 {
                Text("No known results. Core status is unknown.").foregroundStyle(.secondary)
            } else {
                Label(core ? "Meets the \(session.threshold)% core threshold" : "Below \(session.threshold)% core threshold",
                      systemImage: core ? "star.fill" : "star")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sampleCount(_ count: Int) -> String {
        count == 1 ? "1 sample" : "\(count.formatted()) samples"
    }

    private var pinnedSamples: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(session.pinned.prefix(5), id: \.self) { index in
                Button { toggle(index) } label: {
                    HStack {
                        Image(systemName: "pin.slash")
                        Text(verbatim: table.samples[index]).lineLimit(1).truncationMode(.middle)
                    }
                }.buttonStyle(.borderless)
                    .help("Unpin " + table.samples[index])
                    .accessibilityLabel("Unpin " + table.samples[index])
            }
            if session.pinned.count > 5 {
                Text("And \(session.pinned.count - 5) more").foregroundStyle(.secondary)
            }
            Button("Clear Pins") { session.pinned = []; session.pinnedOnly = false }
        }
    }

    private func grid(_ result: FamilyQuery.Result) -> some View {
        GeometryReader { geometry in
            let nameWidth = min(165, max(98, geometry.size.width * 0.22))
            let count = max(1, Int((geometry.size.width - nameWidth - 184) / 76))
            let first = min(page * count, max(0, result.columns.count - 1) / count * count)
            let columns = Array(result.columns.dropFirst(first).prefix(count))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TextField("Find sample", text: $findSample)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                        .accessibilityLabel("Find sample without changing comparison")
                        .onSubmit { locateSample(result, count: count) }
                        .onChange(of: findSample) { foundColumn = nil; searchFailed = false }
                    Button("Find") { locateSample(result, count: count) }.disabled(findSample.isEmpty)
                    if searchFailed { Text("No match in comparison").font(.callout) }
                }
                Text("\(result.core) core of \(result.matches) matching \(result.matches == 1 ? "family" : "families") · \(sampleCount(result.columns.count)) in comparison")
                    .font(.callout).foregroundStyle(.secondary)
                if columns.isEmpty || result.rows.isEmpty {
                    ContentUnavailableView("No matches", systemImage: "magnifyingglass",
                                           description: Text("Change the filters to show families and samples."))
                } else {
                    HStack(spacing: 12) {
                        Label("Present", systemImage: "checkmark")
                        Label("Absent", systemImage: "minus")
                        Label("Missing", systemImage: "questionmark")
                        Spacer(minLength: 0)
                        Label("Core ≥ \(session.threshold)%", systemImage: "star.fill").fontWeight(.medium)
                    }.font(.callout)
                    Text("Frequency = present ÷ (present + absent). Missing results are excluded.")
                        .font(.callout).foregroundStyle(.secondary)
                    if result.columns.count > count {
                        HStack {
                            Button("Previous samples", systemImage: "chevron.left") { page = first / count - 1 }
                                .disabled(first == 0)
                            Text("Samples \(first + 1)–\(first + columns.count) of \(result.columns.count)")
                                .monospacedDigit()
                            Button("Next samples", systemImage: "chevron.right") { page = first / count + 1 }
                                .disabled(first + count >= result.columns.count)
                        }.labelStyle(.iconOnly)
                    }
                    VStack(spacing: 0) {
                        columnHeaders(columns, nameWidth: nameWidth)
                            .padding(.vertical, 5)
                            .background(Color(nsColor: .controlBackgroundColor))
                        Divider()
                        List(result.rows, selection: selection) { row in
                            matrixRow(row, columns, total: result.columns.count, nameWidth: nameWidth)
                                .tag(row.id)
                                .listRowInsets(EdgeInsets())
                        }
                        .listStyle(.plain)
                        .alternatingRowBackgrounds(.enabled)
                        .environment(\.defaultMinListRowHeight, 22)
                        .accessibilityLabel("Family presence by sample")
                    }
                    Divider()
                    Label(session.pinnedOnly
                          ? "Comparing pinned samples matching the filter."
                          : "Click sample names to pin them. Choose Pinned only in the inspector to compare them.",
                          systemImage: "pin")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(12)
        }
    }

    private func locateSample(_ result: FamilyQuery.Result, count: Int) {
        let query = findSample.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        let match = result.columns.firstIndex { table.samples[$0] == query }
            ?? result.columns.firstIndex { table.samples[$0].localizedCaseInsensitiveContains(query) }
        foundColumn = match.map { result.columns[$0] }
        searchFailed = match == nil
        if let match { page = match / count }
    }

    private func columnHeaders(_ columns: [Int], nameWidth: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text("Family").frame(width: nameWidth, alignment: .leading)
            ForEach(columns, id: \.self) { index in
                let pinned = session.pinned.contains(index)
                Button { toggle(index) } label: {
                    HStack(spacing: 2) {
                        if foundColumn == index { Image(systemName: "magnifyingglass").foregroundStyle(Color.accentColor) }
                        if pinned { Image(systemName: "pin.fill").foregroundStyle(Color.accentColor) }
                        Text(verbatim: table.samples[index]).lineLimit(2).truncationMode(.middle)
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain).help((pinned ? "Unpin " : "Pin ") + table.samples[index])
                .accessibilityLabel((pinned ? "Unpin " : "Pin ") + table.samples[index])
            }
            Text("Present / known").frame(width: 140, alignment: .trailing)
                .help("Known results include all present and absent calls across the filtered samples on every page.")
        }.font(.callout.weight(.semibold)).padding(.horizontal, 8)
    }

    private func toggle(_ index: Int) {
        if session.pinned.contains(index) {
            session.pinned.removeAll { $0 == index }
            if session.pinned.isEmpty { session.pinnedOnly = false }
        } else { session.pinned.append(index) }
    }

    private func cell(_ row: Int, _ column: Int) -> some View {
        let value = table[row, column]
        let title = value == 1 ? "Present" : value == 0 ? "Absent" : "Missing"
        let symbol = value == 1 ? "checkmark" : value == 0 ? "minus" : "questionmark"
        let label = [table.families[row], table.samples[column], title].joined(separator: ", ")
        return Image(systemName: symbol)
            .font(.callout.weight(value == 1 ? .semibold : .regular))
            .foregroundStyle(value == 0 ? Color.secondary : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 22)
            .accessibilityLabel(label)
            .help(label)
    }

    private func matrixRow(_ row: GeneMatrix.Row, _ columns: [Int], total: Int, nameWidth: CGFloat) -> some View {
        let name = table.families[row.id]
        return HStack(spacing: 4) {
            Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                .font(bodyFont).frame(width: nameWidth, alignment: .leading).help(name)
            ForEach(columns, id: \.self) { index in
                cell(row.id, index)
            }
            HStack(spacing: 5) {
                if row.core(at: session.threshold) {
                    Image(systemName: "star.fill").foregroundStyle(Color.lungfishOrangeFallback).accessibilityLabel("Core")
                }
                Text(row.callable == 0 ? "No known results" : "\(row.present)/\(row.callable)")
                    .help("\(row.present) present, \(row.callable - row.present) absent, \(total - row.callable) missing")
                    .accessibilityLabel("\(row.present) present, \(row.callable - row.present) absent, \(total - row.callable) missing")
                if row.callable > 0 {
                    Text(row.frequency.formatted(.percent.precision(.fractionLength(1))))
                        .foregroundStyle(.secondary)
                }
            }.font(.callout.monospacedDigit()).frame(width: 140, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }
}
