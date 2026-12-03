// TaxTriageRetainedReferenceViewerTests+MovedBatch.swift - A TaxTriage batch moved to another folder keeps its references
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GH40 (GitHub issue 40), row GH40-MOVED-BATCH-PROBE. A batch finds each sample's reference FASTA through the output
// files that its aggregate `taxtriage-result.json` records, and the run writes those as absolute paths. The viewer
// rebases the paths under the recorded output folder onto the folder it is opened from, so a project that moved should
// still find them. This case moves the batch after the run wrote it and asserts so.

import XCTest
import LungfishIO
@testable import LungfishApp
@testable import LungfishWorkflow

extension TaxTriageRetainedReferenceViewerTests {
    func testAMovedBatchStillDrawsTheReferenceBasesAndOffersConsensus() throws {
        // The batch lives under the fully resolved temporary folder, as a project folder does. Under `/var` the run's file
        // listing spells `/private/var` while the output folder is spelled `/var`, and once the old place is gone the
        // rebase cannot tell the two spellings apart (a project reached through a symlink, the lane report's finding).
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        XCTAssertNotNil(realpath(root.path, &resolved))
        let base = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        let batch = base.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let ran = try layOutBatch(at: batch)

        // The whole batch folder moves to a new parent, and nothing is left at the place the run wrote.
        let parent = base.appendingPathComponent("moved-project", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let moved = parent.appendingPathComponent("taxtriage-batch", isDirectory: true)
        try FileManager.default.moveItem(at: batch, to: moved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: batch.path))

        // The record still names the folder the run wrote, so only a rebased path can reach the moved file.
        let stored = try TaxTriageResult.load(from: moved)
        XCTAssertEqual(stored.outputDirectory.standardizedFileURL.path, batch.standardizedFileURL.path)
        XCTAssertTrue(stored.allOutputFiles.contains { $0.lastPathComponent == ran.fasta.lastPathComponent })

        func inMovedBatch(_ url: URL) -> URL {
            URL(fileURLWithPath: moved.path + String(url.path.dropFirst(batch.path.count)))
        }
        let sample = LaidOutSample(
            id: ran.id, bam: inMovedBatch(ran.bam), index: inMovedBatch(ran.index), fasta: inMovedBatch(ran.fasta),
            bases: ran.bases
        )
        try assertViewerDrawsReference(resultURL: moved, sample: sample)
    }

    /// GH40 review SF2. The run lists its files with `FileManager.enumerator`, which spelled a `/var` folder as `/private/var`
    /// in the lane's probe, and the batch lookup compares standardized paths, which strip only `/private`. A batch that was
    /// never moved but is reached through a symlinked folder must still find each sample's reference and offer Consensus.
    func testABatchOpenedThroughASymlinkedFolderStillOffersConsensus() throws {
        let real = root.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let batch = link.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let ran = try layOutBatch(at: batch)

        let provider = try openViewer(resultURL: batch, sample: ran)
        XCTAssertEqual(provider.viewer.viewerView.testDetachedAlignmentSource?.referenceSequence, ran.bases)
        XCTAssertEqual(try XCTUnwrap(provider.inspectorCapabilities).availability(of: .consensus), .available)
    }

    /// GH40S, the moved case of review finding F1. A batch is run under a symlinked folder (`link` leads to `real`), so the
    /// run's file list spells the batch through `real` while the record's output folder keeps `link`. The batch then moves,
    /// and neither spelling names a folder that is left, so only the sample's own folder in the moved batch holds the FASTA.
    func testABatchRunUnderASymlinkedFolderAndThenMovedStillOffersConsensus() throws {
        let real = root.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let batch = link.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let ran = try layOutBatch(at: batch)

        let parent = root.appendingPathComponent("moved-project", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let moved = parent.appendingPathComponent("taxtriage-batch", isDirectory: true)
        try FileManager.default.moveItem(at: real.appendingPathComponent("taxtriage-batch", isDirectory: true), to: moved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: batch.path))

        // The record names the folder through the link, and no FASTA it lists is left where it lists it.
        let stored = try TaxTriageResult.load(from: moved)
        XCTAssertEqual(stored.outputDirectory.standardizedFileURL.path, batch.standardizedFileURL.path)
        XCTAssertTrue(stored.allOutputFiles.contains { $0.lastPathComponent == ran.fasta.lastPathComponent })
        XCTAssertFalse(stored.allOutputFiles.contains {
            $0.lastPathComponent == ran.fasta.lastPathComponent && FileManager.default.fileExists(atPath: $0.path)
        })
        // The premise: the run listed the sample's FASTA through the link's target, so no listed copy of it starts with the
        // record's own output folder and `relocatedResult` cannot rebase one (`TaxTriageResultViewController`, `relocatedResult`).
        // Only the FASTA counts: the aggregate also lists its own `taxtriage-result.json` through the folder's own spelling.
        XCTAssertFalse(stored.allOutputFiles.contains {
            $0.lastPathComponent == ran.fasta.lastPathComponent
                && $0.standardizedFileURL.path.hasPrefix(stored.outputDirectory.standardizedFileURL.path + "/")
        }, "a rebase would reach this file, so the case would pass without the lookup under test")

        func inMovedBatch(_ url: URL) -> URL {
            URL(fileURLWithPath: moved.path + String(url.path.dropFirst(batch.path.count)))
        }
        let sample = LaidOutSample(
            id: ran.id, bam: inMovedBatch(ran.bam), index: inMovedBatch(ran.index), fasta: inMovedBatch(ran.fasta),
            bases: ran.bases
        )
        try assertViewerDrawsReference(resultURL: moved, sample: sample)
    }

    /// GH40S SF1. A batch sample's folder is named by `AnalysesFolder.batchSampleDirectory`, which turns a dot into an
    /// underscore, while the pipeline's sample name keeps it. The direct lookup then misses and the recorded list is used,
    /// which must be compared with symlinks resolved.
    func testASymlinkedBatchWhoseSampleFolderIsNamedOtherwiseStillOffersConsensus() throws {
        let real = root.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let batch = link.appendingPathComponent("taxtriage-batch", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        let typed = "Patient 12.A (rep+1)"
        let name = TaxTriageSample.pipelineName(of: typed)
        let folder = try AnalysesFolder.batchSampleDirectory(named: typed, in: batch)
        XCTAssertNotEqual(folder.lastPathComponent, name, "the folder is not named as the row's sample")
        let sample = try layOutSample(in: folder, id: name)
        let unitResult = TaxTriageResult(
            config: config(outputDirectory: folder, typedName: typed), runtime: 1, exitCode: 0, outputDirectory: folder,
            allOutputFiles: Self.retainedFiles(in: folder)
        )
        let unit = AnalysisUnitReport(
            index: 0, label: typed, sampleName: folder.lastPathComponent, directory: folder,
            outcome: .completed(TaxTriageUnitResult(result: unitResult))
        )
        _ = try XCTUnwrap(try TaxTriageAnalysisRunTool.publishAggregateResult(
            of: [unit], planned: unitResult.config.samples, root: batch
        ))

        let provider = try openViewer(resultURL: batch, sample: sample)
        XCTAssertEqual(provider.viewer.viewerView.testDetachedAlignmentSource?.referenceSequence, sample.bases)
        XCTAssertEqual(try XCTUnwrap(provider.inspectorCapabilities).availability(of: .consensus), .available)
    }
}
