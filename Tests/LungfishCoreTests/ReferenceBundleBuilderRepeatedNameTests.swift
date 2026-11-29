// ReferenceBundleBuilderRepeatedNameTests.swift - the Core builder refuses two sequences of one name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// Lane W1-1, row CORE-BUILDER-REPEATED-NAME-UNCHECKED. The Core builder runs when `bundle create` finds no
/// tools and in `extract contigs`. Its FASTA parse had no repeated-name check, so two `>a` records gave a
/// bundle that listed the name twice. It now refuses with the native builder's words (lane N3).
final class ReferenceBundleBuilderRepeatedNameTests: XCTestCase {
    @MainActor
    func testTwoRecordsOfOneNameAreRefusedInWordsAndNoBundleIsLeft() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReferenceBundleBuilderRepeatedNameTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("output", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fastaURL = root.appendingPathComponent("repeated.fa")
        try ">a first\nACGTACGTAC\n>a second\nTTGGCCAATT\n".write(to: fastaURL, atomically: true, encoding: .utf8)

        let configuration = BuildConfiguration(
            name: "Repeated",
            identifier: "org.lungfish.test.repeated",
            fastaURL: fastaURL,
            outputDirectory: output,
            source: SourceInfo(organism: "Test", assembly: "v1"),
            compressFASTA: false
        )

        do {
            let bundleURL = try await ReferenceBundleBuilder().build(configuration: configuration) { _, _, _ in }
            XCTFail("The builder made \(bundleURL.lastPathComponent) from two records named a")
        } catch {
            guard case BundleBuildError.duplicateSequenceName(let name) = error else {
                return XCTFail("Expected the repeated-name refusal, got \(error)")
            }
            XCTAssertEqual(name, "a")
            XCTAssertEqual(
                error.localizedDescription,
                "More than one sequence is named \"a\". A sequence takes its name from the first word "
                    + "of its header line. Make each sequence name unique and try again."
            )
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [])
    }
}
