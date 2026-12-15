// ViralReconNextcladeDatasetTests.swift - A Viral Recon run started from a project gives Nextclade a dataset
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Bundle panel lane L2 (BIO faults ruling, Q2). A run in a project replaces the genome with the fetched reference
// (`ViralReconWorkflowExecutionService.acquireReference`), and viralrecon 3.0.0 takes its Nextclade dataset only from a
// genome's entry in nf-core/configs, so a project run gave Nextclade none and made no clade table. The request now
// names the dataset itself. The literals below are the dataset name and tag of nf-core/configs
// `conf/pipeline/viralrecon/genomes.config` for MN908947.3 (`nextclade_dataset_name`, `nextclade_dataset_tag_v3pl`).

import XCTest
@testable import LungfishWorkflow

final class ViralReconNextcladeDatasetTests: XCTestCase {
    static let datasetName = "sars-cov-2"
    static let datasetTag = "2024-10-17--16-48-48Z"

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-nextclade-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func request(
        platform: ViralReconPlatform,
        reference: ViralReconReference
    ) throws -> ViralReconRunRequest {
        let sample = ViralReconSample(
            sampleName: "S1",
            sourceBundleURL: root,
            fastqURLs: [root.appendingPathComponent("S1_R1.fastq.gz")],
            barcode: nil,
            sequencingSummaryURL: nil
        )
        let primer = ViralReconPrimerSelection(
            bundleURL: root,
            displayName: "scheme",
            bedURL: root.appendingPathComponent("primers.bed"),
            fastaURL: nil,
            leftSuffix: "_LEFT",
            rightSuffix: "_RIGHT",
            derivedFasta: false
        )
        return try ViralReconRunRequest(
            samples: [sample],
            platform: platform,
            protocol: .amplicon,
            samplesheetURL: root.appendingPathComponent("samplesheet.csv"),
            outputDirectory: root.appendingPathComponent("results", isDirectory: true),
            executor: .docker,
            version: "3.0.0",
            reference: reference,
            primer: primer,
            minimumMappedReads: 1,
            variantCaller: .ivar,
            consensusCaller: .bcftools,
            skipOptions: []
        )
    }

    private func projectReference() -> ViralReconReference {
        .local(fastaURL: root.appendingPathComponent("MN908947.3.fa"), gffURL: nil)
    }

    private func assertNamesThePinnedDataset(
        _ params: [String: String],
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(params["nextclade_dataset_name"], Self.datasetName, "\(label) dataset name", file: file, line: line)
        XCTAssertEqual(params["nextclade_dataset_tag"], Self.datasetTag, "\(label) dataset tag", file: file, line: line)
        XCTAssertNil(params["nextclade_dataset"], "\(label) stages no dataset archive", file: file, line: line)
    }

    /// The fault. A project run is `.local`, and its parameters held no `nextclade_*` key, so Nextclade got no dataset.
    func testAProjectRunOnIlluminaCarriesThePinnedDataset() throws {
        let params = try request(platform: .illumina, reference: projectReference()).effectiveParams
        assertNamesThePinnedDataset(params, "Illumina project run")
        XCTAssertNil(params["genome"], "a project run passes the fetched reference, not a genome name")
    }

    func testAProjectRunOnNanoporeCarriesThePinnedDataset() throws {
        let params = try request(platform: .nanopore, reference: projectReference()).effectiveParams
        assertNamesThePinnedDataset(params, "Nanopore project run")
    }

    /// A run with no project passes `--genome`, whose entry in nf-core/configs holds a staged archive of the same tag.
    /// Both prepare_genome copies take that archive before any name and tag, so a pair passed there would do nothing and
    /// the record would name a dataset that did not select the one that ran (L2 review B1). The request names none.
    func testAGenomeRunLeavesTheDatasetToItsConfigsEntry() throws {
        for platform in ViralReconPlatform.allCases {
            for genome in ["MN908947.3", "NC_045512.2"] {
                let params = try request(platform: platform, reference: .genome(genome)).effectiveParams
                let label = "\(platform.rawValue) run on \(genome)"
                XCTAssertNil(params["nextclade_dataset_name"], label)
                XCTAssertNil(params["nextclade_dataset_tag"], label)
                XCTAssertNil(params["nextclade_dataset"], label)
                XCTAssertEqual(params["genome"], genome, label)
            }
        }
    }

    /// The dataset is SARS-CoV-2's. A request for another genome never carries it.
    func testAnotherGenomeCarriesNoSARSCoV2Dataset() throws {
        let params = try request(platform: .illumina, reference: .genome("NC_063383.1")).effectiveParams
        XCTAssertNil(params["nextclade_dataset_name"])
        XCTAssertNil(params["nextclade_dataset_tag"])
    }

    /// The wizard owns the dataset now, as it owns `genome` and `fasta`. A key the advanced field names is refused
    /// with the key, never merged over the pin, and the parameter check calls it structural.
    func testTheThreeDatasetKeysAreOwnedByTheRequestAndAnAdvancedOverrideIsRefused() throws {
        let keys = ["nextclade_dataset", "nextclade_dataset_name", "nextclade_dataset_tag"]
        for key in keys {
            XCTAssertTrue(ViralReconRunRequest.structuralAdvancedKeys.contains(key), "\(key) is structural")
            XCTAssertFalse(ViralReconRunRequest.overridableAdvancedKeys.contains(key), "\(key) is not overridable")
            XCTAssertThrowsError(try ViralReconRunRequest.validateAdvancedParams([key: "x"]), key) { error in
                XCTAssertEqual(error as? ViralReconRunRequest.ValidationError, .conflictingAdvancedParam(key))
            }
            XCTAssertEqual(
                ViralReconParameterSchema.validate([key: "x"], knownParameters: Set(keys)),
                [.structural(key)],
                "the schema check names \(key) as structural"
            )
        }
    }
}
