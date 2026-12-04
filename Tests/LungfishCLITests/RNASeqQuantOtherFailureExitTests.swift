// RNASeqQuantOtherFailureExitTests.swift - What `rnaseq quant` exits with when a run fails outside salmon's own exit
// (backlog-zero 2026-11-29 lane W3A-12, RNASEQ-FAILURE-EXIT-TWO-FAMILIES)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// A failure that is not one of the route's own errors fell to exit 1 in `quant`, where `index` exits 64 for a failed build.
/// A salmon that exits 0 and writes no quant folder is such a failure: the folder reader's error reaches the general arm.
final class RNASeqQuantOtherFailureExitTests: XCTestCase {
    private var root: URL!
    private var savedRoot: String?

    override func setUp() async throws {
        savedRoot = ProcessInfo.processInfo.environment["LUNGFISH_STORAGE_ROOT"]
        root = try TestTempDirectory.make(prefix: "rnaseq-quant-other-failure").resolvingSymlinksInPath()
        await NativeToolRunner.shared.clearCache()
    }

    /// `--storage-root` sets `LUNGFISH_STORAGE_ROOT` in the process, which is also where salmon is looked for.
    override func tearDown() async throws {
        if let savedRoot { setenv("LUNGFISH_STORAGE_ROOT", savedRoot, 1) } else { unsetenv("LUNGFISH_STORAGE_ROOT") }
        await NativeToolRunner.shared.clearCache()
        TestTempDirectory.cleanup(root)
    }

    func testASalmonThatWritesNoQuantFolderEndsAsAFailure() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try RNASeqIndexFailedBuildExitTests.installSalmon(under: storage, script: "#!/bin/sh\nexit 0\n")
        try RNASeqQuantExitCodeTests.publishIndex(setID: id, storage: storage)
        let fixtures = try ReadSetFixtures(in: root)
        try RNASeqQuantExitCodeTests.requireRoomForAQuant(in: fixtures.projectURL)

        let (words, thrown) = try await RNASeqQuantExitCodeTests.runQuant(
            fixtures.interleavedRoot, project: fixtures.projectURL, set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.workflowError.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertTrue(words.hasPrefix("Error: "), words)
        XCTAssertTrue(words.contains("quant.sf"), "the words name the file salmon did not write: \(words)")
    }
}
