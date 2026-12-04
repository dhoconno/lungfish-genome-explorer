// ReferenceBundleAnnotationEditsKeepBundleRecordTests.swift - Editing annotations adds to the record of a bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

/// Backlog zero lane REF (REFERENCE-ROOT-WRITERS-REPLACE-RECORD). Editing an annotation and finding ORFs wrote a one-step record
/// over the record that stands at the root of a reference bundle, and rewrote the bundle's per-file records from it. The record
/// of how the bundle was made, the per-file records of its sequence, index and earlier tracks, and its Affected kind were lost.
/// The edits now join that record as its last step, as a variant deletion does (`VariantDeletionMutationService`).
final class ReferenceBundleAnnotationEditsKeepBundleRecordTests: XCTestCase {
    private var root: URL!
    /// Preview 2026.11.16, the last build of the annotation rows (`AffectedResults+AnnotationRoutes.swift`).
    private let oldBuild = "Lungfish 2026.11.16 (14223)"
    private let sequence = "ATGTAAATGTAA"
    private let updateName = "lungfish sequence update-annotation"
    private let orfName = "lungfish sequence annotate-orfs"

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "annotation-edits-keep-record")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A one-chromosome bundle with two ORFs on +1 and a track of two features held only in its database.
    private func makeBundle(named name: String) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("genome"), withIntermediateDirectories: true)
        let annotations = bundle.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
        try ">chr1\n\(sequence)\n".write(to: bundle.appendingPathComponent("genome/sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t12\t6\t12\t13\n".write(to: bundle.appendingPathComponent("genome/sequence.fa.fai"), atomically: true, encoding: .utf8)
        let bedURL = root.appendingPathComponent("\(name)-import.bed")
        try [
            "chr1\t0\t6\tgeneA\t0\t+\t0\t6\t0,0,0\t1\t6,\t0,\tgene\tID=geneA;gene=geneA",
            "chr1\t6\t12\tgeneB\t0\t+\t6\t12\t0,0,0\t1\t6,\t0,\tgene\tID=geneB;gene=geneB",
        ].joined(separator: "\n").appending("\n").write(to: bedURL, atomically: true, encoding: .utf8)
        let featureCount = try AnnotationDatabase.createFromBED(
            bedURL: bedURL, outputURL: annotations.appendingPathComponent("imported.db")
        )
        try BundleManifest(
            name: name, identifier: "org.lungfish.test.\(UUID().uuidString.lowercased())",
            source: SourceInfo(organism: "Test", assembly: name),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 12,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 12, offset: 6, lineBases: 12, lineWidth: 13)]
            )
        ).addingAnnotationTrack(AnnotationTrackInfo(
            id: "imported", name: "Imported", path: "annotations/imported.db", databasePath: "annotations/imported.db",
            annotationType: .custom, featureCount: featureCount, source: "test"
        )).save(to: bundle)
        return bundle
    }

    /// A record as the writer of the bundle left it: its own step, which made the sequence and the track, and an index step.
    private func standingRecord(
        _ workflow: String, in bundle: URL, explicit: [String: ParameterValue] = [:], inputs: [String] = []
    ) -> ProvenanceEnvelope {
        func descriptor(_ path: String, input: Bool) -> ProvenanceFileDescriptor {
            ProvenanceFileDescriptor(
                path: path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown,
                role: input ? .input : .output
            )
        }
        func step(_ tool: String, _ inputs: [ProvenanceFileDescriptor], _ outputs: [ProvenanceFileDescriptor]) -> ProvenanceStep {
            ProvenanceStep(
                toolName: tool, toolVersion: "1", argv: ["lungfish-cli", workflow, "--keep-me"], inputs: inputs, outputs: outputs,
                exitStatus: 0, wallTimeSeconds: 1, stderr: nil,
                startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
            )
        }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: oldBuild)
        envelope.options = ProvenanceOptions(explicit: explicit)
        envelope.argv = ["lungfish-cli", workflow, "--keep-me"]
        envelope.files = inputs.map { descriptor($0, input: true) }
        let outputs = ["genome/sequence.fa", "genome/sequence.fa.fai", "annotations/imported.db"].map {
            descriptor(bundle.appendingPathComponent($0).path, input: false)
        }
        envelope.outputs = outputs
        let build = step(workflow, envelope.files, [outputs[0], outputs[2]])
        var index = step("samtools faidx", [outputs[0]], [outputs[1]])
        index.dependsOn = [build.id]
        envelope.steps = [build, index]
        return envelope
    }

    private func recordOf(_ bundle: URL) throws -> ProvenanceEnvelope {
        try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundle))
    }

    private func perFileRecord(_ relativePath: String, in bundle: URL) throws -> ProvenanceEnvelope? {
        let url = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: bundle.appendingPathComponent(relativePath), inBundle: bundle))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try ProvenanceEnvelopeReader.load(fromSidecar: url)
    }

    private func firstRowID(_ bundle: URL) throws -> Int64 {
        try XCTUnwrap(AnnotationDatabase(url: bundle.appendingPathComponent("annotations/imported.db")).queryForTable(limit: 10).first?.rowID)
    }

    private func updateAnnotation(_ bundle: URL) async throws {
        let rowID = try firstRowID(bundle)
        _ = try await SequenceAnnotationTrackWorkflow.updateAnnotation(.init(
            bundleURL: bundle, trackID: "imported", rowID: rowID, name: "renamed", type: "gene", strand: "+", note: "by hand",
            command: ["lungfish-cli", "sequence", "update-annotation", bundle.path],
            explicitOptions: ["note": .string("by hand")], defaultOptions: [:], resolvedOptions: [:], toolVersion: "test"
        ))
    }

    private func annotateORFs(_ bundle: URL) async throws {
        let result = try await SequenceAnnotationTrackWorkflow.run(.init(
            bundleURL: bundle, sequenceName: "chr1", start: 0, end: 12, frames: [.plus1], tableID: 1,
            trackID: "orfs_chr1", trackName: "ORFs chr1",
            kind: .orf(minLength: 6, includePartial: false, allowAlternativeStarts: false),
            command: ["lungfish-cli", "sequence", "annotate-orfs", bundle.path],
            explicitOptions: ["min_length": .integer(6)], defaultOptions: [:], resolvedOptions: [:], toolVersion: "test"
        ))
        XCTAssertEqual(result.featureCount, 2)
    }

    /// The root keeps the standing record's name, argv and options, and its steps are the earlier steps and then the writer's,
    /// which follows the earlier last step and carries the writer's options.
    private func assertJoins(
        _ record: ProvenanceEnvelope, _ standing: ProvenanceEnvelope, writer: String, keys: [String],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(record.workflowName, standing.workflowName, "the record of how the bundle was made stays at the root", file: file, line: line)
        XCTAssertEqual(record.argv, standing.argv, file: file, line: line)
        XCTAssertEqual(record.options.explicit, standing.options.explicit, file: file, line: line)
        XCTAssertEqual(record.steps.map(\.toolName), standing.steps.map(\.toolName) + [writer], file: file, line: line)
        XCTAssertEqual(record.steps.prefix(standing.steps.count).map(\.id), standing.steps.map(\.id), file: file, line: line)
        XCTAssertEqual(record.steps.last?.dependsOn, standing.steps.last.map { [$0.id] }, file: file, line: line)
        for key in keys {
            XCTAssertNotNil(record.steps.last?.resolvedOptions[key], "the edit's step names \(key)", file: file, line: line)
        }
    }

    func testUpdatingAnAnnotationInAnExtractionBundleJoinsItsRecordAndKeepsItsKind() async throws {
        let bundle = try makeBundle(named: "Region")
        let standing = standingRecord(
            AffectedResults.RecordName.extractSequence, in: bundle,
            explicit: ["source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref"))]
        )
        try ProvenanceWriter().write(standing, to: bundle)
        XCTAssertEqual(AffectedResults.kind(of: standing), .sequenceExtractionBundle)

        try await updateAnnotation(bundle)

        let record = try recordOf(bundle)
        assertJoins(record, standing, writer: updateName, keys: ["track_id", "row_id", "name", "note"])
        XCTAssertEqual(record.steps.last?.resolvedOptions["name"], .string("renamed"))
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle, "the Inspector still names the extraction kind")
    }

    func testFindingORFsInABundleBuildJoinsItsRecordAndKeepsTheEarlierPerFileRecords() async throws {
        let bundle = try makeBundle(named: "Built")
        let standing = standingRecord(AffectedResults.RecordName.nativeBundleBuild, in: bundle, inputs: ["/data/genome.fasta"])
        try ProvenanceWriter().write(standing, to: bundle)
        XCTAssertEqual(try perFileRecord("genome/sequence.fa", in: bundle)?.workflowName, standing.workflowName, "the fixture's own layout")
        XCTAssertNil(AffectedResults.kind(of: standing))

        try await annotateORFs(bundle)

        let record = try recordOf(bundle)
        assertJoins(record, standing, writer: orfName, keys: ["codon_table_name", "min_length"])
        XCTAssertNil(AffectedResults.kind(of: record), "a FASTA-only bundle build names no kind")
        for path in ["genome/sequence.fa", "genome/sequence.fa.fai", "annotations/imported.db"] {
            XCTAssertEqual(try perFileRecord(path, in: bundle)?.workflowName, standing.workflowName, "\(path) keeps its record")
        }
        for path in ["annotations/orfs_chr1.bed", "annotations/orfs_chr1.db"] {
            XCTAssertNotNil(try perFileRecord(path, in: bundle), "\(path) gets a record")
        }
    }

    func testABundleWithNoRecordGetsTheEditsOwnRecord() async throws {
        let edited = try makeBundle(named: "BareEdit")
        try await updateAnnotation(edited)
        XCTAssertEqual(try recordOf(edited).workflowName, updateName)
        XCTAssertEqual(try recordOf(edited).steps.map(\.toolName), [updateName])

        let found = try makeBundle(named: "BareORFs")
        try await annotateORFs(found)
        XCTAssertEqual(try recordOf(found).workflowName, orfName)
        XCTAssertEqual(try recordOf(found).steps.map(\.toolName), [orfName])
    }

    /// An unreadable record does not stop the edit, and the edit writes its own record (c74aef4e7).
    func testAnUnreadableRecordDoesNotStopTheEdit() async throws {
        let bundle = try makeBundle(named: "Unreadable")
        try Data("{ not a record".utf8).write(to: bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename))

        try await updateAnnotation(bundle)

        XCTAssertEqual(try recordOf(bundle).workflowName, updateName)
        let names = try AnnotationDatabase(url: bundle.appendingPathComponent("annotations/imported.db")).queryForTable(limit: 10).map(\.name)
        XCTAssertTrue(names.contains("renamed"), "the edit completed")
    }

    /// The app's annotation edit (`ReferenceBundleManualAnnotationService.updateAnnotation`) reaches the same writer.
    func testTheAppsAnnotationEditKeepsTheBundlesRecord() async throws {
        let bundle = try makeBundle(named: "AppEdit")
        let standing = standingRecord(
            AffectedResults.RecordName.extractSequence, in: bundle,
            explicit: ["source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref"))]
        )
        try ProvenanceWriter().write(standing, to: bundle)
        XCTAssertEqual(AffectedResults.kind(of: standing), .sequenceExtractionBundle)

        _ = try await ReferenceBundleManualAnnotationService(toolName: LungfishAppIdentity.recordedToolName).updateAnnotation(
            ReferenceBundleAnnotationRowLocation(trackID: "imported", rowID: try firstRowID(bundle)),
            name: "renamed", type: "gene", strand: "+", note: nil, bundleURL: bundle
        )

        let record = try recordOf(bundle)
        assertJoins(record, standing, writer: updateName, keys: ["track_id", "row_id", "operation"])
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle)
    }
}
