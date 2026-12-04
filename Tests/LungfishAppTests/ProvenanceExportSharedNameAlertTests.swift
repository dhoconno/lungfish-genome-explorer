// ProvenanceExportSharedNameAlertTests.swift - The app's Export Failed alert carries the Nextflow shared-name refusal
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Decision P6-1, question Q-U1. File > Export > Provenance > Nextflow Pipeline… runs `lungfish-cli provenance export`
// on the shared viewer export runner. When the leaf refuses a run whose files share a name, it exits 3 with the
// refusal on stderr. The row fails, and the alert reads "Export Failed" with the runner's failure message, which must
// carry every refusal line. A stand-in leaf prints the block the CLI prints for this refusal and exits 3.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishKit
import LungfishKitTestSupport
import LungfishWorkflow

@MainActor
final class ProvenanceExportSharedNameAlertTests: XCTestCase {
    /// The refusal lines, as UX ruled them (P6-UX.md:41-46).
    private let refusal = [
        "LGE did not write the Nextflow pipeline, because this run has 3 files named clusters.fasta, each in its own folder.",
        "Step 1 (savont), step 2 (savont), step 3 (savont) and step 4 (minimap2) write or read them.",
        "LGE's Nextflow export tells files apart by name alone, so it would mix these files up.",
        "Export the run as a shell script, Python script or Snakemake workflow instead, with --format shell, --format python or --format snakemake.",
    ]

    /// A stand-in leaf that prints `stderr` on standard error and exits 3, as the CLI does for a refusal.
    private func refusingLeaf(stderr: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("shared-name-alert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let words = folder.appendingPathComponent("stderr.txt")
        try stderr.write(to: words, atomically: true, encoding: .utf8)
        let leaf = folder.appendingPathComponent("lungfish-cli")
        try "#!/bin/sh\ncat \"$(dirname \"$0\")/stderr.txt\" >&2\nexit 3\n".write(to: leaf, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: leaf.path)
        return leaf
    }

    func testTheExportFailedAlertCarriesEveryRefusalLine() async throws {
        // The block `LungfishCLI.exit(withCLIError:)` writes for `CLIError.validationFailed(errors:)`.
        let stderr = "Error: Validation failed:\n" + refusal.map { "  - \($0)" }.joined(separator: "\n") + "\n"
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("shared-name-alert-out-\(UUID().uuidString)", isDirectory: true)
        let begun = try XCTUnwrap(AppDelegate.beginProvenanceExportOperation(
            invocation: ProvenanceReportExport.invocation(
                inputURL: URL(fileURLWithPath: "/tmp/mhc-out/full-length-ont-mhc-genotyping-provenance.json"),
                format: .nextflow, outputDirectory: output, allowUnpinned: false
            ),
            format: .nextflow,
            runner: CLIViewerExportRunner(cliURLOverride: try refusingLeaf(stderr: stderr)),
            reporter: RecordingOperationReporter()
        ) { _ in })
        let outcome = await begun.task.value

        guard case .failed = outcome else { return XCTFail("a refusal fails the row, got \(outcome)") }
        let summary = try XCTUnwrap(AppDelegate.provenanceExportSummary(format: .nextflow, outcome: outcome))
        XCTAssertEqual(summary.title, "Export Failed")
        XCTAssertEqual(summary.style, .warning)
        XCTAssertNil(summary.revealURL)
        for line in refusal {
            XCTAssertTrue(summary.message.contains(line), "the alert names: \(line)\n\(summary.message)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
