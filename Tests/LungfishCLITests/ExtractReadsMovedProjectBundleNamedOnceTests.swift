// ExtractReadsMovedProjectBundleNamedOnceTests.swift - the refusal on a moved project names each bundle once
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lane W3B-6, probe FLUIDIGM-MOVED-PROJECT-BUNDLE-NAMED-TWICE (S3). The row feared that in a project
// moved as a whole one bundle is listed as counted, found through `inputFiles`, and as unknown, through a stale absolute
// `inputFASTQPaths`, so that the refusal of `extract reads` names it twice (`ReadExtractionService.scoreOrigins`). It was not
// known how real runs write `inputFiles`. A mapping record saved inside a project stores both lists from the project
// (`@/Imports/...`), as the saved records of the upgrade corpus do, and `PortablePath.resolveJSON` resolves both from the
// project the record is in now. So each bundle is found once at its new place. These cases pin that count at one, for the
// record form of a run on bundle payloads and for the Fluidigm form, where the mapper ran on a file written for the run
// outside the project and `inputFiles` names the counted bundle. Each case clones the project, as `cp -c` does on APFS, then
// moves the clone and removes the first copy, and runs `extract reads --by-region` on the moved alignment in process.

import XCTest
import ArgumentParser
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishCLI

final class ExtractReadsMovedProjectBundleNamedOnceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "moved-project-bundle")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A run on the payloads of a counted and a measured bundle, which both lists record, as a saved run record does.
    func testARunOnBundlePayloadsNamesTheCountedBundleOnceAfterTheProjectMoved() async throws {
        let project = try makeProject()
        let counted = project.appendingPathComponent("Imports/counted.lungfishfastq/reads.fastq")
        let measured = project.appendingPathComponent("Imports/measured.lungfishfastq/reads.fastq")
        try saveRecord(in: project, mapperRanOn: [counted, measured], inputFiles: [counted, measured])
        try await assertTheRefusalNamesEachBundleOnce(afterMoving: project)
    }

    /// The Fluidigm form: the mapper ran on a file of counted reads written for the run outside the project, and
    /// `inputFiles` names the counted bundle and its payload beside the measured payload.
    func testAFluidigmRunOnAStagedFileNamesTheCountedBundleOnceAfterTheProjectMoved() async throws {
        let project = try makeProject()
        let bundle = project.appendingPathComponent("Imports/counted.lungfishfastq")
        let measured = project.appendingPathComponent("Imports/measured.lungfishfastq/reads.fastq")
        let staged = root.appendingPathComponent("staged/materialized.fastq")
        try FileManager.default.createDirectory(at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "@u000001;size=18\nACGTACGT\n+\nIIIIIIII\n".write(to: staged, atomically: true, encoding: .utf8)
        try saveRecord(
            in: project, mapperRanOn: [staged, measured],
            inputFiles: [bundle, bundle.appendingPathComponent("reads.fastq"), measured]
        )
        try await assertTheRefusalNamesEachBundleOnce(afterMoving: project)
    }

    // MARK: - The probe

    private func assertTheRefusalNamesEachBundleOnce(
        afterMoving project: URL, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let record = project.appendingPathComponent("Analyses/minimap2-run/mapping-provenance.json")
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: record)) as? [String: Any])
        let storedInputs = (stored["inputFiles"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
        let storedMapperInputs = stored["inputFASTQPaths"] as? [String] ?? []
        for path in storedInputs + storedMapperInputs where path.contains(".lungfishfastq") {
            XCTAssertTrue(path.hasPrefix(PortablePath.projectPrefix), "a bundle path is stored from the project: \(path)", file: file, line: line)
        }

        // Clone, move the clone, and remove the first copy, so no path of the first place is left to find.
        let clone = root.appendingPathComponent("clone/trial.lungfish")
        let moved = root.appendingPathComponent("moved/elsewhere/trial.lungfish")
        for folder in [clone, moved] {
            try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(at: project, to: clone)
        try FileManager.default.moveItem(at: clone, to: moved)
        try FileManager.default.removeItem(at: project)
        let bam = moved.appendingPathComponent("Analyses/minimap2-run/mapped.bam")

        let origins = ReadExtractionService.scoreOrigins(ofAlignment: bam)
        let listed = origins.counted + origins.measured + origins.unknown
        XCTAssertEqual(listed.filter { $0 == "counted.lungfishfastq" }.count, 1, "the counted bundle is listed once: \(origins)", file: file, line: line)
        XCTAssertEqual(origins.counted, ["counted.lungfishfastq"], "\(origins)", file: file, line: line)
        XCTAssertEqual(origins.measured, ["measured.lungfishfastq"], "\(origins)", file: file, line: line)
        XCTAssertEqual(origins.unknown, [], "no bundle of the moved project is missing: \(origins)", file: file, line: line)

        let output = root.appendingPathComponent("out.fastq").path
        let argv = ["--by-region", "--bam", bam.path, "--region", "chr1:1-100", "-o", output]
        var command = try ExtractReadsSubcommand.parse(argv)
        command.testingRawArgs = argv
        do {
            try await command.run()
            XCTFail("the alignment of counted and measured reads was extracted", file: file, line: line)
        } catch {
            let words = ExtractReadsSubcommand.message(for: error)
            XCTAssertTrue(words.contains("built from sequence counts"), "the mix is refused: \(words)", file: file, line: line)
            XCTAssertEqual(
                words.components(separatedBy: "counted.lungfishfastq").count - 1, 1,
                "the refusal names the counted bundle once: \(words)", file: file, line: line
            )
            XCTAssertEqual(
                words.components(separatedBy: "measured.lungfishfastq").count - 1, 1,
                "the refusal names the measured bundle once: \(words)", file: file, line: line
            )
            XCTAssertFalse(words.contains("cannot find"), "no bundle reads as missing: \(words)", file: file, line: line)
        }
    }

    // MARK: - Fixtures

    /// `trial.lungfish` with a counted and a measured bundle of one read each in `Imports`.
    private func makeProject() throws -> URL {
        let project = root.appendingPathComponent("first/trial.lungfish", isDirectory: true)
        for (name, marked) in [("counted", true), ("measured", false)] {
            let bundle = project.appendingPathComponent("Imports/\(name).lungfishfastq", isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let qualities = marked ? "IIIIIIII" : "5555IIII"
            try "@r1\nACGTACGT\n+\n\(qualities)\n".write(
                to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8
            )
            let operation = FASTQDerivativeOperation(kind: .subsampleCount, count: 1)
            try FASTQBundle.saveDerivedManifest(
                FASTQDerivedBundleManifest(
                    name: name, parentBundleRelativePath: ".", rootBundleRelativePath: ".",
                    rootFASTQFilename: "reads.fastq", payload: .full(fastqFilename: "reads.fastq"),
                    lineage: [operation], operation: operation, cachedStatistics: .empty, pairingMode: .singleEnd,
                    qualityScoresArePlaceholders: marked ? true : nil
                ),
                in: bundle
            )
        }
        return project
    }

    /// The mapping folder a run leaves in the project: `mapped.bam` of two bytes beside the run's record.
    private func saveRecord(in project: URL, mapperRanOn: [URL], inputFiles: [URL]) throws {
        let folder = project.appendingPathComponent("Analyses/minimap2-run", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([0x1F, 0x8B]).write(to: folder.appendingPathComponent("mapped.bam"))
        try MappingProvenance(
            mapper: .minimap2,
            modeID: "short-read-default",
            sampleName: "Sample",
            pairedEnd: false,
            threads: 1,
            minimumMappingQuality: 0,
            includeSecondary: true,
            includeSupplementary: true,
            advancedArguments: [],
            inputFASTQURLs: mapperRanOn,
            referenceFASTAURL: project.appendingPathComponent("reference.fa"),
            mapperInvocation: MappingCommandInvocation(label: "minimap2", argv: ["minimap2", "-a"]),
            normalizationInvocations: [],
            mapperVersion: "test",
            samtoolsVersion: "test",
            wallClockSeconds: 1,
            inputFiles: inputFiles.map { LungfishWorkflow.FileRecord(path: $0.path, role: .input) },
            exitStatus: 0
        ).save(to: folder)
    }
}
