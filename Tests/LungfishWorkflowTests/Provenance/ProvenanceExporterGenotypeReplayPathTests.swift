// ProvenanceExporterGenotypeReplayPathTests.swift - The replayed cohort alignment reads every sample's clusters
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// PATHMAPPER-REPLAY-COLLAPSE (backlog-zero lane PATHMAPPER, ruling BIOQ2 Q1). Lane W3A-11 saw the shell script of a
// genotyping run align `$OUTDIR/clusters.fasta` once for each sample: a cohort BAM of one sample's clusters, with no
// warning. Every sample's files share their names in their own folder (`samples/<sample>/clusters.fasta`), and
// `ProvenanceExportPlan.PathMapper` puts the sample folder into a script path only for a name it counts as repeated.
// The probe exports the record of a run over three samples, outside every temporary folder and every `.lungfish`
// project, with different bytes in each sample's files, and reads the clusters paths the minimap2 step of the shell,
// Python and Snakemake exports hands the aligner. It exports the record as the CLI does, written by `ProvenanceWriter`
// as the run's sidecar and read back from it, and repeats W3A-11's fixture, identical bytes in the temporary folder.
// The last test pins the collapse W3A-11 saw, which only the export of a record in memory with no record URL makes.

import XCTest
@testable import LungfishWorkflow

final class ProvenanceExporterGenotypeReplayPathTests: XCTestCase {
    private static let samples = ["S1", "S2", "S3"]
    private static let formats: [ProvenanceExportFormat] = [.shell, .python, .snakemake]
    private var roots: [URL] = []

    override func tearDownWithError() throws {
        for root in roots { try? FileManager.default.removeItem(at: root) }
    }

    /// A new folder in the package's `.build` folder, which lies in no temporary folder and no `.lungfish` project.
    private func outsideRoot() throws -> URL {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Provenance
            .deletingLastPathComponent() // LungfishWorkflowTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent()
        let root = package.appendingPathComponent(".build/provenance-genotype-paths-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        roots.append(root)
        let path = root.resolvingSymlinksInPath().path
        let scratch = [FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path, "/tmp", "/private/tmp",
                       "/var/folders", "/private/var/folders", "/var/tmp", "/private/var/tmp"]
        XCTAssertFalse(scratch.contains { path.hasPrefix($0) }, path)
        XCTAssertNil(ProvenanceExportPlan.PathMapper.projectRoot(of: path), path)
        return root
    }

    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("provenance-genotype-paths-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        roots.append(root)
        return root
    }

    /// The record of a run over three samples, the first `reused` of them taken from their saved checkpoints, written
    /// the way the pipeline writes it (`ProvenanceExporterGenotypeReplayTests.runRecord`). With `distinctBytes` each
    /// sample's reads and clusters hold the sample's name; without it every sample's files hold the same bytes.
    private func runRecord(
        in root: URL, reused: Int, distinctBytes: Bool
    ) throws -> (envelope: ProvenanceEnvelope, request: FullLengthONTMHCGenotypingRunRequest) {
        func file(_ relative: String, _ contents: String) throws -> URL {
            let url = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let samples = Self.samples
        let inputs = try samples.map { sample in
            try file("\(sample).fastq", distinctBytes ? "@r1\nACGT\(sample)\n+\nIIIIII\n" : "@r1\nACGTACGT\n+\nIIIIIIII\n")
        }
        let reference = try file("reference.fasta", ">ref\nACGTACGTACGT\n")
        let request = FullLengthONTMHCGenotypingRunRequest(
            inputFASTQURLs: inputs,
            referenceSourceURL: reference,
            outputDirectory: root.appendingPathComponent("genotype.lungfishgenotype", isDirectory: true),
            outputName: "full-length",
            threads: 2,
            minimumLength: 4,
            maximumLength: 12,
            reuseCompatibleCheckpoints: reused > 0
        )
        let pipeline = FullLengthONTMHCGenotypingPipeline()
        let now = Date()
        var steps: [FullLengthONTMHCProvenanceStep] = []
        var clusters: [URL] = []
        for (index, sample) in samples.enumerated() {
            let clustersURL = try file(
                "genotype.lungfishgenotype/samples/\(sample)/clusters.fasta",
                distinctBytes ? ">c1\nACGT\(sample)\n" : ">c1\nACGTACGT\n"
            )
            clusters.append(clustersURL)
            let savont = FullLengthONTMHCProvenanceStep(
                toolName: "savont", toolVersion: "0.3.0",
                argv: ["savont", "--input", inputs[index].path, "--output", clustersURL.path],
                inputs: [inputs[index]], outputs: [clustersURL], exitStatus: 0, stderr: nil,
                startedAt: now, completedAt: now
            )
            guard index < reused else {
                steps.append(savont)
                continue
            }
            let checkpoint = pipeline.sampleCheckpointURL(for: sample, request: request)
            try FileManager.default.createDirectory(at: checkpoint.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "{}".write(to: checkpoint, atomically: true, encoding: .utf8)
            steps.append(pipeline.sampleCheckpointReuseStep(
                checkpointURL: checkpoint, request: request, result: sampleResult(sample, index: index, step: savont)
            ))
        }
        let bam = try file("genotype.lungfishgenotype/alignments/cohort.bam", "BAM")
        steps.append(FullLengthONTMHCProvenanceStep(
            toolName: "minimap2", toolVersion: "2.28",
            argv: ["minimap2", "-a", "-o", bam.path, reference.path] + clusters.map(\.path),
            inputs: [reference] + clusters, outputs: [bam], exitStatus: 0, stderr: nil,
            startedAt: now, completedAt: now
        ))

        var builder = try ProvenanceRunBuilder(
            workflowName: "lungfish fastq full-length-ont-mhc-genotype",
            workflowVersion: "2026.11.24",
            toolName: "lungfish-cli",
            toolVersion: "2026.11.24"
        )
        .argv(request.argv)
        .durableReplayArgv(request.argv)
        .runtime(ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.24"))
        .input(reference, format: .fasta, role: .reference)
        .output(bam, format: .bam, role: .output)
        for input in inputs {
            builder = try builder.input(input, format: .fastq, role: .input)
        }
        for step in steps {
            builder = builder.step(try step.provenanceStep())
        }
        return (try builder.complete(exitStatus: 0, startedAt: now, endedAt: now), request)
    }

    private func sampleResult(_ sample: String, index: Int, step: FullLengthONTMHCProvenanceStep) -> FullLengthONTMHCSampleResult {
        FullLengthONTMHCSampleResult(
            originalIndex: index,
            processingRank: index,
            sample: sample,
            readCount: 1,
            clustersFASTAURL: step.outputs[0],
            clusterRecords: [],
            genotypeRows: [],
            sampleSummary: FullLengthONTMHCSampleSummary(
                sample: sample, totalInputReads: 1, clusterCount: 1, clusteredReads: 1, assignedReads: 0,
                unmatchedClusters: 0, cdnaClusters: 0, savontPreset: "test", savontStatus: .called,
                savontFallbackReason: nil
            ),
            unmatchedClusters: [],
            cdnaMatchedClusters: [],
            closestMatches: [],
            steps: [step]
        )
    }

    /// The text of the export's main file, from the record in memory, or written as the run's sidecar by
    /// `ProvenanceWriter`, read back from it and exported from it with the result folder as the source, as
    /// `lungfish provenance export <result folder>` does.
    private func export(
        _ record: (envelope: ProvenanceEnvelope, request: FullLengthONTMHCGenotypingRunRequest),
        format: ProvenanceExportFormat, fromSidecar: Bool, in root: URL
    ) throws -> String {
        let folder = root.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        let exporter = ProvenanceExporter(signingProvider: nil)
        let bundle: ProvenanceExportBundle
        if fromSidecar {
            let sidecar = try ProvenanceWriter(signingProvider: nil).write(record.envelope, toSidecar: record.request.provenanceURL)
            let reading = try XCTUnwrap(try ProvenanceEnvelopeReader.read(fromSidecar: sidecar))
            bundle = try exporter.exportBundle(
                reading.envelope, format: format, to: folder, sourceSidecarURL: sidecar,
                sourceRootURL: record.request.outputDirectory, allowUnpinned: true
            )
        } else {
            bundle = try exporter.exportBundle(
                record.envelope, format: format, to: folder, sourceSidecarURL: nil, allowUnpinned: true
            )
        }
        return try String(contentsOf: bundle.primaryArtifactURL, encoding: .utf8)
    }

    /// The clusters paths the minimap2 step hands the aligner, as the export spells each one.
    private func minimap2ClustersPaths(_ text: String, format: ProvenanceExportFormat) -> [String] {
        switch format {
        case .python:
            // `def step_<n>_minimap2():` ... `]))`, one shell token a line.
            guard let start = text.range(of: "_minimap2():") else { return [] }
            let body = text[start.upperBound...]
            let end = body.range(of: "]))")?.lowerBound ?? body.endIndex
            return body[..<end].split(separator: "\n")
                .filter { $0.contains("clusters.fasta") }
                .map { $0.trimmingCharacters(in: .whitespaces) }
        case .snakemake:
            // The minimap2 rule's shell line, each `{input.<key>}` read as the expression its `input:` entry gives,
            // `<key>=<expression>,`, and each literal clusters path as it stands.
            guard let rule = text.components(separatedBy: "\n# Step ")
                .first(where: { $0.split(separator: "\n").first?.contains("minimap2") == true }) else { return [] }
            var section = ""
            var inputs: [String: String] = [:]
            var shell = ""
            for line in rule.split(separator: "\n") {
                if line.hasPrefix("    ") && !line.hasPrefix("        ") {
                    section = line.trimmingCharacters(in: .whitespaces)
                    continue
                }
                if section == "input:", let equals = line.firstIndex(of: "=") {
                    let key = line[..<equals].trimmingCharacters(in: .whitespaces)
                    inputs[key] = String(line[line.index(after: equals)...]).trimmingCharacters(in: CharacterSet(charactersIn: ", "))
                } else if section == "shell:" {
                    shell += line
                }
            }
            let pattern = try? NSRegularExpression(pattern: #"\{input\.(\w+)\}|[^\s"\\']*clusters\.fasta"#)
            let range = NSRange(shell.startIndex..., in: shell)
            return (pattern?.matches(in: shell, range: range) ?? []).compactMap { match in
                if let keyRange = Range(match.range(at: 1), in: shell) {
                    let key = String(shell[keyRange])
                    return key.hasPrefix("clusters") ? inputs[key] ?? key : nil
                }
                return Range(match.range, in: shell).map { String(shell[$0]) }
            }
        default:
            return text.replacingOccurrences(of: "\\\n", with: " ").split(separator: "\n")
                .filter { !$0.hasPrefix("#") && $0.contains("minimap2") }
                .flatMap { $0.split(separator: " ") }
                .filter { $0.contains("clusters.fasta") }
                .map(String.init)
        }
    }

    /// Each export of runs with no reused sample and with two names three different clusters files, one for each
    /// sample, in its minimap2 step.
    private func assertEachSampleReachesTheAlignment(
        root: URL, distinctBytes: Bool, fromSidecar: Bool, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for reused in [0, 2] {
            let record = try runRecord(in: root.appendingPathComponent("reused-\(reused)"), reused: reused, distinctBytes: distinctBytes)
            do {
                for format in Self.formats {
                    let text = try export(record, format: format, fromSidecar: fromSidecar, in: root)
                    let paths = minimap2ClustersPaths(text, format: format)
                    let label = "\(format.rawValue), reused \(reused), \(fromSidecar ? "sidecar" : "in memory"): \(paths)"
                    XCTAssertEqual(paths.count, 3, label + "\n" + text, file: file, line: line)
                    XCTAssertEqual(Set(paths).count, 3, label + "\n" + text, file: file, line: line)
                    for sample in Self.samples {
                        XCTAssertTrue(paths.contains { $0.contains(sample) }, "\(sample) missing. " + label, file: file, line: line)
                    }
                }
            }
        }
    }

    /// The probe: a real record, written by a run whose result folder lies outside every temporary folder and every
    /// project, keeps every sample's clusters in the replayed cohort alignment when it is exported from its sidecar,
    /// the one route the CLI and File > Export Provenance (which runs the CLI) take.
    func testARecordOutsideTempAndProjectsAlignsEverySamplesClustersFromItsSidecar() throws {
        try assertEachSampleReachesTheAlignment(root: try outsideRoot(), distinctBytes: true, fromSidecar: true)
    }

    /// W3A-11's fixture: identical bytes in every sample's files, in the temporary folder.
    func testTheTemporaryFolderFixtureWithIdenticalBytesAlignsEverySamplesClustersFromItsSidecar() throws {
        try assertEachSampleReachesTheAlignment(root: try temporaryRoot(), distinctBytes: false, fromSidecar: true)
    }

    /// What made W3A-11's collapse: neither the temporary folder nor identical bytes, but the export of a record in
    /// memory with no record URL (`sourceSidecarURL: nil`). `ProvenanceReplayArguments` then has no record folder to
    /// cut an output's path below, so it keeps only the file name (`freshTail(of:)`), and the shell and Python scripts
    /// hand the aligner `$OUTDIR/clusters.fasta` once for each sample. No source calls `exportBundle` without a
    /// record URL: the CLI passes the sidecar it read, and the app runs the CLI. A pin, so a fix shows here (S3).
    func testARecordExportedInMemoryWithNoRecordURLSpellsEverySamplesClustersAsOneFile() throws {
        let options = XCTExpectedFailure.Options()
        // Only the collapse is expected: an assertion on the in-memory route. A thrown error or a failed root check
        // stays an unexpected failure.
        options.issueMatcher = { $0.type == .assertionFailure && $0.compactDescription.contains("in memory") }
        XCTExpectFailure(
            "PATHMAPPER-REPLAY-COLLAPSE, the in-memory route: outputs keep only their file name (S3)", options: options
        )
        try assertEachSampleReachesTheAlignment(root: try outsideRoot(), distinctBytes: true, fromSidecar: false)
        try assertEachSampleReachesTheAlignment(root: try temporaryRoot(), distinctBytes: false, fromSidecar: false)
    }
}
