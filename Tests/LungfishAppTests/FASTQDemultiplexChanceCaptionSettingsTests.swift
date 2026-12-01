// FASTQDemultiplexChanceCaptionSettingsTests.swift - The Keep Unchecked Samples box reads a plan's Min Overlap and Allow indels
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-2, row DEMUX-CAPTION-IGNORES-PLAN-SETTINGS (tsv:132). A plan sets Min Overlap and Allow indels on the
// Demultiplex Barcodes dialog, and the command the dialog records writes `--overlap N` and `--no-indels` for them. The run's
// preflight asks the chance check of the config those flags build, and indels off lowers a kit's share of chance matches.
// The box built its config with neither setting, so for a plan run it could say preflight may refuse a kit that the run's own
// check lets through, and a person would tick a box the run never needed.

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishCLI
@testable import LungfishWorkflow

@MainActor
final class FASTQDemultiplexChanceCaptionSettingsTests: XCTestCase {
    private var folder: URL!
    private var reads: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "chance-caption-settings")
        reads = folder.appendingPathComponent("reads.fastq")
        let read = String(repeating: "ACGT", count: 15)
        let quality = String(repeating: "I", count: 60)
        try (1...20).map { "@read\($0)\n\(read)\n+\n\(quality)\n" }.joined().write(to: reads, atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(folder)
    }

    /// A definition of `count` barcodes of 4 bases, spread over the 256 possible ones (37 is odd, so the first 256 steps of
    /// 37 are all different). With error rate 0.25 each side may differ in one base, and a few of these barcodes give a
    /// share of chance matches that reaches 0.5 only when indels are allowed.
    private func definition(barcodes count: Int) throws -> URL {
        let letters = Array("ACGT")
        let rows = (0..<count).map { index -> String in
            let value = index * 37 % 256
            let bases = String((0..<4).map { letters[(value >> (2 * (3 - $0))) & 3] })
            return "BC\(String(format: "%02d", index + 1)),\(bases)"
        }
        let url = folder.appendingPathComponent("Kit \(count).csv")
        try (["id,sequence"] + rows).joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The Demultiplex Barcodes tool on `reads` with the definition chosen and the error rate at 0.25.
    private func dialog(definition: URL) -> FASTQOperationDialogState {
        let state = FASTQOperationDialogState(initialCategory: .demultiplexing, selectedInputURLs: [reads])
        state.selectTool(.demultiplexBarcodes)
        state.demultiplexBarcodeSource = .customDefinition
        state.setAuxiliaryInput(definition, for: .barcodeDefinition)
        state.demultiplexErrorRate = 0.25
        return state
    }

    /// The answer of preflight's own predicate for the config `lungfish-cli fastq demultiplex` builds from the command the
    /// dialog records, with its overlap, its error rate and its `--no-indels` (`FastqDemultiplexSubcommand`).
    private func answerOfTheRunsOwnCheck(_ state: FASTQOperationDialogState) async throws -> Bool {
        state.prepareForRun()
        let launch = try XCTUnwrap(state.pendingLaunchRequest)
        let output = folder.appendingPathComponent("out", isDirectory: true)
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(for: launch, outputTargetPath: output.path)
        let command = try FastqDemultiplexSubcommand.parse(Array(invocation.arguments.dropFirst()))
        let kit = try XCTUnwrap(FASTQDemultiplexChanceCheck.kit(state.demultiplexChanceCheckSettings))
        let config = DemultiplexConfig(
            inputURL: reads, barcodeKit: kit, outputDirectory: output, barcodeLocation: .bothEnds,
            errorRate: command.errorRate, minimumOverlap: command.overlap, useNoIndels: command.noIndels
        )
        return try await DemultiplexingPipeline().chanceCheckCanRefuseKit(config: config)
    }

    /// A plan with Min Overlap 8 and Allow indels off gives the box the answer the run's own check gives, for each
    /// definition of 2 to 12 barcodes. The box asks first with the dialog's defaults, where indels are allowed, and some
    /// definitions answer differently there, so the grid can tell the plan's settings from the defaults.
    func testAPlansMinOverlapAndAllowIndelsGiveTheBoxTheRunsAnswer() async throws {
        var disagree: [String] = []
        var settingsMatter = 0
        for count in 2...12 {
            let state = dialog(definition: try definition(barcodes: count))
            await state.refreshDemultiplexChanceCheck()
            let withDefaults = state.showsDemultiplexKeepUncheckedSamples

            state.demultiplexMinimumOverlap = 8
            state.demultiplexAllowIndels = false
            await state.refreshDemultiplexChanceCheck()
            let shown = state.showsDemultiplexKeepUncheckedSamples
            let run = try await answerOfTheRunsOwnCheck(state)

            if shown != run { disagree.append("\(count) barcodes: the box says \(shown) and the run's check says \(run)") }
            if withDefaults != run { settingsMatter += 1 }
        }
        XCTAssertGreaterThan(settingsMatter, 0, "no definition on the grid answers differently with indels off, so this test cannot see the fault")
        XCTAssertEqual(disagree, [], "a plan's Min Overlap 8 and Allow indels off did not reach the box")
    }
}
