// RNASeqCountTableReader.swift - A plain genes-by-samples count table read as given (Phase 5.1 lane RS-BULK-IMPORT)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A plain table holds a feature id in its first column and one sample a column after it, such as the UMI counts of C9
// (`Tests/Fixtures/rnaseq/umi-table-c9/counts.tsv`). The counts are read as given through the one table parser of the
// result, and the file is kept as given in `source/tables/` (`docs/formats/rnaseq-bundle.md`, The tool's own files).

import Foundation
import LungfishIO

/// Why an import of bulk counts refused its files, in words a person can act on.
public enum RNASeqImportError: Error, Equatable, LocalizedError, Sendable {
    case missingFile(folder: String, file: String)
    case invalidFile(path: String, reason: String)
    case transcriptSetsDiffer(first: String, other: String)
    case routesDiffer(String)
    case transcriptsWithoutGene(count: Int, examples: [String])
    case duplicateSample(String)
    case duplicateFeature(String)
    case noSamples(String)
    case sampleIDsDiffer(onlyInFiles: [String], onlyInSheet: [String])
    case negativeCount(file: String, line: Int, value: Double, sample: String)
    case fractionalCount(file: String, line: Int, value: Double, sample: String, unit: RNASeqResultManifest.CountEntry.Unit)
    case normalizedColumns(file: String)

    private static let notCounts = "TPM, CPM, FPKM and other normalized values are not counts, and DESeq2 and edgeR need counts. "
        + "Import the table of counts, such as salmon's NumReads."

    public var errorDescription: String? {
        switch self {
        case .missingFile(let folder, let file):
            return "The salmon folder \(folder) has no \(file), so it cannot be imported."
        case .invalidFile(let path, let reason):
            return "\(path) could not be read, because \(reason)."
        case .transcriptSetsDiffer(let first, let other):
            return "The salmon folders \(first) and \(other) list different transcripts, so they were not quantified on one index and cannot share one table."
        case .routesDiffer(let what):
            return "The salmon folders differ in their \(what), so their counts come from two routes and cannot share one table."
        case .transcriptsWithoutGene(let count, let examples):
            let who = count == 1 ? "1 transcript of the salmon folders has" : "\(count) transcripts of the salmon folders have"
            return "\(who) no gene in the transcript-to-gene table, such as \(examples.joined(separator: ", ")). "
                + "A transcript version the table does not list takes the gene of its other versions only when they all name the same gene. "
                + "Pass a table that names a gene for every transcript."
        case .duplicateSample(let id):
            return "The sample \(id) appears twice. Each sample is one folder or one column."
        case .duplicateFeature(let id):
            return "The feature \(id) is on two rows of the count table."
        case .noSamples(let name):
            return "\(name) holds no sample column after its feature ids."
        case .sampleIDsDiffer(let onlyInFiles, let onlyInSheet):
            func list(_ ids: [String]) -> String { ids.isEmpty ? "none" : ids.joined(separator: ", ") }
            return "The sample ids of the files and the sample sheet differ. Only in the files: \(list(onlyInFiles)). Only in the sheet: \(list(onlyInSheet)). "
                + "Make the sheet's run or sample column name the same samples as the files, or leave out --samples."
        case .negativeCount(let file, let line, let value, let sample):
            return "\(file) line \(line) holds \(RNASeqCountTableReader.cell(value)) for \(sample), and a count is 0 or more."
        case .fractionalCount(let file, let line, let value, let sample, let unit):
            let counted = unit == .pairs ? "read pairs" : unit == .umis ? "UMIs" : "reads"
            return "\(file) line \(line) holds \(RNASeqCountTableReader.cell(value)) for \(sample), and a table of \(counted) holds whole numbers. "
                + "salmon's estimated counts are fractional: import them with --unit estimated. " + Self.notCounts
        case .normalizedColumns(let file):
            return "Every sample column of \(file) sums to about 1,000,000, as TPM and CPM do. " + Self.notCounts
        }
    }
}

/// The run facts an imported file does not state, which the record holds as Not recorded
/// (`docs/plans/2026-10-02-architecture-program.md:189`, `docs/plans/2026-11-13-phase-5-rnaseq-reproduction.md:100,103`).
public enum RNASeqImportFacts {
    public static let notRecorded = "Not recorded"
    /// The reference set, the instrument, the kit, poly-G trimming and duplicate handling.
    public static let unstatedKeys = ["referenceSet", "instrument", "kit", "polyGTrimming", "duplicates"]
    /// The key that names each file of a tool's folder the import leaves out, as `<sample>/<path>`, present only when
    /// the import leaves one out (`docs/formats/rnaseq-bundle.md`, The tool's own files).
    public static let filesLeftOutKey = "filesLeftOut"

    public static var unstated: [String: ParameterValue] {
        Dictionary(uniqueKeysWithValues: unstatedKeys.map { ($0, ParameterValue.string(notRecorded)) })
    }
}

public enum RNASeqCountTableReader {
    /// Reads a genes-by-samples table. A repeated sample or feature id is refused, and a cell that is not a finite number
    /// too, while `checkCounts` refuses a table whose numbers are not counts, such as TPM. One surrounding pair of double
    /// quotes goes from each header cell and row id, as `read.delim` reads a quoted GEO table, and the file kept in
    /// `source/tables/` still holds them.
    public static func read(_ url: URL) throws -> RNASeqCountTable {
        let name = url.lastPathComponent
        var table: RNASeqCountTable
        do {
            table = try RNASeqCountTable(tsv: bytes(of: url), path: name)
        } catch RNASeqResultError.invalidTable(let path, let reason) {
            // The table is the person's input file, and no result exists yet for the result error's words to name.
            throw RNASeqImportError.invalidFile(path: path, reason: reason)
        } catch let error as GzipError {
            var detail = error.localizedDescription
            if case .decompressionFailed(let gzipsWords) = error { detail = gzipsWords }
            throw RNASeqImportError.invalidFile(path: name, reason: "gzip could not inflate it (\(detail))")
        }
        table.sampleIDs = table.sampleIDs.map(unquoted)
        for index in table.rows.indices { table.rows[index].id = unquoted(table.rows[index].id) }
        guard !table.sampleIDs.isEmpty else { throw RNASeqImportError.noSamples(name) }
        var samples = Set<String>()
        if let repeated = table.sampleIDs.first(where: { !samples.insert($0).inserted }) {
            throw RNASeqImportError.duplicateSample(repeated)
        }
        var features = Set<String>()
        if let repeated = table.rows.first(where: { !features.insert($0.id).inserted }) {
            throw RNASeqImportError.duplicateFeature(repeated.id)
        }
        return table
    }

    /// The bytes of the table, inflated first when the file starts with gzip's two magic bytes, `1f 8b`, whatever its name.
    /// gzip runs through ToolProcess and throws on a cut stream, so a short file is never read as a short table.
    private static func bytes(of url: URL) throws -> Data {
        guard try MatrixMarketReader.isGzipFile(url) else { return try Data(contentsOf: url) }
        var inflated = Data()
        try GzipInputStream(url: url).forEachDecompressedChunk { inflated.append($0) }
        return inflated
    }

    /// Refuses a table whose values are no counts, naming the first failing cell in row order, then column order, on
    /// line row + 2 of `file` (RNASEQ-IMPORT-TPM-AS-COUNTS). Under any unit a cell below 0 is refused. Under reads, pairs
    /// or UMIs a cell that is not whole is refused. Two or more columns that each sum to within 1,000 of 1,000,000, as
    /// TPM and CPM do, are refused, unless every cell is whole and every column sums to exactly 1,000,000, as counts
    /// rarefied to a million do.
    public static func checkCounts(_ table: RNASeqCountTable, unit: RNASeqResultManifest.CountEntry.Unit, file: String) throws {
        func first(_ failing: (Double) -> Bool) -> (line: Int, value: Double, sample: String)? {
            for (index, row) in table.rows.enumerated() {
                if let hit = zip(row.counts, table.sampleIDs).first(where: { failing($0.0) }) { return (index + 2, hit.0, hit.1) }
            }
            return nil
        }
        if let cell = first({ $0 < 0 }) {
            throw RNASeqImportError.negativeCount(file: file, line: cell.line, value: cell.value, sample: cell.sample)
        }
        let fraction = first { $0 != $0.rounded() }
        if unit != .estimated, let cell = fraction {
            throw RNASeqImportError.fractionalCount(file: file, line: cell.line, value: cell.value, sample: cell.sample, unit: unit)
        }
        var sums = [Double](repeating: 0, count: table.sampleIDs.count)
        for row in table.rows {
            for (column, value) in zip(sums.indices, row.counts) { sums[column] += value }
        }
        let aboutAMillion = sums.count >= 2 && sums.allSatisfy { abs($0 - 1_000_000) <= 1_000 }
        let rarefied = fraction == nil && sums.allSatisfy { $0 == 1_000_000 }
        if aboutAMillion && !rarefied { throw RNASeqImportError.normalizedColumns(file: file) }
    }

    /// A whole value without ".0", any other at Swift's shortest form, such as 556.478322.
    static func cell(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : "\(value)"
    }

    private static func unquoted(_ cell: String) -> String {
        cell.count >= 2 && cell.hasPrefix("\"") && cell.hasSuffix("\"") ? String(cell.dropFirst().dropLast()) : cell
    }
}
