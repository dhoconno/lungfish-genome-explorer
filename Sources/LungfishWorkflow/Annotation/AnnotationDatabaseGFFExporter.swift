// AnnotationDatabaseGFFExporter.swift - Stream rows from a Lungfish AnnotationDatabase
// out as GFF3 so they can be consumed by `ivar variants -g <gff>`.
//
// iVar's codon-aware variant calling expects a GFF3 file describing the
// reference's CDS features. Lungfish bundles store annotations in a SQLite
// database (`AnnotationDatabase`), so before invoking iVar we materialize a
// transient GFF3 from that database.

import Foundation
import LungfishCore
import LungfishIO

public enum AnnotationDatabaseGFFExporter {
    /// Writes every record in `database` to `url` as a GFF3 file.
    ///
    /// The output starts with `##gff-version 3` and emits one tab-separated
    /// line per annotation in the canonical GFF3 column order: seqid, source,
    /// type, start, end, score, strand, phase, attributes. `source` and
    /// `score` are emitted as `.` since the database does not preserve them.
    /// Column 9 is the record's stored attributes without the import's internal
    /// keys and with each list attribute (`Parent`, `Dbxref` and the others of
    /// `GFF3Writer.listAttributeKeys`) written with its separators (see
    /// `columnNine(for:fallbackID:)`). When a record has no attributes
    /// we fall back to `ID=<its row-key ID>;Name=<name>` so downstream tools
    /// (iVar's `-g`) still see a parseable identifier that no other record shares.
    ///
    /// A CDS record that spans multiple BED12 blocks (a spliced CDS, or a
    /// ribosomal-frameshift CDS such as SARS-CoV-2 ORF1ab) is expanded into
    /// one GFF3 line per block, all sharing the record's `ID`, with each
    /// block's phase computed from the cumulative CDS length in
    /// transcription order via `CDSSegmentPhases`. A row whose stored location text sets its reading order, as for a
    /// CDS across the origin of a circular record, is phased in that order and writes its lines in plus-strand order,
    /// `4901..5000` before `1..100` (see `storedReadingOrder(of:blocks:)`). A `start_range` pair stays only on the line of the
    /// record's lowest start and an `end_range` pair only on the line of its highest end, as NCBI writes them
    /// (`GFF3Writer.rangeKeysLeftOut`). Collapsing those blocks
    /// into a single start..end span (the prior behaviour) silently changes
    /// the reading frame iVar uses for every downstream SNP. Any other row writes one line from its start to its end,
    /// except a row across the origin, which writes each block as a line sharing its ID in the order of its location text
    /// (`partsAcrossOrigin(of:)`). A row of several blocks that is not a CDS and keeps no location text writes its blocks
    /// in the pair `lungfish_blocks` in column 9 of its one line (`blockLocationPair(of:)`), so a bundle merge keeps them.
    ///
    /// Records are written parent-first, in the order `parentFirst(_:)` describes, so no line names a
    /// `Parent` that a later line defines. The database returns its rows in name order, which put a
    /// child before its parent whenever the child's name sorted first (SARS-CoV-2's S CDS is named
    /// `QHD43416.1`, gene `S`), and SnpEff 5.0e then built the gene from the CDS.
    public static func export(database: AnnotationDatabase, to url: URL) throws {
        let records = parentFirst(database.query(limit: Int.max))
        let identifiers = claimIdentifiers(of: records)
        var buffer = "##gff-version 3\n"
        for record in records {
            let attributes = columnNine(for: record, fallbackID: identifiers.rowKeyID(rowID: record.rowID ?? 0))
            let lines = segmentLines(for: record)
            let (featureStart, featureEnd) = (lines.map(\.start).min() ?? 0, lines.map(\.end).max() ?? 0)
            for (gffStart, gffEnd, phase) in lines {
                let leftOut = GFF3Writer.rangeKeysLeftOut(
                    partStart: gffStart, partEnd: gffEnd, featureStart: featureStart, featureEnd: featureEnd
                )
                let partAttributes = leftOut.isEmpty ? attributes : pairs(of: attributes, leavingOut: leftOut)
                buffer += "\(record.chromosome)\t.\t\(record.type)\t\(gffStart)\t\(gffEnd)\t.\t\(record.strand)\t\(phase)\t\(partAttributes)\n"
            }
        }
        try buffer.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Column 9

    /// The stored pairs of `record` that stay in column 9. They are the stored attribute string without the pairs whose
    /// key is one of `GFF3ExportIdentifiers.internalKeys` (the import's `lungfish_gff_phase` and `lungfish_cds_phase`,
    /// which `AnnotationDatabaseRecord.fivePrimePhase` reads for column 8 and which never belong in a file that other
    /// tools read), every other pair byte for byte and
    /// in its stored order, so a record without such a pair keeps its stored string unchanged. Nil when the record has
    /// no attributes, or nothing is left once the internal pairs go.
    private static func keptPairs(of record: AnnotationDatabaseRecord) -> String? {
        guard let stored = record.attributes else { return nil }
        let pairs = stored.split(separator: ";", omittingEmptySubsequences: false)
        let kept = pairs.filter { !GFF3ExportIdentifiers.internalKeys.contains(attributeKey(of: $0) ?? "") }
        guard kept.count < pairs.count else { return stored }
        guard kept.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        return kept.joined(separator: ";")
    }

    /// Column 9 of every line `record` writes. It is the kept pairs with each list pair written as a list (see
    /// `writingListPairs(in:)`), or for a record that keeps none
    /// `ID=<fallbackID>;Name=<its name, encoded as GFF3Writer encodes a value>`, so downstream tools (iVar's `-g`) still
    /// see a parseable identifier. `fallbackID` is the record's row-key ID from `claimIdentifiers(of:)`, which no other
    /// ID of the file shares (BIO ruling on lane 13.20 M2).
    static func columnNine(for record: AnnotationDatabaseRecord, fallbackID: String) -> String {
        let column: String
        if let kept = keptPairs(of: record) {
            let pairs = writingListPairs(in: kept)
            column = sharesRowKeyID(record, kept: kept) ? "ID=\(fallbackID);" + pairs : pairs
        } else {
            column = "ID=\(fallbackID);Name=\(GFF3Writer.encodeAttributeValue(record.name, forKey: "Name"))"
        }
        guard let blocks = blockLocationPair(of: record) else { return column }
        return column + (column.hasSuffix(";") ? "" : ";") + blocks
    }

    /// The pair a row of several blocks that is not a CDS and keeps no location text writes after its pairs, its blocks
    /// as every reader reads them (`toAnnotation()`), 1-based and ascending, on any strand:
    /// `lungfish_blocks=join(101..200%2C301..400)`. The strand is column 7's. Such a row, a BED12 feature or a GFF3 feature
    /// of several lines of one ID with no exon children, writes one line from its start to its end, and a bundle merge,
    /// which builds the merged bundle from this file, stored that line as one part, so an mRNA held the bases between its
    /// blocks (backlog B1 of the BIO review GFF3EXPORT-2). The GFF3 import reads the pair back into blocks
    /// (`AnnotationDatabase.blocksNamed(by:line:)`) and does not store it, so the merged row is the leaf's row. The key is
    /// `GFF3ExportIdentifiers.blocksKey`, not the GenBank key, which would give each part an explicit strand and switch off
    /// Extract's reading of two parts at both ends of a circular record (BIO review GFF3EXPORT-3, Blockers 1 and 2). Nil
    /// for a CDS, whose blocks are lines of their own, for a row of one block, and for one that keeps a location text.
    private static func blockLocationPair(of record: AnnotationDatabaseRecord) -> String? {
        guard record.type != "CDS", let blockCount = record.blockCount, blockCount > 1,
              record.attributes?.contains(SequenceAnnotation.rawGenBankLocationQualifierKey) != true else { return nil }
        let parts = record.toAnnotation().intervals
        guard parts.count > 1 else { return nil }
        let joined = "join(" + parts.map { "\($0.start + 1)..\($0.end)" }.joined(separator: ",") + ")"
        return GFF3ExportIdentifiers.blocksKey + "=" + GFF3Writer.encodeAttributeValue(joined)
    }

    /// `pairs` with each pair of a list attribute (`GFF3Writer.listAttributeKeys`) written as `GFF3Writer` writes it,
    /// in its stored place. The import stores every comma of a value as `%2C`, since the reader had merged the
    /// separators and the escaped commas of the value (BIO ruling on GFF3-MULTIVALUE). So the value is decoded as the
    /// import reads a stored value, and `GFF3Writer.encodeAttributeValue(_:forKey:)` splits it on its commas, encodes
    /// each item and joins them with a bare comma. A stored `Dbxref=a%2Cb` leaves as `Dbxref=a,b`. Every other pair
    /// stays byte for byte, and a string with no list pair comes back unchanged.
    private static func writingListPairs(in pairs: String) -> String {
        pairs.split(separator: ";", omittingEmptySubsequences: false).map { pair -> String in
            let text = String(pair)
            guard let key = attributeKey(of: pair), GFF3Writer.listAttributeKeys.contains(key),
                  let equals = text.firstIndex(of: "="),
                  let decoded = AnnotationDatabase.parseAttributes(text)[key]
            else { return text }
            return String(text[...equals]) + GFF3Writer.encodeAttributeValue(decoded, forKey: key)
        }.joined(separator: ";")
    }

    /// `column` without the pairs whose key is in `keys`, every other pair byte for byte and in its place, or `.` when
    /// nothing is left. A part line of a record written on several lines leaves out the range pair that names a coordinate
    /// another line holds (`GFF3Writer.rangeKeysLeftOut`, GENBANK-EXPORT-GFF3-MULTILINE-PARTIAL-MARKS-LOST).
    private static func pairs(of column: String, leavingOut keys: Set<String>) -> String {
        let kept = column.split(separator: ";", omittingEmptySubsequences: false).filter { !keys.contains(attributeKey(of: $0) ?? "") }
        guard kept.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return "." }
        return kept.joined(separator: ";")
    }

    /// Whether a record that keeps `kept` writes its row-key ID before them: it writes more than one line and its kept
    /// pairs hold no `ID`, so its lines would otherwise read as separate features (Q-B3 of the 13.20 ruling, BIO
    /// ruling on lane 13.65 R7). A one-line record with no `ID` is one feature and keeps its pairs unchanged.
    private static func sharesRowKeyID(_ record: AnnotationDatabaseRecord, kept: String) -> Bool {
        guard (AnnotationDatabase.parseAttributes(kept)["ID"] ?? "").isEmpty else { return false }
        return segmentLines(for: record).count > 1
    }

    /// Claims the IDs of `records`, which are in write order. A record that keeps pairs claims the `ID` among them (a
    /// stored ID is never renamed). A record that keeps none, or that writes several lines from pairs with no `ID`,
    /// claims its row-key ID after every stored ID. A one-line record whose pairs hold no `ID` claims nothing.
    private static func claimIdentifiers(of records: [AnnotationDatabaseRecord]) -> GFF3ExportIdentifiers {
        var identifiers = GFF3ExportIdentifiers()
        identifiers.plan(records.compactMap { record -> GFF3ExportIdentifiers.Row? in
            let rowID = record.rowID ?? 0
            guard let kept = keptPairs(of: record) else {
                return GFF3ExportIdentifiers.Row(rowID: rowID, storedID: nil)
            }
            if sharesRowKeyID(record, kept: kept) { return GFF3ExportIdentifiers.Row(rowID: rowID, storedID: nil) }
            guard let id = AnnotationDatabase.parseAttributes(kept)["ID"], !id.isEmpty else { return nil }
            return GFF3ExportIdentifiers.Row(rowID: rowID, storedID: id)
        })
        return identifiers
    }

    /// The key of one attribute pair, found as `AnnotationDatabase.parseAttributes` finds it: the text before the
    /// first `=`, or for a GTF-style pair the text before the first space. Nil when the pair has neither.
    private static func attributeKey(of pair: Substring) -> String? {
        let entry = pair.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = entry.firstIndex(of: "=") ?? entry.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
            return nil
        }
        return entry[..<separator].trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Parent-first order

    /// The `ID` an exported line defines, qualified by its chromosome, since a `Parent` names a feature of
    /// its own sequence.
    private struct IdentifierKey: Hashable {
        let chromosome: String
        let id: String
    }

    /// Returns `records` in the order a GFF3 reader can follow, every record after the records it names
    /// as `Parent`.
    ///
    /// The order is chromosome, start ascending, end descending, then Parent depth. A record's Parent depth
    /// is 0 when the file defines none of its Parents and otherwise one more than its deepest Parent, so a
    /// gene, its transcript and their exon or CDS, which can share one span, keep that order. Records that
    /// tie on all four keys keep their database row order, which for a GFF3 import is the order of the
    /// source file. Each record is placed once, so the lines of a multi-block CDS stay together.
    ///
    /// A child that starts before its Parent, or starts with it but ends after it, would still precede it under that
    /// key, so a last pass writes every Parent the file defines ahead of the first record that names it.
    /// A Parent cycle, or a record that names itself, has no valid order, and the edge that closes it is
    /// ignored.
    static func parentFirst(_ records: [AnnotationDatabaseRecord]) -> [AnnotationDatabaseRecord] {
        let parents = parentIndices(of: records)

        // Parent depth. The records are visited in row order so a cycle always breaks at the same edge.
        let rowOrder = records.indices.sorted {
            (records[$0].rowID ?? Int64.max, $0) < (records[$1].rowID ?? Int64.max, $1)
        }
        var depths = [Int](repeating: 0, count: records.count)
        var counted = [Bool](repeating: false, count: records.count)
        visitParentsFirst(rowOrder, parents: parents) { index in
            depths[index] = parents[index].filter { counted[$0] }.map { depths[$0] + 1 }.max() ?? 0
            counted[index] = true
        }

        let sorted = records.indices.sorted { lhs, rhs in
            let (left, right) = (records[lhs], records[rhs])
            if left.chromosome != right.chromosome { return left.chromosome < right.chromosome }
            if left.start != right.start { return left.start < right.start }
            if left.end != right.end { return left.end > right.end }
            if depths[lhs] != depths[rhs] { return depths[lhs] < depths[rhs] }
            return (left.rowID ?? Int64.max, lhs) < (right.rowID ?? Int64.max, rhs)
        }

        var ordered: [AnnotationDatabaseRecord] = []
        ordered.reserveCapacity(records.count)
        visitParentsFirst(sorted, parents: parents) { ordered.append(records[$0]) }
        return ordered
    }

    /// For each record, the indices of the other records on its chromosome that define the `Parent` IDs it
    /// names. A `Parent` can list several IDs, and an `ID` can belong to several records (a discontinuous
    /// feature), so a record can have any number. Both come from the stored pairs the exported line carries. A record
    /// with no pairs defines the ID of its name here, as it did before row-key IDs, so the order is the base's.
    private static func parentIndices(of records: [AnnotationDatabaseRecord]) -> [[Int]] {
        var definitions: [IdentifierKey: [Int]] = [:]
        var parentIDs: [[String]] = []
        parentIDs.reserveCapacity(records.count)
        for (index, record) in records.enumerated() {
            let attributes = AnnotationDatabase.parseAttributes(keptPairs(of: record) ?? "ID=\(record.name)")
            if let id = attributes["ID"] {
                definitions[IdentifierKey(chromosome: record.chromosome, id: id), default: []].append(index)
            }
            parentIDs.append(attributes["Parent"]?.split(separator: ",").map(String.init) ?? [])
        }
        return records.indices.map { index in
            parentIDs[index]
                .flatMap { definitions[IdentifierKey(chromosome: records[index].chromosome, id: $0)] ?? [] }
                .filter { $0 != index }
        }
    }

    /// Calls `visit` once for every index in `order`, after the call for each index `parents` lists for it.
    /// A parent that is still being visited closes a cycle and is skipped. The walk keeps its own stack, so
    /// a long Parent chain in a hostile file cannot overflow the call stack.
    private static func visitParentsFirst(_ order: [Int], parents: [[Int]], visit: (Int) -> Void) {
        var done = [Bool](repeating: false, count: parents.count)
        var onPath = [Bool](repeating: false, count: parents.count)
        for root in order where !done[root] {
            var path: [(index: Int, next: Int)] = [(index: root, next: 0)]
            onPath[root] = true
            while let top = path.last {
                if top.next < parents[top.index].count {
                    path[path.count - 1].next += 1
                    let parent = parents[top.index][top.next]
                    if !done[parent], !onPath[parent] {
                        onPath[parent] = true
                        path.append((index: parent, next: 0))
                    }
                } else {
                    path.removeLast()
                    onPath[top.index] = false
                    done[top.index] = true
                    visit(top.index)
                }
            }
        }
    }

    /// Returns the one-or-more `(start, end, phase)` GFF3 lines a record
    /// expands to, in 1-based inclusive GFF3 coordinates.
    static func segmentLines(for record: AnnotationDatabaseRecord) -> [(start: Int, end: Int, phase: String)] {
        guard record.type == "CDS" else {
            if let parts = partsAcrossOrigin(of: record) {
                return parts.map { ($0.start + 1, $0.end, ".") }
            }
            let gffStart = record.start + 1
            return [(gffStart, record.end, ".")]
        }

        guard
            let blockCount = record.blockCount, blockCount > 1,
            let blockSizes = record.blockSizes, let blockStarts = record.blockStarts
        else {
            let gffStart = record.start + 1
            return [(gffStart, record.end, String(record.fivePrimePhase ?? 0))]
        }

        let sizes = blockSizes.split(separator: ",").compactMap { Int($0) }
        let starts = blockStarts.split(separator: ",").compactMap { Int($0) }
        guard sizes.count >= blockCount, starts.count >= blockCount else {
            let gffStart = record.start + 1
            return [(gffStart, record.end, String(record.fivePrimePhase ?? 0))]
        }

        let intervals = (0..<blockCount).map { index in
            CDSSegmentPhases.Interval(
                start: record.start + starts[index],
                end: record.start + starts[index] + sizes[index]
            )
        }
        // The 5' block keeps the row's stored phase, read by its one reader (BIO ruling on lane 13.65 R3 and R5).
        let fivePrimePhase = record.fivePrimePhase ?? 0
        if let readingOrder = storedReadingOrder(of: record, blocks: intervals) {
            var lines: [(start: Int, end: Int, phase: String)] = []
            var cumulative = 0
            for part in readingOrder {
                lines.append((part.start + 1, part.end, String(((fivePrimePhase - cumulative) % 3 + 3) % 3)))
                cumulative += part.length
            }
            return record.strand == "-" ? lines.reversed() : lines
        }
        let phased = CDSSegmentPhases.compute(intervals: intervals, strand: record.strand, fivePrimePhase: fivePrimePhase)
        return phased.map { (interval, phase) in
            (interval.start + 1, interval.end, String(phase))
        }
    }

    /// The blocks of `record` from its 5' end to its 3' end as its stored location text orders them
    /// (`GenBankReader.rawLocationQualifierKey`, which a GenBank row and a GFF3 row across the origin keep), read as
    /// every other reader reads the order (`SequenceAnnotation.readingOrderIntervals` of `toAnnotation()`). Nil for a
    /// row with no such text, or when the parts it reads are not `blocks`, and `CDSSegmentPhases.compute` then takes
    /// ascending blocks as the reading order on plus and descending blocks on minus. A CDS across the origin of a
    /// circular record is not ascending in reading order, so that rule gave its 5' phase to the part after the origin,
    /// its 3' part (lane GFF3EXPORT, Backlog B2 of the GFF3ORIGIN review).
    private static func storedReadingOrder(
        of record: AnnotationDatabaseRecord, blocks: [CDSSegmentPhases.Interval]
    ) -> [CDSSegmentPhases.Interval]? {
        guard record.attributes?.contains(SequenceAnnotation.rawGenBankLocationQualifierKey) == true else { return nil }
        let parts = record.toAnnotation().readingOrderIntervals.map { CDSSegmentPhases.Interval(start: $0.start, end: $0.end) }
        let ascending: (CDSSegmentPhases.Interval, CDSSegmentPhases.Interval) -> Bool = { ($0.start, $0.end) < ($1.start, $1.end) }
        return parts.sorted(by: ascending) == blocks.sorted(by: ascending) ? parts : nil
    }

    /// The blocks of a row that is not a CDS in the order its stored location text lists them, when that order is not
    /// ascending, as for a gene, mRNA, exon or misc_feature across the origin of a circular record
    /// (`join(4990..5000,1..10)`, or `join(4801..4900,101..200)` for an mRNA whose intron spans the origin). Each goes out
    /// as its own line sharing the row's ID, so the GFF3 import, which joins the lines of one ID into one row, rebuilds the
    /// row's parts and keeps the text from column 9. Nil for any other row, which writes one line from its start to its end:
    /// a row with no text, one whose text does not name its blocks (`toAnnotation()` then keeps them ascending), or an
    /// ascending text such as an ordinary spliced mRNA. One line from the lowest start to the highest end named the whole
    /// record, or the bases between the exons, and a bundle merge stored that span (backlog B1 of the GFF3EXPORT review).
    private static func partsAcrossOrigin(of record: AnnotationDatabaseRecord) -> [(start: Int, end: Int)]? {
        guard let blockCount = record.blockCount, blockCount > 1,
              record.attributes?.contains(SequenceAnnotation.rawGenBankLocationQualifierKey) == true else { return nil }
        let parts = record.toAnnotation().intervals.map { (start: $0.start, end: $0.end) }
        let ascending = zip(parts, parts.dropFirst()).allSatisfy { ($0.start, $0.end) < ($1.start, $1.end) }
        return parts.count > 1 && !ascending ? parts : nil
    }
}
