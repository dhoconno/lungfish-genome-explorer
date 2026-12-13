import Foundation
import LungfishCore

enum ArchiveSelectionState: Equatable {
    case loading
    case failed(UUID, String)
    case loaded(UUID)

    func mayReportAbsence(for id: UUID) -> Bool { self == .loaded(id) }

    static func caption(selected: UUID, latest: UUID?, retrieved: Date) -> String? {
        selected == latest ? nil : "Earlier lookup from \(retrieved.formatted())"
    }
}

/// Keep good records visible if a sibling file or review fails to load.
struct ArchiveLookup: Sendable {
    let display: SRAArchivePresentation
    let earlier: SRAArchive?
    let reviews: [SRAArchiveReview]
    let issues: [String]

    static func load(_ snapshot: SRAArchive, history: [SRAArchive], in bundle: URL) throws -> Self {
        let display = try SRAArchivePresentation.load(snapshot, in: bundle)
        var previous: SRAArchive?
        var issues: [String] = []
        if display.descriptions.isEmpty && display.unreadable.isEmpty {
            do {
                previous = try snapshot.earlierDescriptions(in: history, bundle: bundle)
            } catch {
                issues.append("Earlier descriptions could not be read. \(error.localizedDescription)")
            }
        }
        let entries: [SRAArchiveReview]
        do {
            let reviews = try SRAArchiveReview.catalog(in: bundle, run: snapshot.run, experiment: snapshot.experimentID)
            entries = reviews.entries
            issues += reviews.unavailable
        } catch {
            entries = []
            issues.append("Reviews could not be read. \(error.localizedDescription)")
        }
        try Task.checkCancellation()
        return Self(display: display, earlier: previous, reviews: entries, issues: issues)
    }
}

/// A projection of one lookup. Never merge submitted values into the editable project metadata.
struct SRAArchivePresentation: Sendable {
    struct Row: Identifiable, Sendable {
        let id: Int
        let record: SRAArchive.Record
        let content: SRAArchive.InspectorContent?
        var provider: String { record.provider == .ncbi ? "NCBI" : "ENA" }
        var format: String { record.encoding.rawValue.uppercased() }
        var title: String { "\(provider) \(format)" }
        var owner: String {
            let kind = record.kind.rawValue
            return kind.prefix(1).uppercased() + kind.dropFirst() + (record.accession.map { " · \($0)" } ?? "")
        }
        var status: String {
            if content == nil { return "Unreadable" }
            switch record.status {
            case .present: return "Saved"
            case .absent: return "Not found"
            default: return record.status.rawValue.capitalized
            }
        }
        func matches(_ query: String) -> Bool {
            query.isEmpty || "\(title) \(owner) \(status) \(record.status.rawValue)".localizedCaseInsensitiveContains(query)
                || content?.raw.localizedCaseInsensitiveContains(query) == true
        }
    }

    struct Value: Sendable {
        let text: String
        var sources: [Row]
        var attribution: String {
            let providers = sources.map(\.provider)
            let ids = sources.compactMap(\.record.accession)
            if let id = ids.first, ids.allSatisfy({ $0 == id }) {
                return providers.joined(separator: " and ") + " · " + id
            }
            return sources.map { $0.provider + " · " + ($0.record.accession ?? "Unknown") }.joined(separator: ", ")
        }
    }

    struct Group: Sendable {
        let label: String
        var values: [Value] = []
        var conflict: Bool { values.count > 1 }
        var needsAttribution = false

        mutating func add(_ text: String, from row: Row) {
            let normalized = text.split(whereSeparator: \.isWhitespace)
            guard !normalized.isEmpty else { return }
            if let i = values.firstIndex(where: { $0.text.split(whereSeparator: \.isWhitespace) == normalized }) {
                if !values[i].sources.contains(where: { $0.id == row.id }) { values[i].sources.append(row) }
            } else {
                values.append(Value(text: text, sources: [row]))
            }
        }
    }

    let rows: [Row]
    let attributes: [Group]
    let descriptions: [Group]
    var primary: [Group] { Array(attributes.prefix(6)) + attributes.dropFirst(6).filter(\.conflict) }
    var additional: [Group] { attributes.dropFirst(6).filter { !$0.conflict } }
    var unreadable: [Row] { rows.filter { $0.content == nil } }

    private static let priorities = [
        "Sample Name", "Sample Title", "Location", "Region", "Coordinates", "Latitude", "Longitude",
        "Collected", "Isolation Source", "Host", "Tissue", "Strain", "Isolate", "Collection Method",
        "Environment", "Sample Matrix"
    ]
    private static let fieldNames = [
        "Design": "Experiment Design", "Library protocol": "Library Protocol",
        "Sample attribute (Design)": "Sample Design", "BioSample attribute (Design)": "BioSample Design"
    ]
    private static let labels = [
        "sample name": "Sample Name", "sample title": "Sample Title",
        "country": "Location", "geo loc name": "Location", "geographic location": "Location",
        "geographic location (country and/or sea)": "Location",
        "geographic location (region and locality)": "Region", "lat lon": "Coordinates",
        "geographic location (latitude)": "Latitude", "geographic location (longitude)": "Longitude",
        "latitude": "Latitude", "longitude": "Longitude", "collection date": "Collected",
        "collection method": "Collection Method", "isolation source": "Isolation Source",
        "host": "Host", "tissue": "Tissue", "strain": "Strain", "isolate": "Isolate",
        "env broad scale": "Environment", "env medium": "Environmental Medium",
        "env local scale": "Local Environment", "sample matrix": "Sample Matrix"
    ]

    private struct Key: Hashable {
        let owner: String
        let label: String
    }

    init(rows: [Row]) {
        self.rows = rows
        var sets: [Set<String>] = []
        for row in rows {
            guard var ids = row.content?.sampleIDs, !ids.isEmpty else { continue }
            sets.removeAll { group in
                guard !group.isDisjoint(with: ids) else { return false }
                ids.formUnion(group)
                return true
            }
            sets.append(ids)
        }
        var sample = [Key: Group]()
        var design = [Key: Group]()
        var order = [Key]()
        var fieldOrder = [Key]()
        for row in rows {
            guard let content = row.content else { continue }
            let id = row.record.accession ?? "row-\(row.id)"
            let owner = sets.first { $0.contains(id) }?.min() ?? id
            for item in content.attributes {
                let key = item.key.lowercased().replacingOccurrences(of: "_", with: " ")
                let label = Self.labels[key] ?? item.name.replacingOccurrences(of: "_", with: " ")
                let text = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !content.sampleIDs.contains(text), key != "design" else { continue }
                let group = Key(owner: owner, label: label)
                if sample[group] == nil { order.append(group) }
                let unit = item.unit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                sample[group, default: Group(label: label)].add(unit.isEmpty ? text : "\(text) \(unit)", from: row)
            }
            for field in content.fields {
                let label = Self.fieldNames[field.label] ?? field.label
                let group = Key(owner: id, label: label)
                if design[group] == nil { fieldOrder.append(group) }
                design[group, default: Group(label: label)].add(field.text, from: row)
            }
        }
        func rank(_ key: Key) -> Int { Self.priorities.firstIndex(of: key.label) ?? Int.max }
        let ownersByLabel = Dictionary(grouping: order, by: \.label)
        attributes = order.sorted { rank($0) < rank($1) }.compactMap { key in
            guard var group = sample[key] else { return nil }
            group.needsAttribution = (ownersByLabel[key.label]?.count ?? 0) > 1
            return group
        }
        descriptions = fieldOrder.compactMap { design[$0] }.filter { !$0.values.isEmpty }
    }

    static func load(_ snapshot: SRAArchive, in bundle: URL) throws -> Self {
        var reader = SRAArchive.InspectorReader(bundle: bundle)
        let rows = try snapshot.records.enumerated().map { index, record in
            try Task.checkCancellation()
            return Row(id: index, record: record, content: try? reader.read(record))
        }
        return Self(rows: rows)
    }

    func recordGroups(matching query: String) -> [[Row]] {
        let matches = rows.filter { $0.matches(query) }
        return SRAArchive.Kind.allCases.flatMap { kind in
            let owners = Dictionary(grouping: matches.filter { $0.record.kind == kind }, by: \.owner)
            return owners.keys.sorted().compactMap { owners[$0] }
        }
    }

    static func liveURL(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              ["www.ebi.ac.uk", "eutils.ncbi.nlm.nih.gov"].contains(url.host ?? "") else { return nil }
        return url
    }

    static func recordURL(_ label: String, _ value: String) -> URL? {
        guard value.count <= 48 else { return nil }
        switch label {
        case "BioProject" where value.wholeMatch(of: /PRJ[A-Z]{2}[0-9]+/) != nil:
            return URL(string: "https://www.ncbi.nlm.nih.gov/bioproject/\(value)")
        case "BioSample" where value.wholeMatch(of: /SAM[NED][A-Z]?[0-9]+/) != nil:
            return URL(string: "https://www.ncbi.nlm.nih.gov/biosample/\(value)")
        default:
            return nil
        }
    }
}
