// MappingExtractWaitTitleTests.swift - The loading words of the Extract alerts sit under a title for a wait (X9-1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow
@testable import LungfishApp

/// MAPPING-EXTRACT-LOADING-FAILED-TITLE (tsv:458). While the evidence of a picked contig loads, Extract Selected Region
/// and Extract Selected Reads say "The alignment evidence is loading. Try again in a moment." under the titles
/// "Extract Selected Region Failed" and "Extract Selected Reads Failed", though nothing failed.
@MainActor
final class MappingExtractWaitTitleTests: XCTestCase {
    private final class AlertLog {
        var entries: [(title: String, message: String)] = []
    }

    func testTheLoadingWordsOfBothExtractAlertsSitUnderATitleForAWait() async throws {
        let resultDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapping-wait-title-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: resultDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: resultDirectory) }
        let bundleURL = try MappingRoutingFixture.makeReferenceBundle(
            name: "Wait Title", chromosomes: [.init(name: "chr1", length: 100)]
        )
        defer { try? FileManager.default.removeItem(at: bundleURL.deletingLastPathComponent()) }
        let bamURL = resultDirectory.appendingPathComponent("sample.sorted.bam")
        let indexURL = resultDirectory.appendingPathComponent("sample.sorted.bam.bai")
        try Data("bam-evidence".utf8).write(to: bamURL)
        try Data("index-evidence".utf8).write(to: indexURL)
        let result = MappingResult(
            mapper: .minimap2,
            modeID: MappingMode.defaultShortRead.id,
            viewerBundleURL: bundleURL,
            bamURL: bamURL,
            baiURL: indexURL,
            totalReads: 10,
            mappedReads: 9,
            unmappedReads: 1,
            wallClockSeconds: 1,
            contigs: [.init(
                sampleID: "S1",
                readGroupIDs: ["S1-rg"],
                contigName: "chr1",
                contigLength: 100,
                mappedReads: 9,
                mappedReadPercent: 90,
                meanDepth: 1,
                coverageBreadth: 50,
                medianMAPQ: 40,
                meanIdentity: 99
            )]
        )
        let viewport = ReferenceBundleViewportController()
        _ = viewport.view
        viewport.configureForTesting(result: result, resultDirectoryURL: resultDirectory)
        viewport.testSelectContig(sampleID: "S1", alignmentTrackID: nil, named: "chr1")

        // The pick's context task has not run yet, since nothing here yields, so the evidence is loading.
        let viewer = viewport.testEmbeddedViewerController
        XCTAssertEqual(viewer.alignmentEvidenceCue, ViewMemoryWords.alignmentEvidenceLoading, "the evidence is loading")
        let alerts = AlertLog()
        viewer.extractionFailureAlertPresenter = { title, message in alerts.entries.append((title, message)) }
        viewer.extractReadsInSelectedAlignmentRegion()
        viewer.extractSelectedReads([])

        XCTAssertEqual(alerts.entries.count, 2, "each Extract route says the evidence is loading")
        for entry in alerts.entries {
            XCTAssertEqual(entry.message, ViewMemoryWords.alignmentEvidenceLoading)
            XCTAssertFalse(entry.title.contains("Failed"), "nothing failed, but the title reads \"\(entry.title)\"")
        }
        XCTAssertEqual(alerts.entries.first?.title, "Extract Selected Region Not Ready")
        XCTAssertEqual(alerts.entries.last?.title, "Extract Selected Reads Not Ready")

        await viewport.testAwaitAlignmentActionContext()
    }
}
