// RNASeqQuantMissingTrimGaloreWordsTests.swift - The words of `rnaseq quant --trim` on a Mac with no Trim Galore
// (backlog-zero 2026-11-29 lane W3A-12, RNASEQ-QUANT-MISSING-TRIMGALORE-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// `rnaseq quant` names the RNA-Seq Analysis pack when salmon is missing. With `--trim` and no Trim Galore it printed the tool
/// runner's own line, "Required tool 'trimGalore' was not found in the expected location.", which names no pack. Trim Galore
/// ships in the Third-Party Tools pack.
final class RNASeqQuantMissingTrimGaloreWordsTests: XCTestCase {
    private var root: URL!
    private var savedRoot: String?

    override func setUp() async throws {
        savedRoot = ProcessInfo.processInfo.environment["LUNGFISH_STORAGE_ROOT"]
        root = try TestTempDirectory.make(prefix: "rnaseq-quant-no-trim-galore").resolvingSymlinksInPath()
        await NativeToolRunner.shared.clearCache()
    }

    /// `--storage-root` sets `LUNGFISH_STORAGE_ROOT` in the process, which is also where Trim Galore is looked for.
    override func tearDown() async throws {
        if let savedRoot { setenv("LUNGFISH_STORAGE_ROOT", savedRoot, 1) } else { unsetenv("LUNGFISH_STORAGE_ROOT") }
        await NativeToolRunner.shared.clearCache()
        TestTempDirectory.cleanup(root)
    }

    /// Trim Galore is looked up after the index and before any bundle or the project, so neither is made.
    func testAQuantWithTrimOnAMacWithNoTrimGaloreNamesTheThirdPartyToolsPack() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try RNASeqIndexFailedBuildExitTests.installSalmon(under: storage, script: "#!/bin/sh\nexit 0\n")
        try RNASeqQuantExitCodeTests.publishIndex(setID: id, storage: storage)

        let (words, thrown) = try await RNASeqQuantExitCodeTests.runQuant(
            root.appendingPathComponent("sample.lungfishfastq", isDirectory: true),
            project: root.appendingPathComponent("project.lungfish", isDirectory: true), set: id, storage: storage,
            extra: ["--trim"])
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.dependency.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertEqual(
            words, "Error: Trim Galore is not installed. Install the Third-Party Tools pack on the Packs tab of Plugin Manager.\n")
    }

    /// RNASEQ-SALMON-VERSION-UNKNOWN-EXIT, Trim Galore's half. A trim_galore environment with no conda-meta is a broken
    /// install of the Third-Party Tools pack, so quant exits 126 as a missing tool does. It exited 3.
    func testAQuantWithTrimOnATrimGaloreWithNoReadableVersionExitsAsAMissingTool() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try RNASeqIndexFailedBuildExitTests.installSalmon(under: storage, script: "#!/bin/sh\nexit 0\n")
        try RNASeqQuantExitCodeTests.publishIndex(setID: id, storage: storage)
        try SIGTERMPinSupport.writeExecutable(
            "#!/bin/sh\nexit 0\n", at: storage.appendingPathComponent("conda/envs/trim_galore/bin/trim_galore"))

        let (words, thrown) = try await RNASeqQuantExitCodeTests.runQuant(
            root.appendingPathComponent("sample.lungfishfastq", isDirectory: true),
            project: root.appendingPathComponent("project.lungfish", isDirectory: true), set: id, storage: storage,
            extra: ["--trim"])
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.dependency.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertTrue(words.hasPrefix("Error: Lungfish could not read the version of trim_galore from its environment at "), words)
        XCTAssertTrue(words.hasSuffix("Install the Third-Party Tools pack again, on the Packs tab of Plugin Manager.\n"), words)
    }
}
