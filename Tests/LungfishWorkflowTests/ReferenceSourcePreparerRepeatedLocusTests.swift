// ReferenceSourcePreparerRepeatedLocusTests.swift - a GenBank file with two records of one LOCUS name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row GENBANK-REPEATED-LOCUS-SQL-WORDS (backlog-zero 2026-11-29, lane X8-8, from the W12-2 review). A GenBank file
// with two records of one LOCUS name was refused with SQLite's words, `UNIQUE constraint failed: records.sequence_name`,
// which name neither the repeated name nor the step. The preparer now refuses it before it writes anything, with
// words that name the LOCUS and say what to do.

import XCTest
@testable import LungfishWorkflow
@testable import LungfishIO

final class ReferenceSourcePreparerRepeatedLocusTests: XCTestCase {
    func testTwoRecordsOfOneLocusAreRefusedWithLocusWords() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("repeated.gb")
        try Self.genBank(first: "RECORD1", second: "RECORD1").write(to: sourceURL, atomically: true, encoding: .utf8)
        let working = root.appendingPathComponent("working", isDirectory: true)

        do {
            _ = try await ReferenceSourcePreparer().prepare(
                sourceURL: sourceURL, bundleName: "Repeated", tempDirectory: working
            )
            XCTFail("A file of two records with one LOCUS name must be refused")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "More than one GenBank record is named \"RECORD1\". A record takes its sequence name from its LOCUS line. "
                    + "Give each record a unique LOCUS name and try again."
            )
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: working.appendingPathComponent("genbank_records.sqlite").path),
            "A refused file leaves no record store"
        )
    }

    /// Two records of two names still prepare, so the refusal is for a repeat only.
    func testTwoRecordsOfTwoNamesStillPrepare() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("distinct.gb")
        try Self.genBank(first: "RECORD1", second: "RECORD2").write(to: sourceURL, atomically: true, encoding: .utf8)

        let prepared = try await ReferenceSourcePreparer().prepare(
            sourceURL: sourceURL, bundleName: "Distinct",
            tempDirectory: root.appendingPathComponent("working", isDirectory: true)
        )
        XCTAssertEqual(prepared.sequenceNames, ["RECORD1", "RECORD2"])
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReferenceSourcePreparerRepeatedLocusTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Two one-feature-free records whose LOCUS lines carry the names `first` and `second`.
    private static func genBank(first: String, second: String) -> String {
        func record(_ name: String, bases: String) -> String {
            "LOCUS       \(name)                  4 bp    DNA     linear   UNK 01-JAN-2024\n"
                + "DEFINITION  Record \(name).\nACCESSION   \(name)\nORIGIN\n        1 \(bases)\n//\n"
        }
        return record(first, bases: "acgt") + record(second, bases: "tgca")
    }
}
