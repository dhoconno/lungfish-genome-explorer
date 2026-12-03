// VariantEditKeepsBundleRecordTests.swift - A variant edit joins the record that stands at the bundle's root
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishOperations
import LungfishTestSupport

/// Backlog zero lane X1-6C (VARIANT-EDIT-REPLACES-BUNDLE-RECORD). The record at the root of a bundle says how the bundle was
/// made, as an extraction or a `bundle create`. Deleting variants used to write the deletion's own record over it, so that
/// record, and the Affected results row read from it, went with no words. The edit now joins it as the last step, with
/// `joiningTheStandingRecord(_:standing:)`, and the root keeps the kind it had (ruling X1-6B-decide Q4). A bundle with no
/// record still gets the edit's own record, which `VariantEditPinTests` pins.
final class VariantEditKeepsBundleRecordTests: XCTestCase {
    private var root: URL!
    /// Preview 2026.11.16, a build before the fix.
    private let oldBuild = "Lungfish 2026.11.16 (14223)"

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "variant-edit-keeps-record")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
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

    /// An extraction root, whose kind and row the Inspector shows.
    private func extractionRecord(of fixture: VariantEditFixture) -> ProvenanceEnvelope {
        standingRecord(
            AffectedResults.RecordName.extractSequence,
            explicit: ["source_bundle": .file(URL(fileURLWithPath: "/p/Source.lungfishref"))],
            output: fixture.bundleURL.appendingPathComponent("genome/sequence.fa").path
        )
    }

    /// A `bundle create` root that read only a FASTA.
    private func bundleCreateRecord(of fixture: VariantEditFixture) -> ProvenanceEnvelope {
        standingRecord(
            AffectedResults.RecordName.nativeBundleBuild,
            inputs: [root.appendingPathComponent("genome.fa").path],
            output: fixture.bundleURL.appendingPathComponent("genome/sequence.fa").path
        )
    }

    private func recordOf(_ bundle: URL) throws -> ProvenanceEnvelope {
        try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundle))
    }

    private func target(of fixture: VariantEditFixture) -> VariantDeletionMutationTarget {
        VariantDeletionMutationTarget(trackId: "trackA", databaseURL: fixture.databaseURL, trackName: "Variants")
    }

    private var deletion: VariantDeletionMutationService {
        VariantDeletionMutationService(
            toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind
        )
    }

    /// The edit's step joins last, after the standing record's own step, and the record keeps its root.
    private func assertJoined(
        _ record: ProvenanceEnvelope, onto standing: ProvenanceEnvelope, editWords: [String],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(record.workflowName, standing.workflowName, "the record of how the bundle was made stays at the root", file: file, line: line)
        XCTAssertEqual(record.argv, standing.argv, "the root keeps its command", file: file, line: line)
        XCTAssertEqual(record.runtimeIdentity.appVersion, oldBuild, "the root keeps the build that made the bundle", file: file, line: line)
        XCTAssertEqual(
            record.steps.map(\.toolName), [standing.workflowName, LungfishAppIdentity.recordedToolName],
            "the root's own step, then the edit's", file: file, line: line
        )
        let edit = record.steps.last
        XCTAssertEqual(edit?.dependsOn, [standing.steps[0].id], "the edit follows the last step of the record", file: file, line: line)
        for word in editWords {
            XCTAssertTrue(edit?.argv.contains(word) == true, "the edit's step names \(word)", file: file, line: line)
        }
        XCTAssertTrue(record.outputs.contains { $0.path.hasSuffix("genome/sequence.fa") }, "the earlier output stays", file: file, line: line)
        XCTAssertTrue(record.outputs.contains { $0.path.hasSuffix("variants.db") }, "the edited database joins the outputs", file: file, line: line)
        XCTAssertEqual(AffectedResults.kind(of: record), AffectedResults.kind(of: standing), "the root's own kind stays", file: file, line: line)
    }

    // MARK: - Row 1, VariantDeletionMutationService

    func testASelectedDeletionJoinsTheExtractionRecordAsItsLastStep() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let standing = extractionRecord(of: fixture)
        try ProvenanceWriter().write(standing, to: fixture.bundleURL)
        let ids = try fixture.variantIDs()

        let result = try deletion.deleteVariants(
            idsByTrack: ["trackA": [ids[1]]], bundleURL: fixture.bundleURL, targets: [target(of: fixture)]
        )

        XCTAssertEqual(result.totalDeleted, 1)
        let record = try recordOf(fixture.bundleURL)
        assertJoined(record, onto: standing, editWords: ["delete", "selected"])
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle, "the Inspector still names the extraction kind")
        XCTAssertTrue(
            AffectedResults.rows(for: record, kind: .sequenceExtractionBundle).map(\.backlogID).contains("EXTRACT-SAME-SITE-DEDUP"),
            "the extraction's row of an old build stays"
        )
    }

    func testDeletingAllVariantsJoinsTheBundleCreateRecordAsItsLastStep() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let standing = bundleCreateRecord(of: fixture)
        try ProvenanceWriter().write(standing, to: fixture.bundleURL)

        let result = try deletion.deleteAllVariants(bundleURL: fixture.bundleURL, targets: [target(of: fixture)])

        XCTAssertEqual(result.totalDeleted, 3)
        assertJoined(try recordOf(fixture.bundleURL), onto: standing, editWords: ["delete", "all"])
    }

    func testASecondDeletionFollowsTheFirstInTheSameRecord() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let standing = extractionRecord(of: fixture)
        try ProvenanceWriter().write(standing, to: fixture.bundleURL)
        let ids = try fixture.variantIDs()

        _ = try deletion.deleteVariants(idsByTrack: ["trackA": [ids[0]]], bundleURL: fixture.bundleURL, targets: [target(of: fixture)])
        let first = try recordOf(fixture.bundleURL)
        _ = try deletion.deleteVariants(idsByTrack: ["trackA": [ids[2]]], bundleURL: fixture.bundleURL, targets: [target(of: fixture)])

        let record = try recordOf(fixture.bundleURL)
        XCTAssertEqual(record.workflowName, AffectedResults.RecordName.extractSequence, "the root stays after two edits")
        XCTAssertEqual(record.steps.count, 3, "the root's step and one step for each deletion")
        XCTAssertEqual(record.steps.last?.dependsOn, first.steps.last.map { [$0.id] }, "the second deletion follows the first")
    }

    // MARK: - Row 2, VariantSampleMetadataMutationService

    // Editing a sample's metadata, as the Inspector's metadata import does for each sample, or deleting a metadata column,
    // wrote the edit's own record over the root in the same way.

    private func metadataTarget(of fixture: VariantEditFixture) -> VariantSampleMetadataImportTarget {
        VariantSampleMetadataImportTarget(databaseURL: fixture.databaseURL, trackName: "trackA")
    }

    func testASampleMetadataEditJoinsTheExtractionRecordAsItsLastStep() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let standing = extractionRecord(of: fixture)
        try ProvenanceWriter().write(standing, to: fixture.bundleURL)

        let result = try VariantSampleMetadataMutationService().updateSampleMetadata(
            sampleName: "SAMPLE_A", metadata: ["cohort": "treated"], bundleURL: fixture.bundleURL,
            targets: [metadataTarget(of: fixture)]
        )

        XCTAssertEqual(result.totalUpdated, 1)
        let record = try recordOf(fixture.bundleURL)
        assertJoined(record, onto: standing, editWords: ["variant-sample-metadata", "edit"])
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle, "the Inspector still names the extraction kind")
    }

    func testDeletingAMetadataColumnJoinsTheBundleCreateRecordAsItsLastStep() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let standing = bundleCreateRecord(of: fixture)
        try ProvenanceWriter().write(standing, to: fixture.bundleURL)
        let rows = [VariantSampleMetadataMutationRow(name: "SAMPLE_A", sourceFile: "reference.vcf", metadata: ["cohort": "treated"])]

        let result = try VariantSampleMetadataMutationService().deleteMetadataField(
            fieldName: "cohort", sampleRows: rows, bundleURL: fixture.bundleURL, targets: [metadataTarget(of: fixture)]
        )

        XCTAssertEqual(result.totalUpdated, 1)
        assertJoined(try recordOf(fixture.bundleURL), onto: standing, editWords: ["variant-sample-metadata", "delete-field"])
    }

    // MARK: - The manager's ruling on the lane's MOVE TO DECIDE

    // A record the reader cannot read does not stop an edit, which writes its own record as at the base. The metadata import
    // (`lungfish-cli variants import-sample-metadata`, the Import Center) joins the record too. A joined step carries the
    // edit's options and counts, since the joined record keeps only the step.

    private var metadataImport: VariantSampleMetadataImportService {
        VariantSampleMetadataImportService(
            toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind
        )
    }

    private func writeUnreadableRecord(in fixture: VariantEditFixture) throws {
        try Data("previous provenance".utf8).write(to: fixture.bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
    }

    func testARecordThatCannotBeReadDoesNotStopADeletion() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try writeUnreadableRecord(in: fixture)

        let result = try deletion.deleteAllVariants(bundleURL: fixture.bundleURL, targets: [target(of: fixture)])

        XCTAssertEqual(result.totalDeleted, 3)
        XCTAssertEqual(try recordOf(fixture.bundleURL).workflowName, "Variant deletion", "the edit writes its own record")
    }

    func testARecordThatCannotBeReadDoesNotStopAMetadataImport() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try writeUnreadableRecord(in: fixture)

        let result = try metadataImport.importMetadata(
            from: try fixture.writeMetadata(), format: .tsv, bundleURL: fixture.bundleURL, targets: [metadataTarget(of: fixture)]
        )

        XCTAssertEqual(result.totalUpdated, 2)
        XCTAssertNotEqual(try recordOf(fixture.bundleURL).workflowName, AffectedResults.RecordName.extractSequence)
    }

    func testASampleMetadataImportJoinsTheExtractionRecordAsItsLastStep() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let standing = extractionRecord(of: fixture)
        try ProvenanceWriter().write(standing, to: fixture.bundleURL)

        let result = try metadataImport.importMetadata(
            from: try fixture.writeMetadata(), format: .tsv, bundleURL: fixture.bundleURL, targets: [metadataTarget(of: fixture)]
        )

        XCTAssertEqual(result.totalUpdated, 2)
        let record = try recordOf(fixture.bundleURL)
        assertJoined(record, onto: standing, editWords: [])
        XCTAssertEqual(AffectedResults.kind(of: record), .sequenceExtractionBundle, "the Inspector still names the extraction kind")
        guard case .integer(let updated)? = record.steps.last?.resolvedOptions["totalUpdated"] else {
            return XCTFail("the joined step carries the count of updated samples")
        }
        XCTAssertEqual(updated, 2)
        XCTAssertEqual(record.steps.last?.resolvedOptions["format"]?.stringValue, "tsv")
    }

    func testAJoinedDeletionCarriesItsScopeAndCountInItsStep() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try ProvenanceWriter().write(bundleCreateRecord(of: fixture), to: fixture.bundleURL)

        _ = try deletion.deleteAllVariants(bundleURL: fixture.bundleURL, targets: [target(of: fixture)])

        let step = try XCTUnwrap(try recordOf(fixture.bundleURL).steps.last)
        XCTAssertEqual(step.resolvedOptions["scope"]?.stringValue, "all")
        guard case .integer(let deleted)? = step.resolvedOptions["totalDeleted"] else {
            return XCTFail("the joined step carries the count of deleted variants")
        }
        XCTAssertEqual(deleted, 3)
        XCTAssertNotNil(step.runtimeIdentity, "the joined step names the environment that made the edit")
        XCTAssertNotEqual(step.runtimeIdentity?.appVersion, oldBuild, "and not the build that made the bundle")
        guard case .boolean(true)? = step.resolvedOptions["rollbackOnFailure"] else {
            return XCTFail("the joined step carries the edit's defaults")
        }
    }

    func testTheEditedDatabaseIsNamedOnceWithItsNewDigest() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let standing = standingRecord(AffectedResults.RecordName.nativeBundleBuild, output: fixture.databaseURL.path)
        try ProvenanceWriter().write(standing, to: fixture.bundleURL)

        _ = try deletion.deleteAllVariants(bundleURL: fixture.bundleURL, targets: [target(of: fixture)])

        let named = try recordOf(fixture.bundleURL).outputs.filter { $0.path.hasSuffix("variants.db") }
        XCTAssertEqual(named.count, 1, "the edited database is named once in the record's outputs")
        XCTAssertNotEqual(named.first?.checksumSHA256, String(repeating: "a", count: 64), "with its digest after the edit")
    }
}
