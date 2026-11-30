// FASTQSameStemRunningLineTests.swift - The running lines name the folder a dataset is given
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3-6, row SAME-STEM-RUNNING-LINE-WORDS. A run of several datasets writes each one under
// `<run>/<folder>`, and two datasets with one name get `reads` and `reads-2` (FASTQSameStemInputsTests). The two lines
// that say which dataset is running named the dataset's stem, so both datasets read `reads`: the tool phase said
// `sample 2 of 2 — reads` and the import said `Importing reads (2 of 2)…`. They now name the folder.
//
// This is the stand-in and needs no tool. It shares the stand-ins of FASTQGroupedRunMaterializedInputsTests.

import Darwin
import Foundation
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// Stands in for the resolver of an input that needs no materializing.
private struct IdentityInputResolver: FASTQOperationInputResolving {
    func resolve(
        request: FASTQOperationLaunchRequest,
        tempDirectory: URL
    ) async throws -> FASTQOperationLaunchRequest {
        request
    }
}

/// Stands in for the writer that makes a bundle of an output, which is not what these tests look at.
private struct StandInBundleWriter: FASTQOutputBundleWriting {
    func importFASTQOutput(
        sourceURL: URL,
        bundleURL: URL,
        originalRequest: FASTQOperationLaunchRequest,
        sourceInputURL: URL?,
        progress: FASTQOperationImportProgressHandler?
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        return bundleURL
    }
}

/// The lines a run reports. The handlers are `@Sendable`, so the lines sit behind a lock.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ line: String) {
        lock.lock()
        stored.append(line)
        lock.unlock()
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

final class FASTQSameStemRunningLineTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        // The physical path (/private/var, not /var), so the paths the run and the importer compare agree.
        let made = try TestTempDirectory.make(prefix: "same-stem-running-line")
        let physical = try XCTUnwrap(realpath(made.path, nil))
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// A reads bundle `<folder>/reads.lungfishfastq` of one read in the project.
    private func makeReadsBundle(in folder: String) throws -> URL {
        let parent = root.appendingPathComponent("Project.lungfish/\(folder)", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let bundle = try FASTQOperationTestHelper.makeBundle(named: "reads", in: parent)
        try FASTQOperationTestHelper.writeSyntheticFASTQ(to: bundle.fastqURL, readCount: 1, readLength: 60, idPrefix: folder)
        return bundle.bundleURL
    }

    private func lengthFilter(_ inputs: [URL]) -> FASTQOperationLaunchRequest {
        .derivative(request: .lengthFilter(min: 1, max: nil), inputURLs: inputs, outputMode: .perInput)
    }

    /// Runs `inputs` through the service, with a command that writes the output it is told to, and returns the lines
    /// the run reported.
    private func linesOfRun(_ inputs: [URL]) async throws -> [String] {
        let runner = StandInCommandRunner { invocation, _ in
            let flag = try XCTUnwrap(invocation.arguments.firstIndex(of: "-o"), "\(invocation.arguments)")
            let output = URL(fileURLWithPath: invocation.arguments[flag + 1])
            try FASTQOperationTestHelper.writeSyntheticFASTQ(to: output, readCount: 1, readLength: 20)
            return FASTQCLIExecutionResult(outputURLs: [])
        }
        let service = FASTQOperationExecutionService(inputResolver: IdentityInputResolver(), commandRunner: runner)
        let log = ProgressLog()
        _ = try await service.execute(
            request: lengthFilter(inputs),
            workingDirectory: root.appendingPathComponent("Project.lungfish/Analyses", isDirectory: true),
            progress: { _, message in log.add(message) }
        )
        return log.lines
    }

    /// The tool phase says which dataset of the run is going. Two datasets named `reads` read `reads` and `reads-2`.
    func testTheRunningLineNamesTheFolderOfASecondDatasetWithOneName() async throws {
        let lines = try await linesOfRun([try makeReadsBundle(in: "a"), try makeReadsBundle(in: "b")])
        let running = lines.filter { $0.contains(" of 2 \u{2014} ") }
        guard running.count == 2 else {
            return XCTFail("Expected one running line for each dataset, got \(lines)")
        }
        XCTAssertTrue(running[0].hasSuffix("sample 1 of 2 \u{2014} reads"), running[0])
        XCTAssertTrue(running[1].hasSuffix("sample 2 of 2 \u{2014} reads-2"), running[1])
    }

    /// One dataset writes the run folder itself and has no folder of its own, so its line keeps its name.
    func testOneDatasetKeepsItsNameInTheRunningLine() async throws {
        let lines = try await linesOfRun([try makeReadsBundle(in: "a")])
        let running = lines.filter { $0.hasSuffix(": reads") }
        XCTAssertEqual(running.count, 1, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("sample ") }, "\(lines)")
    }

    /// The import says which output of the run is being made a bundle, with the same two names.
    func testTheImportLineNamesTheFolderOfASecondDatasetWithOneName() async throws {
        let inputs = [try makeReadsBundle(in: "a"), try makeReadsBundle(in: "b")]
        let staging = root.appendingPathComponent("Project.lungfish/Analyses/cli-output-test", isDirectory: true)
        var outputs: [URL] = []
        for folder in ["reads", "reads-2"] {
            let directory = staging.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let output = directory.appendingPathComponent("reads-length-filter.fastq")
            try FASTQOperationTestHelper.writeSyntheticFASTQ(to: output, readCount: 1, readLength: 20)
            outputs.append(output)
        }
        let importer = BundleFASTQOperationImporter(
            destinationDirectory: root.appendingPathComponent("Project.lungfish", isDirectory: true),
            fastqBundleWriter: StandInBundleWriter()
        )
        let log = ProgressLog()

        _ = try await importer.importOutputs(
            at: outputs,
            forResolvedRequest: lengthFilter(inputs),
            originalRequest: lengthFilter(inputs),
            outputDirectory: staging,
            progress: { _, message in log.add(message) }
        )

        XCTAssertEqual(
            log.lines.filter { $0.hasPrefix("Importing reads") },
            ["Importing reads (1 of 2)\u{2026}", "Importing reads-2 (2 of 2)\u{2026}"],
            "\(log.lines)"
        )
    }
}
