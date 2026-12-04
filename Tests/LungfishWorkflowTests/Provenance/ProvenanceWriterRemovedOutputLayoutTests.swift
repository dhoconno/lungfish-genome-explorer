// ProvenanceWriterRemovedOutputLayoutTests.swift - A removed output gets no per-file record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow
import LungfishTestSupport

/// Backlog zero lane REF2 (REFERENCE-ROOT-WRITERS-REPLACE-RECORD). The per-file layout of a bundle gives no record to a step's
/// output that a later removal step of the same record names by path (contract 2.8 P1, `RECORDING-PROVENANCE.md:100`). A step
/// after the removal that writes the path again keeps its record, and a record with no removal step writes the set it wrote before.
final class ProvenanceWriterRemovedOutputLayoutTests: XCTestCase {
    private var bundle: URL!

    override func setUpWithError() throws {
        let root = try TestTempDirectory.make(prefix: "removed-output-layout")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        bundle = root.appendingPathComponent("Layout.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    }

    private func file(_ relativePath: String, digest: Character = "a", role: FileRole = .output) -> ProvenanceFileDescriptor {
        ProvenanceFileDescriptor(
            path: bundle.appendingPathComponent(relativePath).path, checksumSHA256: String(repeating: digest, count: 64),
            fileSize: 4, format: .unknown, role: role
        )
    }

    private func step(
        _ tool: String, inputs: [ProvenanceFileDescriptor] = [], outputs: [ProvenanceFileDescriptor] = [],
        options: [String: ParameterValue] = [:]
    ) -> ProvenanceStep {
        ProvenanceStep(
            toolName: tool, toolVersion: "1", argv: [tool], resolvedOptions: options, inputs: inputs, outputs: outputs,
            exitStatus: 0, wallTimeSeconds: 1,
            startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )
    }

    private func removal(_ paths: [String]) -> ProvenanceStep {
        step("remove", inputs: paths.map { file($0, role: .input) }, options: RecordedRemovalStep.resolvedOptions)
    }

    private func write(_ steps: [ProvenanceStep]) throws -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.files = []
        envelope.outputs = []
        envelope.output = nil
        envelope.steps = steps
        try ProvenanceWriter().write(envelope, to: bundle)
        return envelope
    }

    private func perFileRecord(_ relativePath: String) throws -> ProvenanceEnvelope? {
        let url = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: bundle.appendingPathComponent(relativePath), inBundle: bundle))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try ProvenanceEnvelopeReader.load(fromSidecar: url)
    }

    func testAnOutputThatALaterRemovalStepNamesGetsNoRecord() throws {
        let envelope = try write([step("A", outputs: [file("annotations/x.db"), file("annotations/y.bed")]), removal(["annotations/x.db"])])

        XCTAssertNil(try perFileRecord("annotations/x.db"), "x.db was removed, so it has no record")
        XCTAssertNotNil(try perFileRecord("annotations/y.bed"))
        XCTAssertEqual(ProvenanceWriter().bundleOutputEntries(from: envelope, relativeTo: bundle).map(\.relativePath), ["annotations/y.bed"])
    }

    /// A pin (reviews/REF.md SF-2): a removal step never excuses the run level. A file the record's run level still names keeps
    /// its per-file record after a removal step names its path (`RECORDING-PROVENANCE.md:100`).
    func testAFileThatTheRunLevelStillNamesKeepsItsRecordAfterARemovalStepNamesItsPath() throws {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.files = []
        envelope.output = nil
        envelope.steps = [step("A", outputs: [file("annotations/x.db")]), removal(["annotations/x.db"])]
        envelope.outputs = [file("annotations/x.db", digest: "b")]
        try ProvenanceWriter().write(envelope, to: bundle)

        XCTAssertNotNil(try perFileRecord("annotations/x.db"), "the run level names x.db, so it keeps its record")
    }

    func testAnOutputWrittenAgainAfterTheRemovalKeepsARecordFocusedOnTheLaterStep() throws {
        let rewrite = step("C", outputs: [file("annotations/x.db", digest: "c")])
        _ = try write([step("A", outputs: [file("annotations/x.db")]), removal(["annotations/x.db"]), rewrite])

        let record = try XCTUnwrap(perFileRecord("annotations/x.db"), "x.db was written again after the removal")
        XCTAssertTrue(record.steps.contains { $0.id == rewrite.id })
        XCTAssertEqual(
            Set(record.steps.flatMap(\.outputs).map(\.checksumSHA256)), [String(repeating: "c", count: 64)],
            "the record names the bytes the later step wrote"
        )
    }

    /// A pin: a record with no removal step, including a step whose `operation` is another word, writes the same per-file set.
    func testARecordWithNoRemovalStepWritesThePerFileSetItWroteBefore() throws {
        let envelope = try write([
            step("A", outputs: [file("annotations/x.db"), file("annotations/y.bed")]),
            step("B", inputs: [file("annotations/x.db", role: .input)], outputs: [file("z.txt")],
                 options: ["operation": .string("delete-annotations")]),
        ])

        XCTAssertEqual(
            ProvenanceWriter().bundleOutputEntries(from: envelope, relativeTo: bundle).map(\.relativePath),
            ["annotations/x.db", "annotations/y.bed", "z.txt"]
        )
        for path in ["annotations/x.db", "annotations/y.bed", "z.txt"] {
            XCTAssertNotNil(try perFileRecord(path), "\(path) has a record")
        }
    }
}
