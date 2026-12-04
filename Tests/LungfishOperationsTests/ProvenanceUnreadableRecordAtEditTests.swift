// ProvenanceUnreadableRecordAtEditTests.swift - An edit keeps a record it cannot read, and says so
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishOperations
import LungfishTestSupport

/// Backlog zero lane RUE (RECORD-UNREADABLE-AT-EDIT). An edit of a bundle joins the record at the bundle's root as its last
/// step. A record that exists but cannot be read, such as one cut short, used to go with no words: the three variant edits
/// wrote their own record over it, and the annotation attach stopped with the reader's raw JSON error. The edit now keeps the
/// old bytes as `.lungfish-provenance.unreadable-<UTC time>.json` beside the new record, which starts with the edit, and the
/// result's warning says so. It does not refuse, since a refusal would stop every later edit of that bundle.
final class ProvenanceUnreadableRecordAtEditTests: XCTestCase {
    private var root: URL!
    /// A record cut short.
    private let truncated = Data(#"{"trunc"#.utf8)
    private let words = "LGE could not read this bundle's record file, so it kept it as "

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "record-unreadable-at-edit")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private func writeTruncatedRecord(in bundle: URL) throws {
        try truncated.write(to: bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename))
    }

    /// The result's warning, read by its label so that this file builds at the base, where no result carries one.
    private func warning(of result: Any) -> String? {
        Mirror(reflecting: result).children.first { $0.label == "provenanceWarning" }?.value as? String
    }

    /// The old bytes are kept under the unreadable name, the root holds the edit's own record, and the result says both.
    private func assertKept(
        in bundle: URL, result: Any, workflow: String?, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: bundle.path).sorted()
        let kept = names.filter { $0.hasPrefix(".lungfish-provenance.unreadable-") }
        XCTAssertEqual(kept.count, 1, "the old record is kept beside the new one, but the bundle holds \(names)", file: file, line: line)
        if let name = kept.first {
            XCTAssertNotNil(
                name.range(of: #"^\.lungfish-provenance\.unreadable-\d{8}T\d{6}Z\.json$"#, options: .regularExpression),
                "the kept file is named for the UTC time of the edit: \(name)", file: file, line: line
            )
            XCTAssertEqual(
                try Data(contentsOf: bundle.appendingPathComponent(name)), truncated, "the kept file holds the old bytes",
                file: file, line: line
            )
        }
        let record = try ProvenanceEnvelopeReader.load(from: bundle)
        XCTAssertNotNil(record, "the root holds a record that reads", file: file, line: line)
        if let workflow {
            XCTAssertEqual(record?.workflowName, workflow, "the new record starts with the edit", file: file, line: line)
        }
        let said = warning(of: result) ?? ""
        XCTAssertTrue(said.contains(words), "the result says so, but its warning is '\(said)'", file: file, line: line)
        XCTAssertTrue(kept.first.map { said.contains($0) } == true, "the warning names the kept file: '\(said)'", file: file, line: line)
    }

    // MARK: - The probe, VariantDeletionMutationService

    func testADeletionKeepsARecordItCannotReadAndSaysSo() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try writeTruncatedRecord(in: fixture.bundleURL)

        let result = try VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli").deleteAllVariants(
            bundleURL: fixture.bundleURL,
            targets: [VariantDeletionMutationTarget(trackId: "trackA", databaseURL: fixture.databaseURL, trackName: "Variants")]
        )

        XCTAssertEqual(result.totalDeleted, 3)
        try assertKept(in: fixture.bundleURL, result: result, workflow: "Variant deletion")
        XCTAssertTrue(
            warning(of: result)?.hasSuffix(" beside the new record, which starts with this edit.") == true,
            "the words hold no raw reason and no path: \(warning(of: result) ?? "")"
        )
    }

    /// An intact record the edit cannot open (mode 000). At the base the publication's snapshot could not inspect it, so the
    /// edit stopped with a raw error. Its bytes are now kept under the unreadable name and the edit completes. On a volume
    /// without `RENAME_EXCL` (ExFAT, FAT, SMB; `exfat-tests.sh --simulate`) the rename's fallback opens the source to check
    /// it, which mode 000 refuses, so the edit stops before it writes anything and the record keeps its bytes and its name.
    func testADeletionKeepsAnIntactRecordItCannotOpen() throws {
        let fixture = try VariantEditFixture.make(in: root)
        let record = fixture.bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)
        try ProvenanceWriter().write(ProvenanceEnvelope.fixture(), to: fixture.bundleURL)
        let intact = try Data(contentsOf: record)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: record.path)
        let service = VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli")
        let targets = [VariantDeletionMutationTarget(trackId: "trackA", databaseURL: fixture.databaseURL, trackName: "Variants")]

        if PortableRename.Operations.processSimulatesUnsupportedFlags {
            XCTAssertThrowsError(try service.deleteAllVariants(bundleURL: fixture.bundleURL, targets: targets))
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: record.path)
            XCTAssertEqual(try Data(contentsOf: record), intact, "the record keeps its bytes under its own name")
            XCTAssertFalse(
                try FileManager.default.contentsOfDirectory(atPath: fixture.bundleURL.path)
                    .contains { $0.hasPrefix(".lungfish-provenance.unreadable-") },
                "nothing is set aside when the move is refused"
            )
            return
        }

        let result = try service.deleteAllVariants(bundleURL: fixture.bundleURL, targets: targets)

        XCTAssertEqual(result.totalDeleted, 3)
        let kept = try FileManager.default.contentsOfDirectory(atPath: fixture.bundleURL.path)
            .filter { $0.hasPrefix(".lungfish-provenance.unreadable-") }
        XCTAssertEqual(kept.count, 1, "the record it could not open is kept")
        if let name = kept.first {
            let keptURL = fixture.bundleURL.appendingPathComponent(name)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: keptURL.path)
            XCTAssertEqual(try Data(contentsOf: keptURL), intact, "with its bytes as they were")
        }
        XCTAssertTrue(warning(of: result)?.contains(words) == true, "the result says so: \(warning(of: result) ?? "")")
    }

    /// A deletion that matches no variant writes no record, so a kept record goes back to its name.
    func testADeletionThatMatchesNothingLeavesTheUnreadableRecordWhereItWas() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try writeTruncatedRecord(in: fixture.bundleURL)

        let result = try VariantDeletionMutationService(toolName: "lungfish-cli", toolKind: "cli").deleteVariants(
            idsByTrack: ["trackA": [999_999]], bundleURL: fixture.bundleURL,
            targets: [VariantDeletionMutationTarget(trackId: "trackA", databaseURL: fixture.databaseURL, trackName: "Variants")]
        )

        XCTAssertEqual(result.totalDeleted, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)), truncated)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: fixture.bundleURL.path).contains {
            $0.hasPrefix(".lungfish-provenance.unreadable-")
        })
    }

    // MARK: - The two sample metadata writers

    func testASampleMetadataEditKeepsARecordItCannotReadAndSaysSo() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try writeTruncatedRecord(in: fixture.bundleURL)

        let result = try VariantSampleMetadataMutationService().updateSampleMetadata(
            sampleName: "SAMPLE_A", metadata: ["cohort": "treated"], bundleURL: fixture.bundleURL,
            targets: [VariantSampleMetadataImportTarget(databaseURL: fixture.databaseURL, trackName: "trackA")]
        )

        XCTAssertEqual(result.totalUpdated, 1)
        try assertKept(in: fixture.bundleURL, result: result, workflow: nil)
    }

    func testASampleMetadataImportKeepsARecordItCannotReadAndSaysSo() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try writeTruncatedRecord(in: fixture.bundleURL)

        let result = try VariantSampleMetadataImportService(toolName: "lungfish-cli", toolKind: "cli").importMetadata(
            from: try fixture.writeMetadata(), format: .tsv, bundleURL: fixture.bundleURL,
            targets: [VariantSampleMetadataImportTarget(databaseURL: fixture.databaseURL, trackName: "trackA")]
        )

        XCTAssertEqual(result.totalUpdated, 2)
        try assertKept(in: fixture.bundleURL, result: result, workflow: nil)
    }

    /// A cancelled import writes no record, so the rollback leaves the root with none and the kept record goes back to its
    /// own name with its bytes (the `defer` in `importMetadata`).
    func testACancelledSampleMetadataImportLeavesTheUnreadableRecordWhereItWas() throws {
        let fixture = try VariantEditFixture.make(in: root)
        try writeTruncatedRecord(in: fixture.bundleURL)
        let metadata = try fixture.writeMetadata()

        XCTAssertThrowsError(
            try VariantSampleMetadataImportService(toolName: "lungfish-cli", toolKind: "cli").importMetadata(
                from: metadata, format: .tsv, bundleURL: fixture.bundleURL,
                targets: [VariantSampleMetadataImportTarget(databaseURL: fixture.databaseURL, trackName: "trackA")],
                shouldCancel: { true }
            )
        ) { XCTAssertTrue($0 is CancellationError, "the import stops as cancelled: \($0)") }

        XCTAssertEqual(try Data(contentsOf: fixture.bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename)), truncated)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: fixture.bundleURL.path).contains {
            $0.hasPrefix(".lungfish-provenance.unreadable-")
        })
    }

    // MARK: - ReferenceBundleAnnotationImportService

    private func makeReferenceBundle() throws -> URL {
        let bundle = root.appendingPathComponent("Region.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("genome"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("annotations"), withIntermediateDirectories: true)
        try ">chr1\nACGTACGTACGTACGT\n".write(to: bundle.appendingPathComponent("genome/sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t16\t6\t7\n".write(to: bundle.appendingPathComponent("genome/sequence.fa.fai"), atomically: true, encoding: .utf8)
        try BundleManifest(
            name: "Region", identifier: "org.lungfish.test.\(UUID().uuidString.lowercased())",
            source: SourceInfo(organism: "Test", assembly: "Region"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 16,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 16, offset: 6, lineBases: 16, lineWidth: 17)]
            )
        ).save(to: bundle)
        return bundle
    }

    func testAnAnnotationAttachCompletesAndKeepsARecordItCannotRead() async throws {
        let bundle = try makeReferenceBundle()
        try writeTruncatedRecord(in: bundle)
        let gff = root.appendingPathComponent("genes.gff3")
        try "##gff-version 3\nchr1\tRefSeq\tgene\t2\t8\t.\t+\t.\tID=geneA;Name=Gene A\n".write(to: gff, atomically: true, encoding: .utf8)

        let result: ReferenceBundleAnnotationImportResult
        do {
            result = try await ReferenceBundleAnnotationImportService(toolName: "lungfish-cli", toolKind: "cli")
                .attachAnnotationTrack(sourceURL: gff, bundleURL: bundle)
        } catch {
            return XCTFail("the attach completes, but it stopped with: \(error.localizedDescription)")
        }

        XCTAssertEqual(result.featureCount, 1)
        try assertKept(in: bundle, result: result, workflow: AffectedResults.RecordName.annotationTrackImport)
    }
}
