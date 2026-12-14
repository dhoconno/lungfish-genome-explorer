// AppViralReconNextcladeDatasetTests.swift - The words of a Viral Recon result that holds no Nextclade table
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Bundle panel lane L2 (BIO faults ruling, items 9 and 5). A result whose run parameters hold no Nextclade dataset
// says Nextclade never ran, in the words BIO set. A run that named a dataset but wrote no table keeps the older line,
// and so does a result whose run parameters cannot be read. The class name holds `ViralReconNextcladeDatasetTests`,
// so the X2 filter runs it beside the request and record tests.

import XCTest
@testable import LungfishApp

final class AppViralReconNextcladeDatasetTests: XCTestCase {
    private static let bioWords = "Nextclade did not run: the version that ran this gave it no SARS-CoV-2 dataset. "
        + "Run Viral Recon again with this version for clades."
    private static let tableMissing = "Nextclade clade table missing from its expected location."

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-nextclade-words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A per-sample result bundle whose sidecar says the Nextclade table is absent, over a raw results folder whose
    /// `pipeline_info/params_*.json` holds `params`, or none when `params` is nil.
    private func bundle(params: [String: Any]?) throws -> URL {
        let raw = root.appendingPathComponent("raw-\(UUID().uuidString)", isDirectory: true)
        let info = raw.appendingPathComponent("pipeline_info", isDirectory: true)
        try FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
        if let params {
            try JSONSerialization.data(withJSONObject: params)
                .write(to: info.appendingPathComponent("params_2026-12-14_10-00-00.json"))
        }
        let bundle = root.appendingPathComponent("S1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let sidecar: [String: Any] = [
            "schemaVersion": 1,
            "tool": "viralrecon",
            "sampleName": "S1",
            "rawResultsPath": raw.path,
            "absentOutputs": ["nextcladeNotWritten"],
        ]
        try JSONSerialization.data(withJSONObject: sidecar)
            .write(to: bundle.appendingPathComponent("viralrecon-result.json"))
        return bundle
    }

    private func lines(_ bundle: URL) -> [String] {
        ViralReconDocumentStateBuilder.notes(forBundleAt: bundle).map(\.line)
    }

    /// The fault. A project run of the earlier version gave Nextclade no dataset, and the result called its table a
    /// file that moved.
    func testAResultWhoseRunHeldNoDatasetSaysNextcladeDidNotRun() throws {
        let bundle = try bundle(params: [
            "genome": NSNull(), "nextclade_dataset": "", "nextclade_dataset_name": "", "nextclade_dataset_tag": "",
            "variant_caller": "ivar",
        ])
        XCTAssertEqual(lines(bundle), [Self.bioWords])
        XCTAssertEqual(ViralReconDocumentStateBuilder.notes(forBundleAt: bundle).map(\.section), ["Lineage"])
    }

    func testAParametersFileWithNoNextcladeKeysAtAllIsTheSameFault() throws {
        XCTAssertEqual(lines(try bundle(params: ["variant_caller": "ivar", "consensus_caller": "bcftools"])), [Self.bioWords])
    }

    func testARunThatNamedADatasetButWroteNoTableKeepsTheTableMissingLine() throws {
        let named = try bundle(params: [
            "nextclade_dataset_name": "sars-cov-2", "nextclade_dataset_tag": "2024-10-17--16-48-48Z",
        ])
        XCTAssertEqual(lines(named), [Self.tableMissing])
        let archive = try bundle(params: ["nextclade_dataset": "/data/nextclade.tar.gz", "nextclade_dataset_name": ""])
        XCTAssertEqual(lines(archive), [Self.tableMissing])
    }

    /// `--genome` hands the pipeline its dataset from nf-core/configs, so the words "gave it no dataset" would be false.
    func testARunOnAGenomeNameKeepsTheTableMissingLine() throws {
        XCTAssertEqual(lines(try bundle(params: ["genome": "MN908947.3", "nextclade_dataset_name": ""])), [Self.tableMissing])
    }

    /// Absent beats a guess. A result whose run parameters are gone says only what the sidecar knows.
    func testAResultWhoseRunParametersAreGoneKeepsTheTableMissingLine() throws {
        XCTAssertEqual(lines(try bundle(params: nil)), [Self.tableMissing])
    }
}
