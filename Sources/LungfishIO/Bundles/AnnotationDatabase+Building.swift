// AnnotationDatabase+Building.swift - SQLite-backed annotation metadata database
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import LungfishCore
import SQLite3
import os.log

extension AnnotationDatabase {

    private static func withNewSQLiteDatabase<T>(at outputURL: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        var db: OpaquePointer?
        let rc = sqlite3_open(outputURL.path, &db)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            sqlite3_close(db)
            throw AnnotationDatabaseError.createFailed(msg)
        }
        defer { sqlite3_close(db) }
        return try body(db)
    }

    private static func sqliteMessage(db: OpaquePointer, errorMessage: UnsafeMutablePointer<CChar>?) -> String {
        if let errorMessage {
            defer { sqlite3_free(errorMessage) }
            return String(cString: errorMessage)
        }
        return String(cString: sqlite3_errmsg(db))
    }

    private static func executeSQLite(_ db: OpaquePointer, _ sql: String, context: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        guard rc == SQLITE_OK else {
            let msg = sqliteMessage(db: db, errorMessage: errMsg)
            throw AnnotationDatabaseError.createFailed("\(context): \(msg)")
        }
    }

    private static func executeSQLiteStep(_ db: OpaquePointer, statement: OpaquePointer?, context: String) throws {
        let rc = sqlite3_step(statement)
        guard rc == SQLITE_DONE else {
            throw AnnotationDatabaseError.createFailed("\(context): \(String(cString: sqlite3_errmsg(db)))")
        }
    }

    private static func rollbackSQLiteTransaction(_ db: OpaquePointer) {
        sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
    }

    private static func createSchema(in db: OpaquePointer, buildPlan: AnnotationDatabaseBuildPlan) throws {
        try executeSQLite(db, buildPlan.schemaSQL, context: "create annotation schema")
        try executeSQLite(db, buildPlan.metadataSQL, context: "write annotation schema metadata")
    }

    private static func createIndexes(in db: OpaquePointer, buildPlan: AnnotationDatabaseBuildPlan) throws {
        for sql in buildPlan.indexSQLStatements {
            try executeSQLite(db, sql, context: "create annotation index")
        }
    }

    private static func publishBuiltAnnotationDatabase(stagingURL: URL, to outputURL: URL) throws {
        do {
            try SQLiteDatabasePublication.publish(stagingURL: stagingURL, to: outputURL)
        } catch {
            throw AnnotationDatabaseError.createFailed("publish annotation database: \(error.localizedDescription)")
        }
    }

    // MARK: - Static Creation (for bundle building)

    @discardableResult
    static func createFromBED(
        bedURL: URL,
        outputURL: URL,
        buildPlan: AnnotationDatabaseBuildPlan
    ) throws -> Int {
        let stagingURL = SQLiteDatabasePublication.stagingURL(for: outputURL)
        defer { SQLiteDatabasePublication.removeDatabase(at: stagingURL) }

        let insertCount: Int
        do {
            insertCount = try withNewSQLiteDatabase(at: stagingURL) { db in
                try createSchema(in: db, buildPlan: buildPlan)

                // Begin transaction for bulk insert
                try executeSQLite(db, "BEGIN TRANSACTION", context: "begin annotation import transaction")
                var transactionOpen = true

                do {
                    let insertSQL = "INSERT INTO annotations (name, type, chromosome, start, end, strand, attributes, block_count, block_sizes, block_starts, gene_name) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
                    var insertStmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, insertSQL, -1, &insertStmt, nil) == SQLITE_OK else {
                        throw AnnotationDatabaseError.createFailed("Failed to prepare INSERT statement: \(String(cString: sqlite3_errmsg(db)))")
                    }
                    defer { sqlite3_finalize(insertStmt) }

                    let content = try String(contentsOf: bedURL, encoding: .utf8)
                    var insertCount = 0
                    // Every line is checked, so one refusal names the first bad line and counts the rest, and nothing is
                    // inserted after the first (ANNOTATION-BED-REFUSAL-FIRST-LINE-ONLY).
                    var firstFault: String?
                    var moreFaults = 0

                    // A line ends at "\n", at "\r\n" (one Character in Swift, which "\n" does not match) or at a lone "\r" (Excel
                    // for Mac's text save), so every line is kept and each refusal names its own (ANNOTATION-BED-CRLF-ONE-LINE).
                    let lines = content.split(omittingEmptySubsequences: false, whereSeparator: {
                        $0 == "\n" || $0 == "\r\n" || $0 == "\r"
                    })
                    for (index, line) in lines.enumerated() {
                        guard !line.hasPrefix("#") else { continue }
                        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                        guard fields.count >= 4 else { continue }

                        let chrom = String(fields[0])
                        let start = Int(fields[1]) ?? 0
                        let end = Int(fields[2]) ?? 0
                        let strand = fields.count > 5 ? String(fields[5]) : "."

                        // Extract BED12 block data (columns 9-11, 0-indexed)
                        let blockCount: Int? = fields.count > 9 ? Int(fields[9]) : nil
                        let blockSizes: String? = fields.count > 10 ? String(fields[10]) : nil
                        let blockStarts: String? = fields.count > 11 ? String(fields[11]) : nil

                        // Extract type from column 12 (0-indexed) if present, otherwise infer
                        let type: String
                        if fields.count > 12 {
                            type = String(fields[12])
                        } else {
                            type = "gene"
                        }

                        let rawName = String(fields[3])
                        let name: String
                        if rawName.isEmpty {
                            name = "\(type):\(chrom):\(start)-\(end)"
                        } else {
                            name = rawName
                        }

                        // Extract GFF3 attributes from column 13 if present
                        let attributes: String?
                        if fields.count > 13 {
                            let attr = String(fields[13])
                            attributes = attr.isEmpty ? nil : attr
                        } else {
                            attributes = nil
                        }

                        // Extract gene_name from attributes
                        let geneName: String?
                        if let attributes {
                            let parsed = parseAttributes(attributes)
                            geneName = parsed["gene"]
                        } else {
                            geneName = nil
                        }

                        // A start below 0, an end before the start, or a block (read as `toAnnotation()` reads it) that
                        // starts below 0, has a size below 0 or runs past the end stops every reader at `AnnotationInterval`,
                        // so the line is refused by name and nothing is stored (ANNOTATION-RECORD-NEGATIVE-SPAN-TRAP).
                        var fault: String? = start < 0 ? "starts below 0" : end < start ? "ends before it starts" : nil
                        if fault == nil, let blockCount, blockCount > 1, let blockSizes, let blockStarts {
                            let sizes = blockSizes.split(separator: ",").compactMap { Int($0) }
                            let offsets = blockStarts.split(separator: ",").compactMap { Int($0) }
                            if sizes.count >= blockCount, offsets.count >= blockCount, let bad = (0..<blockCount).first(where: {
                                offsets[$0] < -start || sizes[$0] < 0 || sizes[$0] > end - start - offsets[$0]  // no overflow
                            }) {
                                fault = offsets[bad] < -start ? "has block \(bad + 1) starting below 0"
                                    : sizes[bad] < 0 ? "has block \(bad + 1) with a size below 0" : "has block \(bad + 1) running past its end"
                            }
                        }
                        if let fault, firstFault == nil {
                            firstFault = "Feature \"\(name)\" on \(chrom) (line \(index + 1) of \(bedURL.lastPathComponent)) \(fault)"
                        } else if fault != nil {
                            moreFaults += 1
                        }
                        guard firstFault == nil else { continue }

                        sqlite3_reset(insertStmt)
                        sqlite3_bind_text(insertStmt, 1, (name as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        sqlite3_bind_text(insertStmt, 2, (type as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        sqlite3_bind_text(insertStmt, 3, (chrom as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        sqlite3_bind_int64(insertStmt, 4, Int64(start))
                        sqlite3_bind_int64(insertStmt, 5, Int64(end))
                        sqlite3_bind_text(insertStmt, 6, (strand as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        if let attributes {
                            sqlite3_bind_text(insertStmt, 7, (attributes as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 7)
                        }
                        if let blockCount {
                            sqlite3_bind_int64(insertStmt, 8, Int64(blockCount))
                        } else {
                            sqlite3_bind_null(insertStmt, 8)
                        }
                        if let blockSizes {
                            sqlite3_bind_text(insertStmt, 9, (blockSizes as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 9)
                        }
                        if let blockStarts {
                            sqlite3_bind_text(insertStmt, 10, (blockStarts as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 10)
                        }
                        if let geneName {
                            sqlite3_bind_text(insertStmt, 11, (geneName as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 11)
                        }

                        try executeSQLiteStep(db, statement: insertStmt, context: "insert annotation \(name)")
                        insertCount += 1
                    }
                    if let firstFault {
                        let more = moreFaults == 0 ? "" : ", and \(moreFaults) more \(moreFaults == 1 ? "line has" : "lines have") a bad start, end or block"
                        throw AnnotationDatabaseError.createFailed(firstFault + more + ", so nothing was stored. "
                            + (moreFaults == 0 ? "Fix the line" : "Fix the \(moreFaults + 1) lines") + " and try again.")
                    }

                    try createIndexes(in: db, buildPlan: buildPlan)

                    try executeSQLite(db, "COMMIT", context: "commit annotation import transaction")
                    transactionOpen = false

                    return insertCount
                } catch {
                    if transactionOpen {
                        rollbackSQLiteTransaction(db)
                    }
                    throw error
                }
            }
        }
        try publishBuiltAnnotationDatabase(stagingURL: stagingURL, to: outputURL)
        dbLogger.info("Created annotation database with \(insertCount) records at \(outputURL.lastPathComponent)")
        return insertCount
    }

    // MARK: - Static Creation from GFF3

    /// Creates a new annotation database directly from a GFF3 file.
    ///
    /// This bypasses the intermediate BED format entirely, parsing GFF3 features
    /// and inserting them into SQLite with parent-child aggregation for transcript
    /// block data. Transcript-level features (mRNA, transcript, etc.) collect exon
    /// children into BED12-style blocks; CDS children define thickStart/thickEnd.
    ///
    /// - Parameters:
    ///   - gffURL: URL to the GFF3 file (must be decompressed)
    ///   - outputURL: URL for the SQLite database to create
    ///   - chromosomeSizes: Optional chromosome size map for coordinate clipping
    /// - Returns: Number of records inserted
    @discardableResult
    public static func createFromGFF3(
        gffURL: URL,
        outputURL: URL,
        chromosomeSizes: [(String, Int64)]? = nil
    ) async throws -> Int {
        try await createFromGFF3(
            gffURL: gffURL,
            outputURL: outputURL,
            chromosomeSizes: chromosomeSizes,
            buildPlan: .default
        )
    }

    @discardableResult
    static func createFromGFF3(
        gffURL: URL,
        outputURL: URL,
        chromosomeSizes: [(String, Int64)]? = nil,
        buildPlan: AnnotationDatabaseBuildPlan,
        repeatedLinesSkipped: (Int) -> Void = { _ in },
        importWarnings: ([String]) -> Void = { _ in },
        isCircularSequence: (String) -> Bool = { _ in false },
        endsPastSequence: ([EndPastSequence]) -> Void = { _ in }
    ) async throws -> Int {
        // A sequence's topology is asked for only when a feature runs past its end, and once (R-BIO item 3).
        var circularBySeqid: [String: Bool] = [:]
        func isCircular(_ seqid: String) -> Bool {
            if circularBySeqid[seqid] == nil { circularBySeqid[seqid] = isCircularSequence(seqid) }
            return circularBySeqid[seqid] ?? false
        }
        var endsPast: [EndPastSequence] = []

        // Transcript-level types whose children get aggregated into blocks
        let transcriptTypes: Set<String> = [
            "mRNA", "transcript", "lnc_RNA", "Lnc_RNA", "rRNA", "tRNA", "snRNA", "snoRNA",
            "miRNA", "ncRNA", "primary_transcript", "V_gene_segment",
            "D_gene_segment", "J_gene_segment", "C_gene_segment",
        ]
        let exonTypes: Set<String> = ["exon"]
        let cdsTypes: Set<String> = ["CDS"]

        // ── Pass 1: Read all features and build parent-child index ──
        struct ParsedFeature {
            let seqid: String
            let featureType: String
            let start: Int        // 1-based
            let end: Int          // 1-based inclusive
            let strand: String
            let id: String?
            let parentID: String?
            /// The sequence and `transcript_id` that join a line to its transcript when it has no ID or Parent. A GTF line has
            /// them, and so does a GFF3 line that carries a `transcript_id`, as NCBI and GENCODE GFF3 exons do.
            let transcriptKey: String?
            let name: String
            let attributes: [String: String]
        }

        var allFeatures: [ParsedFeature] = []
        var childrenByParent: [String: [Int]] = [:]
        var childrenByTranscript: [String: [Int]] = [:]
        var seenLines = Set<SHA256.Digest>()
        var repeatedLines = 0
        var transcriptsWithExonsElsewhere: [String] = []  // the transcripts that set aside a child (keepsPart)
        func keepsAsPart(_ child: ParsedFeature, of transcript: ParsedFeature) -> Bool {
            keepsPart(seqid: child.seqid, strand: child.strand, of: transcript.seqid, transcript.strand, named: transcript.id
                ?? transcript.attributes["transcript_id"] ?? transcript.name, noting: &transcriptsWithExonsElsewhere)
        }

        for try await line in gffURL.lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                if trimmed.hasPrefix("##FASTA") { break }
                continue
            }

            let fields = trimmed.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 9 else { continue }

            guard let start = Int(fields[3]), let end = Int(fields[4]) else { continue }
            // An exact repeat of a line stores nothing new (BIO-GFF3-IMPORT-DEDUP-17), so it is counted and skipped.
            guard seenLines.insert(SHA256.hash(data: Data(trimmed.utf8))).inserted else { repeatedLines += 1; continue }

            let strand: String
            switch fields[6] {
            case "+": strand = "+"
            case "-": strand = "-"
            default: strand = "."
            }

            var attrs = parseGFF3Attributes(fields[8])
            if attrs["ID"] == "." || attrs["ID"] == "" { attrs["ID"] = nil }  // a placeholder is no ID (PR-10 row 5)
            if fields[2] == "CDS", ["0", "1", "2"].contains(fields[7]) {
                attrs["lungfish_gff_phase"] = fields[7]
            }
            let name = displayName(from: attrs, fallback: fields[2])

            // A GTF line has no ID or Parent. Its `transcript_id` joins an exon or CDS line that has no Parent and a
            // transcript line that has no ID, on one sequence (BIO-GTF-SPLICE-17).
            var transcriptKey: String?
            if let transcriptID = attrs["transcript_id"], !transcriptID.isEmpty {
                let isChild = exonTypes.contains(fields[2]) || cdsTypes.contains(fields[2])
                let joins = isChild
                    ? attrs["Parent"] == nil
                    : (transcriptTypes.contains(fields[2]) && attrs["ID"] == nil)
                if joins {
                    transcriptKey = "\(fields[0])\u{1F}\(transcriptID)"
                }
            }

            let feature = ParsedFeature(
                seqid: fields[0],
                featureType: fields[2],
                start: start,
                end: end,
                strand: strand,
                id: attrs["ID"],
                parentID: attrs["Parent"],
                transcriptKey: transcriptKey,
                name: name,
                attributes: attrs
            )

            let index = allFeatures.count
            allFeatures.append(feature)

            if let parentStr = attrs["Parent"] {
                // GFF3 Parent can be comma-separated (e.g., "mRNA1,mRNA2" for shared exons)
                for parentID in parentStr.split(separator: ",").map(String.init) {
                    childrenByParent[parentID, default: []].append(index)
                }
                // A transcript with no ID is named by no Parent, so an exon or CDS line that carries its transcript_id is its
                // child whatever its Parent names, as one with no Parent is (a GFF3 that parents its exons on the gene).
                if exonTypes.contains(fields[2]) || cdsTypes.contains(fields[2]), let transcriptID = attrs["transcript_id"], !transcriptID.isEmpty {
                    childrenByTranscript["\(fields[0])\u{1F}\(transcriptID)", default: []].append(index)
                }
            } else if let transcriptKey, exonTypes.contains(fields[2]) || cdsTypes.contains(fields[2]) {
                childrenByTranscript[transcriptKey, default: []].append(index)
            }
        }

        dbLogger.info("createFromGFF3: Parsed \(allFeatures.count) features from \(gffURL.lastPathComponent)")

        // The sizes are checked once the lines are read, so a repeated name refuses only a file with a feature on it.
        let chromSizeMap = try chromosomeSizes.map {
            try AnnotationDatabase.uniqueChromosomeSizeMap($0, seqids: Set(allFeatures.map(\.seqid)))
        }
        // The output's folder is made only once that check has passed (REPEATED-NAME-REFUSAL-WORDS e).
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let stagingURL = SQLiteDatabasePublication.stagingURL(for: outputURL)
        defer { SQLiteDatabasePublication.removeDatabase(at: stagingURL) }

        let insertCount: Int
        do {
            insertCount = try withNewSQLiteDatabase(at: stagingURL) { db in
                try createSchema(in: db, buildPlan: buildPlan)

                // Group features by GFF3 ID, type, seqid and strand for same-ID merging (a spliced mRNA, a CDS with several intervals)
                var featuresByID: [String: [Int]] = [:]
                for (index, feature) in allFeatures.enumerated() {
                    if let id = feature.id {
                        featuresByID[[id, feature.featureType, feature.seqid, feature.strand].joined(separator: "\u{1F}"), default: []].append(index)
                    }
                }

                // GTF CDS lines have no ID. Those of one transcript on one strand are the intervals of one CDS.
                var cdsByTranscript: [String: [Int]] = [:]
                for (index, feature) in allFeatures.enumerated() where feature.featureType == "CDS" && feature.id == nil {
                    if let transcriptKey = feature.transcriptKey {
                        cdsByTranscript["\(transcriptKey)\u{1F}\(feature.strand)", default: []].append(index)
                    }
                }

                // ── Pass 2: Build database records with parent-child aggregation ──
                try executeSQLite(db, "BEGIN TRANSACTION", context: "begin annotation import transaction")
                var transactionOpen = true

                do {
                    let insertSQL = "INSERT INTO annotations (name, type, chromosome, start, end, strand, attributes, block_count, block_sizes, block_starts, gene_name) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
                    var insertStmt: OpaquePointer?
                    guard sqlite3_prepare_v2(db, insertSQL, -1, &insertStmt, nil) == SQLITE_OK else {
                        throw AnnotationDatabaseError.createFailed("Failed to prepare INSERT statement: \(String(cString: sqlite3_errmsg(db)))")
                    }
                    defer { sqlite3_finalize(insertStmt) }

                    var insertCount = 0
                    var seenRows = Set<SHA256.Digest>()
                    var processedIDs = Set<String>()

                    /// The key a row is kept once under: every field it stores, the strand and the attribute string
                    /// (which holds ID and Parent) included, so that only lines that agree on all of them collapse
                    /// (BIO-GFF3-IMPORT-DEDUP-17). A digest, so that a whole-genome file does not hold each attribute
                    /// string a second time.
                    func rowKey(
                        name: String, type: String, seqid: String, start: Int, end: Int, strand: String,
                        attrString: String?, blockSizes: String?, blockStarts: String?
                    ) -> SHA256.Digest {
                        let fields = [name, type, seqid, String(start), String(end), strand, attrString ?? "", blockSizes ?? "", blockStarts ?? ""]
                        return SHA256.hash(data: Data(fields.joined(separator: "\u{1F}").utf8))
                    }

                    /// The lines that are parts of one feature with `feature`, with the key that names the group, or nil for a
                    /// line that stands alone. GFF3 lines of one feature, of any type, share an ID and agree on type, seqid
                    /// and strand (EXPORT-REOPEN-MULTIPART). GTF lines have no ID, so the CDS lines of one transcript on one
                    /// strand are the group (BIO-GTF-SPLICE-17).
                    func multiPartGroup(of feature: ParsedFeature) -> (key: String, siblings: [Int])? {
                        if let featureID = feature.id {
                            let key = [featureID, feature.featureType, feature.seqid, feature.strand].joined(separator: "\u{1F}")
                            guard let siblings = featuresByID[key], siblings.count > 1 else { return nil }
                            return ("id\u{1F}\(key)", siblings)
                        }
                        guard feature.featureType == "CDS", let transcriptKey = feature.transcriptKey,
                              let siblings = cdsByTranscript["\(transcriptKey)\u{1F}\(feature.strand)"],
                              siblings.count > 1 else { return nil }
                        return ("transcript\u{1F}\(transcriptKey)\u{1F}\(feature.strand)", siblings)
                    }

                    /// GFF3 type validation here is intentionally syntactic, not ontology-enforcing.
                    /// Column 3 should be a Sequence Ontology term, but scientific review files
                    /// often carry workflow-specific feature types that are still useful tracks.
                    func isImportableFeatureType(_ type: String) -> Bool {
                        let trimmed = type.trimmingCharacters(in: .whitespacesAndNewlines)
                        return !trimmed.isEmpty && trimmed != "."
                    }

                    /// Helper: serialize GFF3 attributes (excluding ID and Parent) with percent-encoding.
                    func serializeAttributes(_ attrs: [String: String]) -> String? {
                        var attrPairs: [String] = []
                        for (key, value) in attrs.sorted(by: { $0.key < $1.key }) {
                            let encoded = value
                                .replacingOccurrences(of: "%", with: "%25")
                                .replacingOccurrences(of: ";", with: "%3B")
                                .replacingOccurrences(of: "=", with: "%3D")
                                .replacingOccurrences(of: "&", with: "%26")
                                .replacingOccurrences(of: ",", with: "%2C")
                            attrPairs.append("\(key)=\(encoded)")
                        }
                        return attrPairs.isEmpty ? nil : attrPairs.joined(separator: ";")
                    }

                    /// Helper: bind all 11 columns and execute the INSERT.
                    func insertRecord(
                        name: String, type: String, seqid: String,
                        chromStart: Int, chromEnd: Int, strand: String,
                        attrString: String?, blockCount: Int?,
                        blockSizesStr: String?, blockStartsStr: String?,
                        geneName: String?
                    ) throws {
                        sqlite3_reset(insertStmt)
                        sqlite3_bind_text(insertStmt, 1, (name as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        sqlite3_bind_text(insertStmt, 2, (type as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        sqlite3_bind_text(insertStmt, 3, (seqid as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        sqlite3_bind_int64(insertStmt, 4, Int64(chromStart))
                        sqlite3_bind_int64(insertStmt, 5, Int64(chromEnd))
                        sqlite3_bind_text(insertStmt, 6, (strand as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        if let attrString {
                            sqlite3_bind_text(insertStmt, 7, (attrString as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 7)
                        }
                        if let blockCount {
                            sqlite3_bind_int64(insertStmt, 8, Int64(blockCount))
                        } else {
                            sqlite3_bind_null(insertStmt, 8)
                        }
                        if let blockSizesStr {
                            sqlite3_bind_text(insertStmt, 9, (blockSizesStr as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 9)
                        }
                        if let blockStartsStr {
                            sqlite3_bind_text(insertStmt, 10, (blockStartsStr as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 10)
                        }
                        if let geneName {
                            sqlite3_bind_text(insertStmt, 11, (geneName as NSString).utf8String, -1, annotationDatabaseSQLiteTransient)
                        } else {
                            sqlite3_bind_null(insertStmt, 11)
                        }

                        try executeSQLiteStep(db, statement: insertStmt, context: "insert annotation \(name)")
                        insertCount += 1
                    }

                    for feature in allFeatures {
                        guard isImportableFeatureType(feature.featureType) else { continue }

                        let geneName = geneName(from: feature.attributes)

                        // ── Same-ID merging: lines of one feature (one GFF3 ID, type, seqid and strand), or the CDS lines of a GTF transcript and strand, are the intervals of one row ──
                        if let group = multiPartGroup(of: feature) {
                            // Already merged this group? Skip.
                            guard processedIDs.insert(group.key).inserted else { continue }
                            // Merge all the group's features into a single BED12 entry
                            let siblingFeatures = group.siblings.map { allFeatures[$0] }
                            // Compute merged span (0-based)
                            let allStarts = siblingFeatures.map { $0.start - 1 }
                            let allEnds = siblingFeatures.map { $0.end }
                            var mergedStart = allStarts.min()!
                            var mergedEnd = allEnds.max()!
                            // Build BED12 blocks from sorted intervals. A line that repeats an interval gives one block. A transcript
                            // whose exons name its ID as their Parent has its blocks from them, as on one line, whatever its own
                            // lines cover (GFF3-MRNA-SPLIT-ID-NO-BLOCKS). One with fewer than two distinct exons keeps its lines as
                            // its blocks, so an exon list that does not cover its parts cannot take its blocks away.
                            let exonChildren = transcriptTypes.contains(feature.featureType) ? (feature.id.flatMap { childrenByParent[$0] } ?? []) : []
                            let exonIntervals: [(start: Int, end: Int)] = exonChildren.map { allFeatures[$0] }
                                .filter { exonTypes.contains($0.featureType) && keepsAsPart($0, of: feature) }.map { (start: $0.start - 1, end: $0.end) }
                            let exonsGiveBlocks = Set(exonIntervals.map { "\($0.start)-\($0.end)" }).count > 1
                            let sortedIntervals = (exonsGiveBlocks ? exonIntervals : zip(allStarts, allEnds).map { (start: $0, end: $1) })
                                .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
                                .reduce(into: [(start: Int, end: Int)]()) { kept, next in
                                    if kept.last?.start != next.start || kept.last?.end != next.end { kept.append(next) }
                                }
                            // Clip to chromosome boundaries. On a circular sequence the parts past its end go on across the
                            // origin instead (R-BIO item 3), and on any other a cut end is named in the bundle's warnings.
                            var acrossOrigin: [(start: Int, end: Int)]?
                            if let chromSize = chromSizeMap?[feature.seqid] {
                                (mergedStart, mergedEnd, acrossOrigin) = placed(
                                    span: (mergedStart, mergedEnd), parts: sortedIntervals, length: Int(chromSize),
                                    circular: { isCircular(feature.seqid) },
                                    feature: (feature.name, feature.featureType, feature.seqid), endsPast: &endsPast
                                )
                            }

                            var clippedBlocks: [(size: Int, start: Int)] = []
                            for interval in acrossOrigin.map(ascendingParts) ?? sortedIntervals {
                                let clippedStart = max(interval.start, mergedStart)
                                let clippedEnd = min(interval.end, mergedEnd)
                                if clippedEnd > clippedStart {
                                    clippedBlocks.append((
                                        size: clippedEnd - clippedStart,
                                        start: clippedStart - mergedStart
                                    ))
                                }
                            }

                            let blockCount: Int?
                            let blockSizesStr: String?
                            let blockStartsStr: String?
                            if clippedBlocks.count > 1 {
                                blockCount = clippedBlocks.count
                                blockSizesStr = clippedBlocks.map { "\($0.size)" }.joined(separator: ",")
                                blockStartsStr = clippedBlocks.map { "\($0.start)" }.joined(separator: ",")
                            } else {
                                blockCount = nil
                                blockSizesStr = nil
                                blockStartsStr = nil
                            }

                            // Keep what the lines agree on (`mergedPartAttributes`), and, for a CDS, add the phase of the row's first stored
                            // base in transcription order: the 5'-most line's phase less the bases the clip cut from
                            // the 5' end, which only a reverse CDS loses (BIO ruling on lane 13.65 R1 and R2).
                            var mergedAttributes = mergedPartAttributes(siblingFeatures.map(\.attributes))
                            // Each partial range from the line of the coordinate it names (`mergedRangeAttributes`).
                            mergedAttributes.merge(mergedRangeAttributes(siblingFeatures.map { ($0.start, $0.end, $0.attributes) })) { $1 }
                            var fivePrime = siblingFeatures[0]
                            for sibling in siblingFeatures.dropFirst()
                            where feature.strand == "-" ? sibling.end > fivePrime.end : sibling.start < fivePrime.start {
                                fivePrime = sibling
                            }
                            let lost = feature.strand != "-" || acrossOrigin != nil ? 0 : sortedIntervals.reduce(0) { total, interval in
                                total + (interval.end - interval.start)
                                    - max(0, min(interval.end, mergedEnd) - max(interval.start, mergedStart))
                            }
                            if feature.featureType == "CDS", let phase = cdsPhase(fivePrime.attributes, losing: lost) {
                                mergedAttributes[GFF3ExportIdentifiers.cdsPhaseKey] = String(phase)
                            }
                            // Parts across the origin keep their order as the row's location text, so a reload reads them
                            // 5' to 3' and puts the 5' phase on the 5' part (GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART).
                            if clippedBlocks.count > 1, let parts = acrossOrigin,
                               let location = acrossOriginLocation(parts, strand: feature.strand) {
                                mergedAttributes[GenBankReader.rawLocationQualifierKey] = location
                            }
                            let attrString = serializeAttributes(mergedAttributes)

                            // Deduplicate (using merged coordinates)
                            let key = rowKey(
                                name: feature.name, type: feature.featureType, seqid: feature.seqid,
                                start: mergedStart, end: mergedEnd, strand: feature.strand, attrString: attrString,
                                blockSizes: blockSizesStr, blockStarts: blockStartsStr
                            )
                            guard seenRows.insert(key).inserted else { continue }

                            try insertRecord(
                                name: feature.name, type: feature.featureType, seqid: feature.seqid,
                                chromStart: mergedStart, chromEnd: mergedEnd, strand: feature.strand,
                                attrString: attrString, blockCount: blockCount,
                                blockSizesStr: blockSizesStr, blockStartsStr: blockStartsStr,
                                geneName: geneName
                            )
                            continue
                        }

                        // ── Transcript-level features: aggregate child exons into blocks ──
                        var chromStart = feature.start - 1
                        var chromEnd = feature.end
                        // On a circular sequence a line past its end goes on across the origin as two parts (R-BIO item 3),
                        // and on any other its cut end is named in the bundle's warnings.
                        var acrossOrigin: (parts: [(start: Int, end: Int)], length: Int)?
                        if let chromSize = chromSizeMap?[feature.seqid] {
                            let placement = placed(
                                span: (chromStart, chromEnd), parts: [(chromStart, chromEnd)], length: Int(chromSize),
                                circular: { isCircular(feature.seqid) },
                                feature: (feature.name, feature.featureType, feature.seqid), endsPast: &endsPast
                            )
                            (chromStart, chromEnd) = (placement.start, placement.end)
                            acrossOrigin = placement.acrossOrigin.map { ($0, Int(chromSize)) }
                        }

                        // A reverse CDS line that the clip cut at its 5' end keeps the phase of its first stored base
                        // (BIO ruling on lane 13.65 R2). A line the clip left whole, or moved across the origin, reads its
                        // own column 8.
                        var lineAttributes = feature.attributes
                        let lineLost = feature.strand == "-" && acrossOrigin == nil
                            ? (feature.end - feature.start + 1) - (chromEnd - chromStart) : 0
                        if lineLost > 0, let phase = cdsPhase(feature.attributes, losing: lineLost) {
                            lineAttributes[GFF3ExportIdentifiers.cdsPhaseKey] = String(phase)
                        }
                        // A CDS line moved across the origin is stored as two parts, and a row of more than one part reads its
                        // 5' phase from the CDS phase key alone, so the line's own column 8 goes there too. Before, the phase
                        // was dropped and the CDS read in frame 0 (GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART).
                        if acrossOrigin != nil, feature.featureType == "CDS", let phase = cdsPhase(feature.attributes, losing: 0) {
                            lineAttributes[GFF3ExportIdentifiers.cdsPhaseKey] = String(phase)
                        }
                        // The parts in plus-strand order whose blocks the row stores, when they cross the origin.
                        var orderedParts: [(start: Int, end: Int)]?

                        var blockCount: Int? = nil
                        var blockSizesStr: String? = nil
                        var blockStartsStr: String? = nil

                        if transcriptTypes.contains(feature.featureType),
                           let childIndices = feature.id.flatMap({ childrenByParent[$0] })
                               ?? feature.transcriptKey.flatMap({ childrenByTranscript[$0] }) {

                            var exonIntervals: [(start: Int, end: Int)] = []
                            var cdsIntervals: [(start: Int, end: Int)] = []

                            for childIdx in childIndices {
                                let child = allFeatures[childIdx]
                                if exonTypes.contains(child.featureType), keepsAsPart(child, of: feature) {
                                    exonIntervals.append((start: child.start - 1, end: child.end))
                                } else if cdsTypes.contains(child.featureType), keepsAsPart(child, of: feature) {
                                    cdsIntervals.append((start: child.start - 1, end: child.end))
                                }
                            }

                            let blockIntervals = exonIntervals.isEmpty ? cdsIntervals : exonIntervals

                            if blockIntervals.count > 1 {
                                let sortedIntervals = blockIntervals.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
                                    .reduce(into: [(start: Int, end: Int)]()) { kept, next in  // a repeated line is one block
                                        if kept.last?.start != next.start || kept.last?.end != next.end { kept.append(next) }
                                    }

                                // A transcript across the origin moves its children's parts past the end with it, each cut
                                // first to the transcript's own line as the clip cuts them, in plus-strand order, so an intron
                                // across the origin keeps its exons apart (GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS).
                                let movedParts = acrossOrigin.map { wrap in
                                    orderedPartsAcrossOrigin(sortedIntervals.compactMap { exon in
                                        let start = max(exon.start, feature.start - 1), end = min(exon.end, feature.end)
                                        return end > start ? (start: start, end: end) : nil
                                    }, length: wrap.length) ?? []
                                }
                                let blockParts = movedParts.map(ascendingParts) ?? sortedIntervals

                                var clippedBlocks: [(size: Int, start: Int)] = []
                                for exon in blockParts {
                                    let clippedStart = max(exon.start, chromStart)
                                    let clippedEnd = min(exon.end, chromEnd)
                                    if clippedEnd > clippedStart {
                                        clippedBlocks.append((size: clippedEnd - clippedStart, start: clippedStart - chromStart))
                                    }
                                }

                                if clippedBlocks.count > 1 {
                                    blockCount = clippedBlocks.count
                                    blockSizesStr = clippedBlocks.map { "\($0.size)" }.joined(separator: ",")
                                    blockStartsStr = clippedBlocks.map { "\($0.start)" }.joined(separator: ",")
                                    orderedParts = movedParts
                                }
                            }
                        }
                        // A line across the origin with no blocks from its children keeps its own two parts as blocks.
                        if blockCount == nil, let parts = acrossOrigin?.parts, parts.count > 1 {
                            let ascending = ascendingParts(parts)
                            blockCount = parts.count
                            blockSizesStr = ascending.map { "\($0.end - $0.start)" }.joined(separator: ",")
                            blockStartsStr = ascending.map { "\($0.start - chromStart)" }.joined(separator: ",")
                            orderedParts = parts
                        }
                        // Parts across the origin keep their order as the row's location text, which the reload reads.
                        if let parts = orderedParts, let location = acrossOriginLocation(parts, strand: feature.strand) {
                            lineAttributes[GenBankReader.rawLocationQualifierKey] = location
                        }
                        let attrString = serializeAttributes(lineAttributes)

                        // Deduplicate
                        let key = rowKey(
                            name: feature.name, type: feature.featureType, seqid: feature.seqid,
                            start: chromStart, end: chromEnd, strand: feature.strand, attrString: attrString,
                            blockSizes: blockSizesStr, blockStarts: blockStartsStr
                        )
                        guard seenRows.insert(key).inserted else { continue }

                        try insertRecord(
                            name: feature.name, type: feature.featureType, seqid: feature.seqid,
                            chromStart: chromStart, chromEnd: chromEnd, strand: feature.strand,
                            attrString: attrString, blockCount: blockCount,
                            blockSizesStr: blockSizesStr, blockStartsStr: blockStartsStr,
                            geneName: geneName
                        )
                    }

                    try createIndexes(in: db, buildPlan: buildPlan)
                    try executeSQLite(db, "COMMIT", context: "commit annotation import transaction")
                    transactionOpen = false

                    return insertCount
                } catch {
                    if transactionOpen {
                        rollbackSQLiteTransaction(db)
                    }
                    throw error
                }
            }
        }
        try publishBuiltAnnotationDatabase(stagingURL: stagingURL, to: outputURL)
        dbLogger.info("Created GFF3 annotation database with \(insertCount) records at \(outputURL.lastPathComponent)")
        repeatedLinesSkipped(repeatedLines)
        importWarnings(exonsElsewhereWarnings(transcriptsWithExonsElsewhere) + endPastSequenceMessages(endsPast))
        endsPastSequence(endsPast)
        return insertCount
    }

    /// Parses GFF3 or GTF-style attributes string into a dictionary.
    private static func parseGFF3Attributes(_ attributeString: String) -> [String: String] {
        parseFlexibleAttributes(attributeString)
    }

    private static func displayName(from attributes: [String: String], fallback: String) -> String {
        attributes["Name"]
            ?? attributes["gene_name"]
            ?? attributes["gene"]
            ?? attributes["gene_id"]
            ?? attributes["transcript_name"]
            ?? attributes["transcript_id"]
            ?? attributes["ID"]
            ?? fallback
    }

    private static func geneName(from attributes: [String: String]) -> String? {
        attributes["gene"] ?? attributes["gene_name"] ?? attributes["gene_id"]
    }
}
