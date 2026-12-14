// FASTQImportTiledProtocolConformanceTests.swift - The tiled protocol's follow-up through the real leaf and minimap2
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Darwin
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Lane L4 TILED-PROTOCOL with real tools. The GUI's recorded follow-up and the script's `fastq amplicon-downsample`
/// each run through the leaf, with the managed minimap2, on set1a at cap 50, and the two children are the same byte
/// for byte, member by member. FASTQImportTiledProtocolTests holds the same check with a stand-in minimap2.
@MainActor
final class FASTQImportTiledProtocolConformanceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "tiled-protocol-conformance")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    func testTheGUIChildEqualsTheCLIChildWithMinimap2() async throws {
        let parent = try FASTQImportTiledProtocolTests.parentBundle(in: folder)
        let config = FASTQImportConfiguration(
            inputFiles: FASTQImportTiledProtocolTests.reads, detectedPlatform: .illumina, confirmedPlatform: .illumina,
            pairingMode: .pairedEnd, qualityBinning: .none, skipClumpify: false, deleteOriginals: false,
            postImportRecipe: nil, resolvedPlaceholders: [:], recipeName: nil, compressionLevel: .balanced
        )
        .settingImportProtocol(RecipeRegistryV2.ImportProtocol.tiledAmpliconsID)
        .settingAmpliconDownsample(50)
        .settingAmpliconDownsamplePrimer(AmpliconDownsamplePrimerInput(
            bedPath: FASTQImportTiledProtocolTests.bed.path, referencePath: FASTQImportTiledProtocolTests.reference.path
        ))
        var digests: [[String: String]] = []
        for name in ["gui", "cli"] {
            let output = folder.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let argv = name == "gui"
                ? try FASTQImportTiledProtocolTests.followUpArguments(parent: parent, configuration: config, output: output)
                : FASTQImportTiledProtocolTests.scriptArguments(parent: parent, output: output)
            let reads = FASTQImportTiledProtocolTests.parentReads(parent)
            // The leaf reads the parent's R1 with `--r2`, as the bundle's two files.
            var leafArguments = Array(argv.dropFirst(3))
            leafArguments[0] = reads[0].path
            leafArguments += ["--r2", reads[1].path]
            let leaf = try FastqAmpliconDownsampleSubcommand.parse(leafArguments)
            try await leaf.run()
            let child = output.appendingPathComponent("amplicon-cap-n50.lungfishfastq")
            digests.append(try FASTQImportTiledProtocolTests.memberDigests(of: child))
        }
        XCTAssertEqual(Set(digests[0].keys), Set(digests[1].keys), "the two children hold the same members")
        let payload = FASTQImportTiledProtocolTests.payloadMembers(digests[0])
        XCTAssertTrue(payload.contains("R1.fastq") && payload.contains("R2.fastq"), "the child holds reads: \(payload)")
        for member in payload { XCTAssertEqual(digests[0][member], digests[1][member], member) }
        print("tiled-protocol parity: " + payload.map { "\($0) \(digests[0][$0] ?? "")" }.joined(separator: "; "))
    }
}
