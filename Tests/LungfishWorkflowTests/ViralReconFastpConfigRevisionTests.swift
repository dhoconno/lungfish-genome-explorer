// ViralReconFastpConfigRevisionTests.swift - The single-end adapter config is written only for the pinned Viral Recon release
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// VIRALRECON-SE-ADAPTER-CONFIG-ANY-VERSION (ruling BIO-c, item L8). The config holds the FASTP words of viralrecon 3.0.0,
// so in another revision it would replace that revision's own. `writeIfNeeded` takes the revision, resolves it as
// `NFCoreSupportedWorkflow.launchEnvironment(forVersion:)` does, and for another revision writes nothing and hands the
// line that says why to `note`. The run-level cases are in `ViralReconSingleEndAdapterRevisionRunTests`.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class ViralReconFastpConfigRevisionTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        let folder = try TestTempDirectory.make(prefix: "viralrecon-fastp-revision")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        root = folder.resolvingSymlinksInPath()
    }

    private func decision(_ name: String, paired: Bool) -> ViralReconReadPairingDecision {
        ViralReconReadPairingDecision(
            sampleName: name,
            sourceFASTQURLs: [URL(fileURLWithPath: "/reads/\(name).fastq.gz")],
            layout: paired ? .pairedFiles : .singleEnd,
            handling: paired ? .asPairs : .asSingle,
            reason: "test"
        )
    }

    /// What `writeIfNeeded` returned, and the lines it handed to `note`.
    private func write(
        _ decisions: [ViralReconReadPairingDecision], version: String, params: [String: String] = [:]
    ) throws -> (written: ViralReconFastpConfig.Written?, notes: [String]) {
        var notes: [String] = []
        let written = try ViralReconFastpConfig.writeIfNeeded(
            readPairing: decisions, params: params, version: version,
            launchFolder: root.appendingPathComponent("launch", isDirectory: true),
            stagingRoot: root.appendingPathComponent("launch/inputs", isDirectory: true),
            note: { notes.append($0) }
        )
        return (written, notes)
    }

    func testAnotherRevisionWritesNoConfigAndSaysSo() throws {
        let result = try write([decision("S1", paired: false)], version: "2.6.0")
        XCTAssertNil(result.written)
        XCTAssertEqual(
            result.notes,
            ["Viral Recon 2.6.0 trims its single-end samples with its own fastp settings, and fastp picks the adapter from the reads."])
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent("launch/lungfish-fastp-adapters.config").path),
            "no config file for another revision")
    }

    func testAnEmptyVersionTheReleaseAndThePinsRevisionWriteAsToday() throws {
        let pin = try NextflowWorkflowDescriptor.viralRecon.resolveBundledPin()
        for version in ["", "3.0.0", pin.revision] {
            let result = try write([decision("S1", paired: false)], version: version)
            XCTAssertNotNil(result.written, "version '\(version)' is the pinned release")
            XCTAssertEqual(result.notes, [], "version '\(version)' needs no line")
        }
    }

    func testARunWithNoSingleEndSampleOrWithFastpSkippedSaysNothing() throws {
        let paired = try write([decision("S1", paired: true)], version: "2.6.0")
        XCTAssertNil(paired.written)
        XCTAssertEqual(paired.notes, [])
        let skipped = try write([decision("S1", paired: false)], version: "2.6.0", params: ["skip_fastp": "true"])
        XCTAssertNil(skipped.written)
        XCTAssertEqual(skipped.notes, [])
    }

    func testTheRevisionIsResolvedAsLaunchEnvironmentResolvesIt() throws {
        let workflow = try XCTUnwrap(NFCoreSupportedWorkflowCatalog.supportedWorkflows.first { $0.name == "viralrecon" })
        let pin = try NextflowWorkflowDescriptor.viralRecon.resolveBundledPin()
        for version in ["", "3.0.0", pin.revision, "2.6.0", "3.1.0", "dev"] {
            let holdsThe300Override = workflow.launchEnvironment(forVersion: version)["NXF_SYNTAX_PARSER"] == "v1"
            XCTAssertEqual(
                ViralReconFastpConfig.isPinnedRelease(version: version), holdsThe300Override, "version '\(version)'")
        }
    }
}
