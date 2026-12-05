// GTFPartsNotJoined.swift - The words for a GTF transcript or CDS that an older version stored in parts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import SQLite3

/// A bundle built before the GTF-SPLICE fix keeps blockless GTF rows: a `transcript` row has one interval and each GTF
/// `CDS` line is its own row. Asking such a row for exons joined keeps its introns, and a translation of such a CDS holds
/// one exon's piece. The stored rows are complete and keep their `transcript_id`, so the track takes no affected row
/// (`SCR/rulings/AFFECTED-WORDS-17.md`, item 3). The app says so at the point of use instead.
///
/// The words show only when the selected feature is a `transcript`, `mRNA` or `CDS` row of one part, its attributes hold
/// a `transcript_id`, and the same track holds another row of the part type with that `transcript_id`: `exon` for a
/// transcript or mRNA, `CDS` for a CDS. A transcript or mRNA row of one part with sibling exon rows is what the old import
/// wrote, so its sequence is the span with its introns whether or not exons are to be joined. A joined GFF3 row never
/// matches: its mRNA holds blocks and its CDS is merged by `ID`. A GFF3 row of one part with no `transcript_id` gets
/// `gff3Words` when another row of its type shares its `ID`, as an older import stored each part. A true one-exon
/// transcript is quiet, because its one exon row has the transcript's own span and so is no other part. A `misc_feature`,
/// `misc_RNA` or `ncRNA` row of one part gets `miscWords` on the GFF3 test alone, whatever attributes it holds, since GTF
/// has no misc type (GTF-WORDS-MISC-PARTS-NO-WORD).
package enum GTFPartsNotJoined {
    /// Where the words show. The last words of each sentence name what the person did, so a copy of the nucleotides is
    /// not told to copy the translation again.
    package enum Route {
        /// Copy translation, and Extract as protein.
        case translation
        /// Copy as FASTA, and Extract with the nucleotides copied.
        case copy
        /// Extract to a new bundle or a file, and the FASTQ/FASTA operation.
        case extraction
    }

    /// The words for a transcript or mRNA row. The ruling's sentence ends "then extract it again.", and a copy of the
    /// nucleotides ends "then copy it again." A translation cannot reach a transcript, since only a CDS has a protein, so
    /// it takes the extraction ending.
    package static func transcriptWords(for route: Route) -> String {
        switch route {
        case .copy:
            return "This transcript came from a GTF track that an older version stored as one part, so this sequence includes its introns. Attach the GTF file again to join its exons, remove the old track, then copy it again."
        case .translation, .extraction:
            return "This transcript came from a GTF track that an older version stored as one part, so this sequence includes its introns. Attach the GTF file again to join its exons, remove the old track, then extract it again."
        }
    }

    /// The words for a CDS row. A translation says protein and to copy the translation again, as the ruling gives it. A
    /// copy or an extraction of the nucleotides says sequence, and to copy it or extract it again. Each says to remove the
    /// old track before the last step, since its rows give the same words again, as row ANNOT-IMPORT says "then remove the
    /// old track" (GTF-WORDS-DO-NOT-SAY-REMOVE-OLD-TRACK).
    package static func cdsWords(for route: Route) -> String {
        switch route {
        case .translation:
            return "This CDS is one of several parts in a GTF track that an older version stored separately, so this protein is only part of it. Attach the GTF file again to join the parts, remove the old track, then copy the translation again."
        case .copy:
            return "This CDS is one of several parts in a GTF track that an older version stored separately, so this sequence is only part of it. Attach the GTF file again to join the parts, remove the old track, then copy it again."
        case .extraction:
            return "This CDS is one of several parts in a GTF track that an older version stored separately, so this sequence is only part of it. Attach the GTF file again to join the parts, remove the old track, then extract it again."
        }
    }

    /// The words for a row of a GFF3 track that an older version stored one row a part, each with the feature's shared
    /// `ID` and no blocks, so the track needs its GFF3 imported again (GFF3-SHARED-ID-TRACK-WORDS-BEFORE-USE,
    /// BIO-EXPORT-REOPEN-MULTIPART-17R section 5). The endings follow the GTF words, route by route.
    package static func gff3Words(isCDS: Bool, for route: Route) -> String {
        let protein = isCDS && route == .translation
        let ending = protein ? "copy the translation again" : route == .copy ? "copy it again" : "extract it again"
        return "This \(isCDS ? "CDS" : "transcript") is stored as several parts in a GFF3 track that an older version made, so this \(protein ? "protein" : "sequence") is only part of it. Import the GFF3 again to join the parts, remove the old track, then \(ending)."
    }

    /// The `transcript_id` of a row, or nil when it holds none.
    static func transcriptID(in attributes: [String: String]) -> String? {
        guard let id = attributes["transcript_id"]?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return id
    }

    /// The GFF3 `ID` of a row, or nil when it holds none.
    static func gff3ID(in attributes: [String: String]) -> String? {
        guard let id = attributes["ID"]?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return id
    }

    /// The kind of a misc_feature, misc_RNA or ncRNA piece. It is no stored type, so a GTF row never asks the track for it.
    static let miscKind = "misc"

    /// The type of the rows that make up a feature of `type` in a GTF track, and nil for a type that gets no words. A
    /// misc_feature and an ncRNA get `miscKind`, as does every stored type the app reads as a misc_feature, such as a
    /// misc_RNA (GTF-WORDS-MISC-PARTS-NO-WORD).
    static func partType(of type: AnnotationType) -> String? {
        switch type {
        case .transcript, .mRNA: return "exon"
        case .cds: return "CDS"
        case .misc_feature, .ncRNA: return miscKind
        default: return nil
        }
    }

    /// The words for a piece of a misc_feature, misc_RNA or ncRNA row of a GFF3 track that an older version stored one row a
    /// part, each with the feature's shared `ID` (GTF-WORDS-MISC-PARTS-NO-WORD). A misc feature has no exons and no
    /// protein, so the words say "feature", and a translation takes the extraction ending as a transcript's does.
    package static func miscWords(for route: Route) -> String {
        "This feature is stored as several parts in a GFF3 track that an older version made, so this sequence is only part of it. Import the GFF3 again to join the parts, remove the old track, then \(route == .copy ? "copy it again" : "extract it again")."
    }

    /// The words for a feature, or nil when it gets none.
    ///
    /// - Parameters:
    ///   - type: The type of the selected row.
    ///   - partCount: The number of intervals the row holds. A row of several parts was joined and gets no words.
    ///   - attributes: The row's attributes by key.
    ///   - route: Where the words show, which sets their last words.
    ///   - siblingCount: The number of other rows of the part type with the row's `transcript_id` in its track, not
    ///     counting a row of the same span. It runs only when the row can get the words. A transcript or mRNA row of one
    ///     part with sibling exon rows is what the old import wrote, so its sequence is the span with its introns whether
    ///     or not exons are to be joined.
    package static func words(
        type: AnnotationType,
        partCount: Int,
        attributes: [String: String],
        route: Route,
        siblingCount: @autoclosure () -> Int
    ) -> String? {
        guard partCount == 1, partType(of: type) != nil else { return nil }
        // A row with no `transcript_id` is a GFF3 row, whose siblings are the rows of its type that share its `ID`. A misc
        // row is a GFF3 row whatever it holds, since GTF has no misc type and a RefSeq GFF3 RNA row carries a `transcript_id`.
        let isMisc = partType(of: type) == miscKind
        let isGTF = !isMisc && transcriptID(in: attributes) != nil
        guard isGTF || gff3ID(in: attributes) != nil, siblingCount() >= 1 else { return nil }
        guard isGTF else { return isMisc ? miscWords(for: route) : gff3Words(isCDS: type == .cds, for: route) }
        return type == .cds ? cdsWords(for: route) : transcriptWords(for: route)
    }

    // MARK: - The sibling rows

    /// The databases of the bundle's annotation tracks that a row can come from: the track the row names when it names
    /// one, and every track with a database otherwise. A path that leaves the bundle or names no file is left out.
    package static func databaseURLs(
        inBundleAt bundleURL: URL,
        tracks: [(id: String, databasePath: String?)],
        trackID: String?
    ) -> [URL] {
        let root = bundleURL.standardizedFileURL
        var urls: [URL] = []
        for track in tracks where trackID == nil || track.id == trackID {
            guard let path = track.databasePath else { continue }
            let url = root.appendingPathComponent(path).standardizedFileURL
            guard url.path.hasPrefix(root.path + "/"), FileManager.default.fileExists(atPath: url.path) else { continue }
            urls.append(url)
        }
        return urls
    }

    /// What the sibling rows of `annotation` share: the stored part type, the attribute key and its value, and the
    /// chromosome. Nil when the row has no sibling rows to ask for.
    static func siblingQuery(
        for annotation: SequenceAnnotation,
        attributes: [String: String]
    ) -> (part: String, key: String, id: String, chromosome: String)? {
        guard var part = partType(of: annotation.type), let chromosome = annotation.chromosome else { return nil }
        var key = "transcript_id"
        let isMisc = part == miscKind
        var found = isMisc ? nil : transcriptID(in: attributes)
        if found == nil, let id = gff3ID(in: attributes) {
            // A misc_RNA reads as `.misc_feature` and keeps the type it was stored under, which its other pieces share.
            let stored = isMisc ? attributes[GenBankReader.rawFeatureTypeQualifierKey] : nil
            (part, key, found) = (stored ?? annotation.type.rawValue, "ID", id)
        }
        guard let id = found else { return nil }
        return (part, key, id, chromosome)
    }

    /// The number of sibling rows of `annotation` in the first of `databaseURLs` that holds any.
    static func siblingCount(for annotation: SequenceAnnotation, attributes: [String: String], databaseURLs: [URL]) -> Int {
        guard let query = siblingQuery(for: annotation, attributes: attributes) else { return 0 }
        for url in databaseURLs {
            let count = siblingRowCount(
                in: url, partType: query.part, chromosome: query.chromosome, transcriptID: query.id,
                excludingStart: annotation.start, excludingEnd: annotation.end, key: query.key
            )
            if count > 0 { return count }
        }
        return 0
    }

    /// The one query: how many rows of `partType` on `chromosome` carry `transcriptID`, leaving out the row that has
    /// the span `excludingStart` to `excludingEnd`, which is the selected row or the one exon of a one-exon transcript.
    ///
    /// The database stores a row's attributes as `key=value` pairs joined by `;`, sorted by key, with `%`, `;`, `=`, `&`
    /// and `,` in a value written as `%25`, `%3B`, `%3D`, `%26` and `%2C` (`AnnotationDatabase` build). Matching the whole
    /// pair between two `;` finds `transcript_id` exactly, and not an id that only starts or ends the same or a key that
    /// only ends in `transcript_id`. The database opens read only, and a database that cannot be read counts nothing.
    package static func siblingRowCount(
        in databaseURL: URL,
        partType: String,
        chromosome: String,
        transcriptID: String,
        excludingStart: Int,
        excludingEnd: Int,
        key: String = "transcript_id"
    ) -> Int {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            return 0
        }
        defer { sqlite3_close(db) }
        let sql = """
        SELECT COUNT(*) FROM annotations \
        WHERE lower(type) = lower(?1) AND chromosome = ?2 AND instr(';' || attributes || ';', ?3) > 0 \
        AND NOT ("start" = ?4 AND "end" = ?5)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, partType, -1, transient)
        sqlite3_bind_text(statement, 2, chromosome, -1, transient)
        sqlite3_bind_text(statement, 3, ";\(key)=\(storedForm(transcriptID));", -1, transient)
        sqlite3_bind_int64(statement, 4, Int64(excludingStart))
        sqlite3_bind_int64(statement, 5, Int64(excludingEnd))
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /// A value as the annotation database writes it into a row's attribute text.
    private static func storedForm(_ value: String) -> String {
        value
            .replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: ";", with: "%3B")
            .replacingOccurrences(of: "=", with: "%3D")
            .replacingOccurrences(of: "&", with: "%26")
            .replacingOccurrences(of: ",", with: "%2C")
    }
}

extension GTFPartsNotJoined {
    /// The words for `annotation` as a row of a track of `bundle` on `route`, or nil when it gets none. The viewer's routes
    /// and the Inspector's Compute from Sequence ask the track this one way.
    package static func words(for annotation: SequenceAnnotation, in bundle: LungfishIO.ReferenceBundle, route: Route) -> String? {
        var attributes: [String: String] = [:]
        for (key, qualifier) in annotation.qualifiers {
            if let value = qualifier.values.first { attributes[key] = value }
        }
        let tracks = bundle.manifest.annotations.map { (id: $0.id, databasePath: $0.databasePath) }
        let trackID = annotation.qualifiers[GFF3ExportIdentifiers.trackIDKey]?.values.first
        return words(
            type: annotation.type,
            partCount: annotation.intervals.count,
            attributes: attributes,
            route: route,
            siblingCount: siblingCount(
                for: annotation,
                attributes: attributes,
                databaseURLs: databaseURLs(inBundleAt: bundle.url, tracks: tracks, trackID: trackID)
            )
        )
    }
}

extension GTFPartsNotJoined {
    /// The number of `annotations` whose `words(for:in:route:)` is each sentence (review W3A-10 B1). Asking each record
    /// opens its track database and reads every row of its chromosome, so a whole-genome extraction from an older track
    /// would run for hours. Here each track database opens once, and the rows of each part type are read once and kept
    /// by chromosome and by the `transcript_id` or `ID` pair of their attributes, the pair the one query matches.
    package static func wordsCounts(
        for annotations: [SequenceAnnotation],
        in bundle: LungfishIO.ReferenceBundle,
        route: Route
    ) -> [String: Int] {
        let tracks = bundle.manifest.annotations.map { (id: $0.id, databasePath: $0.databasePath) }
        var urlsByTrack: [String?: [URL]] = [:]
        var openDatabases: [URL: OpaquePointer] = [:]
        var unreadable: Set<URL> = []
        var spansByPart: [String: [[UInt8]: [(start: Int, end: Int)]]] = [:]
        defer { openDatabases.values.forEach { sqlite3_close($0) } }

        func database(at url: URL) -> OpaquePointer? {
            if let db = openDatabases[url] { return db }
            guard !unreadable.contains(url) else { return nil }
            var handle: OpaquePointer?
            guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = handle else {
                sqlite3_close(handle)
                unreadable.insert(url)
                return nil
            }
            openDatabases[url] = db
            return db
        }
        func spans(in url: URL, partType: String) -> [[UInt8]: [(start: Int, end: Int)]] {
            let cacheKey = url.path + "\u{0}" + partType
            if let cached = spansByPart[cacheKey] { return cached }
            let read = readSpans(in: database(at: url), partType: partType)
            spansByPart[cacheKey] = read
            return read
        }

        var counts: [String: Int] = [:]
        for annotation in annotations {
            var attributes: [String: String] = [:]
            for (key, qualifier) in annotation.qualifiers {
                if let value = qualifier.values.first { attributes[key] = value }
            }
            let trackID = annotation.qualifiers[GFF3ExportIdentifiers.trackIDKey]?.values.first
            let urls = urlsByTrack[trackID] ?? databaseURLs(inBundleAt: bundle.url, tracks: tracks, trackID: trackID)
            urlsByTrack[trackID] = urls
            // The count `siblingCount(for:attributes:databaseURLs:)` gives: the rows of the first database that holds any,
            // leaving out each row of the annotation's own span.
            func siblings() -> Int {
                guard let query = siblingQuery(for: annotation, attributes: attributes) else { return 0 }
                let pair = Array(query.chromosome.utf8) + [0] + Array("\(query.key)=\(storedForm(query.id))".utf8)
                for url in urls {
                    let count = (spans(in: url, partType: query.part)[pair] ?? [])
                        .filter { !($0.start == annotation.start && $0.end == annotation.end) }.count
                    if count > 0 { return count }
                }
                return 0
            }
            let sentence = words(
                type: annotation.type, partCount: annotation.intervals.count, attributes: attributes, route: route,
                siblingCount: siblings()
            )
            if let sentence { counts[sentence, default: 0] += 1 }
        }
        return counts
    }

    /// The spans of the rows of `partType` in `db`, by the chromosome's bytes, a 0 byte and the bytes of a `transcript_id`
    /// or `ID` pair of the row's attributes as stored: the text between two `;` that `siblingRowCount` matches. These are
    /// the two keys `siblingQuery` asks by. A database that cannot be read holds none.
    private static func readSpans(in db: OpaquePointer?, partType: String) -> [[UInt8]: [(start: Int, end: Int)]] {
        guard let db else { return [:] }
        var statement: OpaquePointer?
        let sql = "SELECT chromosome, \"start\", \"end\", attributes FROM annotations WHERE lower(type) = lower(?1)"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            sqlite3_finalize(statement)
            return [:]
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, partType, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        let keys = ["transcript_id=", "ID="].map { Array($0.utf8) }
        var spans: [[UInt8]: [(start: Int, end: Int)]] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let chromosome = sqlite3_column_text(statement, 0) else { continue }
            let chromosomeBytes = Array(UnsafeBufferPointer(start: chromosome, count: Int(sqlite3_column_bytes(statement, 0))))
            guard let attributes = sqlite3_column_text(statement, 3) else { continue }
            let attributeBytes = UnsafeBufferPointer(start: attributes, count: Int(sqlite3_column_bytes(statement, 3)))
            let span = (start: Int(sqlite3_column_int64(statement, 1)), end: Int(sqlite3_column_int64(statement, 2)))
            let pairs = attributeBytes.split(separator: UInt8(ascii: ";")).map(Array.init)
                .filter { pair in keys.contains { pair.starts(with: $0) } }
            // A row counts once for a pair, as the query's COUNT(*) does, even when its attributes hold the pair twice.
            for pair in Set(pairs) {
                spans[chromosomeBytes + [0] + pair, default: []].append(span)
            }
        }
        return spans
    }
}

extension GTFPartsNotJoined {
    /// The distinct sentences a selection earns, at most one for exons, one for CDS lines and one for misc features (the
    /// three kinds of `partType(of:)`). `wordsFor` runs the track
    /// query for the annotation at an index, and a part type whose sentence is found is not asked again.
    package static func sentences(forTypes types: [AnnotationType], wordsFor: (Int) -> String?) -> [String] {
        var shown: [String] = []
        var done: Set<String> = []
        for (index, type) in types.enumerated() {
            guard let part = partType(of: type), !done.contains(part), let words = wordsFor(index) else { continue }
            done.insert(part)
            shown.append(words)
            if done.count == 3 { break }
        }
        return shown
    }
}
