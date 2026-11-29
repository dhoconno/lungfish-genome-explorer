// NativeBundleBuilderWhitespaceNameTests.swift - the native builder cuts a sequence name at any whitespace
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow

/// Lane W1-1, row NATIVE-BUILDER-WHITESPACE-NAME-CUT. The native builder cut a header at a space only, while
/// samtools cuts the name at any whitespace. `>seq1<TAB>a` and `>seq1<TAB>b` gave two builder names, passed
/// the repeated-name check of lane N3, and read as one name to samtools.
final class NativeBundleBuilderWhitespaceNameTests: XCTestCase {
    private func writeFASTA(_ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NativeBundleBuilderWhitespaceNameTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let fastaURL = folder.appendingPathComponent("tabs.fa")
        try text.write(to: fastaURL, atomically: true, encoding: .utf8)
        return fastaURL
    }

    @MainActor
    func testTwoHeadersThatShareANameBeforeATabAreRefused() throws {
        let fastaURL = try writeFASTA(">seq1\ta\nACGTACGTAC\n>seq1\tb\nTTGGCCAATT\n")
        XCTAssertThrowsError(try NativeBundleBuilder().parseFASTAForChromosomes(fastaURL)) { error in
            guard case BundleBuildError.duplicateSequenceName(let name) = error else {
                return XCTFail("Expected the repeated-name refusal, got \(error)")
            }
            XCTAssertEqual(name, "seq1")
        }
    }

    @MainActor
    func testATabEndsTheNameAndStartsTheDescription() throws {
        let fastaURL = try writeFASTA(">seq1\tfirst record\nACGTACGTAC\n>seq2 second\nTTGGCCAATT\n")
        let chromosomes = try NativeBundleBuilder().parseFASTAForChromosomes(fastaURL)
        XCTAssertEqual(chromosomes.map(\.name), ["seq1", "seq2"])
        XCTAssertEqual(chromosomes.map(\.fastaDescription), ["first record", "second"])
    }
}
