// AppProvenanceMenuExportTests.swift - Current loose file checks for the File menu
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishApp

final class AppProvenanceMenuExportTests: XCTestCase {
    private var root: URL!
    private var folder: URL!
    private var file: URL!
    private var sidecar: URL!
    private let writer = ProvenanceWriter(signingProvider: nil)

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "provenance-menu")
        folder = root.appendingPathComponent("Example.lungfish/Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("A.fastq")
        sidecar = ProvenanceRecorder.fileSidecarURL(for: file)
        try Data("@S1\nA\n+\nI\n".utf8).write(to: file)
    }

    override func tearDownWithError() throws {
        if let root { TestTempDirectory.cleanup(root) }
    }

    private func record() throws -> ProvenanceEnvelope {
        let output = try ProvenanceFileDescriptor.file(url: file, format: .fastq, role: .output)
        return ProvenanceEnvelope(
            workflowName: "Extract S1", toolName: "lungfish extract reads", toolVersion: "1",
            argv: ["lungfish-cli", "extract", "reads", "--output", file.path],
            files: [output], output: output, outputs: [output], exitStatus: 0
        )
    }

    private func discover() throws -> AppProvenanceExportSource {
        let selection = AppProvenanceMenuSelection(project: root, viewerCandidates: [], sidebarSelection: file)
        guard case .resolved(let found) = selection.reading().resolution else {
            throw ProvenanceError.noProvenanceAvailable("Fixture has no record")
        }
        return found
    }

    func testDetachedPreparationCannotFallBackToAStaleViewerFile() async throws {
        try writer.write(record(), toSidecar: sidecar)
        let other = folder.appendingPathComponent("unrelated.fastq")
        try Data("@S2\nT\n+\nI\n".utf8).write(to: other)
        let selection = AppProvenanceMenuSelection(project: root, viewerCandidates: [file], sidebarSelection: other)
        let result = try await Task.detached {
            try await AppProvenanceMenuExport.prepare(selection: selection, format: .json)
        }.value
        XCTAssertNil(result)
    }

    func testSameLengthReplacementCannotReachTheGate() throws {
        try writer.write(record(), toSidecar: sidecar)
        let source = try discover()
        let original = try Data(contentsOf: sidecar)
        try Data("@S2\nT\n+\nI\n".utf8).write(to: file, options: .atomic)
        for format in ProvenanceExportFormat.allCases {
            XCTAssertThrowsError(try AppProvenanceMenuExport(source: source, shape: .envelope, format: format)) {
                XCTAssertTrue($0.localizedDescription.contains("SHA-256"))
            }
        }
        XCTAssertEqual(try Data(contentsOf: sidecar), original)
    }

    func testOnlyTheFreshReadingFeedsTheSheetAndLateChangesRefuse() throws {
        try writer.write(record(), toSidecar: sidecar)
        let source = try discover()
        let replacement = try record()
        try writer.write(replacement, toSidecar: sidecar)
        let prepared = try AppProvenanceMenuExport(source: source, shape: .primitive, format: .json)
        XCTAssertEqual(prepared.request.envelope.id, replacement.id)
        XCTAssertEqual(prepared.request.shape, .envelope)
        XCTAssertNoThrow(try prepared.checkCurrent())
        try writer.write(record(), toSidecar: sidecar)
        XCTAssertThrowsError(try prepared.checkCurrent())

        let next = try AppProvenanceMenuExport(source: discover(), shape: .envelope, format: .json)
        try Data("@S2\nT\n+\nI\n".utf8).write(to: file, options: .atomic)
        XCTAssertThrowsError(try next.checkCurrent())
    }

    func testANewWinningSidecarInvalidatesTheFolderCandidate() throws {
        try writer.write(record(), to: folder)
        let source = try discover()
        let prepared = try AppProvenanceMenuExport(source: source, shape: .envelope, format: .json)
        try writer.write(record(), toSidecar: sidecar)
        XCTAssertThrowsError(try prepared.checkCurrent())
        XCTAssertThrowsError(try AppProvenanceMenuExport(source: source, shape: .envelope, format: .json))
    }

    func testDirectoryAndExplicitRecordStillDescribeHistory() throws {
        let original = try record()
        let path = try writer.write(original, to: folder)
        try FileManager.default.removeItem(at: file)
        for selected in [try XCTUnwrap(folder), path] {
            let source = AppProvenanceExportSource(selectedURL: selected, sourceSidecarURL: path, envelope: original)
            let prepared = try AppProvenanceMenuExport(source: source, shape: .envelope, format: .json)
            XCTAssertEqual(prepared.request.selectedURL, selected)
            XCTAssertEqual(prepared.request.envelope.id, original.id)
            XCTAssertNoThrow(try prepared.checkCurrent())
        }
    }
}
