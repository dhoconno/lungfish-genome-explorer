// FASTQDemultiplexFormLineInputNameTests.swift - The line of the form names its input when several inputs give one
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row DEMUX-FORM-LINE-NO-INPUT-NAME (S3), lane W12-5, ruling UX-a line 39. A run of several inputs runs one command an
// input into `<run>/<input name>`, and each command's record names the way it read the secondary sequence. When two or
// more run folders give a line of the form, each line starts "In <input folder name>, ", as the floor's line names
// "S2 in poolB", and `informationParts` returns the named lines whole as the form part. One input keeps today's words.

import XCTest
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow

final class FASTQDemultiplexFormLineInputNameTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("form-line-input-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private static let asWrittenVotes = [
        "readsRead": 10_000, "asWritten": 412, "reverseComplemented": 0, "disputed": 0, "rowsCarrying": 3,
    ]
    private static let reversedVotes = [
        "readsRead": 10_000, "asWritten": 0, "reverseComplemented": 300, "disputed": 0, "rowsCarrying": 3,
    ]

    /// The record of one input's Cutadapt command in `<test folder>/<name>`, with the two fields the command writes for a
    /// Custom Definition of dual indexes at Both Ends with no sample sheet (BIO-DUAL-FORM item 2).
    private func runFolder(_ name: String, form: String, votes: [String: Int]) throws -> URL {
        let run = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        let output = run.appendingPathComponent("reads.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: output, atomically: true, encoding: .utf8)
        let parameters: [String: ParameterValue] = [
            "engine": .string("cutadapt"),
            "secondaryForm": .string(form),
            "secondaryFormVotes": .dictionary(votes.mapValues { ParameterValue.integer($0) }),
        ]
        let argv = ["lungfish-cli", "fastq", "demultiplex", "\(name).fastq", "--output", run.path]
        let envelope = try ProvenanceRunBuilder(
            workflowName: "lungfish fastq demultiplex", workflowVersion: "2026.11",
            toolName: "lungfish fastq demultiplex", toolVersion: "2026.11"
        )
        .argv(argv)
        .options(explicit: parameters, defaults: [:], resolved: parameters)
        .output(output, format: .fastq, role: .output)
        .step(
            ProvenanceStep(
                toolName: "lungfish fastq demultiplex", toolVersion: "2026.11", argv: argv,
                outputs: [try ProvenanceFileDescriptor.file(url: output, format: .fastq, role: .output)],
                exitStatus: 0, wallTimeSeconds: 1
            )
        )
        .runtime(ProvenanceRuntimeIdentity())
        .complete(exitStatus: 0, startedAt: Date(timeIntervalSince1970: 80), endedAt: Date(timeIntervalSince1970: 81))
        try ProvenanceWriter(signingProvider: nil).write(envelope, to: run)
        return run
    }

    /// A finished Cutadapt demultiplex whose commands wrote the folders `runs`.
    private func result(_ runs: [URL]) -> FASTQOperationExecutionResult {
        FASTQOperationExecutionResult(
            resolvedRequest: .derivative(
                request: .demultiplex(
                    kitID: "custom", customCSVPath: nil, location: "bothends", symmetryMode: nil,
                    maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, errorRate: 0.15, engine: .cutadapt,
                    trimBarcodes: false, sampleAssignments: nil, kitOverride: nil
                ),
                inputURLs: runs.map { URL(fileURLWithPath: "/tmp/\($0.lastPathComponent).lungfishfastq") },
                outputMode: .groupedResult
            ),
            executedInvocations: [],
            importedURLs: runs,
            groupedContainerURL: nil
        )
    }

    /// Two inputs read in different forms give two lines, each naming its input folder, and the window keeps them whole as
    /// the form part, after the floor's limit, in the row's detail and in one Log line. At the base the two lines named no
    /// input, and `informationParts` left them in the floor's limit.
    @MainActor
    func testTwoInputsGiveTwoNamedLinesReturnedWhole() throws {
        let runs = [
            try runFolder("poolA", form: "as-written", votes: Self.asWrittenVotes),
            try runFolder("poolB", form: "reverse-complemented", votes: Self.reversedVotes),
        ]
        let named = "In poolA, the run read each secondary sequence as written, since 412 of the first 10,000 reads "
            + "carry it that way. In poolB, the run read each secondary sequence reverse complemented, as the i5 primer's "
            + "barcode, since 300 of the first 10,000 reads carry it that way."
        XCTAssertEqual(FASTQDemultiplexChanceNotice.secondaryFormLine(for: result(runs)), named)

        let words = FASTQDemultiplexChanceNotice.rowWords(for: result(runs))
        XCTAssertNil(words.notice)
        XCTAssertEqual(words.floorLimitLine, named)
        let parts = FASTQDemultiplexChanceNotice.informationParts(words.floorLimitLine)
        XCTAssertNil(parts.floorLimit, "the named lines are not the floor's limit")
        XCTAssertEqual(parts.form, named, "the named lines come back whole as the form part")

        let limit = try XCTUnwrap(DemultiplexChanceWords.floorLimit(publishedBarcodes: 1, null: .randomBases))
        let withLimit = FASTQDemultiplexChanceNotice.informationParts(limit + " " + named)
        XCTAssertEqual(withLimit.floorLimit, limit)
        XCTAssertEqual(withLimit.form, named)
        XCTAssertEqual(
            FASTQDemultiplexChanceNotice.rowDetail(nil, limit + " " + named, "Done in 12.3s"),
            FASTQDemultiplexChanceNotice.floorLimitRowPrefix + named + " Done in 12.3s"
        )

        let center = OperationCenter()
        let id = try XCTUnwrap(center.begin(
            title: "Demultiplex Barcodes", detail: "", operationType: .fastqOperation,
            cliCommand: "lungfish fastq demultiplex"
        ).startedID)
        FASTQDemultiplexChanceNotice.log(words.notice, words.floorLimitLine, id: id, in: center)
        let item = try XCTUnwrap(center.items.first { $0.id == id })
        XCTAssertEqual(item.logEntries.map(\.message), [named])
        XCTAssertEqual(item.logEntries.map(\.level), [.info])
        XCTAssertFalse(named.contains("\u{2014}") || named.contains(";") || named.contains(":"), named)
    }

    /// One input keeps today's words, with no input named.
    func testOneInputKeepsTodaysWords() throws {
        let runs = [try runFolder("poolA", form: "as-written", votes: Self.asWrittenVotes)]
        let line = "The run read each secondary sequence as written, since 412 of the first 10,000 reads carry it that way."
        XCTAssertEqual(FASTQDemultiplexChanceNotice.secondaryFormLine(for: result(runs)), line)
        XCTAssertEqual(FASTQDemultiplexChanceNotice.informationParts(line).form, line)
    }
}
