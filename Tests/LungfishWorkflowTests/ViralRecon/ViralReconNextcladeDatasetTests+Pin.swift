// ViralReconNextcladeDatasetTests+Pin.swift - The pin itself, beside MN908947.3 in the reference catalog
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Bundle panel lane L2. These tests name the new catalog API, so they arrive with it. The request tests in
// ViralReconNextcladeDatasetTests.swift name the dataset by literals and fail at the base on their assertions.

import XCTest
@testable import LungfishWorkflow

extension ViralReconNextcladeDatasetTests {
    func testThePinSitsBesideTheCanonicalAccession() {
        XCTAssertEqual(ViralReconReferenceCatalog.nextcladeDatasetName, Self.datasetName)
        XCTAssertEqual(ViralReconReferenceCatalog.nextcladeDatasetTag, Self.datasetTag)
        let pinned = ["nextclade_dataset_name": Self.datasetName, "nextclade_dataset_tag": Self.datasetTag]
        XCTAssertEqual(ViralReconReferenceCatalog.nextcladeDatasetParams(forGenome: ViralReconReferenceCatalog.canonicalAccession), pinned)
        for accession in ViralReconReferenceCatalog.equivalentAccessions {
            XCTAssertEqual(ViralReconReferenceCatalog.nextcladeDatasetParams(forGenome: accession), pinned, accession)
        }
        XCTAssertEqual(ViralReconReferenceCatalog.nextcladeDatasetParams(forGenome: "NC_063383.1"), [:])
    }

    /// The pin is a dataset of the Nextclade v3 index, which tags its versions `YYYY-MM-DD--HH-MM-SSZ`.
    func testTheTagHasTheShapeOfANextcladeDatasetVersion() {
        XCTAssertNotNil(
            ViralReconReferenceCatalog.nextcladeDatasetTag.range(
                of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}--[0-9]{2}-[0-9]{2}-[0-9]{2}Z$"#, options: .regularExpression)
        )
    }

    /// What a result's run parameters say about Nextclade, as the words of a result read them.
    func testParametersNameADatasetOnlyWhenTheyGiveNextcladeOne() {
        XCTAssertFalse(ViralReconReferenceCatalog.paramsNameNextcladeDataset([:]))
        XCTAssertFalse(ViralReconReferenceCatalog.paramsNameNextcladeDataset([
            "genome": NSNull(), "nextclade_dataset": "", "nextclade_dataset_name": "  ", "nextclade_dataset_tag": "",
        ]))
        XCTAssertTrue(ViralReconReferenceCatalog.paramsNameNextcladeDataset(["nextclade_dataset_name": "sars-cov-2"]))
        XCTAssertTrue(ViralReconReferenceCatalog.paramsNameNextcladeDataset(["nextclade_dataset": "/x/nextclade.tar.gz"]))
        XCTAssertTrue(ViralReconReferenceCatalog.paramsNameNextcladeDataset(["genome": "MN908947.3"]))
        XCTAssertFalse(ViralReconReferenceCatalog.paramsNameNextcladeDataset(["nextclade_dataset_tag": "2024-10-17--16-48-48Z"]))
    }
}
