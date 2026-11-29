// DemultiplexDualWordsByNameTests.swift - A Custom Definition named like a built-in kit gets the words of a definition
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

/// Backlog zero lane W2-8, DEMUX-DUAL-WORDS-BY-NAME (S3). The refusal of a dual kit at 5' End or 3' End told a Custom
/// Definition from a built-in kit by display name, so a definition named "Nextera XT Index Kit v2" got the words of the
/// built-in kit, which lack the distance sentence. The refusal was right and its words were not. The error now carries
/// whether the kit is built in.
final class DemultiplexDualWordsByNameTests: XCTestCase {
    private var project: URL!

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("dual-words-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let project { try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }
    }

    /// The words of the refusal `preflight` throws for `kit` at 5' End with no sample sheet.
    private func refusalWords(for kit: BarcodeKitDefinition) async throws -> String {
        let input = project.appendingPathComponent("reads.fastq")
        try "@r1\nACGTACGTACGTACGT\n+\nIIIIIIIIIIIIIIII\n".write(to: input, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: kit,
            outputDirectory: project.appendingPathComponent("demux-out", isDirectory: true),
            barcodeLocation: .fivePrime, threads: 1
        )
        do {
            try await DemultiplexingPipeline().preflight(config: config)
        } catch let error as DemultiplexError {
            return try XCTUnwrap(error.errorDescription)
        }
        XCTFail("\(kit.displayName) at 5' End leaves one index free, so the preflight must refuse it")
        return ""
    }

    /// Base: the words of the built-in kit, which name no distance, since the definition's display name is the kit's.
    func testACustomDefinitionNamedLikeABuiltInKitGetsTheWordsOfADefinition() async throws {
        let name = BarcodeKitRegistry.nexteraXTv2.displayName
        let custom = try BarcodeKitRegistry.loadCustomKit(
            text: "id,i7_sequence,i5_sequence\nD01,TGGGCGAA,AGGAGTTA\n", name: name
        )
        XCTAssertEqual(custom.displayName, name)
        XCTAssertEqual(custom.pairingMode, .fixedDual)
        XCTAssertNil(custom.sourceKitID)
        let words = try await refusalWords(for: custom)
        XCTAssertTrue(words.contains("\"\(name)\""), words)
        XCTAssertTrue(words.contains("set 5' Distance and 3' Distance to that many bases"), words)
        XCTAssertTrue(words.contains("--max-distance-5prime and --max-distance-3prime"), words)
    }

    /// The built-in kit keeps its words, since its indexes sit at the read ends.
    func testTheBuiltInKitKeepsItsWordsWithNoDistance() async throws {
        let words = try await refusalWords(for: BarcodeKitRegistry.nexteraXTv2)
        XCTAssertTrue(words.contains("Choose Both Ends (on the command line, --location bothends) and run it again."), words)
        XCTAssertFalse(words.contains("Distance"), words)
    }
}
