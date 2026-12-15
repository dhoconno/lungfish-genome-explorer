// FASTQNestedResultRouteTests.swift - The planner's place for a one-sample result and the dialog's words for it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport

/// Lane L10 (decision Q1). A Search & Subsetting, trim or filter run on one reads bundle publishes its result in the
/// bundle's `derivatives/` folder, the planner predicts the place, and the dialog says where the result appears in
/// place of the Output Strategy choice. FASTQChildPlacementTests drives the importer over every kind.
@MainActor
final class FASTQNestedResultRouteTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "fastq-nested-result-route")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func sample(_ name: String) throws -> URL {
        let url = root.appendingPathComponent("Project.lungfish/\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func launch(_ request: FASTQDerivativeRequest, _ inputs: [URL],
                        _ mode: FASTQOperationOutputMode = .perInput) -> FASTQOperationLaunchRequest {
        .derivative(request: request, inputURLs: inputs, outputMode: mode)
    }

    func testTheResultOfOneSampleIsPredictedInItsDerivativesFolderAndANameTakenGetsDashTwo() throws {
        let s1 = try sample("S1")
        let request = launch(.subsampleCount(10), [s1])
        let first = try XCTUnwrap(FASTQOperationPlanner.nestedResultBundleURL(for: request))
        XCTAssertEqual(first.standardizedFileURL.path,
                       FASTQBundle.derivativesDirectoryURL(in: s1).appendingPathComponent("subsampleCount.lungfishfastq").standardizedFileURL.path)
        XCTAssertEqual(FASTQOperationPlanner.nestedResultFolder(for: request)?.standardizedFileURL.path,
                       FASTQBundle.derivativesDirectoryURL(in: s1).standardizedFileURL.path)

        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        let second = try XCTUnwrap(FASTQOperationPlanner.nestedResultBundleURL(for: request))
        XCTAssertEqual(second.lastPathComponent, "subsampleCount-2.lungfishfastq", "a taken name gets -2, as the amplicon child does")
    }

    func testOnlyAPerInputRunOfANestingRequestOnOneReadsBundleNests() throws {
        let s1 = try sample("S1")
        let s2 = try sample("S2")
        let loose = root.appendingPathComponent("reads.fastq")
        XCTAssertNotNil(FASTQOperationPlanner.nestedResultParent(for: launch(.qualityTrim(threshold: 20, windowSize: 4, mode: .cutRight), [s1])))
        XCTAssertNil(FASTQOperationPlanner.nestedResultParent(for: launch(.subsampleCount(10), [s1, s2])), "several inputs keep the folder")
        XCTAssertNil(FASTQOperationPlanner.nestedResultParent(for: launch(.subsampleCount(10), [s1], .groupedResult)), "a grouped run keeps its folder")
        XCTAssertNil(FASTQOperationPlanner.nestedResultParent(for: launch(.subsampleCount(10), [loose])), "a loose file has no bundle to nest in")
        XCTAssertNil(FASTQOperationPlanner.nestedResultParent(for: launch(.contaminantFilter(mode: .phix, referenceFasta: nil, kmerSize: 31, hammingDistance: 1), [s1])),
                     "decontamination keeps its place")
        XCTAssertNil(FASTQOperationPlanner.nestedResultParent(for: launch(.pairedEndMerge(strictness: .normal, minOverlap: 12), [s1])),
                     "read processing keeps its place")
        XCTAssertNil(FASTQOperationPlanner.nestedResultParent(for: launch(.ampliconDownsample(.init()), [s1])),
                     "the amplicon child has its own route")
    }

    func testTheNestingToolsAreTheSearchAndSubsettingAndTrimmingAndFilteringTools() {
        XCTAssertEqual(
            Set(FASTQOperationToolID.allCases.filter(\.nestsSingleInputResult)),
            [.subsampleByProportion, .subsampleByCount, .extractReadsByID, .extractReadsByMotif, .selectReadsBySequence,
             .fastpTrim, .qualityTrim, .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength,
             .removeLowComplexityReads, .removeDuplicates]
        )
    }

    func testTheDialogSaysWhereTheResultOfOneSampleAppearsInPlaceOfTheOutputChoice() throws {
        let s1 = try sample("S1")
        let s2 = try sample("S2")
        let one = FASTQOperationDialogState(initialCategory: .searchSubsetting, selectedInputURLs: [s1])
        one.selectedToolID = .subsampleByCount
        XCTAssertEqual(one.nestedResultNote, "The result appears under S1 in the sidebar.")
        XCTAssertEqual(one.outputStrategyOptions, [.perInput], "no Grouped Result choice for one sample")
        let missing = FASTQOperationDialogState(initialCategory: .searchSubsetting,
                                                selectedInputURLs: [root.appendingPathComponent("absent.lungfishfastq")])
        missing.selectedToolID = .subsampleByCount
        XCTAssertNil(missing.nestedResultNote, "a bundle that is not on disk keeps the choice")

        let several = FASTQOperationDialogState(initialCategory: .searchSubsetting, selectedInputURLs: [s1, s2])
        several.selectedToolID = .subsampleByCount
        XCTAssertNil(several.nestedResultNote)
        XCTAssertEqual(several.outputStrategyOptions, [.perInput, .groupedResult], "several inputs keep the choice")

        let decontamination = FASTQOperationDialogState(initialCategory: .decontamination, selectedInputURLs: [s1])
        XCTAssertNil(decontamination.nestedResultNote)
    }
}
