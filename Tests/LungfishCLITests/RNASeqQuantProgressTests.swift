// RNASeqQuantProgressTests.swift - `rnaseq quant --format json` prints one progress event a sample
// (backlog-zero 2026-11-29 lane W3-2, RNASEQ-QUANT-NO-PROGRESS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// The Quantify row showed no progress until the quant ended, since the command printed nothing a sample. With
/// `--format json` it prints one `progress` event before each sample and its summary last, which the app reads.
extension RNASeqQuantCommandTests {
    func testAJSONQuantPrintsOneProgressEventASampleBeforeItsSummary() async throws {
        let set = try await makeSetAndIndex()
        let bundles = [try pairBundle("A"), try pairBundle("B")]
        let words = arguments(bundles, set: set, project: fixtures.projectURL, name: "Progress", extra: ["--format", "json"])
        let pipe = Pipe()
        fflush(stdout)
        let original = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        var thrown: (any Error)?
        do { try await run(words, project: fixtures.projectURL, name: "Progress") } catch { thrown = error }
        fflush(stdout)
        dup2(original, STDOUT_FILENO)
        close(original)
        pipe.fileHandleForWriting.closeFile()
        let lines = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(separator: "\n").map(String.init)
        XCTAssertNil(thrown, "ended with \(String(describing: thrown))")

        let summary = try XCTUnwrap(lines.last.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] })
        let samples = try XCTUnwrap(summary["samples"] as? [String], lines.joined(separator: "\n"))
        XCTAssertEqual(samples.count, 2)
        let events = lines.compactMap { try? CLIEventLineDecoder().decode(line: $0) }
        XCTAssertEqual(events, samples.enumerated().map { number, id in
            CLIEvent.progress(fraction: Double(number) / 2, message: "Counting sample \(number + 1) of 2: \(id)")
        }, lines.joined(separator: "\n"))
    }

    /// The app reads the CLI's standard output on a pipe, where `print` is block-buffered, so an event printed without a
    /// flush reaches the row only when the command exits. With standard output fully buffered, the pipe holds both progress
    /// lines when the command returns and before this test flushes, and the summary, printed last and unflushed, not yet.
    func testTheProgressLinesAreOnThePipeBeforeTheCommandFlushesItsOwnOutput() async throws {
        let set = try await makeSetAndIndex()
        let bundles = [try pairBundle("A"), try pairBundle("B")]
        let words = arguments(bundles, set: set, project: fixtures.projectURL, name: "Flushed", extra: ["--format", "json"])
        let pipe = Pipe()
        let reading = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(reading, F_SETFL, O_NONBLOCK)
        fflush(stdout)
        setvbuf(stdout, nil, _IOFBF, 1 << 16)
        let original = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        var thrown: (any Error)?
        do { try await run(words, project: fixtures.projectURL, name: "Flushed") } catch { thrown = error }
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        let count = read(reading, &buffer, buffer.count)
        fflush(stdout)
        dup2(original, STDOUT_FILENO)
        close(original)
        setvbuf(stdout, nil, _IOLBF, 0)
        pipe.fileHandleForWriting.closeFile()
        XCTAssertNil(thrown, "ended with \(String(describing: thrown))")

        let early = String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self).split(separator: "\n").map(String.init)
        let events = early.compactMap { try? CLIEventLineDecoder().decode(line: $0) }
        XCTAssertEqual(events.count, 2, "on the pipe before the flush: \(early)")
        XCTAssertTrue(events.allSatisfy { if case .progress = $0 { return true } else { return false } }, "\(events)")
        XCTAssertFalse(early.contains { $0.contains("\"result\"") }, "the summary is printed last and not flushed: \(early)")
    }
}
