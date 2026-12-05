// BAMRemoveTrackWarningOnceTests.swift - bam remove-track warns of a leftover file once, as an event, when events are on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import Synchronization
import XCTest
import LungfishCore
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishCLI

/// Lane W3C-5, row BAM-REMOVE-TRACK-WARNING-TWICE. A file the removal could not delete was warned of twice in the
/// Operations log, once as the WARNING event and once as an INFO status line "Warning: ...", since the leaf's `say` prints
/// with events on too. With events on the event alone carries the warning now, as in the leaves of X9-8.
final class BAMRemoveTrackWarningOnceTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "bam-remove-track-warning")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private final class Lines: Sendable {
        private let state = Mutex<[String]>([])
        func append(_ line: String) { state.withLock { $0.append(line) } }
        var events: [CLIEvent] {
            let decoder = CLIEventLineDecoder()
            return state.withLock { $0 }.compactMap { try? decoder.decodeLine($0)?.event }
        }
    }

    func testALeftoverFileIsWarnedOnceAsAnEventAndNotAgainOnStandardError() async throws {
        let fixture = try DerivedAlignmentTrackFixture.make(in: root)
        // An immutable file cannot be deleted, so the removal leaves it and warns.
        let stuck = fixture.bundleURL.appendingPathComponent(DerivedAlignmentTrackFixture.derivedArtifactPaths[1])
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: stuck.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: stuck.path) }
        let command = try BAMCommand.RemoveTrackSubcommand.parse([
            "--bundle", fixture.bundleURL.path, "--track", DerivedAlignmentTrackFixture.derivedTrackID, "--format", "json",
        ])
        let lines = Lines()

        let captured = try await StandardErrorCapture.run {
            try await command.execute(eventsOn: true, quiet: false, emit: lines.append)
        }

        let warnings = lines.events.compactMap { event -> String? in
            if case let .log(.warning, message) = event { return message }
            return nil
        }
        XCTAssertEqual(warnings, ["Could not delete \(stuck.lastPathComponent), which the bundle no longer names."])
        XCTAssertFalse(
            captured.standardError.split(separator: "\n").contains { $0.contains("Warning:") }, captured.standardError
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: stuck.path), "the file the removal could not delete stays")
    }
}
