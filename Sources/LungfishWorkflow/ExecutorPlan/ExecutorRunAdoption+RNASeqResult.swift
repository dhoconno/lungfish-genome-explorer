// ExecutorRunAdoption+RNASeqResult.swift - The counts adopt's result: the writer's request with the plan's route and the
// run's salmon facts, its record, and the entries `import rnaseq --adopt` runs (Phase 5.3 lane EX-ADOPT M2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension ExecutorRunAdoption {
    /// Adopts a returned folder or batch as one RNA-seq result in the project's `Analyses/` and returns its folder.
    /// `storageRoot` nil reads the configured location. Every refusal comes before any file is written. `warn` takes each
    /// warning the record keeps, such as reads that do not look unstranded, once the result is written. `note` takes each
    /// line that is no warning, such as where the per-sample UMI report is (RNASEQ-UMI-REPORT-NOTE-AS-WARNING).
    package static func adoptCounts(
        resultFolder: URL, projectDirectory: URL, name: String, storageRoot: URL? = nil, eventsOn: Bool = false,
        genomes: [String] = [], warn: (String) -> Void = { _ in }, note: (String) -> Void = { _ in }
    ) throws -> URL {
        try adoptCounts(
            resultFolder: resultFolder, projectDirectory: projectDirectory, name: name, storageRoot: storageRoot,
            eventsOn: eventsOn, genomes: genomes, policy: .release, provenanceWriter: ProvenanceWriter(), warn: warn, note: note
        )
    }

    static func adoptCounts(
        resultFolder: URL, projectDirectory: URL, name: String, storageRoot: URL?, eventsOn: Bool = false, genomes: [String] = [],
        policy: ExecutorAdoptPolicy, provenanceWriter: ProvenanceWriter, warn: (String) -> Void = { _ in },
        note: (String) -> Void = { _ in }
    ) throws -> URL {
        let started = Date()
        let root = storageRoot ?? ManagedStorageConfigStore().currentLocation().rootURL
        let adoption = try prepareCounts(resultFolder, storageRoot: root, name: name, genomes: genomes, policy: policy)
        let analyses = projectDirectory.appendingPathComponent("Analyses", isDirectory: true)
        let resultURL = AnalysesFolder.batchSampleFileURL(named: name, extension: "lungfishrnaseq", in: analyses)
        let argv = [CLICommandIdentity.executableName] + countsCLIArguments(
            resultFolder: resultFolder, projectDirectory: projectDirectory, name: name, storageRoot: storageRoot, eventsOn: eventsOn, genomes: genomes
        )
        let envelope = try countsEnvelope(
            adoption, argv: argv, resultFolder: resultFolder, projectDirectory: projectDirectory, result: resultURL, started: started
        )
        try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
        try RNASeqResultWriter(provenanceWriter: provenanceWriter).write(adoption.request, to: resultURL, envelope: envelope)
        // The use holds the sha256 of the result's record, so it comes after the result, and a failure of it leaves a true result.
        do {
            _ = try ReferenceSetOwner(storageRoot: root).recordUse(of: adoption.setURL, resultFolder: resultURL)
        } catch {
            warn(ReferenceSetOwner.unrecordedUseWords(of: adoption.setURL, error: error))
        }
        adoption.warnings.forEach(warn)
        writeUMIReport(adoption, into: resultFolder, warn: warn, note: note)
        return resultURL
    }

    static let umiReportName = "UMIPlanReport.tsv"

    /// A UMI adopt leaves the per-sample report of `UMIPlanReport`, one row a sample it adopted, in `folder`, the folder the
    /// person adopted from, whose `home` files the rows read (UMI-REPORT-NOT-IN-CLI). It comes after the result, so a
    /// refused batch and `--dry-run` write none, and a failure of it leaves a true result and warns. `note` says which file,
    /// and `warn` says which file could not be written.
    static func writeUMIReport(
        _ adoption: ExecutorCountsAdoption, into folder: URL, warn: (String) -> Void, note: (String) -> Void = { _ in }
    ) {
        guard adoption.samples[0].umiCounts != nil else { return }
        let url = folder.appendingPathComponent(umiReportName)
        do {
            let rows = try adoption.samples.map { try UMIPlanReport.row(sample: $0.name, result: $0.run.folder) }
            try DurableReplace.replace(Data(UMIPlanReport.tsv(rows).utf8), named: umiReportName, in: folder)
            note("The per-sample UMI report is in \(url.path).")
        } catch {
            warn("The result was written, but Lungfish could not write the per-sample UMI report \(url.path) (\(error.localizedDescription)).")
        }
    }

    /// Every check and read of the adopt with nothing written (`--dry-run`), and the folder name the result would take.
    /// `warn` takes each warning the adopt would keep.
    package static func dryRunCounts(
        resultFolder: URL, projectDirectory: URL, name: String, storageRoot: URL? = nil, genomes: [String] = [], warn: (String) -> Void = { _ in }
    ) throws -> String {
        let root = storageRoot ?? ManagedStorageConfigStore().currentLocation().rootURL
        try prepareCounts(resultFolder, storageRoot: root, name: name, genomes: genomes, policy: .release).warnings.forEach(warn)
        let analyses = projectDirectory.appendingPathComponent("Analyses", isDirectory: true)
        return AnalysesFolder.batchSampleFileURL(named: name, extension: "lungfishrnaseq", in: analyses)
            .lastPathComponent
    }

    /// The argv of `lungfish-cli import rnaseq <folder> --adopt` after the executable, the command the record names.
    package static func countsCLIArguments(
        resultFolder: URL, projectDirectory: URL, name: String, storageRoot: URL?, eventsOn: Bool, genomes: [String] = []
    ) -> [String] {
        var arguments = [
            "import", "rnaseq", resultFolder.standardizedFileURL.path, "--adopt",
            "--project", projectDirectory.standardizedFileURL.path, "--name", name,
        ]
        for genome in genomes { arguments += ["--genome", genome] }
        if let storageRoot { arguments += ["--storage-root", storageRoot.standardizedFileURL.path] }
        if eventsOn { arguments += ["--format", "json"] }
        return arguments
    }

    /// The writer's request as `rnaseq quant` makes it: gene sums by the set's transcript table, the set's genes and
    /// not-host ids, salmon's files as written, and the plan's route with the run's facts that the Mac route records
    /// under the same keys, read from the salmon files.
    static func countsRequest(
        name: String, samples: [ExecutorCountsAdoptedSample], set: ReferenceSetOutcome
    ) throws -> RNASeqResultWriter.Request {
        if samples[0].starCounts != nil { return try starCountsRequest(name: name, samples: samples, set: set) }
        if samples[0].umiCounts != nil { return try umiCountsRequest(name: name, samples: samples, set: set) }
        let folders = samples.compactMap(\.salmonFolder)
        let route = samples[0].run.route
        let pairs = set.manifest.derived.transcriptGenes.path
        let genes = try SalmonQuantFolderReader.geneCounts(folders, tx2gene: try SalmonTx2Gene.read(set.url.appendingPathComponent(pairs)))
        let transcripts = try SalmonQuantFolderReader.transcriptCounts(folders)
        let salmon = try SalmonQuantFolderReader.route(folders, tx2geneName: nil)
        guard salmon.toolVersion == route.toolVersion else {
            throw refusal(
                "pipeline.route.toolVersion",
                "salmon states version \(salmon.toolVersion) in meta_info.json, and the plan counts with salmon \(route.toolVersion)."
            )
        }
        var settings = route.settings
        for (key, value) in try salmonRunFacts(folders, salmon: salmon) { settings[key] = value }
        // Each plan states its own sample's words; the route states how the result's samples were counted, with the
        // one writer `rnaseq quant` uses (ruling ARCH-ADOPT-ROUTE items 1 and 3).
        settings["duplicates"] = SalmonQuantRecordLines.duplicatesSetting(samples.map(\.duplicates))
        let genesURL = set.url.appendingPathComponent(set.manifest.derived.genes.path)
        let referenceSet = samples[0].run.pipeline.referenceSet
        return RNASeqResultWriter.Request(
            name: name, modality: .bulk, origin: .init(kind: .quantified, tool: route.tool, toolVersion: route.toolVersion),
            route: .init(id: route.id, tool: route.tool, toolVersion: route.toolVersion, settings: settings),
            referenceSet: .init(id: referenceSet.id, layout: referenceSet.layout == .deposit ? .deposit : .lge),
            samples: try RNASeqSampleSheet.match(nil, fileIDs: folders.map(\.sample), byRun: true).records,
            genes: .referenceSetTable(url: genesURL, keeping: genes.rows.map(\.id)),
            counts: [
                .init(rows: .gene, column: .default, unit: .estimated, table: genes),
                .init(rows: .transcript, column: .default, unit: .estimated, table: transcripts),
            ],
            sourceFiles: SalmonQuantFolderReader.sourceFiles(folders), notHost: try SalmonQuantRoute.notHostIDs(genesURL),
            quality: SalmonQuantFolderReader.qualityTable(folders))
    }

    /// The Mac route's run facts (`SalmonQuantRoute+Record.swift`, `writerRequest`): `detectedLibraryType`, the three
    /// bias flags as on or off, and the index hashes, here from each folder's `meta_info.json`. Two samples whose
    /// index hashes differ are refused, since their counts would join two indexes in one table.
    static func salmonRunFacts(_ folders: [SalmonQuantFolder], salmon: RNASeqResultManifest.Route) throws -> [String: String] {
        func onOff(_ key: String) -> String {
            switch salmon.settings[key] {
            case "false": return "off"
            case "true": return "on"
            default: return RNASeqImportFacts.notRecorded
            }
        }
        var facts = [
            "detectedLibraryType": salmon.settings["libraryType"] ?? RNASeqImportFacts.notRecorded,
            "seqBias": onOff("seqBiasCorrect"), "gcBias": onOff("gcBiasCorrect"), "posBias": onOff("posBiasCorrect"),
        ]
        if let warning = salmon.settings["libraryStrandWarning"] { facts["libraryStrandWarning"] = warning }
        let hashes = [
            ("index_seq_hash", "indexSeqHash", true), ("index_name_hash", "indexNameHash", true),
            ("index_decoy_seq_hash", "indexDecoySeqHash", false), ("index_decoy_name_hash", "indexDecoyNameHash", false),
        ]
        for (column, key, always) in hashes {
            let values = Set(folders.map { $0.quality.indexHashes[column] })
            guard values.count <= 1 else { throw RNASeqImportError.routesDiffer("index (\(column))") }
            if let value = values.first ?? nil {
                facts[key] = value
            } else if always {
                facts[key] = RNASeqImportFacts.notRecorded
            }
        }
        return facts
    }
}
