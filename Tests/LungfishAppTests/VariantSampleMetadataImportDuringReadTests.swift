// VariantSampleMetadataImportDuringReadTests.swift - Lane SV3, row VARIANT-METADATA-IMPORT-COMMIT-IGNORED
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The Inspector's TSV/CSV sample metadata import (`presentMetadataImportPanel` in
// `InspectorViewController+MetadataImport.swift`) runs `VariantSampleMetadataImportService.importMetadata`, which calls
// `VariantDatabase.importSampleMetadata`. A read on a read-only connection in the app fails a write's lock at once with
// SQLITE_IOERR_LOCK (lane SV1). The import ignored the result of each update and of its COMMIT, so it returned as if it
// had imported, the service wrote a record of the import, and the Inspector only logged a failure. The reads here are
// held as SV1's tests hold them (`VariantFilterChipCountTests`): a read-only connection in this process that ends its
// read after 0.5 s, or one that outlasts the import's 1 s wait.

import XCTest
import SQLite3
import LungfishCore
import LungfishIO
import LungfishWorkflow

final class VariantSampleMetadataImportDuringReadTests: XCTestCase {

    private nonisolated(unsafe) var root: URL!
    private nonisolated(unsafe) var bundleURL: URL!
    private nonisolated(unsafe) var databaseURL: URL!
    private nonisolated(unsafe) var metadataURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("variant-metadata-import-read-\(UUID().uuidString)", isDirectory: true)
        bundleURL = root.appendingPathComponent("reference.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try "{}".write(to: bundleURL.appendingPathComponent(BundleManifest.filename), atomically: true, encoding: .utf8)
        let vcfURL = root.appendingPathComponent("variants.vcf")
        try """
            ##fileformat=VCFv4.2
            ##contig=<ID=chr1,length=1000>
            ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
            #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1
            chr1\t100\trs100\tA\tG\t40\tPASS\t.\tGT\t0/1

            """.write(to: vcfURL, atomically: true, encoding: .utf8)
        databaseURL = bundleURL.appendingPathComponent("variants.db")
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: databaseURL)
        metadataURL = root.appendingPathComponent("metadata.tsv")
        try "sample\tcohort\nS1\tcase\n".write(to: metadataURL, atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    /// The database's import, made during a read that ends after 0.5 s, waits for the read to end and is kept.
    func testAnImportMadeWhileAReadIsHeldWaitsForItAndIsKept() throws {
        releaseRead(try holdRead(), after: 0.5)
        let database = try VariantDatabase(url: databaseURL, readWrite: true)
        XCTAssertEqual(try database.importSampleMetadata(from: metadataURL, format: .tsv), 1)
        XCTAssertEqual(
            try VariantDatabase(url: databaseURL).sampleMetadata(name: "S1")["cohort"], "case",
            "the import waited for the read to end and was kept")
    }

    /// The Inspector's route, made during a read that ends after 0.5 s: the value is kept and the record says so.
    func testTheInspectorsImportMadeWhileAReadIsHeldIsKeptWithItsRecord() throws {
        releaseRead(try holdRead(), after: 0.5)
        let result = try importThroughTheInspectorsService()
        XCTAssertEqual(result.totalUpdated, 1)
        XCTAssertEqual(
            try VariantDatabase(url: databaseURL).sampleMetadata(name: "S1")["cohort"], "case",
            "the import waited for the read to end and was kept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordURL.path), "the bundle records the import")
    }

    /// A read that outlasts the import's 1 s wait: the import throws, so the Inspector shows its failure, the database
    /// keeps its old value, and no record says the file was imported.
    func testTheInspectorsImportThatCannotWaitOutTheReadThrowsAndWritesNoRecord() throws {
        let reader = try holdRead()
        var thrown: (any Error)?
        XCTAssertThrowsError(try importThroughTheInspectorsService(), "the import that was not kept throws") { thrown = $0 }
        releaseRead(reader, after: 0)
        print("SV3 the import threw: \(String(describing: thrown))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordURL.path), "no record says the file was imported")
        XCTAssertNil(try VariantDatabase(url: databaseURL).sampleMetadata(name: "S1")["cohort"], "the old value stays")
    }

    /// An update that SQLite refuses inside the import's transaction: the import throws, keeps nothing, and no record
    /// says the file was imported. At the base a refused update was counted as not updated and the import went on.
    func testAnImportWhoseUpdateIsRefusedThrowsAndWritesNoRecord() throws {
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(databaseURL.path, &writer, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(writer,
            "CREATE TRIGGER sv3_refuse BEFORE UPDATE OF metadata ON samples BEGIN SELECT RAISE(ABORT, 'refused'); END;",
            nil, nil, nil), SQLITE_OK)
        sqlite3_close(writer)
        XCTAssertThrowsError(
            try VariantDatabase(url: databaseURL, readWrite: true).importSampleMetadata(from: metadataURL, format: .tsv),
            "a refused update throws")
        XCTAssertThrowsError(try importThroughTheInspectorsService(), "the Inspector's import throws")
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordURL.path), "no record says the file was imported")
        XCTAssertNil(try VariantDatabase(url: databaseURL).sampleMetadata(name: "S1")["cohort"], "the old value stays")
    }

    // MARK: - Helpers

    private var recordURL: URL { bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename) }

    private func importThroughTheInspectorsService() throws -> VariantSampleMetadataImportResult {
        try VariantSampleMetadataImportService(
            toolName: LungfishAppIdentity.recordedToolName, toolKind: LungfishAppIdentity.recordedToolKind
        ).importMetadata(
            from: metadataURL, format: .tsv, bundleURL: bundleURL,
            targets: [VariantSampleMetadataImportTarget(databaseURL: databaseURL)])
    }

    /// A read on a read-only connection, as the viewer's and the drawer's reads are, held until `releaseRead`.
    private func holdRead() throws -> OpaquePointer? {
        var reader: OpaquePointer?
        XCTAssertEqual(
            sqlite3_open_v2(databaseURL.path, &reader, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(reader, "BEGIN; SELECT COUNT(*) FROM variants;", nil, nil, nil), SQLITE_OK)
        return reader
    }

    /// Ends the held read and closes its connection after `delay` seconds, or now when `delay` is 0.
    private func releaseRead(_ reader: OpaquePointer?, after delay: TimeInterval) {
        nonisolated(unsafe) let heldReader = reader
        let release = {
            sqlite3_exec(heldReader, "COMMIT", nil, nil, nil)
            sqlite3_close(heldReader)
        }
        if delay == 0 { release() } else { DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: release) }
    }
}
