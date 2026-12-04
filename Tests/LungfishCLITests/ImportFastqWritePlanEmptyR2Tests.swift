// ImportFastqWritePlanEmptyR2Tests.swift - `import fastq --write-plan` on a sample sheet with an empty r2 cell
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishCore
import LungfishPortable
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

/// Row IMPORT-FASTQ-WRITE-PLAN-EMPTY-R2-NOT-RUN. Only the Mac import's in-process run was ever run on a sample sheet with
/// an empty r2 cell. The `--write-plan` form reads the same `FASTQSampleSheet.parse` (`ImportFastqPlanOptions.swift:315`),
/// so this runs the built command with `--write-plan` on such a sheet and reads the refusal it gives.
final class ImportFastqWritePlanEmptyR2Tests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ImportFastqWritePlanEmptyR2")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// The sheet's line 2 gives S1 a read file and an empty r2 cell, which is a single-end sample. The plan takes read pairs
    /// only, so the command refuses in the sheet parser's own words and exits with the input code. The words name the line
    /// and the empty value, and they do not name the single-end form (the row asks the manager to decide that).
    func testAWritePlanOnASheetWithAnEmptyR2CellIsRefusedWithTheSheetsOwnWords() async throws {
        let cli = try XCTUnwrap(CLISIGTERMHarness.cliBinaryURL(for: Self.self), "build lungfish-cli first")
        let (executorManifest, image, toolManifest) = try writePlanFiles()
        let read = root.appendingPathComponent("S1_R1.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: read, atomically: true, encoding: .utf8)
        let sheet = root.appendingPathComponent("samples.csv")
        try "sample,r1,r2\nS1,\(read.path),\n".write(to: sheet, atomically: true, encoding: .utf8)
        let folder = root.appendingPathComponent("plan", isDirectory: true)

        let arguments = [
            "import", "fastq", "--samplesheet", sheet.path,
            "--write-plan", folder.path, "--executor-manifest", executorManifest.path, "--image", image.path,
            "--image-tool-manifest", toolManifest.path, "--staging-folder", "/staging/groups/g/1/lge-chtc-test",
            "--platform", "illumina", "--threads", "1", "--clumpify-heap-gb", "4", "--clumping-tool", "bbtools",
            "--format", "json",
        ]
        let result = try await ToolProcess.run(ToolProcessSpec(
            executableURL: cli, arguments: arguments, environment: CLISIGTERMHarness.childEnvironment(), timeout: .seconds(60)
        ))

        let events = result.stdoutText.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
        let failed = try XCTUnwrap(events.first { $0["event"] as? String == "failed" }, "\(result.stdoutText)\n\(result.stderrText)")
        XCTAssertEqual(failed["error"] as? String, "Sample sheet line 2 has an empty r2 value.")
        XCTAssertEqual(result.status, 3, "a refused plan exits with the input error code")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "a refused plan writes no folder")
    }

    /// The executor manifest, image record and image tool manifest a plan needs before it reads the sheet, as
    /// `ImportFastqStagedReadsTests` writes them.
    private func writePlanFiles() throws -> (executorManifest: URL, image: URL, toolManifest: URL) {
        let executorFolder = root.appendingPathComponent("executor", isDirectory: true)
        try FileManager.default.createDirectory(at: executorFolder, withIntermediateDirectories: true)
        let executor = Data("executor stand-in".utf8)
        try executor.write(to: executorFolder.appendingPathComponent("lungfish-executor"))
        let digest = String(repeating: "b", count: 64)
        let manifest: [String: Any] = [
            "sha256": PortableDigest.sha256Hex(of: executor), "size": executor.count,
            "lgeVersion": "2026.10.22", "lgeCommit": "74ae0db3400d6b7519550e33dafc369e081fa114",
            "targetTriple": "x86_64-swift-linux-musl", "toolchainID": "swift-6.2", "toolchainSHA256": digest,
            "staticLinuxSDKID": "swift-6.2-static-linux", "staticLinuxSDKSHA256": digest,
        ]
        let manifestURL = executorFolder.appendingPathComponent("manifest.json")
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]).write(to: manifestURL)
        let tools = [("clumpify.sh", "39.13", "he5f24ec_0", "bbmap"), ("reformat.sh", "39.13", "he5f24ec_0", "bbmap"),
                     ("java", "25.0.2", "h1602c4f_26", "openjdk"), ("bgzip", "1.21", "h3ff9d97_0", "htslib"),
                     ("pigz", "2.8", "h421ea60_1", "pigz"), ("seqkit", "2.10.0", "h9ee0642_0", "seqkit"),
                     ("gzip", "1.13", "h8359307_0", "gzip"), ("fastp", "1.0.1", "h43da1c4_0", "fastp")]
        let toolManifest = try ImageToolManifest(platform: .linux64, tools: tools.map {
            ImageTool(id: $0.0, version: $0.1, build: $0.2, path: "/opt/conda/bin/\($0.0)", condaPackage: $0.3)
        }).encoded()
        let toolManifestURL = root.appendingPathComponent("image-manifest.json")
        try toolManifest.write(to: toolManifestURL)
        let image: [String: Any] = [
            "schemaVersion": 1,
            "sif": ["fileName": "lge-tools-test.sif", "sha256": String(repeating: "e", count: 64), "size": 396_402_688],
            "imageManifest": ["sha256": PortableDigest.sha256Hex(of: toolManifest), "size": toolManifest.count],
        ]
        let imageURL = root.appendingPathComponent("image.json")
        try JSONSerialization.data(withJSONObject: image, options: [.sortedKeys]).write(to: imageURL)
        return (manifestURL, imageURL, toolManifestURL)
    }
}
