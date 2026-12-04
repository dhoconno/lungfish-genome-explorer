// NaoMgsSummaryMateScoresTests.swift - `nao-mgs summary` averages each placed mate, as the import now does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI

/// NAOMGS-STREAM-MATE-SCORES-SHARED (ruling W3-BIO-A:24). The import and `nao-mgs summary` must give one Avg Identity
/// and one Avg Bit Score for one file. The summary reads the parser, which scored each mate on its own before this
/// row, so this pins the numbers the import now matches: on the ruling's table (`with_rev_start.tsv`, copied from
/// `tmp-W3-BIO-A/nao`) 95.0 and 130.0.
final class NaoMgsSummaryMateScoresTests: XCTestCase {
    private static let table = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/naomgs/mate-counts/with_rev_start.tsv")

    func testSummaryGivesTheMateAveragesTheImportGives() async throws {
        let command = try NaoMgsCommand.SummarySubcommand.parse([Self.table.path, "--format", "tsv"])
        let output = try await CLIStandardOutputCapture.capture { try await command.run() }
        let fields = try XCTUnwrap(
            output.split(separator: "\n").first { $0.hasPrefix("12345\t") }, "the taxon's line: \(output)"
        ).split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(fields[2], "6", "six placed mates")
        XCTAssertEqual(fields[3], "95.0", "avg identity of mates at 100 and 90")
        XCTAssertEqual(fields[4], "130.0", "avg score of mates at 200 and 60")
    }
}

/// Captures what a command prints on standard output, as `NaoMgsSummarySecondMateTests` does.
enum CLIStandardOutputCapture {
    static func capture(_ operation: () async throws -> Void) async throws -> String {
        let pipe = Pipe()
        let originalStdout = dup(STDOUT_FILENO)
        fflush(stdout)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        defer {
            fflush(stdout)
            dup2(originalStdout, STDOUT_FILENO)
            close(originalStdout)
        }
        do {
            try await operation()
        } catch {
            fflush(stdout)
            pipe.fileHandleForWriting.closeFile()
            throw error
        }
        fflush(stdout)
        dup2(originalStdout, STDOUT_FILENO)
        pipe.fileHandleForWriting.closeFile()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
