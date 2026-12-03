// FASTQQualityScoreOriginMultiFileTests.swift - The counted-read test reads every file of a bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X10-8, FLUIDIGM-UNLINKED-MULTIFILE-PRIMARY. The reader's own-reads test read only a bundle's first file
// (`FASTQBundle.resolvePrimaryFASTQURL`), while the dashboard's figures span every file
// (`FASTQBundle.resolveAllFASTQURLs`). A bundle with counted reads in one file and scored reads in another read as one
// kind by the order of its files. It reads each file, and counted reads in any file hide the written Q40, since no
// figure is right for such a mix (rulings BIO-FLUIDIGM-UNLINKED and BIO-FLUIDIGM-CHILDREN F6).

import XCTest
@testable import LungfishIO

final class FASTQQualityScoreOriginMultiFileTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("multi-file-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Reads in the form `CountedFASTQMaterializer` writes: the name `u%06d;size=N` and `I` on every base.
    private static let countedText = (1...3).map {
        "@u\(String(format: "%06d", $0));size=\(4 + $0)\nACGTACGTAC\n+\nIIIIIIIIII\n"
    }.joined()

    /// Reads an instrument scored.
    private static let scoredText = (1...3).map {
        "@A00123:7:H5XYZDSXX:1:1101:\(1000 + $0):1000 1:N:0:ACGT\nACGTACGTAC\n+\nIIIIFFFF::\n"
    }.joined()

    /// A bundle with no derived manifest holding `files` in order, as an import or a two-source extraction writes one.
    private func plainBundle(_ files: [(name: String, text: String)]) throws -> URL {
        let bundle = root.appendingPathComponent("\(UUID().uuidString).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        for file in files {
            try file.text.write(to: bundle.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
        }
        return bundle
    }

    func testATwoFileBundleWithCountedReadsInEitherFileReadsAsPlaceholder() throws {
        for (first, second, order) in [
            (Self.countedText, Self.scoredText, "counted reads first"),
            (Self.scoredText, Self.countedText, "scored reads first"),
        ] {
            let bundle = try plainBundle([("a.fastq", first), ("b.fastq", second)])
            XCTAssertEqual(
                FASTQBundle.resolveAllFASTQURLs(for: bundle)?.map(\.lastPathComponent), ["a.fastq", "b.fastq"],
                "\(order): the dashboard's figures span both files"
            )
            XCTAssertTrue(
                FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: bundle),
                "\(order): the bundle reads as one kind by the order of its files"
            )
        }
    }

    /// Controls: two files of scored reads, and a file inside a mixed bundle, which is asked about itself.
    func testTwoFilesOfScoredReadsAndOneFileAskedAboutItselfKeepTheirAnswers() throws {
        let scored = try plainBundle([("a.fastq", Self.scoredText), ("b.fastq", Self.scoredText)])
        XCTAssertFalse(FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: scored), "two files of scored reads")

        let mixed = try plainBundle([("a.fastq", Self.scoredText), ("b.fastq", Self.countedText)])
        XCTAssertFalse(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: mixed.appendingPathComponent("a.fastq")),
            "the scored file"
        )
        XCTAssertTrue(
            FASTQQualityScoreOrigin.readsCarryPlaceholderScores(fastqURL: mixed.appendingPathComponent("b.fastq")),
            "the counted file"
        )
    }
}
