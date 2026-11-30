// FastqIngestCarryingOwnRecordsShapesTests.swift - What an in-place ingest carries of the records of the files it takes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W6-4 (RECORDS-INGEST-UNPINNED-SHAPES). `FastqIngestRun.carryingOwnRecords` adds the steps of each
// input's own record, `<file>.lungfish-provenance.json`, to the record that stands in the folder, and skips a step whose
// id the folder's record, the run or an earlier file already holds (the `known` set). `FastqIngestKeepsExtractionRecordTests`
// runs one file with a folder record. These tests pin three shapes it did not, with the records built by hand. A pair whose
// two files each have their own record, a folder with no root record, whose first file's record is the base the merge took,
// and two files that share a step id.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class FastqIngestCarryingOwnRecordsShapesTests: XCTestCase {
    private var root: URL!

    private let rootStepID = UUID()
    private let freshStepID = UUID()

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "fastq-ingest-carrying-own-records")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private func step(_ id: UUID, input: String? = nil) -> ProvenanceStep {
        ProvenanceStep(
            id: id, toolName: "TaxonomyExtractionPipeline", toolVersion: "1.0", argv: ["extract", id.uuidString],
            inputs: input.map { [ProvenanceFileDescriptor(path: $0, role: .input)] } ?? [], exitStatus: 0
        )
    }

    private func record(
        _ workflow: String, steps: [ProvenanceStep], explicit: [String: ParameterValue] = [:]
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture(workflowName: workflow)
        envelope.steps = steps
        envelope.options = ProvenanceOptions(explicit: explicit)
        return envelope
    }

    /// Writes `envelope` as the own record of `file`, where `carryingOwnRecords` looks for it.
    private func writeOwnRecord(_ envelope: ProvenanceEnvelope, for file: URL) throws {
        try ProvenanceJSON.encoder.encode(envelope).write(to: ProvenanceRecorder.fileSidecarURL(for: file))
    }

    /// The step of `envelope` with `id`, so a record that lacks it fails an assertion and never an index.
    private func carriedStep(_ id: UUID, in envelope: ProvenanceEnvelope) throws -> ProvenanceStep {
        try XCTUnwrap(envelope.steps.first { $0.id == id }, "the record holds the step \(id)")
    }

    private func folderRecord() -> (envelope: ProvenanceEnvelope, sourceURL: URL?) {
        (
            record("lungfish extract taxa-collection", steps: [step(rootStepID)]),
            root.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        )
    }

    private func freshRun() -> ProvenanceEnvelope {
        record("lungfish fastq ingest", steps: [step(freshStepID)])
    }

    private func pair() -> (first: URL, second: URL) {
        (root.appendingPathComponent("taxa_1.fastq"), root.appendingPathComponent("taxa_2.fastq"))
    }

    func testAPairWhoseTwoFilesEachHaveTheirOwnRecordCarriesBothFilesStepsInOrder() throws {
        let files = pair()
        let firstStep = step(UUID(), input: "/runs/source_1.fastq")
        let secondStep = step(UUID(), input: "/runs/source_2.fastq")
        try writeOwnRecord(
            record("lungfish extract taxa-collection", steps: [firstStep], explicit: ["taxa": .string("Hepatitis B virus")]),
            for: files.first
        )
        try writeOwnRecord(
            record("lungfish extract taxa-collection", steps: [secondStep], explicit: ["taxa": .string("Norovirus GII")]),
            for: files.second
        )
        let folder = folderRecord()

        let merged = FastqIngestRun.carryingOwnRecords(of: [files.first, files.second], into: folder, besides: freshRun())

        XCTAssertEqual(merged.steps.map(\.id), [rootStepID, firstStep.id, secondStep.id], "the folder's own steps, then each file's in order")
        XCTAssertEqual(
            merged.files.map(\.path), folder.envelope.files.map(\.path) + ["/runs/source_1.fastq", "/runs/source_2.fastq"],
            "the source file of each extraction joins the record"
        )
        XCTAssertEqual(
            try carriedStep(firstStep.id, in: merged).resolvedOptions["taxa"], .string("Hepatitis B virus"),
            "each step keeps its own file's options"
        )
        XCTAssertEqual(try carriedStep(secondStep.id, in: merged).resolvedOptions["taxa"], .string("Norovirus GII"))
        XCTAssertEqual(try carriedStep(rootStepID, in: merged), folder.envelope.steps[0], "the folder's own step is not changed")
    }

    /// The folder holds no root record, so the merge took the first file's own record as its base. That record is not
    /// added again, and the second file's own record is.
    func testAFolderWithNoRootRecordTakesTheFirstFilesRecordAsItsBaseAndCarriesTheSecondFilesSteps() throws {
        let files = pair()
        let firstStep = step(UUID(), input: "/runs/source_1.fastq")
        let secondStep = step(UUID(), input: "/runs/source_2.fastq")
        let firstRecord = record("lungfish extract taxa-collection", steps: [firstStep], explicit: ["taxa": .string("Hepatitis B virus")])
        try writeOwnRecord(firstRecord, for: files.first)
        try writeOwnRecord(
            record("lungfish extract taxa-collection", steps: [secondStep], explicit: ["taxa": .string("Norovirus GII")]),
            for: files.second
        )

        let merged = FastqIngestRun.carryingOwnRecords(
            of: [files.first, files.second],
            into: (envelope: firstRecord, sourceURL: ProvenanceRecorder.fileSidecarURL(for: files.first)),
            besides: freshRun()
        )

        XCTAssertEqual(merged.steps.map(\.id), [firstStep.id, secondStep.id], "the base's step once, then the second file's")
        XCTAssertEqual(try carriedStep(firstStep.id, in: merged), firstStep, "the base's step is not changed")
        XCTAssertEqual(try carriedStep(secondStep.id, in: merged).resolvedOptions["taxa"], .string("Norovirus GII"))
        XCTAssertEqual(merged.files.map(\.path), firstRecord.files.map(\.path) + ["/runs/source_2.fastq"])
    }

    /// Two files of one extraction run keep the run's step in each of their records, with the same id. The ingest carries
    /// it once. A step that the folder's record or the run holds already is not carried again either.
    func testAStepIdTheRecordsShareIsCarriedOnce() throws {
        let files = pair()
        let shared = UUID()
        let onlyFirst = UUID()
        let onlySecond = UUID()
        try writeOwnRecord(
            record("lungfish extract taxa-collection", steps: [step(shared), step(onlyFirst), step(rootStepID)]), for: files.first
        )
        try writeOwnRecord(
            record("lungfish extract taxa-collection", steps: [step(shared), step(onlySecond), step(freshStepID)]), for: files.second
        )

        let merged = FastqIngestRun.carryingOwnRecords(
            of: [files.first, files.second], into: folderRecord(), besides: freshRun()
        )

        XCTAssertEqual(
            merged.steps.map(\.id), [rootStepID, shared, onlyFirst, onlySecond],
            "the shared step once, the folder's own and the run's steps not again, and the second file's other step still carried"
        )
    }
}
