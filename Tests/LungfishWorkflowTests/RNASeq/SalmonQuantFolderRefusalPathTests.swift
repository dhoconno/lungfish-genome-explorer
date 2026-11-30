// SalmonQuantFolderRefusalPathTests.swift - the reader names a refused folder by its path (backlog-zero lane X2-3, SALMON-READER-REFUSAL-NAMES-LAST-FOLDER-ONLY)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// SALMON-READER-REFUSAL-NAMES-LAST-FOLDER-ONLY: nf-core's layout is `<sample>/quant`, so `A/quant` and `B/quant` import
/// together. The reader named a refused folder by its last name alone, `quant`, so a refusal of one of them did not say
/// which. It names the path the reader was given, which the CLI makes from the path the person typed.
final class SalmonQuantFolderRefusalPathTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "salmon-refusal-path") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// `A/quant` and `B/quant`, each a copy of one salmon run, with `damage` applied to the second.
    private func twoFolders(damage: (URL) throws -> Void) throws -> (a: URL, b: URL) {
        let source = RNASeqFixtures.salmonRun("SRR896663")
        let a = root.appendingPathComponent("A/quant", isDirectory: true)
        let b = root.appendingPathComponent("B/quant", isDirectory: true)
        for folder in [a, b] {
            try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: folder)
        }
        try damage(b)
        return (a, b)
    }

    /// Reads both folders and returns the words of the refusal of `B/quant`, after checking that `A/quant` reads.
    private func refusalOfB(damage: (URL) throws -> Void, file: StaticString = #filePath, line: UInt = #line) throws -> (words: String, b: URL) {
        let (a, b) = try twoFolders(damage: damage)
        XCTAssertNoThrow(try SalmonQuantFolderReader.read(folder: a), file: file, line: line)
        do {
            _ = try SalmonQuantFolderReader.read(folder: b)
        } catch {
            return (error.localizedDescription, b)
        }
        XCTFail("B/quant was not refused", file: file, line: line)
        return ("", b)
    }

    private func assertNamesBNotA(_ words: String, _ b: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(words.contains("\(b.path)"), "the words name the path B/quant: \(words)", file: file, line: line)
        XCTAssertFalse(words.contains("/A/quant"), "the words name no other folder: \(words)", file: file, line: line)
    }

    func testAFolderWithoutAFileIsNamedByItsPathAndNotByItsLastName() throws {
        let (words, b) = try refusalOfB { try FileManager.default.removeItem(at: $0.appendingPathComponent("lib_format_counts.json")) }
        XCTAssertEqual(words, "The salmon folder \(b.path) has no lib_format_counts.json, so it cannot be imported.")
        assertNamesBNotA(words, b)
    }

    func testAQuantTableThatCannotBeReadIsNamedByItsPath() throws {
        let (words, b) = try refusalOfB { try "Name\tLength\nT1\t10\n".write(to: $0.appendingPathComponent("quant.sf"), atomically: true, encoding: .utf8) }
        XCTAssertEqual(words, "\(b.path)/quant.sf could not be read, because its first line names no Name and NumReads columns.")
        assertNamesBNotA(words, b)
    }

    func testAJSONFileThatCannotBeReadIsNamedByItsPath() throws {
        let (words, b) = try refusalOfB { try "not json".write(to: $0.appendingPathComponent("cmd_info.json"), atomically: true, encoding: .utf8) }
        XCTAssertTrue(words.hasPrefix("\(b.path)/cmd_info.json could not be read, because it is not the JSON salmon writes"), words)
        assertNamesBNotA(words, b)
    }
}
