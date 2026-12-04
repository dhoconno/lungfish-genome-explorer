// ReferenceBundleAnnotationDeletesKeepBundleRecordTests.swift - Deleting annotations adds to the record of a bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

/// Backlog zero lane REF2 (REFERENCE-ROOT-WRITERS-REPLACE-RECORD, the two delete writers). Deleting an annotation track, or
/// deleting annotations, wrote a one-step record over the record that stands at the root of a reference bundle, so how the
/// bundle was made, the per-file records of its sequence and other tracks, and its Affected kind were lost. The deletes now join
/// that record. When files went, a recorded removal step names them after the delete's own step (contract 2.8 P1,
/// `RECORDING-PROVENANCE.md:100`), and the per-file layout gives no record to an output that a later removal step names, so the
/// deleted track's records stay gone after every later write.
final class ReferenceBundleAnnotationDeletesKeepBundleRecordTests: XCTestCase {
    private var root: URL!
    private let oldBuild = "Lungfish 2026.11.16 (14223)"
    private let sequence = "ATGTAAATGTAA"
    private let orfName = "lungfish sequence annotate-orfs"
    private let updateName = "lungfish sequence update-annotation"
    private let deleteTrackName = "lungfish sequence delete-annotation-track"
    private let deleteRowsName = "lungfish sequence delete-annotations"
    private let orfPaths = ["annotations/orfs_chr1.bed", "annotations/orfs_chr1.db"]
    private let standingPaths = ["genome/sequence.fa", "genome/sequence.fa.fai", "annotations/imported.db"]

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "annotation-deletes-keep-record")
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
        let outputs = standingPaths.map { descriptor(bundle.appendingPathComponent($0).path, input: false) }
        envelope.outputs = outputs
        envelope.output = outputs[2]
        let build = step(workflow, envelope.files, [outputs[0], outputs[2]])
        var index = step("samtools faidx", [outputs[0]], [outputs[1]])
        index.dependsOn = [build.id]
        envelope.steps = [build, index]
        return envelope
    }

    private func bundleBuildStanding(in bundle: URL) -> ProvenanceEnvelope {
        standingRecord(AffectedResults.RecordName.nativeBundleBuild, in: bundle, inputs: ["/data/genome.fasta", "/data/genes.gff3"])
    }

    private func extractionStanding(in bundle: URL) -> ProvenanceEnvelope {
        standingRecord(
            AffectedResults.RecordName.extractSequence, in: bundle,
            explicit: ["source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref"))]
        )
    }

    private func recordOf(_ bundle: URL) throws -> ProvenanceEnvelope {
        try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundle))
    }

    private func perFileRecord(_ relativePath: String, in bundle: URL) throws -> ProvenanceEnvelope? {
        let url = try XCTUnwrap(ProvenanceWriter.bundleOutputSidecarURL(for: bundle.appendingPathComponent(relativePath), inBundle: bundle))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try ProvenanceEnvelopeReader.load(fromSidecar: url)
    }

    private func relative(_ descriptors: [ProvenanceFileDescriptor], in bundle: URL) -> [String?] {
        descriptors.map { ProvenanceWriter.bundleRelativePath(for: $0.path, relativeTo: bundle) }
    }

    private func isRemoval(_ step: ProvenanceStep) -> Bool {
        step.resolvedOptions["operation"] == .string(RecordedRemovalStep.operation)
    }

    private func rowIDs(_ bundle: URL) throws -> [Int64] {
        try AnnotationDatabase(url: bundle.appendingPathComponent("annotations/imported.db")).queryForTable(limit: 10).compactMap(\.rowID)
    }

    private func digest(_ relativePath: String, in bundle: URL) throws -> String? {
        try ProvenanceFileDescriptor.file(url: bundle.appendingPathComponent(relativePath), format: .unknown, role: .input).checksumSHA256
    }

    private func annotateORFs(_ bundle: URL, trackID: String = "orfs_chr1") async throws {
        let result = try await SequenceAnnotationTrackWorkflow.run(.init(
            bundleURL: bundle, sequenceName: "chr1", start: 0, end: 12, frames: [.plus1], tableID: 1,
            trackID: trackID, trackName: "ORFs \(trackID)",
            kind: .orf(minLength: 6, includePartial: false, allowAlternativeStarts: false),
            command: ["lungfish-cli", "sequence", "annotate-orfs", bundle.path],
            explicitOptions: ["min_length": .integer(6)], defaultOptions: [:], resolvedOptions: [:], toolVersion: "test"
        ))
        XCTAssertEqual(result.featureCount, 2)
    }

    private func deleteTrack(_ bundle: URL, trackID: String = "orfs_chr1") async throws {
        _ = try await SequenceAnnotationTrackWorkflow.deleteTrack(.init(
            bundleURL: bundle, trackID: trackID,
            command: ["lungfish-cli", "sequence", "delete-annotation-track", bundle.path, "--track-id", trackID],
            explicitOptions: ["track_id": .string(trackID)], defaultOptions: [:], resolvedOptions: [:], toolVersion: "test"
        ))
    }

    private func deleteRows(_ bundle: URL, _ rows: [Int64]) async throws {
        _ = try await SequenceAnnotationTrackWorkflow.deleteAnnotations(.init(
            bundleURL: bundle, trackID: "imported", rowIDs: rows,
            command: ["lungfish-cli", "sequence", "delete-annotations", bundle.path, "--track-id", "imported"],
            explicitOptions: ["track_id": .string("imported")], defaultOptions: [:], resolvedOptions: [:], toolVersion: "test"
        ))
    }

    private func updateAnnotation(_ bundle: URL) async throws {
        _ = try await SequenceAnnotationTrackWorkflow.updateAnnotation(.init(
            bundleURL: bundle, trackID: "imported", rowID: try XCTUnwrap(rowIDs(bundle).first), name: "renamed", type: "gene",
            strand: "+", note: "by hand", command: ["lungfish-cli", "sequence", "update-annotation", bundle.path],
            explicitOptions: ["note": .string("by hand")], defaultOptions: [:], resolvedOptions: [:], toolVersion: "test"
        ))
    }

    /// A bundle build with a GFF3 track, ORFs found in it, and then the ORF track deleted.
    private func bundleWithTheORFTrackDeleted(named name: String) async throws -> URL {
        let bundle = try makeBundle(named: name)
        try ProvenanceWriter().write(bundleBuildStanding(in: bundle), to: bundle)
        try await annotateORFs(bundle)
        try await deleteTrack(bundle)
        return bundle
    }

    /// The deleted track's per-file records are gone and the removal step that names its files is still in the record.
    private func assertTheDeletedTrackStaysGone(_ bundle: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        for path in orfPaths {
            XCTAssertNil(try perFileRecord(path, in: bundle), "\(path) was deleted, so it has no record", file: file, line: line)
        }
        let removals = try recordOf(bundle).steps.filter(isRemoval)
        XCTAssertEqual(removals.map { relative($0.inputs, in: bundle) }, [orfPaths], file: file, line: line)
    }

    // Items 1, 2 and 6 of the brief.
    func testDeletingATrackJoinsTheRecordWithARemovalStepAndDropsOnlyThatTracksPerFileRecords() async throws {
        let bundle = try makeBundle(named: "Built")
        let standing = bundleBuildStanding(in: bundle)
        try ProvenanceWriter().write(standing, to: bundle)
        XCTAssertEqual(AffectedResults.kind(of: standing), .annotationTrackImport, "a bundle build with a GFF3 names the import kind")
        try await annotateORFs(bundle)
        let found = try recordOf(bundle)
        let orfStep = try XCTUnwrap(found.steps.last)
        let digests = try orfPaths.map { try digest($0, in: bundle) }

        try await deleteTrack(bundle)

        let record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, standing.workflowName, "the record of how the bundle was made stays at the root")
        XCTAssertEqual(record.argv, standing.argv)
        XCTAssertEqual(record.options.explicit, standing.options.explicit)
        XCTAssertEqual(record.steps.map(\.toolName), standing.steps.map(\.toolName) + [orfName, deleteTrackName, deleteTrackName])
        XCTAssertEqual(record.steps.prefix(standing.steps.count + 1).map(\.id), standing.steps.map(\.id) + [orfStep.id])
        let delete = try XCTUnwrap(record.steps.dropLast().last)
        let removal = try XCTUnwrap(record.steps.last)
        XCTAssertEqual(delete.dependsOn, [orfStep.id])
        XCTAssertFalse(isRemoval(delete))
        for key in ["track_id", "track_name", "removed_payloads"] {
            XCTAssertNotNil(delete.resolvedOptions[key], "the delete's step names \(key)")
        }
        XCTAssertTrue(isRemoval(removal), "the last step is a recorded removal step")
        XCTAssertEqual(relative(removal.inputs, in: bundle), orfPaths, "it names each removed file once")
        XCTAssertEqual(removal.inputs.map(\.checksumSHA256), digests, "with the digest of the bytes before removal")
        XCTAssertEqual(Set(removal.inputs.map(\.role)), [.input])
        XCTAssertTrue(removal.outputs.isEmpty)
        XCTAssertEqual(removal.exitStatus, 0)
        XCTAssertEqual(removal.dependsOn, [delete.id])
        XCTAssertEqual(removal.argv, ["SequenceAnnotationTrackWorkflow.deleteTrack"] + removal.inputs.map(\.path))

        for path in orfPaths {
            XCTAssertNil(try perFileRecord(path, in: bundle), "\(path) was deleted, so it has no record")
        }
        for path in standingPaths {
            XCTAssertEqual(try perFileRecord(path, in: bundle)?.workflowName, standing.workflowName, "\(path) keeps its record")
        }
        let runLevel = record.files + record.outputs + (record.output.map { [$0] } ?? [])
        XCTAssertFalse(relative(runLevel, in: bundle).contains { $0.map(orfPaths.contains) == true }, "the run level names no removed file")
        XCTAssertEqual(AffectedResults.kind(of: record), .annotationTrackImport, "the Inspector still names the kind it had")
        XCTAssertEqual(AffectedResults.builds(of: record), AffectedResults.builds(of: standing))
    }

    // Item 3 of the brief: the case that went red in lane REF.
    func testALaterEditKeepsTheDeletedTracksPerFileRecordsAway() async throws {
        let bundle = try await bundleWithTheORFTrackDeleted(named: "LaterEdit")
        try await updateAnnotation(bundle)
        XCTAssertEqual(try recordOf(bundle).steps.last?.toolName, updateName)
        try assertTheDeletedTrackStaysGone(bundle)
    }

    func testORFsFoundInAnotherTrackKeepTheDeletedTracksPerFileRecordsAway() async throws {
        let bundle = try await bundleWithTheORFTrackDeleted(named: "LaterORFs")
        try await annotateORFs(bundle, trackID: "orfs_other")
        XCTAssertNotNil(try perFileRecord("annotations/orfs_other.db", in: bundle))
        try assertTheDeletedTrackStaysGone(bundle)
    }

    // Item 4 of the brief.
    func testATrackRebuiltUnderTheDeletedIDGetsItsPerFileRecordsBack() async throws {
        let bundle = try await bundleWithTheORFTrackDeleted(named: "Rebuilt")
        try await annotateORFs(bundle)
        let rebuilt = try XCTUnwrap(recordOf(bundle).steps.last)
        XCTAssertEqual(rebuilt.toolName, orfName)
        for path in orfPaths {
            let record = try XCTUnwrap(perFileRecord(path, in: bundle), "\(path) was made again, so it has a record")
            let step = try XCTUnwrap(record.steps.first { $0.id == rebuilt.id }, "\(path)'s record holds the step that made it again")
            XCTAssertEqual(step.outputs.map(\.checksumSHA256), [try digest(path, in: bundle)])
        }
    }

    // Item 5 of the brief.
    func testDeletingRowsInAnExtractionBundleJoinsItsRecordAndKeepsItsKind() async throws {
        let bundle = try makeBundle(named: "Region")
        let standing = extractionStanding(in: bundle)
        try ProvenanceWriter().write(standing, to: bundle)
        XCTAssertEqual(AffectedResults.kind(of: standing), .sequenceExtractionBundle)
        let first = try XCTUnwrap(rowIDs(bundle).first)

        try await deleteRows(bundle, [first])

        var record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, standing.workflowName)
        XCTAssertEqual(record.steps.map(\.toolName), standing.steps.map(\.toolName) + [deleteRowsName])
        XCTAssertEqual(record.steps.last?.resolvedOptions["row_ids"], .array([.integer(Int(first))]))
        XCTAssertEqual(record.steps.last?.resolvedOptions["deleted_count"], .integer(1))
        XCTAssertFalse(record.steps.contains(where: isRemoval), "deleting a row removes no file")
        XCTAssertNotNil(try perFileRecord("annotations/imported.db", in: bundle))
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle)

        try await deleteRows(bundle, try rowIDs(bundle))

        record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, standing.workflowName)
        XCTAssertEqual(record.steps.map(\.toolName), standing.steps.map(\.toolName) + [deleteRowsName, deleteRowsName, deleteRowsName])
        let removal = try XCTUnwrap(record.steps.last)
        XCTAssertTrue(isRemoval(removal))
        XCTAssertEqual(relative(removal.inputs, in: bundle), ["annotations/imported.db"])
        XCTAssertEqual(removal.argv.first, "SequenceAnnotationTrackWorkflow.deleteAnnotations")
        let lastDelete = try XCTUnwrap(record.steps.dropLast().last)
        XCTAssertEqual(removal.dependsOn, [lastDelete.id])
        XCTAssertEqual(lastDelete.resolvedOptions["removed_track"], .boolean(true))
        XCTAssertNil(try perFileRecord("annotations/imported.db", in: bundle))
        for path in ["genome/sequence.fa", "genome/sequence.fa.fai"] {
            XCTAssertEqual(try perFileRecord(path, in: bundle)?.workflowName, standing.workflowName, "\(path) keeps its record")
        }
        let runLevel = record.files + record.outputs + (record.output.map { [$0] } ?? [])
        XCTAssertFalse(relative(runLevel, in: bundle).contains("annotations/imported.db"), "the run level names no removed file")
        XCTAssertNotNil(record.output, "the output moves to the last kept output")
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle, "the Inspector still names the extraction kind")
    }

    // Item 7 of the brief.
    func testABundleWithNoRecordOrAnUnreadableOneGetsTheDeletesOwnRecord() async throws {
        let bare = try makeBundle(named: "Bare")
        try await deleteTrack(bare, trackID: "imported")
        XCTAssertEqual(try recordOf(bare).workflowName, deleteTrackName)
        XCTAssertEqual(try recordOf(bare).steps.map(\.toolName), [deleteTrackName])

        let unreadable = try makeBundle(named: "Unreadable")
        try Data("{ not a record".utf8).write(to: unreadable.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        try await deleteTrack(unreadable, trackID: "imported")
        XCTAssertTrue(try BundleManifest.load(from: unreadable).annotations.isEmpty, "the delete completed")
        XCTAssertEqual(try recordOf(unreadable).workflowName, deleteTrackName)
        XCTAssertEqual(try recordOf(unreadable).steps.map(\.toolName), [deleteTrackName])
    }

    // Item 8 of the brief: the drawer's delete (`ReferenceBundleManualAnnotationService.deleteAnnotation`) reaches the same writer.
    func testTheAppsDeleteKeepsTheBundlesRecordAndDropsTheTracksPerFileRecords() async throws {
        let bundle = try makeBundle(named: "AppDelete")
        let standing = extractionStanding(in: bundle)
        try ProvenanceWriter().write(standing, to: bundle)
        let service = ReferenceBundleManualAnnotationService(toolName: LungfishAppIdentity.recordedToolName)

        for _ in 0..<2 {
            let row = try XCTUnwrap(rowIDs(bundle).first)
            _ = try await service.deleteAnnotation(ReferenceBundleAnnotationRowLocation(trackID: "imported", rowID: row), bundleURL: bundle)
        }

        let record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, standing.workflowName)
        XCTAssertEqual(record.steps.map(\.toolName), standing.steps.map(\.toolName) + [deleteRowsName, deleteRowsName, deleteRowsName])
        XCTAssertTrue(record.steps.last.map(isRemoval) == true)
        XCTAssertNil(try perFileRecord("annotations/imported.db", in: bundle))
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle)
    }
}
