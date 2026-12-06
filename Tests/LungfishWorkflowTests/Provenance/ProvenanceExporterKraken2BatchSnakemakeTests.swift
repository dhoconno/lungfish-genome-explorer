// ProvenanceExporterKraken2BatchSnakemakeTests.swift - A Snakefile of a saved Kraken2 batch names no project file as an output
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane SMKLOSS (review PMWALK item 2, check SMKLOSS). Snakemake deletes a job's existing outputs before
// the job runs and logs nothing. A Snakefile exported from a saved Kraken2 batch record declared the project's own
// result files (each sample's classification.kreport, the Bracken files, kraken2.sqlite) as `output:`, so a replay run
// in the project deleted them: 7 reports on a copy of the walk project with Snakemake 9.25.2. The record below is
// written the way `MetagenomicsBatchProvenanceWriterTests` writes a batch with its build-db step: a sample record from
// the classifier, the build-db record in the batch folder, then the batch rollup. The export reads it from disk, as
// `lungfish provenance export` does.

import XCTest
@testable import LungfishWorkflow

final class ProvenanceExporterKraken2BatchSnakemakeTests: XCTestCase {
    private var roots: [URL] = []

    override func tearDown() {
        for root in roots { try? FileManager.default.removeItem(at: root) }
        roots.removeAll()
        super.tearDown()
    }

    // MARK: - The record

    /// Writes a one-sample Kraken2 and Bracken batch with its kraken2.sqlite in `Study.lungfish/Analyses/kraken2-batch-1`
    /// and returns the batch folder.
    private func savedBatchRecord() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("smkloss-\(UUID().uuidString)", isDirectory: true)
        roots.append(root)
        let project = root.appendingPathComponent("Study.lungfish", isDirectory: true)
        let batchRoot = project.appendingPathComponent("Analyses/kraken2-batch-1", isDirectory: true)
        let sampleDirectory = batchRoot.appendingPathComponent("SampleA", isDirectory: true)
        let readsDirectory = project.appendingPathComponent("Imports/SampleA.lungfishfastq", isDirectory: true)
        for directory in [sampleDirectory, readsDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let inputURL = readsDirectory.appendingPathComponent("SampleA.fastq")
        let krakenURL = sampleDirectory.appendingPathComponent("classification.kraken")
        let reportURL = sampleDirectory.appendingPathComponent("classification.kreport")
        let brackenURL = sampleDirectory.appendingPathComponent("classification.bracken")
        let brackenReportURL = sampleDirectory.appendingPathComponent("classification.bracken.kreport")
        let summaryURL = batchRoot.appendingPathComponent("classification-batch-summary.tsv")
        let sqliteURL = batchRoot.appendingPathComponent("kraken2.sqlite")
        try "@read\nACGT\n+\nIIII\n".write(to: inputURL, atomically: true, encoding: .utf8)
        try "C\tread\t2\t4\t2:1\n".write(to: krakenURL, atomically: true, encoding: .utf8)
        try "100.00\t1\t1\tG\t2\tBacteria\n".write(to: reportURL, atomically: true, encoding: .utf8)
        try "name\ttaxonomy_id\nBacteria\t2\n".write(to: brackenURL, atomically: true, encoding: .utf8)
        try "100.00\t1\t1\tG\t2\tBacteria\n".write(to: brackenReportURL, atomically: true, encoding: .utf8)
        try "sample_id\tstatus\nSampleA\tok\n".write(to: summaryURL, atomically: true, encoding: .utf8)
        try Data("sqlite fixture".utf8).write(to: sqliteURL)

        let database = "/data/databases/kraken2/viral"
        let input = try ProvenanceFileDescriptor.file(url: inputURL, format: .fastq, role: .input)
        let kraken = try ProvenanceFileDescriptor.file(url: krakenURL, format: .text, role: .output)
        let report = try ProvenanceFileDescriptor.file(url: reportURL, format: .text, role: .report)
        let bracken = try ProvenanceFileDescriptor.file(url: brackenURL, format: .text, role: .output)
        let brackenReport = try ProvenanceFileDescriptor.file(url: brackenReportURL, format: .text, role: .report)
        let runtime = ProvenanceRuntimeIdentity(
            appVersion: "Lungfish classification test",
            operatingSystemVersion: "macOS test",
            architecture: "arm64",
            condaEnvironment: "kraken2"
        )
        let classificationStep = ProvenanceStep(
            toolName: "kraken2",
            toolVersion: "2.17.1",
            argv: [
                "kraken2", "--db", database, "--threads", "4", "--confidence", "0.2",
                "--output", krakenURL.path, "--report", reportURL.path, inputURL.path,
            ],
            runtimeIdentity: runtime,
            inputs: [input],
            outputs: [kraken, report],
            exitStatus: 0,
            wallTimeSeconds: 2
        )
        let brackenStep = ProvenanceStep(
            toolName: "bracken",
            toolVersion: "3.1",
            argv: [
                "bracken", "-d", database, "-i", reportURL.path, "-o", brackenURL.path,
                "-w", brackenReportURL.path, "-r", "150", "-l", "S", "-t", "10",
            ],
            runtimeIdentity: ProvenanceRuntimeIdentity(condaEnvironment: "bracken"),
            inputs: [report],
            outputs: [bracken, brackenReport],
            exitStatus: 0,
            wallTimeSeconds: 1,
            dependsOn: [classificationStep.id]
        )
        let sampleEnvelope = ProvenanceEnvelope(
            createdAt: Date(timeIntervalSince1970: 100),
            workflowName: "Metagenomics Classification",
            workflowVersion: "Lungfish classification test",
            toolName: "kraken2",
            toolVersion: "2.17.1",
            tool: ProvenanceToolIdentity(name: "kraken2", version: "2.17.1", kind: "cli"),
            argv: classificationStep.argv,
            runtimeIdentity: runtime,
            files: [input, kraken, report, bracken, brackenReport],
            output: report,
            outputs: [kraken, report, bracken, brackenReport],
            steps: [classificationStep, brackenStep],
            wallTimeSeconds: 3,
            exitStatus: 0
        )
        try ProvenanceWriter(signingProvider: nil).write(sampleEnvelope, to: sampleDirectory)

        let manifest = ClassificationBatchResultManifest(
            header: MetagenomicsBatchManifestHeader(schemaVersion: 2, createdAt: Date(timeIntervalSince1970: 90), sampleCount: 1),
            goal: "profile",
            databaseName: "Viral",
            databaseVersion: "2026-07",
            summaryTSV: summaryURL.lastPathComponent,
            samples: [
                MetagenomicsBatchSampleRecord(
                    sampleId: "SampleA",
                    resultDirectory: sampleDirectory.lastPathComponent,
                    inputFiles: [inputURL.path],
                    isPairedEnd: false,
                    status: "ok"
                ),
            ],
            completedCount: 1,
            degradedCount: 0,
            failedCount: 0
        )
        try MetagenomicsBatchResultStore.saveClassification(manifest, to: batchRoot)

        let sqlite = try ProvenanceFileDescriptor.file(url: sqliteURL, format: .sqlite, role: .output)
        let buildDbArgv = ["lungfish-cli", "build-db", "kraken2", batchRoot.path, "--force", "--sample-dir", sampleDirectory.path]
        let buildDbStep = ProvenanceStep(
            toolName: "lungfish build-db kraken2",
            toolVersion: "Lungfish CLI test",
            argv: buildDbArgv,
            inputs: [report, bracken, brackenReport],
            outputs: [sqlite],
            exitStatus: 0,
            wallTimeSeconds: 1
        )
        let buildDbEnvelope = ProvenanceEnvelope(
            createdAt: Date(timeIntervalSince1970: 103),
            workflowName: "lungfish build-db kraken2",
            workflowVersion: "Lungfish CLI test",
            toolName: "lungfish build-db kraken2",
            toolVersion: "Lungfish CLI test",
            tool: ProvenanceToolIdentity(name: "lungfish build-db kraken2", version: "Lungfish CLI test", kind: "cli"),
            argv: buildDbArgv,
            files: [report, bracken, brackenReport, sqlite],
            output: sqlite,
            outputs: [sqlite],
            steps: [buildDbStep],
            wallTimeSeconds: 1,
            exitStatus: 0
        )
        try ProvenanceWriter(signingProvider: nil).write(buildDbEnvelope, to: batchRoot)

        try MetagenomicsBatchProvenanceWriter.writeClassificationBatchProvenance(
            batchRoot: batchRoot,
            manifest: manifest,
            summaryURL: summaryURL,
            sqliteURL: sqliteURL,
            command: ["LungfishApp", "classification-batch", "--output", batchRoot.path]
        )
        return batchRoot
    }

    /// The Snakefile `lungfish provenance export --format snakemake` writes for the saved batch record.
    private func exportedSnakefile() throws -> String {
        let batchRoot = try savedBatchRecord()
        let envelope = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: batchRoot))
        let folder = try XCTUnwrap(roots.last).appendingPathComponent("export", isDirectory: true)
        let bundle = try ProvenanceExporter(signingProvider: nil).exportBundle(
            envelope, format: .snakemake, to: folder,
            sourceSidecarURL: batchRoot.appendingPathComponent(".lungfish-provenance.json"), allowUnpinned: true
        )
        return try String(contentsOf: bundle.primaryArtifactURL, encoding: .utf8)
    }

    // MARK: - Reading a Snakefile

    /// Each rule's name with the lines of its `output:` block and its shell line.
    private func rules(of snakefile: String) -> [(name: String, outputs: [String], shell: String)] {
        snakefile.components(separatedBy: "\nrule ").dropFirst().map { chunk in
            let lines = chunk.components(separatedBy: "\n")
            let name = String(lines[0].dropLast())
            var section = ""
            var outputs: [String] = []
            var shell = ""
            for line in lines.dropFirst() {
                if line.hasPrefix("    ") && !line.hasPrefix("        ") {
                    section = line.trimmingCharacters(in: .whitespaces)
                } else if section == "output:", line.hasPrefix("        ") {
                    outputs.append(line.trimmingCharacters(in: .whitespaces))
                } else if section == "shell:", line.hasPrefix("        ") {
                    shell += line
                }
            }
            return (name, outputs, shell)
        }
    }

    /// The word after `flag` in a shell line, with its quotes.
    private func word(after flag: String, in shell: String) -> String? {
        guard let range = shell.range(of: flag + " ") else { return nil }
        return shell[range.upperBound...].split(separator: " ").first.map(String.init)
    }

    // MARK: - Tests

    func testNoRuleDeclaresAProjectFileAsAnOutput() throws {
        let snakefile = try exportedSnakefile()
        let all = rules(of: snakefile).filter { $0.name != "all" }
        let outputs = all.flatMap(\.outputs)
        for name in ["classification.kreport", "classification.bracken", "classification.bracken.kreport", "kraken2.sqlite"] {
            XCTAssertTrue(outputs.contains { $0.hasSuffix("/\(name)\",") }, "some rule makes \(name): \(outputs)\n\(snakefile)")
        }
        for output in outputs {
            XCTAssertFalse(output.contains("project("), "a project file is an output, which Snakemake deletes first: \(output)")
            XCTAssertFalse(output.contains("config.get(\"project\""), "the project is an output: \(output)")
            XCTAssertTrue(output.contains("=\"results/"), "an output lies below results/: \(output)")
        }
    }

    func testKraken2ReportAndEveryOutputPlaceholderWriteBelowResults() throws {
        let snakefile = try exportedSnakefile()
        let kraken2 = try XCTUnwrap(rules(of: snakefile).first { $0.name.hasPrefix("kraken2_") }, snakefile)
        let report = try XCTUnwrap(word(after: "--report", in: kraken2.shell), kraken2.shell)
        XCTAssertFalse(report.contains("{config[project]}"), "kraken2 writes its report into the project: \(report)")
        XCTAssertTrue(
            report.hasPrefix("results/") || report.hasPrefix("\\\"{output."),
            "kraken2 writes its report below results/: \(report)\n\(kraken2.shell)"
        )
        for rule in rules(of: snakefile) {
            for output in rule.outputs {
                let key = String(output.prefix { $0 != "=" })
                guard rule.shell.contains("{output.\(key)}") else { continue }
                XCTAssertTrue(output.contains("=\"results/"), "rule \(rule.name) writes {output.\(key)} as \(output)")
            }
        }
        XCTAssertFalse(
            snakefile.contains("{config[project]}/Analyses/kraken2-batch-1/SampleA/classification.kreport"),
            "a shell line writes the sample's report in the project\n\(snakefile)"
        )
    }

    /// The walk's kraken2_17 wrote `--report "{output.classification_kreport}"`, a project path, because its report
    /// lay outside the record's folder, where the replay rule leaves a word as recorded. The Kraken2 and Bracken run of
    /// `ProvenanceMethodsSentenceTests` has no record folder at all, so every word stays as recorded.
    func testAKraken2RunWithNoRecordFolderWritesItsReportBelowResults() throws {
        let snakefile = ProvenanceExporter(signingProvider: nil).exportSnakemake(ProvenanceMethodsSentenceTests.krakenBrackenRun())
        let rules = rules(of: snakefile)
        let kraken2 = try XCTUnwrap(rules.first { $0.name.hasPrefix("kraken2_") }, snakefile)
        let report = try XCTUnwrap(word(after: "--report", in: kraken2.shell), kraken2.shell)
        XCTAssertEqual(report, "\\\"{output.classification_kreport}\\\"", kraken2.shell)
        XCTAssertTrue(
            kraken2.outputs.contains("classification_kreport=\"results/Analyses/kraken2-1/classification.kreport\","),
            "kraken2 writes its report below results/: \(kraken2.outputs)\n\(snakefile)"
        )
        for output in rules.flatMap(\.outputs) {
            XCTAssertFalse(output.contains("project("), "a project file is an output, which Snakemake deletes first: \(output)")
        }
        let bracken = try XCTUnwrap(rules.first { $0.name.hasPrefix("bracken_") }, snakefile)
        XCTAssertTrue(bracken.shell.contains("-i \\\"{input.classification_kreport}\\\""), bracken.shell)
        XCTAssertTrue(snakefile.contains("        classification_kreport=\"results/Analyses/kraken2-1/classification.kreport\",\n    output:"),
                      "Bracken reads the report kraken2 wrote: \(bracken)\n\(snakefile)")
    }

    /// The one Snakemake renderer serves every pipeline. Each family with an export fixture names no project file as an
    /// output: EsViritu, genotyping and variant calling (TaxTriage, NAO-MGS and RNA-seq have no Snakemake export test).
    func testEveryFamilyFixtureNamesNoProjectFileAsAnOutput() {
        let families: [(String, WorkflowRun)] = [
            ("EsViritu", ProvenanceMethodsSentenceTests.esVirituRun()),
            ("genotyping", ProvenanceMethodsSentenceTests.genotypeMappingRun()),
            ("variants", ProvenanceMethodsSentenceTests.variantCallerRun()),
        ]
        for (family, run) in families {
            let snakefile = ProvenanceExporter(signingProvider: nil).exportSnakemake(run)
            let outputs = rules(of: snakefile).flatMap(\.outputs)
            XCTAssertFalse(outputs.isEmpty || outputs.contains { $0.contains("project(") }, "\(family): \(outputs)\n\(snakefile)")
        }
    }
}
