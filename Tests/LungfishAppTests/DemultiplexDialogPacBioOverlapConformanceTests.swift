// DemultiplexDialogPacBioOverlapConformanceTests.swift - The dialog's argv with Min Overlap blank and the bare CLI record
// the same overlap for a PacBio kit, the one a plan sets
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane PBOV, DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3 (ruling PRB5-A, panel P5 row P4). The dialog writes `--overlap` only when
// a plan set Min Overlap (`FASTQOperationCLIInvocationBuilder`), so with the field blank the run takes the command's
// default. A plan sets the platform's overlap (`FASTQMetadataDrawerView`), 14 for PacBio, while the command took 3.
//
// The test runs the managed cutadapt and seqkit, so it is a Conformance class.

import XCTest
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp
@testable import LungfishCLI

private func m13DialogRequest(input: URL) -> FASTQOperationLaunchRequest {
    // The dialog's defaults (`FASTQOperationDialogState` init) with M13 Universal Primers picked and Min Overlap blank.
    .derivative(
        request: .demultiplex(
            kitID: "m13-universal-primers",
            customCSVPath: nil,
            location: "bothends",
            symmetryMode: nil,
            maxDistanceFrom5Prime: 0,
            maxDistanceFrom3Prime: 0,
            errorRate: 0.15,
            engine: .cutadapt,
            trimBarcodes: true,
            minimumOverlap: nil,
            sampleAssignments: nil,
            kitOverride: nil
        ),
        inputURLs: [input],
        outputMode: .groupedResult
    )
}

final class DemultiplexDialogPacBioOverlapConformanceTests: XCTestCase {
    private func recordedOverlap(_ arguments: [String], input: URL, output: URL) async throws -> String? {
        var command = try FastqDemultiplexSubcommand.parse(arguments)
        try await command.run()
        let record = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: output))
        guard let at = record.argv.firstIndex(of: "--overlap"), at + 1 < record.argv.count else { return nil }
        return record.argv[at + 1]
    }

    func testTheDialogWithMinOverlapBlankAndTheBareCLIRecordThePlansOverlapForM13() async throws {
        guard await NativeToolRunner.shared.isToolAvailable(.cutadapt),
              await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed cutadapt or seqkit is not installed")
        }
        let root = try TestTempDirectory.make(prefix: "demux-dialog-pacbio-overlap")
        defer { TestTempDirectory.cleanup(root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let input = project.appendingPathComponent("reads.fastq")
        let insert = String(repeating: "GATTACAT", count: 30)
        let read = PlatformAdapters.m13Forward + insert + PlatformAdapters.reverseComplement(PlatformAdapters.m13Forward)
        let quality = String(repeating: "I", count: read.count)
        try (0..<20).map { "@r\($0)\n\(read)\n+\n\(quality)\n" }.joined().write(to: input, atomically: true, encoding: .utf8)

        let dialogOutput = project.appendingPathComponent("Analyses/dialog", isDirectory: true)
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: m13DialogRequest(input: input), outputTargetPath: dialogOutput.path
        )
        XCTAssertFalse(invocation.arguments.contains("--overlap"), "Min Overlap blank writes none: \(invocation.arguments)")
        let fromDialog = try await recordedOverlap(Array(invocation.arguments.dropFirst()), input: input, output: dialogOutput)

        let bareOutput = project.appendingPathComponent("Analyses/bare", isDirectory: true)
        let fromBareCLI = try await recordedOverlap(
            [input.path, "--kit", "m13-universal-primers", "--output", bareOutput.path], input: input, output: bareOutput
        )

        let plan = String(BarcodeKitRegistry.m13UniversalPrimers.platform.recommendedMinimumOverlap)
        XCTAssertEqual(fromDialog, fromBareCLI, "the dialog and the bare CLI record one overlap")
        XCTAssertEqual(fromDialog, plan, "the dialog records the overlap a plan sets for the kit")
        XCTAssertEqual(fromBareCLI, plan, "the bare CLI records the overlap a plan sets for the kit")
    }
}

/// The stand-in beside the Conformance class, with no tool run: the dialog with Min Overlap blank writes no `--overlap`, so
/// the command's own default decides, and the command reads it as left out.
final class DemultiplexDialogPacBioOverlapArgvTests: XCTestCase {
    func testMinOverlapBlankWritesNoOverlapAndTheCommandReadsItAsLeftOut() throws {
        let input = URL(fileURLWithPath: "/tmp/reads.fastq")
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: m13DialogRequest(input: input), outputTargetPath: "/tmp/demux"
        )
        XCTAssertFalse(invocation.arguments.contains("--overlap"), "\(invocation.arguments)")
        XCTAssertNil(try FastqDemultiplexSubcommand.parse(Array(invocation.arguments.dropFirst())).overlap)
    }
}
