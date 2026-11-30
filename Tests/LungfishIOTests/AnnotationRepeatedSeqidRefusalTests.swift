// AnnotationRepeatedSeqidRefusalTests.swift - a repeated sequence name refuses only a GFF3 that places a feature on it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishIO

/// REPEATED-NAME-REFUSAL-WORDS item d. A bundle built before the import refused repeated names can hold one
/// name twice, and any GFF3 attached to it was refused (`AnnotationDatabaseRecord.swift:324-331`). A feature
/// on another sequence has one sequence to sit on, so a GFF3 whose seqids are all unique in the bundle now
/// attaches, and a feature on the repeated name is still refused.
final class AnnotationRepeatedSeqidRefusalTests: XCTestCase {
    private static let sizes: [(String, Int64)] = [("seq1", 10), ("seq1", 12), ("seq2", 10)]

    private func write(_ gff3: String) throws -> (gff: URL, database: URL) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("repeated-seqid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let gff = folder.appendingPathComponent("genes.gff3")
        try gff3.write(to: gff, atomically: true, encoding: .utf8)
        return (gff, folder.appendingPathComponent("genes.db"))
    }

    func testAGFF3WithFeaturesOnlyOnAUniqueSequenceIsStored() async throws {
        let files = try write("##gff-version 3\nseq2\ttest\tgene\t1\t5\t.\t+\t.\tID=gene2;Name=gene2\n")

        let stored = try await AnnotationDatabase.createFromGFF3(
            gffURL: files.gff, outputURL: files.database, chromosomeSizes: Self.sizes
        )

        XCTAssertEqual(stored, 1)
    }

    func testAGFF3WithAFeatureOnTheRepeatedSequenceIsStillRefused() async throws {
        let files = try write(
            "##gff-version 3\nseq2\ttest\tgene\t1\t5\t.\t+\t.\tID=gene2\nseq1\ttest\tgene\t1\t5\t.\t+\t.\tID=gene1\n"
        )

        do {
            try await AnnotationDatabase.createFromGFF3(
                gffURL: files.gff, outputURL: files.database, chromosomeSizes: Self.sizes
            )
            XCTFail("A feature on seq1, the name of two sequences, was stored")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("two or more sequences named \"seq1\""), "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.database.path), "the refusal writes no database")
    }
}
