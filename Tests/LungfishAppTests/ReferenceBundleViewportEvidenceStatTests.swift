// ReferenceBundleViewportEvidenceStatTests.swift - A row's alignment evidence finds every file before it hashes any
// (EVIDENCE-RETRY-REREADS-ON-EACH-TOGGLE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3B-13 of backlog zero 2026-11-29. The evidence of a picked row hashes its whole alignment, index and decoding
// reference. A missing index used to fail only after the whole alignment was read, and a display toggle builds a failed
// evidence again, so each toggle read the alignment again. An alignment no one can read stands for that read: if the
// build opens it before it finds the index gone, the failure names the alignment. Every store and file lives under a
// `TestTempDirectory`.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow
import LungfishTestSupport

@MainActor
final class ReferenceBundleViewportEvidenceStatTests: XCTestCase {
    private typealias Chromosome = MappingRoutingFixture.Chromosome
    private static let two: [Chromosome] = [.init(name: "chr1", length: 5_000), .init(name: "chr2", length: 3_000)]

    private var root: URL!
    private var unreadable: URL?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "EvidenceStat")
    }

    override func tearDown() async throws {
        if let unreadable { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }
        unreadable = nil
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// An alignment no one can read and no index: the pick's build fails on the missing index, before it opens the
    /// alignment. A display change that touches no filter builds the evidence again, and fails on the index again.
    func testAMissingIndexFailsBeforeTheAlignmentIsOpened() async throws {
        let bundle = try MappingRoutingFixture.makeReferenceBundle(name: "Stat", chromosomes: Self.two, in: root)
        let viewport = try await open(mapping: bundle)
        let alignment = try resultFolder(of: bundle).appendingPathComponent("sample.sorted.bam")
        try Data("BAM stand-in".utf8).write(to: alignment)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: alignment.path)
        unreadable = alignment
        XCTAssertFalse(FileManager.default.isReadableFile(atPath: alignment.path), "the alignment cannot be read")
        XCTAssertFalse(FileManager.default.fileExists(atPath: alignment.path + ".bai"), "the index is missing")

        pick("chr2", in: viewport)
        XCTAssertNotNil(viewport.alignmentActionContextTask, "the pick starts the row's context task")
        await viewport.testAwaitAlignmentActionContext()
        XCTAssertNil(viewport.testAlignmentActionContext, "a build with no index fails")
        let failure = try XCTUnwrap(viewport.alignmentEvidenceFailure, "the failed build says why")
        XCTAssertTrue(failure.contains("sample.sorted.bam.bai"), "the failure names the missing index: \(failure)")

        let display = try XCTUnwrap(viewport.shownReadFilters, "the viewer shows its filters").payload
        viewport.applyEmbeddedReadDisplaySettings(display)
        await viewport.testAwaitAlignmentActionContext()
        XCTAssertNil(viewport.testAlignmentActionContext, "the toggle's build fails too")
        let again = try XCTUnwrap(viewport.alignmentEvidenceFailure, "the toggle's build says why")
        XCTAssertTrue(again.contains("sample.sorted.bam.bai"), "the toggle's failure names the missing index: \(again)")
    }

    // MARK: - Support

    /// The mapping result's own folder, `mapping-<name>` under the root.
    private func resultFolder(of bundle: URL) throws -> URL {
        root.appendingPathComponent("mapping-\(try BundleManifest.load(from: bundle).name)", isDirectory: true)
    }

    /// A viewport configured on the mapping result on `bundle`, on a fresh store, once its open settled. The summary
    /// builder stands in for samtools and measures each sequence of the bundle.
    private func open(mapping bundle: URL) async throws -> ReferenceBundleViewportController {
        let viewport = ReferenceBundleViewportController()
        _ = viewport.view
        let viewer = viewport.testEmbeddedViewerController
        viewer.viewMemoryStore = ViewMemoryStore(root: root.appendingPathComponent("view-memory", isDirectory: true))
        let manifest = try BundleManifest.load(from: bundle)
        // Fewer reads on each later sequence, so the list opens on chr1 and a pick of chr2 is a change.
        let contigs = (manifest.genome?.chromosomes ?? []).enumerated().map { index, sequence in
            MappingContigSummary(
                contigName: sequence.name, contigLength: Int(sequence.length), mappedReads: 90 - index * 10,
                mappedReadPercent: Double(90 - index * 10), meanDepth: 2, coverageBreadth: 0.5, medianMAPQ: 60,
                meanIdentity: 0.99)
        }
        viewport.setAlignmentTrackSummaryBuilderForTesting { _, _, _ in contigs }
        let result = try resultFolder(of: bundle)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        viewport.configureForTesting(
            result: MappingRoutingFixture.makeMappingResult(resultDirectory: result, viewerBundleURL: bundle, contigs: contigs),
            resultDirectoryURL: result)
        let shown = await waitUntil(budget: .lookup) {
            viewer.currentBundleURL?.standardizedFileURL == bundle.standardizedFileURL && viewer.viewMemoryIsSettled
        }
        XCTAssertTrue(shown, "\(bundle.lastPathComponent) was not shown.")
        await viewport.testAwaitAlignmentActionContext()
        return viewport
    }

    /// A person's pick of the contig `name`, through the table's selection as a click makes it.
    private func pick(_ name: String, in viewport: ReferenceBundleViewportController) {
        guard let row = viewport.contigTableView.displayedRows.map(\.contigName).firstIndex(of: name) else {
            return XCTFail("no row names \(name)")
        }
        viewport.contigTableView.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
}
