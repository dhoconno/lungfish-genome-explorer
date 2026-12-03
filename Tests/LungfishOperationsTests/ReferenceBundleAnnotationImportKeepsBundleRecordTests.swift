// ReferenceBundleAnnotationImportKeepsBundleRecordTests.swift - Attaching a track adds to the record of a bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

/// Backlog zero lane X1-6B (ANNOT-IMPORT-REPLACES-BUNDLE-RECORD). The record that stands at the root of a reference bundle says
/// how the bundle was made, as an extraction, a GenBank download, an assembly or an earlier import. Attaching a GFF3 track used
/// to write the import's own record over it. The import now joins it as steps and the record keeps its root, which
/// `AffectedResults.kind(of:)` reads.
final class ReferenceBundleAnnotationImportKeepsBundleRecordTests: XCTestCase {
    private var root: URL!
    /// Preview 2026.11.16, the last build of the annotation rows (`AffectedResults+AnnotationRoutes.swift`).
    private let oldBuild = "Lungfish 2026.11.16 (14223)"

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "annotation-import-keeps-record")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private var service: ReferenceBundleAnnotationImportService {
        ReferenceBundleAnnotationImportService(
            toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind
        )
    }

    private func makeBundle(named name: String) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("genome"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("annotations"), withIntermediateDirectories: true)
        try ">chr1\nACGTACGTACGTACGT\n".write(to: bundle.appendingPathComponent("genome/sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t16\t6\t7\n".write(to: bundle.appendingPathComponent("genome/sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            name: name, identifier: "org.lungfish.test.\(UUID().uuidString.lowercased())",
            source: SourceInfo(organism: "Test", assembly: name),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 16,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 16, offset: 6, lineBases: 16, lineWidth: 17)]
            )
        ).save(to: bundle)
        return bundle
    }

    private func writeGFF3(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try "##gff-version 3\nchr1\tRefSeq\tgene\t2\t8\t.\t+\t.\tID=geneA;Name=Gene A\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A record as the writer of the bundle left it, with one step.
    private func standingRecord(
        _ workflow: String, explicit: [String: ParameterValue] = [:], inputs: [String] = [], output: String? = nil
    ) -> ProvenanceEnvelope {
        func descriptor(_ path: String, input: Bool) -> ProvenanceFileDescriptor {
            ProvenanceFileDescriptor(
                path: path, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown,
                role: input ? .input : .output
            )
        }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: oldBuild)
        envelope.options = ProvenanceOptions(explicit: explicit)
        envelope.argv = ["lungfish-cli", workflow, "--keep-me"]
        envelope.files = inputs.map { descriptor($0, input: true) }
        envelope.outputs = output.map { [descriptor($0, input: false)] } ?? []
        envelope.steps = [ProvenanceStep(
            toolName: workflow, toolVersion: "1", argv: envelope.argv, inputs: envelope.files, outputs: envelope.outputs,
            exitStatus: 0, wallTimeSeconds: 1, stderr: nil,
            startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
        )]
        return envelope
    }

    private func recordOf(_ bundle: URL) throws -> ProvenanceEnvelope {
        try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundle))
    }

    func testAnExtractionBundleKeepsItsRecordAndItsAffectedKindWhenATrackIsAttached() async throws {
        let bundle = try makeBundle(named: "Region")
        let standing = standingRecord(
            AffectedResults.RecordName.extractSequence,
            explicit: ["source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref"))],
            output: bundle.appendingPathComponent("genome/sequence.fa").path
        )
        try ProvenanceWriter().write(standing, to: bundle)

        _ = try await service.attachAnnotationTrack(sourceURL: try writeGFF3("genes.gff3"), bundleURL: bundle)

        let record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, AffectedResults.RecordName.extractSequence, "the record of how the bundle was made stays at the root")
        XCTAssertEqual(record.argv, standing.argv)
        XCTAssertEqual(
            record.steps.map(\.toolName), [AffectedResults.RecordName.extractSequence, AffectedResults.RecordName.annotationTrackImport],
            "the extraction step and the import's own step"
        )
        XCTAssertEqual(record.steps.last?.dependsOn, [standing.steps[0].id], "the import follows the last step of the record")
        XCTAssertNotNil(record.steps.last?.runtimeIdentity, "the import step names the build that ran it, not the bundle's")
        XCTAssertNotEqual(record.steps.last?.runtimeIdentity?.appVersion, oldBuild, "the import ran in this build")
        XCTAssertTrue(record.outputs.contains { $0.path.hasSuffix("genome/sequence.fa") }, "the earlier output stays")
        XCTAssertTrue(record.outputs.contains { $0.path.hasSuffix("annotations/genes.db") }, "the track's file joins the outputs")
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle, "the Inspector still names the extraction kind")
        XCTAssertTrue(
            AffectedResults.rows(for: record, kind: .sequenceExtractionBundle).map(\.backlogID).contains("EXTRACT-SAME-SITE-DEDUP"),
            "the extraction's row of an old build stays"
        )
    }

    func testASecondTrackKeepsTheEarlierImportsRecordAndItsAffectedRow() async throws {
        let bundle = try makeBundle(named: "Imported")
        try ProvenanceWriter().write(
            standingRecord(AffectedResults.RecordName.annotationTrackImport, inputs: ["/data/first.gff3"]), to: bundle
        )

        _ = try await service.attachAnnotationTrack(sourceURL: try writeGFF3("second.gff3"), bundleURL: bundle, trackID: "second")

        let record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, AffectedResults.RecordName.annotationTrackImport)
        XCTAssertEqual(record.runtimeIdentity.appVersion, oldBuild, "the first import's build still dates the record")
        XCTAssertEqual(record.steps.count, 2, "the first import's step stays beside the second's")
        XCTAssertEqual(AffectedResults.kind(of: record), .annotationTrackImport)
        XCTAssertTrue(
            AffectedResults.rows(for: record, kind: .annotationTrackImport).map(\.backlogID).contains("ANNOT-IMPORT-SAME-SITE-DEDUP"),
            "the first track came from a GFF3 file of an old build, so its row stays"
        )
    }

    func testABundleWithNoRecordGetsTheImportsOwnRecord() async throws {
        let bundle = try makeBundle(named: "Bare")

        _ = try await service.attachAnnotationTrack(sourceURL: try writeGFF3("genes.gff3"), bundleURL: bundle)

        let record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, AffectedResults.RecordName.annotationTrackImport)
        XCTAssertEqual(record.steps.map(\.toolName), [AffectedResults.RecordName.annotationTrackImport])
        XCTAssertEqual(AffectedResults.kind(of: record), .annotationTrackImport)
    }

    /// A joined record's kind is its root run's own (ruling X1-6B-decide Q4). Only a build after the join fix joins a track, and no
    /// annotation row reaches that build, so a GFF3 attached now must not give an old BED import the import kind and its row.
    func testABEDImportOfAnOldBuildNamesNoKindAfterAGFF3IsAttached() async throws {
        let bundle = try makeBundle(named: "Primers")
        try ProvenanceWriter().write(
            standingRecord(
                AffectedResults.RecordName.annotationTrackImport, explicit: ["format": .string("bed")], inputs: ["/data/primers.bed"]
            ),
            to: bundle
        )

        _ = try await service.attachAnnotationTrack(sourceURL: try writeGFF3("genes.gff3"), bundleURL: bundle)

        let record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, AffectedResults.RecordName.annotationTrackImport, "the BED import stays at the root")
        XCTAssertEqual(record.steps.count, 2)
        XCTAssertNil(AffectedResults.kind(of: record), "the GFF3 attached now owes no import row")
    }

    /// A `bundle create` root with only a FASTA, as above.
    func testABundleCreateOfAnOldBuildNamesNoKindAfterAGFF3IsAttached() async throws {
        let bundle = try makeBundle(named: "Built")
        try ProvenanceWriter().write(
            standingRecord(AffectedResults.RecordName.nativeBundleBuild, inputs: ["/data/genome.fasta"]), to: bundle
        )

        _ = try await service.attachAnnotationTrack(sourceURL: try writeGFF3("genes.gff3"), bundleURL: bundle)

        let record = try recordOf(bundle)
        XCTAssertEqual(record.workflowName, AffectedResults.RecordName.nativeBundleBuild, "the bundle build stays at the root")
        XCTAssertNil(AffectedResults.kind(of: record), "the GFF3 attached now owes no import row")
    }

    /// The import copies the record that sits beside the GFF3 into the bundle's root before it writes its own
    /// (`ProvenanceRehydrator.rehydrate`), so the join reads the bundle's record first (ruling X1-6B-decide Q2).
    func testAGFF3WithItsOwnRecordJoinsTheBundlesRecordAndItsStepsAppearOnce() async throws {
        let bundle = try makeBundle(named: "Region")
        try ProvenanceWriter().write(
            standingRecord(
                AffectedResults.RecordName.extractSequence,
                explicit: ["source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref"))],
                output: bundle.appendingPathComponent("genome/sequence.fa").path
            ),
            to: bundle
        )
        let sourceFolder = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        let gff = sourceFolder.appendingPathComponent("genes.gff3")
        try "##gff-version 3\nchr1\tRefSeq\tgene\t2\t8\t.\t+\t.\tID=geneA;Name=Gene A\n".write(to: gff, atomically: true, encoding: .utf8)
        let sourceRecord = try EnvelopeCopySources.baseEnvelope(workflowName: "annotation source", output: gff)
        try ProvenanceWriter().write(sourceRecord, to: sourceFolder)

        _ = try await service.attachAnnotationTrack(sourceURL: gff, bundleURL: bundle)

        let record = try recordOf(bundle)
        XCTAssertEqual(
            record.workflowName, AffectedResults.RecordName.extractSequence,
            "the bundle's own record stays at the root, not the record that came with the GFF3"
        )
        XCTAssertEqual(
            record.steps.map(\.toolName),
            [AffectedResults.RecordName.extractSequence] + sourceRecord.steps.map(\.toolName)
                + [AffectedResults.RecordName.annotationTrackImport],
            "the extraction, the GFF3's own steps once, then the import"
        )
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle)
    }
}
