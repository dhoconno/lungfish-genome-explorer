// NaoMgsSummarySecondMateTests.swift - `nao-mgs summary` counts each placed mate, as the app does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI

/// NAOMGS-PARSER-DROPS-SECOND-MATE (ruling W2-BIO R-3): on a four-row paired file the app showed 6 hits and
/// `lungfish-cli nao-mgs summary` printed "Total virus hits: 3", since the parser kept only each row's first mate and
/// dropped a row whose only placed mate was the second. The summary now counts the six placed mates.
final class NaoMgsSummarySecondMateTests: XCTestCase {
    private static let fourRowFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/naomgs/paired-mates/virus_hits_final.tsv")

    /// Red at the base, which printed 3.
    func testSummaryPrintsTheSixPlacedMatesTheAppCounts() async throws {
        let command = try NaoMgsCommand.SummarySubcommand.parse([Self.fourRowFile.path, "--no-color"])
        let output = try await Self.captureStandardOutput { try await command.run() }
        let line = try XCTUnwrap(
            output.split(separator: "\n").first { $0.contains("Total virus hits") }, "the summary prints its total: \(output)"
        )
        XCTAssertEqual(
            line.split(separator: " ").last.map(String.init), "6",
            "two full pairs, one first mate and one second mate: \(line)"
        )
    }

    private static func captureStandardOutput(_ operation: () async throws -> Void) async throws -> String {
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
