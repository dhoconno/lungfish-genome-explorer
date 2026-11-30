// NativeBundleBuilderRepeatedNamesListTests.swift - the repeated-name refusal names each repeated name, up to three
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow

/// REPEATED-NAME-REFUSAL-WORDS item b. The refusal named only the first repeated name
/// (`NativeBundleBuilder.swift:1392-1393`), so a FASTA with several repeated names took one refusal and
/// one fix for each. It now names the first three and counts the rest.
final class NativeBundleBuilderRepeatedNamesListTests: XCTestCase {
    private func writeFASTA(_ names: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("repeated-names-list-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("genome.fa")
        try names.map { ">\($0) record\nACGTACGTAC\n" }.joined().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor
    private func refusalWords(_ names: [String]) throws -> String {
        let fastaURL = try writeFASTA(names)
        do {
            _ = try NativeBundleBuilder().parseFASTAForChromosomes(fastaURL)
        } catch {
            return error.localizedDescription
        }
        XCTFail("The parse of \(names) finished, and a refusal was expected")
        return ""
    }

    @MainActor
    func testFourRepeatedNamesNameTheFirstThreeAndCountTheRest() throws {
        let words = try refusalWords(["a", "a", "b", "c", "b", "d", "c", "e", "d"])
        XCTAssertEqual(
            words,
            "Each of these names is used by more than one sequence: \"a\", \"b\", \"c\" and 1 more. "
                + "A sequence takes its name from the first word of its header line. "
                + "Make each sequence name unique and try again."
        )
    }

    @MainActor
    func testTwoRepeatedNamesAreBothNamed() throws {
        let words = try refusalWords(["a", "b", "a", "b"])
        XCTAssertTrue(words.hasPrefix("Each of these names is used by more than one sequence: \"a\" and \"b\". "), words)
    }

    @MainActor
    func testOneRepeatedNameKeepsItsWords() throws {
        let words = try refusalWords(["a", "b", "a"])
        XCTAssertTrue(words.hasPrefix("More than one sequence is named \"a\". "), words)
    }
}
