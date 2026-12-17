// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishCore
import LungfishIO

/// Read-only database handles in manifest order for LGE’s annotation drawer.
/// Resolve database chromosome labels through this map before navigating.
package struct GBZFeatureIndex: Sendable {
    package let tracks: [String: PanGBZ.Track]
    package let databases: [(trackId: String, name: String, db: AnnotationDatabase)]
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

    @concurrent static func sources(project: URL) async throws -> [GBZGeneSource] {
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
            }
        }
        return result.sorted {
            if $0.name == $1.name { return $0.url.path < $1.url.path }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    // Even a read-only SQLite handle can consult neighboring journal files.
    // Reject links and special files there as well as at the database itself.
    private static func regularDatabase(_ url: URL) -> Bool {
        for suffix in ["", "-journal", "-wal", "-shm"] {
            var info = stat()
            if lstat(url.path + suffix, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG else { return false }
            } else if suffix.isEmpty || errno != ENOENT {
                return false
            }
        }
        return true
    }

    private static func read(_ url: URL, project: URL) throws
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
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(BundleManifest.self, from: data)
        let tracks = AnnotationDatabase.listedTracks(bundleURL: url, manifest: manifest)
        guard let genome = manifest.genome, !genome.chromosomes.isEmpty, !tracks.isEmpty else {
            throw PanError("This reference needs an indexed annotation track.")
        }
        var trackIDs = Set<String>()
        let databases = try tracks.map { track in
            guard !track.id.isEmpty, trackIDs.insert(track.id).inserted else {
                throw PanError("The reference needs a unique identifier for each annotation track.")
            }
            guard let file = track.url, regularDatabase(file) else {
                throw PanError("The annotation database for \(track.name) is missing or outside the bundle.")
            }
            return (track.id, track.name, file)
        }
        let source = GBZGeneSource(
            url: url, name: manifest.name, assembly: known(manifest.source.assembly),
            accession: known(manifest.source.assemblyAccession), project: project
        )
        return (source, genome.chromosomes, databases)
    }

    /// Each accepted spelling must uniquely identify one declared chromosome and
    /// that chromosome must identify one graph track. Never invent aliases such as
    /// removing "chr" or stripping an accession version.
    private static func mapping(_ chromosomes: [ChromosomeInfo], tracks: [PanGBZ.Track])
        throws -> [String: PanGBZ.Track] {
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
        return owners.compactMapValues { mapped[$0] }
    }

    @concurrent package static func index(
        source: GBZGeneSource, tracks: [PanGBZ.Track], confirmed: Bool
    ) async throws -> GBZFeatureIndex {
        try Task.checkCancellation()
        let (current, chromosomes, databases) = try read(source.url, project: source.project)
        guard current == source else {
            throw PanError("The reference has changed. Choose the annotation source again.")
        }
        guard let reference = tracks.first?.reference, tracks.allSatisfy({ $0.reference == reference }),
              matches(source: source, reference: reference) || (confirmed && requiresConfirmation(source: source)) else {
            throw PanError("Choose a matching assembly or confirm an unlabelled reference.")
        }
        let mapped = try mapping(chromosomes, tracks: tracks)
        let handles = try databases.map { track in
            try Task.checkCancellation()
            return (track.id, track.name, try AnnotationDatabase(url: track.url, readWrite: false))
        }
        return GBZFeatureIndex(tracks: mapped, databases: handles)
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
            for (index, row) in records.enumerated() {
                if index.isMultiple(of: 64) { try Task.checkCancellation() }
                // SQL's chromosome comparison can be case insensitive. Recheck
                // the exact declared name, and retain full spans across view edges.
                guard let track = mapped[row.chromosome], row.start >= 0, row.end > row.start,
                      row.start >= track.first - 1, row.end <= track.last else { continue }
                let attributes = row.attributes.map(AnnotationDatabase.parseAttributes) ?? [:]
                let (name, id) = identity(row, attributes: attributes)
                var hit = GBZGeneHit(name: name, id: id, track: track, range: (row.start + 1)...row.end, strand: row.strand)
                hit.type = row.type
                // The default gene lookup collapses duplicate annotations. A
                // drawer query must retain every separately filterable row.
                if types == nil, !genes.insert(hit).inserted { continue }
                hit.qualifiers = attributes
                hit.blocks = try blocks(row, span: hit.range)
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
