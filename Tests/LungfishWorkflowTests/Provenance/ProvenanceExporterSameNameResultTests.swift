// ProvenanceExporterSameNameResultTests.swift - Each sample's same-named result keeps its own path in an exported script
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane PMAP (review W3A-11:64,77). The full-length ONT MHC genotyping pipeline writes every sample's
// clusters under one name, `<output>/samples/<sample>/clusters.fasta`, and its cohort minimap2 step reads all of
// them. The export's path mapper turns a run's results into `results/...`, so a script that lost the sample folder
// would write every sample's clusters to one file and align that one file three times. The probe exports the run
// through `exportBundle`, the route of File > Export Provenance and `lungfish provenance export`, with its outputs
// recorded under three roots: a folder outside any project, as a CLI run writes it (a record outside a `.lungfish`
// project keeps its real paths, `PortablePath.Context.forWriting`); a folder inside a project; and the temporary
// folder, both as an absolute path and as `<workspace>`, the form a record inside a project gives a scratch path.
// Each export reads the record in the result folder, as `lungfish provenance export` passes it. With no record the
// replay names an output by its bare name (`ProvenanceReplayArguments.freshTail`), a shape no export route takes.

import LungfishCore
import XCTest
@testable import LungfishWorkflow

final class ProvenanceExporterSameNameResultTests: XCTestCase {
    private let samples = ["S1", "S2", "S3"]
    /// The reads and the reference, outside any project.
    private let sources = "/Users/someone/reads"

    // MARK: - The record

    /// A 64-character digest unique to `index` and `kind`.
    private func digest(_ index: Int, _ kind: Character) -> String {
        String(repeating: "\(index + 1)", count: 63) + String(kind)
    }

    /// The steps a three-sample run records with its results under `output`: one savont step for each sample,
    /// writing `samples/<sample>/clusters.fasta`, and the cohort alignment of every sample's clusters.
    private func genotypingSteps(output: String) -> [StepExecution] {
        var steps: [StepExecution] = []
        var clusters: [String] = []
        for (index, sample) in samples.enumerated() {
            let reads = "\(sources)/\(sample).fastq"
            let fasta = "\(output)/samples/\(sample)/clusters.fasta"
            clusters.append(fasta)
            steps.append(StepExecution(
                toolName: "savont",
                toolVersion: "0.3.0",
                command: ["savont", "--input", reads, "--output", fasta],
                inputs: [FileRecord(path: reads, sha256: digest(index, "a"), format: .fastq, role: .input)],
                outputs: [FileRecord(path: fasta, sha256: digest(index, "c"), format: .fasta, role: .output)],
                exitCode: 0,
                wallTime: 1
            ))
        }
        let reference = "\(sources)/reference.fasta"
        let bam = "\(output)/alignments/cohort.bam"
        steps.append(StepExecution(
            toolName: "minimap2",
            toolVersion: "2.28",
            command: ["minimap2", "-a", "-o", bam, reference] + clusters,
            inputs: [FileRecord(path: reference, sha256: digest(7, "f"), format: .fasta, role: .reference)]
                + clusters.enumerated().map { FileRecord(path: $0.element, sha256: digest($0.offset, "c"), format: .fasta, role: .input) },
            outputs: [FileRecord(path: bam, sha256: digest(8, "b"), format: .bam, role: .output)],
            exitCode: 0,
            wallTime: 1
        ))
        return steps
    }

    private func envelope(output: String) -> ProvenanceEnvelope {
        let steps = genotypingSteps(output: output)
        var run = WorkflowRun(
            name: "lungfish fastq full-length-ont-mhc-genotype",
            appVersion: "lungfish-cli 2026.11.24",
            hostOS: "macOS 26.6.2 (arm64)"
        )
        run.steps = steps
        return ProvenanceEnvelope(
            workflowName: "lungfish fastq full-length-ont-mhc-genotype",
            toolName: "lungfish-cli",
            steps: steps.map { ProvenanceStep(stepExecution: $0) },
            legacyWorkflowRun: run
        )
    }

    /// The record the pipeline writes in its result folder (`FullLengthONTMHCGenotypingRunRequest.provenanceURL`),
    /// which `lungfish provenance export` passes as the source record (`ProvenanceCommand.exportReport`).
    private func record(in folder: String) -> URL {
        URL(fileURLWithPath: folder).appendingPathComponent(FullLengthONTMHCGenotypingRunRequest.provenanceFilename)
    }

    /// The script the export writes in `format` for the run whose results lie under `output`, read from the record
    /// at `recordURL` (the result folder's record by default).
    private func script(output: String, format: ProvenanceExportFormat, recordURL: URL? = nil) throws -> String {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("same-name-result-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let bundle = try ProvenanceExporter(signingProvider: nil).exportBundle(
            envelope(output: output), format: format, to: folder,
            sourceSidecarURL: recordURL ?? record(in: output), allowUnpinned: true
        )
        return try String(contentsOf: bundle.primaryArtifactURL, encoding: .utf8)
    }

    // MARK: - Reading a script

    /// Every distinct spelling of a sample's clusters in `script`, from the last quote, space or bracket before it.
    private func clusterSpellings(in script: String) -> Set<String> {
        let stops = CharacterSet(charactersIn: " \t\"'()[],{}=\n")
        var spellings = Set<String>()
        for line in script.split(separator: "\n") where !line.hasPrefix("#") {
            for token in String(line).components(separatedBy: stops) where token.hasSuffix("clusters.fasta") {
                spellings.insert(token)
            }
        }
        return spellings
    }

    /// The paths a shell script's savont lines write, and the clusters its cohort line aligns.
    private func shellPaths(_ script: String) -> (written: [String], aligned: [String]) {
        let lines = script.split(separator: "\n").map(String.init)
        let written = lines.filter { $0.hasPrefix("savont ") }.compactMap { line -> String? in
            let tokens = line.split(separator: " ").map(String.init)
            guard let flag = tokens.firstIndex(of: "--output"), flag + 1 < tokens.count else { return nil }
            return tokens[flag + 1]
        }
        let cohort = lines.first { $0.hasPrefix("minimap2 ") && $0.contains("cohort.bam") } ?? ""
        let aligned = cohort.split(separator: " ").map(String.init).filter { $0.hasSuffix("clusters.fasta") }
        return (written, aligned)
    }

    @discardableResult
    private func assertShellKeepsEverySample(
        output: String, recordURL: URL? = nil, file: StaticString = #filePath, line: UInt = #line
    ) throws -> String {
        let text = try script(output: output, format: .shell, recordURL: recordURL)
        let paths = shellPaths(text)
        XCTAssertEqual(paths.written.count, 3, "one savont line for each sample\n\(text)", file: file, line: line)
        XCTAssertEqual(Set(paths.written).count, 3, "each sample's clusters go to their own path: \(paths.written)\n\(text)", file: file, line: line)
        XCTAssertEqual(paths.aligned.count, 3, "the cohort line aligns three clusters files\n\(text)", file: file, line: line)
        XCTAssertEqual(Set(paths.aligned).count, 3, "the cohort line names three distinct files: \(paths.aligned)", file: file, line: line)
        XCTAssertEqual(Set(paths.aligned), Set(paths.written), "the cohort line reads the files the savont lines wrote", file: file, line: line)
        return text
    }

    // MARK: - (a) A folder outside any project, as a CLI run records it

    func testShellKeepsEachSampleFolderForResultsOutsideAProject() throws {
        let text = try assertShellKeepsEverySample(output: "/Users/someone/runs/mhc-out")
        XCTAssertTrue(text.contains("$OUTDIR/samples/S1/clusters.fasta"), text)
    }

    func testPythonNextflowAndSnakemakeKeepEachSampleFolderForResultsOutsideAProject() throws {
        for format in [ProvenanceExportFormat.python, .nextflow, .snakemake] {
            let text = try script(output: "/Users/someone/runs/mhc-out", format: format)
            let spellings = clusterSpellings(in: text)
            XCTAssertGreaterThanOrEqual(spellings.count, 3, "\(format): one spelling for each sample: \(spellings)\n\(text)")
            XCTAssertFalse(spellings.contains("clusters.fasta"), "\(format): a bare name drops the sample: \(spellings)")
        }
    }

    // MARK: - (b) A folder inside a project

    /// The replay writes below its own folder what the run wrote below the record's folder, so the sample folders stay.
    func testShellKeepsEachSampleFolderForResultsInsideAProject() throws {
        let text = try assertShellKeepsEverySample(output: "/Users/someone/Study.lungfish/Analyses/mhc-out")
        XCTAssertTrue(text.contains("$OUTDIR/samples/S1/clusters.fasta"), text)
    }

    // MARK: - (c) The temporary folder, absolute and as `<workspace>`

    func testShellKeepsEachSampleFolderForResultsInTheTemporaryFolder() throws {
        try assertShellKeepsEverySample(output: "/private/var/folders/xy/abc123/T/mhc-out")
    }

    /// A record inside a project spells a scratch path `<workspace>/...`; the record itself stays in the project.
    func testShellKeepsEachSampleFolderForResultsInAWorkspace() throws {
        let text = try assertShellKeepsEverySample(
            output: "\(PortablePath.workspacePlaceholder)/mhc-out",
            recordURL: record(in: "/Users/someone/Study.lungfish/Analyses/mhc-out")
        )
        XCTAssertTrue(text.contains("$OUTDIR/S1/clusters.fasta"), text)
    }
}
