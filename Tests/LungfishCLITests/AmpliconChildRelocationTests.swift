// AmpliconChildRelocationTests.swift - An amplicon child survives a copy of its project and a move of its sample
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Places every unit on one amplicon, so these tests need no aligner.
private struct OneAmpliconStage: AmpliconBinningStage {
    var name: String { "one amplicon" }
    var isEnabled: Bool { true }

    func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        let group = state.addGroup(named: "A41_001")
        for unit in 0..<state.table.count { state.groupOfUnit[unit] = group }
    }
}

/// Lane L5, item 3. A project holds a sample with an amplicon child in `<sample>/derivatives/`, where the App places it.
/// After the project is copied, and after the sample is moved inside the project, the child's reads verify against its
/// `payloadChecksums`, `lungfish-cli provenance verify` passes on its signed record, and it still materializes, because
/// the child is its own root (`"."`) and reads only its own files.
final class AmpliconChildRelocationTests: XCTestCase {
    private var folder: URL!
    private static let childPath = "derivatives/sample-amplicon-cap-n50.lungfishfastq"

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "amplicon-child-relocation")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// `Project.lungfish/sample.lungfishfastq` and its amplicon child, whose record is signed with a throwaway key.
    private func projectWithChild() async throws -> (project: URL, sample: URL) {
        let project = folder.appendingPathComponent("Project.lungfish", isDirectory: true)
        let sample = project.appendingPathComponent("sample.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: sample.appendingPathComponent("derivatives", isDirectory: true),
                                                withIntermediateDirectories: true)
        var copies: [URL] = []
        for name in ["R1.fastq", "R2.fastq"] {
            let copy = sample.appendingPathComponent(name)
            try FileManager.default.copyItem(
                at: URL(fileURLWithPath: AmpliconLeafHarness.fixture("set1a_ill2x150/\(name)")), to: copy
            )
            copies.append(copy)
        }
        var options = AmpliconDownsampleOptions()
        options.cap = 50
        options.threads = 1
        options.platform = .illumina
        let request = AmpliconDownsampleRequest(
            input: AmpliconDownsampleInput(reads: .paired(r1: copies[0], r2: copies[1]), parentBundle: sample),
            output: sample.appendingPathComponent(Self.childPath, isDirectory: true),
            options: options
        )
        let result = try await AmpliconDownsamplingService().run(request, binning: .stages(name: "test", [OneAmpliconStage()]))
        XCTAssertEqual(result.keptUnits, 50)
        _ = try LocalProvenanceSigningProvider(privateKey: "l5-relocation-throwaway-key")
            .sign(provenanceURL: try XCTUnwrap(result.recordURL))
        return (project, sample)
    }

    /// The child's reads match its checksums, `provenance verify` passes on it, and it materializes to 50 pairs.
    private func assertChildVerifies(_ child: URL, _ label: String) async throws {
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: child), label)
        XCTAssertEqual(manifest.rootBundleRelativePath, ".", label)
        let checksums = try XCTUnwrap(manifest.payloadChecksums?.checksums, label)
        XCTAssertEqual(Set(checksums.keys), ["R1.fastq", "R2.fastq"], label)
        for (name, expected) in checksums {
            XCTAssertEqual(try PayloadChecksum.sha256Hex(fileAt: child.appendingPathComponent(name)), expected, "\(label): \(name)")
        }
        let command = try ProvenanceCommand.VerifySubcommand.parse([child.path])
        try await command.run()

        let work = folder.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let output = try await FASTQCLIMaterializer(runner: .shared).materialize(bundleURL: child, tempDirectory: work)
        let lines = try String(contentsOf: output, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 100 * 4, "\(label): 50 pairs interleaved")
    }

    func testACopiedProjectKeepsTheChildsReadsAndRecordVerifiable() async throws {
        let (project, _) = try await projectWithChild()
        let copy = folder.appendingPathComponent("Copy.lungfish", isDirectory: true)
        try FileManager.default.copyItem(at: project, to: copy)
        let copiedSample = copy.appendingPathComponent("sample.lungfishfastq", isDirectory: true)
        let child = copiedSample.appendingPathComponent(Self.childPath, isDirectory: true)
        try await assertChildVerifies(child, "copy")
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: child))
        XCTAssertEqual(FASTQBundle.resolveBundle(relativePath: manifest.parentBundleRelativePath, from: child).path,
                       copiedSample.standardizedFileURL.path, "the copy's child names the copy's sample")
    }

    func testMovingTheSampleInsideTheProjectKeepsTheChildsReadsAndRecordVerifiable() async throws {
        let (project, sample) = try await projectWithChild()
        let moved = project.appendingPathComponent("Samples/sample.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: sample, to: moved)
        try await assertChildVerifies(moved.appendingPathComponent(Self.childPath, isDirectory: true), "move")
    }
}
