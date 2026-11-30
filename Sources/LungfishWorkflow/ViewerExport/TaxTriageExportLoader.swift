// TaxTriageExportLoader.swift - What the TaxTriage organism matrix and batch report exports read from a result
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

/// The TaxTriage organism matrix export (Phase 2.12 lane 12.32, ARCH ruling X-1 row A4).
///
/// The viewer and `taxtriage export organism-matrix` build their invocation with this enum, so the Operations row, the
/// runner and the leaf's record name one command (ARCH 2).
public enum TaxTriageOrganismMatrixExport {
    /// The leaf's path under `lungfish-cli`.
    public static let commandPath = ["taxtriage", "export", "organism-matrix"]
    /// The workflow name the leaf's record carries (ARCH ruling 1.4).
    public static let workflowName = "lungfish taxtriage export organism-matrix"

    /// The leaf's invocation for a view state, with absolute standardized paths. `samples` names the ticked samples
    /// as the result records them and `searchText` the organism search, which are the two view states the matrix
    /// bytes follow (the flat table's sort and column filters never reach them).
    public static func invocation(
        resultURL: URL,
        samples: [String],
        searchText: String?,
        outputURL: URL,
        force: Bool,
        emitsEvents: Bool = true
    ) -> ViewerExportInvocation {
        TaxTriageExportLoader.invocation(
            commandPath: commandPath,
            resultURL: resultURL,
            samples: samples,
            searchText: searchText,
            outputURL: outputURL,
            force: force,
            emitsEvents: emitsEvents
        )
    }
}

/// The TaxTriage batch report export (Phase 2.12 lane 12.32, ARCH ruling X-1 row A5).
public enum TaxTriageBatchReportExport {
    /// The leaf's path under `lungfish-cli`.
    public static let commandPath = ["taxtriage", "export", "batch-report"]
    /// The workflow name the leaf's record carries (ARCH ruling 1.4).
    public static let workflowName = "lungfish taxtriage export batch-report"

    /// The leaf's invocation for a view state, with absolute standardized paths.
    public static func invocation(
        resultURL: URL,
        samples: [String],
        searchText: String?,
        outputURL: URL,
        force: Bool,
        emitsEvents: Bool = true
    ) -> ViewerExportInvocation {
        TaxTriageExportLoader.invocation(
            commandPath: commandPath,
            resultURL: resultURL,
            samples: samples,
            searchText: searchText,
            outputURL: outputURL,
            force: force,
            emitsEvents: emitsEvents
        )
    }
}

/// The TaxTriage results export (Phase 2.12 lane 12.32, ARCH ruling X-1 row A6).
///
/// The viewer and `taxtriage export results` build their invocation with this enum, so the Operations row, the
/// runner and the leaf's record name one command (ARCH 2).
public enum TaxTriageResultsExport {
    /// The leaf's path under `lungfish-cli`.
    public static let commandPath = ["taxtriage", "export", "results"]
    /// The workflow name the leaf's record carries (ARCH ruling 1.4).
    public static let workflowName = "lungfish taxtriage export results"

    /// The leaf's invocation for a view state, with absolute standardized paths. `samples` names the ticked samples
    /// as the result records them, `searchText` the organism search, `sortKeys` the flat table's sort descriptors,
    /// `filters` its column filters and `metadataColumns` the metadata columns it shows.
    public static func invocation(
        resultURL: URL,
        samples: [String],
        searchText: String?,
        sortKeys: [ViewerExportSortKey],
        filters: ColumnFilterSet,
        metadataColumns: [String],
        format: ViewerExportDelimitedFormat,
        outputURL: URL,
        force: Bool,
        emitsEvents: Bool = true
    ) -> ViewerExportInvocation {
        ViewerExportInvocation(
            commandPath: commandPath,
            input: resultURL.standardizedFileURL.path,
            state: ViewerTableExportState(
                samples: samples,
                searchText: searchText,
                sortKeys: sortKeys,
                filters: filters,
                metadataColumns: metadataColumns
            ),
            outputFormat: format.rawValue,
            output: outputURL.standardizedFileURL.path,
            force: force,
            emitsEvents: emitsEvents
        )
    }
}

/// What an export of a TaxTriage result reads, as the viewer holds it after it opens the result
/// (`TaxTriageResultViewController.configureFromDatabase`).
///
/// It is not `Sendable` because ``TaxTriageResult`` is not.
public struct TaxTriageExportSource {
    /// The result's `taxtriage.sqlite`.
    public let databaseURL: URL
    /// The run's `taxtriage-result.json`, nil when the result folder holds none.
    public let sidecarURL: URL?
    /// The run's sidecar, which holds the platform, runtime, exit code and the samples' negative-control marks.
    public let result: TaxTriageResult?
    /// Every sample of the database, sorted as the viewer sorts them.
    public let sampleIds: [String]
    /// The samples the metrics were read for, in ``sampleIds`` order.
    public let selectedSamples: [String]
    /// The metrics of the selected samples that match the search, in the database's order. This is the viewer's
    /// `allBatchGroupRows`.
    public let metrics: [TaxTriageMetric]

    /// The viewer's `totalReadsByKey` for the loaded rows, `reads_aligned` by `"<sample>\t<organism>"`.
    public let totalReadsByKey: [String: Int]
    /// The viewer's `uniqueReadsByKey` for the loaded rows, the stored `unique_reads` normalized as the viewer's
    /// page snapshot normalizes it. A row whose database value is NULL has no key, so its cell is empty (BIO
    /// ruling on 12.32, F3).
    public let uniqueReadsByKey: [String: Int]
    /// The normalized names of the organisms the negative controls hold, across all samples whatever the sample
    /// selection (BIO ruling on 12.32, F5). Empty without a sidecar or without a control.
    public let contaminationRiskOrganismKeys: Set<String>
    /// Every row of the samples that belong to a negative control, across all samples whatever the selection, so the
    /// matrix and the report see what a control holds even when the selection leaves it out (lane TTCONTROLS).
    public var controlMetrics: [TaxTriageMetric] = []

    /// The samples the run marks as negative controls, empty without a sidecar.
    public var negativeControlSampleIds: Set<String> {
        guard let config = result?.config else { return [] }
        return Set(config.samples.filter(\.isNegativeControl).map(\.sampleId))
    }

    /// The run's negative controls matched to the samples of the database, read through the pipeline's own renaming
    /// of sample names, so a control typed `NTC 1` is found under `NTC_1` (lane TTBUILDDB). The matrix, the report
    /// and the results export flag the samples it names, and not the typed names.
    public var controlMatch: TaxTriageControlMatch {
        TaxTriageControlMatch(
            samples: result?.config.samples ?? [],
            failedSampleIDs: result?.sampleFailures.map(\.sampleID) ?? [],
            ignoredFailures: result?.ignoredFailures ?? [],
            databaseSampleIds: sampleIds
        )
    }

    /// True when a control never ran, cannot be found or may be incomplete (a step the pipeline skipped, or a name that met
    /// another), so Contamination Risk reads Not checked where it would read No. What the control lists stays Yes.
    public var controlsNotChecked: Bool { controlMatch.hasUncheckedControl }

    /// True when the result does not say which samples were negative controls: it has no sidecar, or its sidecar
    /// lists no samples. A run that lists samples and marks none is not in this state and keeps No and a blank
    /// cell (BIO ruling BIO-IMPORT-BATCH, item 2).
    public var controlsNotRecorded: Bool {
        Self.controlsAreNotRecorded(in: result?.config)
    }

    /// The same rule for a config the caller holds, where nil stands for a result with no sidecar.
    public static func controlsAreNotRecorded(in config: TaxTriageConfig?) -> Bool {
        config?.samples.isEmpty ?? true
    }

    /// The organisms the metrics name, counted case and edge-whitespace insensitively as the viewer counts them.
    public var crossSampleOrganismCount: Int {
        Set(metrics.map { $0.organism.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }).count
    }

    /// The files the export read, which a record names as inputs (BIO 6).
    public var inputURLs: [URL] {
        [databaseURL] + (sidecarURL.map { [$0] } ?? [])
    }
}

/// Reads a TaxTriage result folder for the organism matrix and the batch report, with the logic the viewer uses to
/// load the rows of its ticked samples and its organism search.
public enum TaxTriageExportLoader {
    /// The batch database of a result folder, which the viewer opens and the leaves read.
    public static let databaseFileName = "taxtriage.sqlite"
    /// The sidecar of the run, which the viewer loads for the negative controls and the run facts.
    public static let sidecarFileName = "taxtriage-result.json"
    /// Every production TaxTriage result opens through `configureFromDatabase`, so every record holds this mode and
    /// no leaf takes `--mode` (BIO ruling on 12.32, F1).
    public static let tableModeName = "batchGroup"
    /// The viewer reads its rows in pages of this size.
    static let pageSize = 500

    /// A failure to read the result, which a leaf reports as a refusal.
    public enum LoadError: Error, LocalizedError, Equatable {
        case unreadableDatabase(path: String, detail: String)
        case unknownSamples(names: [String], databasePath: String)
        case unreadableSidecar(path: String, detail: String)
        case staleDatabase(path: String, resultPath: String)
        case notRecounted(path: String, samples: [String])

        public var errorDescription: String? {
            switch self {
            case .unreadableDatabase(let path, let detail):
                return "The TaxTriage database at \(path) cannot be read. \(detail)"
            case .unknownSamples(let names, let databasePath):
                return "No sample \(names.joined(separator: ", ")) in \(databasePath). "
                    + "Pass --sample with an id the result records."
            case .unreadableSidecar(let path, let detail):
                return "The run's sidecar at \(path) cannot be read. \(detail)"
            case .staleDatabase(let path, let resultPath):
                return "The TaxTriage database at \(path) was built by an older Lungfish, and its counts can read 0 or too few for organisms with several references or strains, such as the segments of Influenza A. Rebuild it with lungfish-cli build-db taxtriage \"\(resultPath)\" --force --no-cleanup, or open the result in Lungfish, then export again."
            case .notRecounted(let path, let samples):
                return "The TaxTriage database at \(path) keeps the rows of \(samples.joined(separator: ", ")) from an earlier build without recounting them, and their counts can read 0 or too few for organisms with several references or strains, such as the segments of Influenza A. To export them, import the original TaxTriage run folder again, if you still have it. To export the other samples, leave these out of the sample list, then export again."
            }
        }
    }

    /// The leaf invocation both exports share.
    static func invocation(
        commandPath: [String],
        resultURL: URL,
        samples: [String],
        searchText: String?,
        outputURL: URL,
        force: Bool,
        emitsEvents: Bool
    ) -> ViewerExportInvocation {
        ViewerExportInvocation(
            commandPath: commandPath,
            input: resultURL.standardizedFileURL.path,
            state: ViewerTableExportState(samples: samples, searchText: searchText),
            output: outputURL.standardizedFileURL.path,
            force: force,
            emitsEvents: emitsEvents
        )
    }

    /// The metric the viewer builds from a database row (`makeTaxTriageDatabasePageSnapshot`).
    public static func metric(from row: TaxTriageTaxonomyRow) -> TaxTriageMetric {
        TaxTriageMetric(
            sample: row.sample,
            taxId: row.taxId,
            organism: row.organism,
            reads: row.readsAligned,
            abundance: row.pctReads,
            coverageBreadth: row.coverageBreadth,
            coverageDepth: row.meanDepth,
            tassScore: row.tassScore,
            confidence: row.confidence
        )
    }

    /// The samples `build-db taxtriage` kept from an earlier database without recounting them (TT-m1), the JSON array
    /// under `not_recounted_samples`.
    private static func notRecountedSamples(in database: TaxTriageDatabase) -> [String] {
        guard let value = (try? database.fetchMetadata())?["not_recounted_samples"],
              let samples = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) else { return [] }
        return samples
    }

    /// Reads the result folder for `samples` (every sample when empty) and the organism `searchText`.
    ///
    /// The metrics are the rows the viewer holds after it loads the same samples and search, in the database's
    /// order. The sidecar is optional because the viewer shows a result without it, and a sidecar that exists must
    /// decode.
    ///
    /// - Throws: ``LoadError`` for a database that cannot be read, a sample the database does not hold, a selected
    ///   sample that a rebuild kept without recounting it or a sidecar that does not decode.
    public static func load(resultURL: URL, samples: [String], searchText: String?) throws -> TaxTriageExportSource {
        let databaseURL = resultURL.appendingPathComponent(databaseFileName)
        let database: TaxTriageDatabase
        let sampleIds: [String]
        do {
            database = try TaxTriageDatabase(at: databaseURL)
            sampleIds = try database.fetchSamples().map(\.sample).sorted()
        } catch {
            throw LoadError.unreadableDatabase(path: databaseURL.path, detail: "\(error)")
        }
        guard !database.isStale(forResultDirectory: resultURL) else {
            throw LoadError.staleDatabase(path: databaseURL.path, resultPath: resultURL.path)
        }
        let unknown = samples.filter { !sampleIds.contains($0) }
        guard unknown.isEmpty else {
            throw LoadError.unknownSamples(names: unknown, databasePath: databaseURL.path)
        }
        let requested = Set(samples)
        let selected = samples.isEmpty ? sampleIds : sampleIds.filter { requested.contains($0) }
        let notRecounted = Self.notRecountedSamples(in: database).filter { selected.contains($0) }
        guard notRecounted.isEmpty else {
            throw LoadError.notRecounted(path: databaseURL.path, samples: notRecounted)
        }

        var rows: [TaxTriageTaxonomyRow] = []
        var offset = 0
        var totalReadsByKey: [String: Int] = [:]
        var uniqueReadsByKey: [String: Int] = [:]
        do {
            while true {
                try Task.checkCancellation()
                let page = try database.fetchRowsPage(
                    samples: selected,
                    limit: pageSize,
                    offset: offset,
                    organismSearchText: searchText
                )
                rows.append(contentsOf: page.rows)
                for row in page.rows {
                    let key = "\(row.sample)\t\(row.organism)"
                    if let uniqueReads = row.uniqueReads {
                        uniqueReadsByKey[key] = ClassifierUniqueReads.normalizedOrFloor(
                            stored: uniqueReads,
                            readCount: row.readsAligned
                        )
                    }
                    totalReadsByKey[key] = row.readsAligned
                }
                offset += page.rows.count
                if page.rows.isEmpty || rows.count >= page.totalMatchingRows { break }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LoadError.unreadableDatabase(path: databaseURL.path, detail: "\(error)")
        }

        let sidecarURL = resultURL.appendingPathComponent(sidecarFileName)
        var result: TaxTriageResult?
        var sidecar: URL?
        if FileManager.default.fileExists(atPath: sidecarURL.path) {
            sidecar = sidecarURL
            do {
                result = try TaxTriageResult.load(from: resultURL)
            } catch {
                throw LoadError.unreadableSidecar(path: sidecarURL.path, detail: "\(error)")
            }
        }
        // Every organism a negative control holds, across all samples whatever the selection, read as the viewer
        // reads them (`loadContaminationRiskOrganisms`).
        let controlIds = TaxTriageControlMatch(
            samples: result?.config.samples ?? [],
            failedSampleIDs: result?.sampleFailures.map(\.sampleID) ?? [],
            databaseSampleIds: sampleIds
        ).controlSampleIds.sorted()
        var contaminationRiskOrganismKeys: Set<String> = []
        var controlMetrics: [TaxTriageMetric] = []
        if !controlIds.isEmpty {
            let controlRows = (try? database.fetchRows(samples: controlIds)) ?? []
            contaminationRiskOrganismKeys = Set(
                controlRows.map { OrganismNameNormalizer.normalizedKey($0.organism) }
            )
            controlMetrics = controlRows.map(metric(from:))
        }
        return TaxTriageExportSource(
            databaseURL: databaseURL,
            sidecarURL: sidecar,
            result: result,
            sampleIds: sampleIds,
            selectedSamples: selected,
            metrics: rows.map(metric(from:)),
            totalReadsByKey: totalReadsByKey,
            uniqueReadsByKey: uniqueReadsByKey,
            contaminationRiskOrganismKeys: contaminationRiskOrganismKeys,
            controlMetrics: controlMetrics
        )
    }
}

// MARK: - Delimited results builder

extension TaxTriageResultsExport {
    /// Delimited export of the database flat table: the rows it shows (Sample Filter, organism search and column
    /// filters applied), in its sort order, each with its own sample's values for the metadata columns it writes
    /// (BIO ruling on 12.32, F3 and F7). The state of the table comes in as values.
    ///
    /// Unique Reads holds the stored database count, normalized by ``ClassifierUniqueReads``, and is empty when the
    /// database stores none.
    ///
    /// Contamination Risk reads Not recorded when `controlsNotRecorded` is true, since the result does not say which
    /// samples were negative controls (BIO ruling BIO-IMPORT-BATCH, item 3). Where the cell would be blank it reads
    /// Not checked when `controlsNotChecked` is true, since a control never ran, cannot be found or may be incomplete.
    public static func buildDelimitedExport(
        rows: [TaxTriageMetric],
        totalReadsByKey: [String: Int],
        uniqueReadsByKey: [String: Int],
        contaminationRiskOrganismKeys: Set<String>,
        controlsNotRecorded: Bool = false,
        controlsNotChecked: Bool = false,
        metadataHeaders: [String],
        metadataValuesBySample: [String: [String]],
        separator: String
    ) -> String {
        var headers = [
            "Sample", "Organism", "TASS Score", "Reads", "Unique Reads", "Coverage", "Confidence",
            "Tax ID", "Rank", "Abundance", "Contamination Risk",
        ]
        headers.append(contentsOf: metadataHeaders)
        var lines = [headers.map { escapeField($0, separator: separator) }.joined(separator: separator)]

        for row in rows {
            let sample = row.sample ?? ""
            let key = "\(sample)\t\(row.organism)"
            let reads = totalReadsByKey[key] ?? row.reads
            let unique = ClassifierUniqueReads.normalized(
                stored: uniqueReadsByKey[key],
                readCount: reads
            )
            let isContaminationRisk = !contaminationRiskOrganismKeys.isEmpty
                && contaminationRiskOrganismKeys.contains(OrganismNameNormalizer.normalizedKey(row.organism))
            var fields: [String] = [
                escapeField(sample, separator: separator),
                escapeField(row.organism, separator: separator),
                String(format: "%.4f", row.tassScore),
                "\(reads)",
                unique.map(String.init) ?? "",
                row.coverageBreadth.map { String(format: "%.2f", $0) } ?? "",
                escapeField(row.confidence ?? "", separator: separator),
                row.taxId.map { "\($0)" } ?? "",
                escapeField(row.rank ?? "", separator: separator),
                row.abundance.map { String(format: "%.6f", $0) } ?? "",
                controlsNotRecorded
                    ? TaxTriageBatchExporter.notRecorded
                    : (isContaminationRisk ? "yes" : (controlsNotChecked ? TaxTriageBatchExporter.notChecked : "")),
            ]
            for value in metadataValuesBySample[sample] ?? [] {
                fields.append(escapeField(value, separator: separator))
            }
            lines.append(fields.joined(separator: separator))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Escapes a field for CSV output.
    private static func escapeField(_ value: String, separator: String) -> String {
        guard separator == "," else { return value }
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return value
    }
}
