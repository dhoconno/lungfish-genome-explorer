// DemultiplexFormBeforeSaturatedKitTests.swift - A kit the check for chance matches cannot judge is refused before a form is chosen
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2 lane X5-1, row DEMUX-FORM-BEFORE-SATURATED-KIT. Preflight of a custom dual-index definition at Both
// Ends with no sample sheet read the first reads to choose the form of the secondary sequences before it asked whether the
// kit is one the check for chance matches can judge. A kit of short barcodes puts chance votes in the rows, so the choice
// threw dualFormMixed, whose words send the person to rewrite the secondary sequences where the kit is the cause. The kit
// is now refused first, from its lines as written, and no read is read for the form.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexFormBeforeSaturatedKitTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-form-before-saturated")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// Six rows of one-base pairs, none the other strand's line of another, so the check of the lines passes. Each pair
    /// matches about 1 read in 8 on its two strands, so the kit's share is about 0.75, past the 0.5 the check cannot judge.
    /// Read at both ends exactly, S3 (A, A) places a read that starts and ends with A as written, and places a read that
    /// starts with A and ends with T when its secondary sequence is reverse complemented, and no other row places either.
    private func shortKit() throws -> BarcodeKitDefinition {
        let rows = ["S1,A,C", "S2,C,A", "S3,A,A", "S4,C,C", "S5,A,G", "S6,G,A"]
        return try BarcodeKitRegistry.loadCustomKit(text: rows.joined(separator: "\n") + "\n", name: "Short pairs")
    }

    /// Twelve reads of each of the two kinds S3 votes for, so S3 carries both forms and the choice throws dualFormMixed.
    private func writeReads() throws -> URL {
        let middle = "CGTACGTACGTACGTACG"
        let reads = (0..<12).map { _ in "A" + middle + "A" } + (0..<12).map { _ in "A" + middle + "T" }
        let text = reads.enumerated().map { "@r\($0.offset)\n\($0.element)\n+\n\(String(repeating: "I", count: $0.element.count))\n" }.joined()
        let project = root.appendingPathComponent("short.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let input = project.appendingPathComponent("reads.fastq")
        try text.write(to: input, atomically: true, encoding: .utf8)
        return input
    }

    private func config(_ kit: BarcodeKitDefinition, input: URL, keep: Bool = false) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: input, barcodeKit: kit,
            outputDirectory: input.deletingLastPathComponent().appendingPathComponent("Analyses/demultiplex", isDirectory: true),
            barcodeLocation: .bothEnds, errorRate: 0.15, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0,
            engine: .cutadapt, keepsUncheckedSamples: keep
        )
    }

    /// The red test. At the base the first reads chose the form and threw dualFormMixed, in words about the secondary
    /// sequences, before the kit was judged. The kit is the cause, so the words are the kit's.
    func testASaturatedKitIsRefusedAsTheKitBeforeTheFormIsChosen() async throws {
        let kit = try shortKit()
        XCTAssertEqual(kit.pairingMode, .fixedDual)
        let input = try writeReads()
        do {
            try await DemultiplexingPipeline().preflight(config: config(kit, input: input))
            XCTFail("the saturated kit passed preflight")
        } catch DemultiplexError.chanceCheckCannotJudgeKit(let kitName) {
            XCTAssertEqual(kitName, "Short pairs")
        } catch {
            XCTFail("a kit the check for chance matches cannot judge was refused as \(error): \(error.localizedDescription)")
        }
    }

    /// With Keep Unchecked Samples the kit is not refused, so the form is still chosen and the same reads still refuse it
    /// in the words of the form. It passes at the base and after the fix, and pins that the choice was not dropped.
    func testKeepingTheUncheckedSamplesStillChoosesTheForm() async throws {
        let kit = try shortKit()
        let input = try writeReads()
        do {
            try await DemultiplexingPipeline().preflight(config: config(kit, input: input, keep: true))
            XCTFail("the form of reads that carry both forms was chosen without a refusal")
        } catch let error as DemultiplexError {
            XCTAssertTrue(error.localizedDescription.contains("secondary sequence"), error.localizedDescription)
        }
    }
}
