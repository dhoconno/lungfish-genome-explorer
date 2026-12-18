// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import Foundation
import LungfishCore
import LungfishIO

/// Scope annotation lookup to the selected document, never a sibling graph
/// carrying the same assembly labels.
struct GBZAnnotationBundle: Equatable, Sendable {
    let url: URL
    let digest: String
    let integrity = GBZAnnotationIntegrity()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.url == rhs.url && lhs.digest == rhs.digest
    }
}

extension GBZGeneSource {
    /// Stored rows are zero-based, half-open. For a cropped bundle, keep
    /// features crossing the boundary of the represented part of a contig.
    func guideRange(_ track: PanGBZ.Track, start: Int, end: Int) -> ClosedRange<Int>? {
        guard start >= 0, start < end, start < track.last, end >= track.first else { return nil }
        if !isEmbedded && (start + 1 < track.first || end > track.last) { return nil }
        return max(track.first, start + 1)...min(track.last, end)
    }
}

/// Read-only database handles in manifest order for LGE’s annotation drawer.
/// Resolve database chromosome labels through this map before navigating.
package struct GBZFeatureIndex: Sendable {
    package let tracks: [String: PanGBZ.Track]
    package let databases: [(trackId: String, name: String, db: AnnotationDatabase)]
    let source: GBZGeneSource
    let lengths: [String: Int64]

    package func guideRange(chromosome: String, start: Int, end: Int) -> ClosedRange<Int>? {
        guard let track = tracks[chromosome], let length = lengths[chromosome], end <= length else { return nil }
        return source.guideRange(track, start: start, end: end)
    }
}

/// Read project-local reference annotations in their declared coordinate system.
/// This is a reference overlay. No graph traversal or coordinate projection occurs.
package enum PangenomeAnnotations {
    static func matches(source: GBZGeneSource, reference: String) -> Bool {
        guard let label = known(reference), label == reference else { return false }
        return known(source.assembly) == label || known(source.accession) == label
    }

    static func requiresConfirmation(source: GBZGeneSource) -> Bool {
        known(source.assembly) == nil && known(source.accession) == nil
    }

    private static func known(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !["", ".", "unknown", "unspecified", "n/a"].contains(text.lowercased()) else { return nil }
        return text
    }

    @concurrent static func sources(project: URL, bundle: GBZAnnotationBundle? = nil,
                                   reference: String? = nil) async throws -> [GBZGeneSource] {
        try Task.checkCancellation()
        let root = project.standardizedFileURL
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard root.isFileURL, ProjectRootTest.isProjectRoot(root),
              try root.resourceValues(forKeys: keys).isSymbolicLink != true,
              let items = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
              ) else { throw PanError("Open the project containing the annotated reference.") }

        var result = [GBZGeneSource]()
        while let url = items.nextObject() as? URL {
            try Task.checkCancellation()
            guard let flags = try? url.resourceValues(forKeys: keys),
                  flags.isSymbolicLink != true, flags.isDirectory == true else { continue }
            let ext = url.pathExtension.lowercased()
            if ext == "lungfishref" {
                items.skipDescendants()
                // An invalid unrelated bundle should not hide the usable references.
                if let (source, _, _) = try? read(url, project: root) { result.append(source) }
            } else if ext.hasPrefix("lungfish") || ProjectRootTest.isProjectRoot(url) {
                items.skipDescendants()
                if ext == "lungfishpan", let bundle, let reference,
                   url.standardizedFileURL.path == bundle.url.standardizedFileURL.path,
                   let source = try embeddedSource(in: bundle, reference: reference, project: root) {
                    result.append(source)
                }
            }
        }
        return result.sorted {
            if $0.name == $1.name { return $0.url.path < $1.url.path }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private struct Catalog: Decodable {
        let schemaVersion: Int
        let graphSHA256: String
        let assemblies: [Entry]
        struct Entry: Decodable {
            let assembly: String
            let manifest: String
            let manifestSHA256: String
            let tracks: [Track]?
        }
        struct Track: Decodable {
            let id: String
            let path: String
            let sha256: String
        }
    }

    private static func catalog(in bundle: GBZAnnotationBundle) throws -> Catalog? {
        guard let data = try PangenomeBundle.annotationCatalog(in: bundle.url) else { return nil }
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else {
            throw PanError("Invalid embedded annotation catalog.")
        }
        guard catalog.schemaVersion == 1, catalog.graphSHA256 == bundle.digest else {
            throw PanError("The annotations do not match the open graph.")
        }
        if catalog.assemblies.contains(where: { $0.tracks == nil }) {
            // An early, unbound catalog had only manifest hashes. Never
            // downgrade a sealed or partially populated track list to it.
            let directory = try NoFollowFileSystem.openDirectoryHierarchy(bundle.url)
            defer { close(directory) }
            let header = try NoFollowFileSystem.readRegularFile(
                named: "manifest.json", inDirectory: directory, displayPath: bundle.url.path)
            guard let root = try JSONSerialization.jsonObject(with: header) as? [String: Any],
                  root["annotationIndexSHA256"] == nil,
                  let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let entries = body["assemblies"] as? [[String: Any]],
                  entries.allSatisfy({ $0["tracks"] == nil }) else {
                throw PanError("The annotation catalog is missing track checksums.")
            }
        }
        return catalog
    }

    // Only the active guide needs its manifest read during navigation.
    private static func embeddedSource(in bundle: GBZAnnotationBundle, reference: String,
                                       project: URL) throws -> GBZGeneSource? {
        guard let catalog = try catalog(in: bundle) else { return nil }
        let entries = catalog.assemblies.filter { $0.assembly == reference }
        return try embeddedSource(in: bundle, entries: entries, project: project)
    }

    // Resolve all requested assemblies only for an actual feature comparison.
    // Read the catalog once. A broken entry leaves just that assembly unknown.
    static func comparisonSources(
        bundle: GBZAnnotationBundle?, active: GBZGeneSource?, available: [GBZGeneSource],
        references: Set<String>
    ) throws -> [String: GBZGeneSource] {
        let external = available.filter { !$0.isEmbedded }
        var result = [String: GBZGeneSource]()
        for reference in references {
            let candidates = external.filter { matches(source: $0, reference: reference) }
            if candidates.count == 1 { result[reference] = candidates.first }
        }
        if let active, let bundle, bundle.url.pathExtension.lowercased() == "lungfishpan",
           bundle.url.standardizedFileURL.pathComponents.starts(with: active.project.standardizedFileURL.pathComponents),
           let catalog = try catalog(in: bundle) {
            for (reference, entries) in Dictionary(grouping: catalog.assemblies, by: \.assembly)
                where references.contains(reference) {
                try Task.checkCancellation()
                result[reference] = try? embeddedSource(in: bundle, entries: entries, project: active.project)
            }
        }
        return result
    }

    // Validate both bindings before opening any databases. Never treat a catalog entry as a URL.
    private static func embeddedSource(in bundle: GBZAnnotationBundle, entries: [Catalog.Entry],
                                       project: URL) throws -> GBZGeneSource? {
        let base = bundle.url.appendingPathComponent("Annotations", isDirectory: true)
        guard let entry = entries.first else { return nil }
        let parts = entry.manifest.components(separatedBy: "/")
        guard entries.count == 1, parts.count == 2, parts[1] == BundleManifest.filename,
              !parts[0].hasPrefix("."), !parts[0].contains("\\"), !parts[0].utf8.contains(0),
              parts[0].lowercased().hasSuffix(".lungfishref") else {
            throw PanError("Invalid annotation manifest for this guide.")
        }
        let url = base.appendingPathComponent(parts[0], isDirectory: true)
        let (source, _, _) = try read(
            url, project: project, embeddedDigest: entry.manifestSHA256,
            verification: entry.tracks.map { (bundle.integrity, $0) })
        guard source.assembly == entry.assembly, matches(source: source, reference: entry.assembly) else {
            throw PanError("The embedded annotation assembly differs from the guide.")
        }
        return source
    }

    // Even a read-only SQLite handle can consult neighboring journal files.
    // Reject links and special files there as well as at the database itself.
    private static func regularDatabase(_ url: URL, embedded: Bool) -> Bool {
        for suffix in ["", "-journal", "-wal", "-shm"] {
            var info = stat()
            if lstat(url.path + suffix, &info) == 0 {
                // Embedded databases are snapshots. No sidecar is covered by their hash.
                guard (!embedded || suffix.isEmpty), info.st_mode & S_IFMT == S_IFREG else { return false }
            } else if suffix.isEmpty || errno != ENOENT {
                return false
            }
        }
        return true
    }

    private static func read(_ url: URL, project: URL, embeddedDigest: String? = nil,
                             verification: (GBZAnnotationIntegrity, [Catalog.Track])? = nil) throws
        -> (GBZGeneSource, [ChromosomeInfo], [(id: String, name: String, url: URL)]) {
        guard project.isFileURL, url.isFileURL, ProjectRootTest.isProjectRoot(project),
              url.pathExtension.lowercased() == "lungfishref" else {
            throw PanError("Choose an annotated reference in this project.")
        }
        let folder = try NoFollowFileSystem.openDirectoryHierarchy(url, anchoredAt: project)
        defer { close(folder) }
        let data = try NoFollowFileSystem.readRegularFile(
            named: BundleManifest.filename, inDirectory: folder, displayPath: url.path,
            maximumSize: 64 * 1024 * 1024
        )
        if let embeddedDigest, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() != embeddedDigest {
            throw PanError("The embedded annotation manifest has changed.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(BundleManifest.self, from: data)
        let tracks = AnnotationDatabase.listedTracks(bundleURL: url, manifest: manifest)
        guard let genome = manifest.genome, !genome.chromosomes.isEmpty, !tracks.isEmpty else {
            throw PanError("This reference needs an indexed annotation track.")
        }
        var checksums = [String: String]()
        if let (_, catalogTracks) = verification {
            let invalid = PanError("The embedded annotation tracks disagree with the catalog.")
            guard tracks.count == manifest.annotations.count, tracks.count == catalogTracks.count else { throw invalid }
            var paths = Set<String>()
            var expected = [String: Catalog.Track]()
            for entry in catalogTracks {
                guard paths.insert(entry.path).inserted, expected.updateValue(entry, forKey: entry.id) == nil else {
                    throw invalid
                }
            }
            for annotation in manifest.annotations {
                guard let entry = expected.removeValue(forKey: annotation.id),
                      annotation.databasePath == entry.path, annotation.path == entry.path else { throw invalid }
                checksums[annotation.id] = entry.sha256
            }
        }
        var trackIDs = Set<String>()
        var files = [String: GBZAnnotationIntegrity.Stamp]()
        let databases = try tracks.map { track in
            guard !track.id.isEmpty, trackIDs.insert(track.id).inserted else {
                throw PanError("The reference needs a unique identifier for each annotation track.")
            }
            guard let file = track.url, regularDatabase(file, embedded: embeddedDigest != nil) else {
                throw PanError("The annotation database for \(track.name) is missing or outside the bundle.")
            }
            if embeddedDigest != nil {
                try Task.checkCancellation()
                let stamp = try GBZAnnotationIntegrity.Stamp(url: file)
                if let (integrity, _) = verification {
                    guard let checksum = checksums[track.id] else { throw PanError("Missing annotation checksum.") }
                    try integrity.verify(file, stamp: stamp, digest: checksum, project: project)
                }
                files[track.id] = stamp
            }
            return (track.id, track.name, file)
        }
        let source = GBZGeneSource(
            url: url, name: manifest.name, assembly: known(manifest.source.assembly),
            accession: known(manifest.source.assemblyAccession), project: project,
            embeddedManifestSHA256: embeddedDigest, embeddedFiles: files
        )
        return (source, genome.chromosomes, databases)
    }

    /// Each accepted spelling must uniquely identify one declared chromosome and
    /// that chromosome must identify one graph track. Never invent aliases such as
    /// removing "chr" or stripping an accession version.
    private static func mapping(_ chromosomes: [ChromosomeInfo], tracks: [PanGBZ.Track])
        throws -> (tracks: [String: PanGBZ.Track], lengths: [String: Int64]) {
        var owners = [String: Int]()
        for (index, chromosome) in chromosomes.enumerated() {
            for name in Set(chromosome.aliases + [chromosome.name]) where !name.isEmpty {
                owners[name] = owners[name] == nil ? index : -1
            }
        }
        var mapped = [Int: PanGBZ.Track]()
        for track in tracks {
            guard let index = owners[track.contig], index >= 0 else { continue }
            guard track.first > 0, track.last >= track.first, track.last <= chromosomes[index].length else {
                throw PanError("The graph coordinates exceed the declared length of \(track.contig). Check the assembly.")
            }
            guard mapped[index] == nil || mapped[index] == track else {
                throw PanError("More than one graph sequence matches \(chromosomes[index].name). Choose one sequence.")
            }
            mapped[index] = track
        }
        guard !mapped.isEmpty else {
            throw PanError("No unambiguous sequence name or declared alias matches this reference.")
        }
        let labels = owners.filter { mapped[$0.value] != nil }
        return (labels.compactMapValues { mapped[$0] }, labels.mapValues { chromosomes[$0].length })
    }

    @concurrent package static func index(
        source: GBZGeneSource, tracks: [PanGBZ.Track], confirmed: Bool, onlyTrackID: String? = nil
    ) async throws -> GBZFeatureIndex {
        try Task.checkCancellation()
        let (current, chromosomes, databases) = try read(
            source.url, project: source.project, embeddedDigest: source.embeddedManifestSHA256)
        guard current == source else {
            throw PanError("The reference has changed. Choose the annotation source again.")
        }
        guard let reference = tracks.first?.reference, tracks.allSatisfy({ $0.reference == reference }),
              matches(source: source, reference: reference) || (confirmed && requiresConfirmation(source: source)) else {
            throw PanError("Choose a matching assembly or confirm an unlabelled reference.")
        }
        let mapped = try mapping(chromosomes, tracks: tracks)
        let handles = try databases.filter { onlyTrackID == nil || $0.id == onlyTrackID }.map { track in
            try Task.checkCancellation()
            let db = try AnnotationDatabase(url: track.url, readWrite: false)
            if source.isEmbedded {
                guard regularDatabase(track.url, embedded: true),
                      try GBZAnnotationIntegrity.Stamp(url: track.url) == source.embeddedFiles[track.id] else {
                    throw PanError("The embedded annotation database changed while opening.")
                }
            }
            return (track.id, track.name, db)
        }
        return GBZFeatureIndex(tracks: mapped.tracks, databases: handles, source: source, lengths: mapped.lengths)
    }

    /// A nil filter requests genes. An empty set requests every stored type.
    /// The drawer retains its own handles, so interval cancellation never
    /// interrupts a simultaneous interactive query on the same reference.
    @concurrent static func search(
        source: GBZGeneSource, tracks: [PanGBZ.Track], query: String,
        range: ClosedRange<Int>?, confirmed: Bool, types: Set<String>? = nil
    ) async throws -> [GBZGeneHit] {
        try Task.checkCancellation()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let region = text.isEmpty ? range : nil
        guard !text.utf8.contains(0), !text.isEmpty || (region != nil && tracks.count == 1),
              (region?.lowerBound ?? 1) >= 1 else {
            throw PanError("Enter a feature name or choose a region on one sequence.")
        }
        let index = try await index(source: source, tracks: tracks, confirmed: confirmed)
        let mapped = index.tracks
        var genes = Set<GBZGeneHit>()
        var hits = [GBZGeneHit]()
        for (trackID, _, database) in index.databases {
            try Task.checkCancellation()
            database.installExportQueryTimeout(seconds: 8, cancelCheck: { Task.isCancelled })
            defer { database.removeExportQueryTimeout() }
            // The throwing reader distinguishes cancellation and corrupt indexes
            // from a successful empty search. Ask for one extra row to flag a cap.
            let records: [AnnotationDatabaseRecord]
            do {
                records = try database.queryForTableExport(
                    nameFilter: text, types: types ?? ["gene", "Gene", "GENE"],
                    chromosome: mapped.count == 1 ? mapped.keys.first : nil,
                    exactChromosome: true,
                    regionStart: region.map { $0.lowerBound - 1 }, regionEnd: region?.upperBound,
                    allowedChromosomes: mapped.count > 1 ? Set(mapped.keys) : nil, limit: 5_001
                )
            } catch {
                try Task.checkCancellation()
                throw error
            }
            guard records.count <= 5_000 else {
                throw PanError("Too many matching features. Use a longer name or a smaller region.")
            }
            for (offset, row) in records.enumerated() {
                if offset.isMultiple(of: 64) { try Task.checkCancellation() }
                guard let track = mapped[row.chromosome],
                      let visible = index.guideRange(chromosome: row.chromosome, start: row.start, end: row.end)
                else { continue }
                let full = (row.start + 1)...row.end
                let attributes = row.attributes.map(AnnotationDatabase.parseAttributes) ?? [:]
                let (name, id) = identity(row, attributes: attributes)
                var hit = GBZGeneHit(name: name, id: id, track: track, range: visible, strand: row.strand)
                if visible != full { hit.fullRange = full }
                hit.type = row.type
                // The default gene lookup collapses duplicate annotations. A
                // drawer query must retain every separately filterable row.
                if types == nil, !genes.insert(hit).inserted { continue }
                hit.qualifiers = attributes
                hit.blocks = try blocks(row, span: full)
                hit.trackID = trackID
                hit.renderKey = row.rowID.map { "\(trackID):\($0)" }
                hits.append(hit)
            }
            guard hits.count <= 5_000 else {
                throw PanError("Too many matching features. Use a longer name or a smaller region.")
            }
        }
        try Task.checkCancellation()
        return hits.sorted { a, b in
            if !text.isEmpty {
                let exactA = a.name.caseInsensitiveCompare(text) == .orderedSame
                let exactB = b.name.caseInsensitiveCompare(text) == .orderedSame
                if exactA != exactB { return exactA }
                if a.name != b.name { return a.name < b.name }
            }
            if a.track.contig != b.track.contig { return a.track.contig < b.track.contig }
            if a.range.lowerBound != b.range.lowerBound { return a.range.lowerBound < b.range.lowerBound }
            if a.range.upperBound != b.range.upperBound { return a.range.upperBound < b.range.upperBound }
            if a.name != b.name { return a.name < b.name }
            if a.strand != b.strand { return a.strand < b.strand }
            if a.type != b.type { return a.type < b.type }
            if a.id != b.id { return a.id < b.id }
            return (a.renderKey ?? "") < (b.renderKey ?? "")
        }
    }

    /// Store absolute 1-based blocks separately from the enclosing span. Check
    /// relative positions and lengths before adding them to the feature start.
    package static func blocks(_ row: AnnotationDatabaseRecord, span: ClosedRange<Int>) throws -> [ClosedRange<Int>] {
        guard let count = row.blockCount, count > 1 else { return [span] }
        let sizes = (row.blockSizes ?? "").split(separator: ",")
        let starts = (row.blockStarts ?? "").split(separator: ",")
        let invalid = PanError("Invalid annotation blocks for " + row.name + ". Check the reference track.")
        guard sizes.count == count, starts.count == count else { throw invalid }
        return try starts.indices.map { i in
            guard let offset = Int(starts[i]), offset >= 0, offset < span.count,
                  let length = Int(sizes[i]), length > 0, length <= span.count - offset else { throw invalid }
            let start = row.start + offset
            return (start + 1)...(start + length)
        }
    }

    /// A parent gene symbol is useful for search but must not replace the
    /// identity of a transcript, CDS, exon or any other child feature.
    package static func identity(_ row: AnnotationDatabaseRecord, attributes: [String: String]) -> (String, String) {
        let type = row.type.lowercased()
        if type == "gene" {
            let symbol = known(attributes["gene_name"]) ?? known(attributes["gene"]) ?? known(attributes["Name"])
            let name = symbol ?? known(row.geneName) ?? row.name
            let id = known(attributes["gene_id"]) ?? known(attributes["ID"]) ?? row.name
            return (name, id)
        }
        let fallback: String? = switch type {
        case "exon": attributes["exon_id"]
        case "mrna", "transcript": attributes["transcript_id"]
        case "cds": attributes["protein_id"]
        default: nil
        }
        return (row.name, known(attributes["ID"]) ?? known(fallback) ?? row.name)
    }
}
