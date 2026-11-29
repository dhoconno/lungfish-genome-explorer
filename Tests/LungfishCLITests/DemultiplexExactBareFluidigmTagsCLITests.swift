// DemultiplexExactBareFluidigmTagsCLITests.swift - lungfish-cli refuses Exact Bare on reads that carry the Fluidigm tags
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane FLD, ruling FLD-BIO section 2c. The run through the CLI: the refusal throws, so the command exits
// non-zero, and no output folder is written. Exact Bare Barcode runs no tool, so this needs none.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishCLI

final class DemultiplexExactBareFluidigmTagsCLITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-exactbare-fluidigm-tags-cli")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    private static func reverseComplement(_ sequence: String) -> String {
        let table: [Character: Character] = ["A": "T", "C": "G", "G": "C", "T": "A"]
        return String(sequence.reversed().map { table[$0] ?? "N" })
    }

    /// 20 reads `ONT + PE1 + CS1 + 195-base insert + rc(CS2) + barcode + rc(PE2)` of FLD0001 to FLD0010 as LGE lists them, once on
    /// each strand, and FLD0001 to FLD0048 as a definition with no `# kit:` line (ruling FLD-BIO section 2c).
    private func files(in project: URL) throws -> (input: URL, definition: URL) {
        let fld = Array(BarcodeKitRegistry.fluidigmAccessArray.barcodes.prefix(48))
        let ont = "AATGTACTTCGTTCAGTTACGTATTGCT", pe1 = "AATGATACGGCGACCACCGAGATCT", pe2 = "CAAGCAGAAGACGGCATACGAGAT"
        let cs1 = ONTFluidigmAmpliconMaterializer.defaultForwardPrimer, cs2 = ONTFluidigmAmpliconMaterializer.defaultReversePrimer
        var state: UInt64 = 41
        let letters = Array("ACGT")
        var text = ""
        for index in 0..<20 {
            let insert = String((0..<195).map { _ -> Character in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return letters[Int((state >> 33) % 4)]
            })
            let top = pe1 + cs1 + insert + Self.reverseComplement(cs2) + fld[index % 10].i7Sequence + Self.reverseComplement(pe2)
            let read = ont + (index < 10 ? top : Self.reverseComplement(top))
            text += "@r\(index)\n\(read)\n+\n\(String(repeating: "I", count: read.count))\n"
        }
        let input = project.appendingPathComponent("tagged.fastq")
        try text.write(to: input, atomically: true, encoding: .utf8)
        let definition = project.appendingPathComponent("FLD48.csv")
        let rows = fld.map { "\($0.id),\($0.i7Sequence)" }
        try (["id,sequence"] + rows).joined(separator: "\n").appending("\n").write(to: definition, atomically: true, encoding: .utf8)
        return (input, definition)
    }

    /// At the base the CLI wrote sample files, FLD0018 among them. It must refuse, so the command exits non-zero, with the words
    /// that name the ONT Fluidigm route, and write no output folder.
    func testTheCLIRefusesExactBareOnFluidigmTaggedReadsAndWritesNoFolder() async throws {
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let (input, definition) = try files(in: project)
        let output = project.appendingPathComponent("Analyses/demux", isDirectory: true)
        do {
            let command = try FastqDemultiplexSubcommand.parse(
                [input.path, "--kit", definition.path, "-o", output.path, "--engine", "exact-bare"]
            )
            try await command.run()
            let made = (try? FileManager.default.contentsOfDirectory(atPath: output.path)) ?? []
            XCTFail("Exact Bare ran on Fluidigm-tagged reads and wrote \(made.sorted())")
        } catch {
            XCTAssertTrue(String(describing: error).hasPrefix("exactBareFluidigmTags("), "\(error)")
            XCTAssertTrue(error.localizedDescription.contains("lungfish-cli fastq ont-fluidigm-samples"), error.localizedDescription)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a refusal writes no folder")
    }
}
