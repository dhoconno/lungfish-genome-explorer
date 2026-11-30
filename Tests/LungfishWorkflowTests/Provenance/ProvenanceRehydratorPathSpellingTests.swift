// ProvenanceRehydratorPathSpellingTests.swift
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// RIBO-OUTPUT-PATH-SPELLING: a project reached through a symlinked folder such as `/var` or `/tmp` has two spellings
/// of each path, `/var/...` and `/private/var/...`. Remove Ribosomal RNA lists its run folder and gets one spelling,
/// while the result's provenance record reads back with the other, and the importer compared them as plain text, so a
/// correct result was refused with "No readable provenance sidecar exists in <folder>".
final class ProvenanceRehydratorPathSpellingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rehydrator-path-spelling-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: privateSpelling(root.path))
                && FileManager.default.fileExists(atPath: publicSpelling(root.path)),
            "the test folder sits under a symlinked system folder, so both spellings name it"
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func privateSpelling(_ path: String) -> String {
        path.hasPrefix("/private/") ? path : "/private" + path
    }

    private func publicSpelling(_ path: String) -> String {
        path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    /// A run folder with one result and its record, imported into a FASTQ bundle the way the output importer does.
    private func importRunFolderResult(
        listedAs listed: (String) -> String,
        recordedAs recorded: (String) -> String
    ) throws -> (envelope: ProvenanceEnvelope, finalOutput: URL) {
        let runFolder = root.appendingPathComponent("run", isDirectory: true)
        try FileManager.default.createDirectory(at: runFolder, withIntermediateDirectories: true)
        let output = runFolder.appendingPathComponent("reads.rrna-removed.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: output, atomically: true, encoding: .utf8)
        let descriptor = try ProvenanceFileDescriptor.file(
            url: URL(fileURLWithPath: recorded(output.path)), format: .fastq, role: .output
        )
        let record = ProvenanceEnvelope(
            workflowName: "remove ribosomal RNA", toolName: "lungfish-cli",
            argv: ["lungfish-cli", "fastq", "remove-rrna"],
            output: descriptor, outputs: [descriptor], steps: [], exitStatus: 0
        )
        try ProvenanceWriter(signingProvider: nil).write(record, to: runFolder)

        let finalFolder = root.appendingPathComponent("Sample.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: finalFolder, withIntermediateDirectories: true)
        let finalOutput = finalFolder.appendingPathComponent("reads.fastq")
        try FileManager.default.copyItem(at: output, to: finalOutput)

        let envelope = try ProvenanceRehydrator.rehydrateSelectedOutputs(
            sourceDirectory: URL(fileURLWithPath: listed(runFolder.path), isDirectory: true),
            finalDirectory: finalFolder,
            pathMap: [listed(output.path): finalOutput.path]
        )
        return (envelope, finalOutput)
    }

    /// The row's case: the listing says `/private/var/...` and the record says `/var/...`.
    func testAListingUnderPrivateFindsARecordWithoutIt() throws {
        let imported = try importRunFolderResult(listedAs: privateSpelling, recordedAs: publicSpelling)

        XCTAssertEqual(imported.envelope.output?.path, imported.finalOutput.path)
        XCTAssertEqual(imported.envelope.outputs.map(\.path), [imported.finalOutput.path])
    }

    /// The other direction: a project under `/tmp` whose record says `/private/tmp`.
    func testAListingWithoutPrivateFindsARecordUnderIt() throws {
        let imported = try importRunFolderResult(listedAs: publicSpelling, recordedAs: privateSpelling)

        XCTAssertEqual(imported.envelope.output?.path, imported.finalOutput.path)
        XCTAssertEqual(imported.envelope.outputs.map(\.path), [imported.finalOutput.path])
    }

    /// The control: one spelling on both sides was imported before the change and still is.
    func testOneSpellingOnBothSidesIsImported() throws {
        let imported = try importRunFolderResult(listedAs: publicSpelling, recordedAs: publicSpelling)

        XCTAssertEqual(imported.envelope.output?.path, imported.finalOutput.path)
    }
}
