// VariantSampleMetadataStoredValueProbeTests.swift - Every writer of a sample's metadata stores string values
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe lane PRB3 of backlog zero (VARIANT-METADATA-MERGE-ON-FAILED-READ, ruling BP3 Q2). `sampleMetadata(name:)`
// reads the stored JSON as `[String: String]`, so one stored value that is not a string (a JSON number, a boolean,
// null) reads the whole set as empty, and an import merged onto it drops the sample's other keys with no words. This
// pin holds that the app's writers never store such a value: the sheet import (the Import Metadata button and
// `lungfish-cli variants import-sample-metadata`) and the drawer's edit (`updateSampleMetadata`) store every cell as a
// JSON string, even one that reads as a number, a boolean or null, so a second import keeps the first one's keys.

import Foundation
import SQLite3
import XCTest
@testable import LungfishIO

final class VariantSampleMetadataStoredValueProbeTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PRB3-metadata-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private let twoSampleVCF = """
    ##fileformat=VCFv4.3
    ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
    #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tSAMPLE_A\tSAMPLE_B
    chr1\t100\trs100\tA\tG\t30.0\tPASS\t.\tGT\t0/1\t1/1
    """

    private func write(_ text: String, to name: String) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The stored metadata JSON of each sample, read from the column itself, as `[String: Any]`.
    private func storedMetadata(_ dbURL: URL) throws -> [String: [String: Any]] {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        XCTAssertEqual(sqlite3_open_v2(dbURL.path, &connection, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_prepare_v2(connection, "SELECT name, metadata FROM samples", -1, &statement, nil), SQLITE_OK)
        var result: [String: [String: Any]] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            let name = String(cString: sqlite3_column_text(statement, 0))
            let json = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? "{}"
            let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
            result[name] = try XCTUnwrap(object as? [String: Any], "metadata of \(name) is not a JSON object: \(json)")
        }
        return result
    }

    /// Cells that read as a number, a boolean, null, a list or an object are stored as strings by the sheet import and
    /// the drawer's edit, so a later import of one new key keeps every key already there.
    func testEveryWriterStoresStringsSoASecondImportKeepsTheFirstKeys() throws {
        let vcfURL = try write(twoSampleVCF, to: "two.vcf")
        let dbURL = tempDir.appendingPathComponent("two.db")
        try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        let db = try VariantDatabase(url: dbURL, readWrite: true)

        // Route 1: the sheet import, TSV and CSV, with cells that look like JSON scalars.
        let tsv = "sample_name\tage\tvaccinated\tct\tunknown\nSAMPLE_A\t34\ttrue\t1e3\tnull\n"
        XCTAssertEqual(try db.importSampleMetadata(from: write(tsv, to: "first.tsv"), format: .tsv), 1)
        let csv = "sample_name,age,list,object\nSAMPLE_B,41,[1],\"{\"\"a\"\":1}\"\n"
        XCTAssertEqual(try db.importSampleMetadata(from: write(csv, to: "first.csv"), format: .csv), 1)
        // Route 2: the drawer's edit, which hands the whole set to updateSampleMetadata.
        var edited = db.sampleMetadata(name: "SAMPLE_B")
        edited["flag"] = "false"
        try db.updateSampleMetadata(name: "SAMPLE_B", metadata: edited)

        let stored = try storedMetadata(dbURL)
        for (sample, metadata) in stored {
            for (key, value) in metadata {
                XCTAssertTrue(value is String, "\(sample).\(key) is stored as \(type(of: value)), not a string")
            }
        }
        XCTAssertEqual(stored["SAMPLE_A"]?.count, 4)
        XCTAssertEqual(stored["SAMPLE_B"]?.count, 4)

        // A second import of one new key keeps the first import's keys on both samples.
        let second = "sample_name\tsite\nSAMPLE_A\tA\nSAMPLE_B\tB\n"
        XCTAssertEqual(try db.importSampleMetadata(from: write(second, to: "second.tsv"), format: .tsv), 2)
        XCTAssertEqual(
            db.sampleMetadata(name: "SAMPLE_A"),
            ["age": "34", "vaccinated": "true", "ct": "1e3", "unknown": "null", "site": "A"]
        )
        XCTAssertEqual(db.sampleMetadata(name: "SAMPLE_B")["age"], "41")
        XCTAssertEqual(db.sampleMetadata(name: "SAMPLE_B")["flag"], "false")
        XCTAssertEqual(db.sampleMetadata(name: "SAMPLE_B")["site"], "B")
        XCTAssertEqual(db.sampleMetadata(name: "SAMPLE_B").count, 5)
    }
}
