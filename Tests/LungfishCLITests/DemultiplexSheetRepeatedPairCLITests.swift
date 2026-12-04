// DemultiplexSheetRepeatedPairCLITests.swift - Two samples of a dual definition that name one barcode pair are refused
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 3 lane W3A-1, row DEMUX-SHEET-REPEATED-PAIR-UNCHECKED (a probe). A sample sheet reaches
// `lungfish-cli fastq demultiplex` as the sample_name column of a barcode definition, which is also how the Demux tab's
// Demultiplex... button writes its table (`FASTQDemultiplexPlanLaunch.swift`). Rows rowA and rowB hold one pair and name
// the samples s1 and s2. No read can be told to belong to one of them and not the other, so every route must refuse
// before any read is written, in words that name both rows and the pair. The probe runs the CLI as a person does, so it
// reads the exit status too, once with the engine Cutadapt and once with Read Names (`--engine header-index`). Both
// refusals come before any tool runs, so the test needs none.

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishCLI

final class DemultiplexSheetRepeatedPairCLITests: XCTestCase {
    private static let cliBinaryURL: URL? = {
        let buildProductsDirectory = Bundle(for: DemultiplexSheetRepeatedPairCLITests.self).bundleURL.deletingLastPathComponent()
        return CLITestBinaryResolver.cliBinaryURL(buildProductsDirectory: buildProductsDirectory)
    }()

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-sheet-repeated-pair-cli")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    private static let pair = (i7: "ACGGTCAT", i5: "TTAGCCGA")
    private static let other = (i7: "GCTAAGTC", i5: "CATTGCCA")

    /// The sheet as a definition: rowA and rowB hold one pair and name the samples s1 and s2, and rowC holds a pair of
    /// its own. `kitLine` puts a `# kit:` line first, as the Demux tab writes for a plan made on a built-in kit.
    private static func definition(kitLine: String?) -> String {
        var lines = kitLine.map { ["# kit: \($0)"] } ?? []
        lines += [
            "id,sequence,secondary_sequence,sample_name",
            "rowA,\(pair.i7),\(pair.i5),s1",
            "rowB,\(pair.i7),\(pair.i5),s2",
            "rowC,\(other.i7),\(other.i5),s3",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// Eight reads, six of the repeated pair and two of rowC's, with each pair in the read name as bcl2fastq writes it
    /// and in the bases at both ends, so the read names and the bases both carry it.
    private static func reads() -> String {
        var state: UInt64 = 23
        let letters = Array("ACGT")
        var text = ""
        for index in 0..<8 {
            let (i7, i5) = index < 6 ? pair : other
            let insert = String((0..<60).map { _ -> Character in
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return letters[Int((state >> 33) % 4)]
            })
            let bases = i7 + insert + reverseComplement(i5)
            text += "@r\(index) 1:N:0:\(i7)+\(i5)\n\(bases)\n+\n\(String(repeating: "I", count: bases.count))\n"
        }
        return text
    }

    private static func reverseComplement(_ bases: String) -> String {
        String(bases.reversed().map { base -> Character in
            switch base {
            case "A": return "T"
            case "C": return "G"
            case "G": return "C"
            default: return "A"
            }
        })
    }

    private struct Outcome {
        let exitCode: Int32
        let stderr: String
        let counts: String?
    }

    /// Runs `fastq demultiplex` on the reads with the definition and the engine, and reads the per-sample counts of a
    /// run that wrote a manifest.
    private func run(kitLine: String?, engine: String, name: String) throws -> (Outcome, [String]) {
        let project = root.appendingPathComponent("\(name).lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let input = project.appendingPathComponent("reads.fastq")
        try Self.reads().write(to: input, atomically: true, encoding: .utf8)
        let definition = project.appendingPathComponent("Plate.csv")
        try Self.definition(kitLine: kitLine).write(to: definition, atomically: true, encoding: .utf8)
        let output = project.appendingPathComponent("Analyses/demux", isDirectory: true)
        let arguments = ["fastq", "demultiplex", input.path, "--kit", definition.path, "-o", output.path, "--engine", engine]

        let binary = try XCTUnwrap(Self.cliBinaryURL, "build lungfish-cli beside the test bundle")
        let errURL = project.appendingPathComponent("stderr.txt")
        let outURL = project.appendingPathComponent("stdout.txt")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.standardError = try FileHandle(forWritingTo: errURL)
        process.standardOutput = try FileHandle(forWritingTo: outURL)
        try process.run()
        process.waitUntilExit()
        let stderr = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
        let counts = DemultiplexManifest.load(from: output).map { manifest in
            (manifest.barcodes.map { "\($0.sampleName ?? $0.barcodeID)=\($0.readCount)" }
                + ["unassigned=\(manifest.unassigned.readCount)"]).joined(separator: " ")
        }
        return (Outcome(exitCode: process.terminationStatus, stderr: stderr, counts: counts), ["lungfish-cli"] + arguments)
    }

    /// Each run is refused, writes no manifest, and names both rows and the pair, as the refusal of a definition with no
    /// sample names does. Every refusal of `fastq demultiplex` exits 1 at the base of this lane, not 3, which is a finding
    /// of lane W3A-1 for all of its refusals, so the status is held only to a refusal here.
    private func assertRefused(kitLine: String?, engine: String, name: String) throws {
        let (outcome, command) = try run(kitLine: kitLine, engine: engine, name: name)
        let label = "\(name) [\(command.joined(separator: " "))]"
        XCTAssertNil(outcome.counts, "\(label): the run wrote samples with no word: \(outcome.counts ?? "")")
        XCTAssertNotEqual(outcome.exitCode, 0, "\(label): exit \(outcome.exitCode), stderr: \(outcome.stderr)")
        for needed in ["\"rowA\"", "\"rowB\"", Self.pair.i7, Self.pair.i5, "nothing was run"] {
            XCTAssertTrue(outcome.stderr.contains(needed), "\(label), \(needed): \(outcome.stderr)")
        }
        XCTAssertFalse(outcome.stderr.contains("rowC"), "\(label): \(outcome.stderr)")
    }

    /// A custom dual definition whose sample sheet names two rows of one pair, with the engine Cutadapt.
    func testCustomDefinitionSheetWithOnePairOnTwoRowsIsRefusedWithCutadapt() throws {
        try assertRefused(kitLine: nil, engine: "cutadapt", name: "custom-cutadapt")
    }

    /// The same definition with the engine Read Names.
    func testCustomDefinitionSheetWithOnePairOnTwoRowsIsRefusedWithReadNames() throws {
        try assertRefused(kitLine: nil, engine: "header-index", name: "custom-readnames")
    }

    /// The definition the Demux tab writes for a plan made on a built-in dual kit, with its `# kit:` line, and the engine
    /// Cutadapt.
    func testKitLineDefinitionSheetWithOnePairOnTwoRowsIsRefusedWithCutadapt() throws {
        try assertRefused(kitLine: "truseq-ht-dual", engine: "cutadapt", name: "kitline-cutadapt")
    }

    /// The same `# kit:` definition with the engine Read Names, which Detect's Proceed chooses for a count from the names.
    func testKitLineDefinitionSheetWithOnePairOnTwoRowsIsRefusedWithReadNames() throws {
        try assertRefused(kitLine: "truseq-ht-dual", engine: "header-index", name: "kitline-readnames")
    }
}
