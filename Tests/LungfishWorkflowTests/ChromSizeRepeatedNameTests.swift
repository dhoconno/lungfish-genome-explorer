// ChromSizeRepeatedNameTests.swift - the BED clips refuse a repeated sequence name in words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow

/// Lane W1-1, row CHROM-SIZE-UNIQUE-KEYS-TRAPS. Both BED clips keyed a dictionary by sequence name with
/// `Dictionary(uniqueKeysWithValues:)`, so two sizes of one name trapped the process. Each clip now throws
/// the repeated-name refusal lane N3 gave the native builder.
final class ChromSizeRepeatedNameTests: XCTestCase {
    private static let refusalWords = "More than one sequence is named \"a\". A sequence takes its name from the first word "
        + "of its header line. Make each sequence name unique and try again."

    private func writeBED(_ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChromSizeRepeatedNameTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let bedURL = folder.appendingPathComponent("features.bed")
        try text.write(to: bedURL, atomically: true, encoding: .utf8)
        return bedURL
    }

    private func assertRepeatedNameRefusal(_ error: Error, file: StaticString = #filePath, line: UInt = #line) {
        guard case BundleBuildError.duplicateSequenceName(let name) = error else {
            return XCTFail("Expected the repeated-name refusal, got \(error)", file: file, line: line)
        }
        XCTAssertEqual(name, "a", file: file, line: line)
        XCTAssertEqual(error.localizedDescription, Self.refusalWords, file: file, line: line)
    }

    func testHelperClipRefusesTwoSizesOfOneName() throws {
        let bedURL = try writeBED("a\t0\t5\tgene1\n")
        XCTAssertThrowsError(
            try BundleBuildHelpers.clipBEDCoordinates(bedURL: bedURL, chromosomeSizes: [("a", 10), ("a", 20)])
        ) { assertRepeatedNameRefusal($0) }
    }

    func testHelperClipStillClipsUniqueNames() throws {
        let bedURL = try writeBED("a\t0\t5\tgene1\nb\t12\t14\tgene2\n")
        try BundleBuildHelpers.clipBEDCoordinates(bedURL: bedURL, chromosomeSizes: [("a", 3), ("b", 10)])
        XCTAssertEqual(try String(contentsOf: bedURL, encoding: .utf8), "a\t0\t3\tgene1\n")
    }

    @MainActor
    func testNativeBuilderClipRefusesTwoSizesOfOneName() throws {
        let bedURL = try writeBED("a\t0\t5\tgene1\n")
        let builder = NativeBundleBuilder()
        XCTAssertThrowsError(
            try builder.clipBEDCoordinates(bedURL: bedURL, chromosomeSizes: [("a", 10), ("a", 20)])
        ) { assertRepeatedNameRefusal($0) }
    }
}
