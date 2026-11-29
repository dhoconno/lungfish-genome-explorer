// TaxTriageRetainedReferenceViewerTests.swift - The viewer of a reopened TaxTriage result draws its reference bases
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane TAXTRIAGE-REF-FASTA. A TaxTriage batch kept its BAMs and no reference FASTA, so the alignment viewer showed
// "No reference: all bases shown as mismatches." for an accession with mapped reads. Each case lays out a finished
// result as the run leaves it on disk, a single-sample folder or a batch root with one folder per sample, with the
// small indexed BAM of `Tests/Fixtures/taxtriage-mini`, the FASTA of its accession under `download/` and the
// `taxtriage-result.json` the run's own rule writes. A new view controller then opens that folder from its database,
// as a reopened project does, and the real viewer validates the evidence.

import XCTest
import AppKit
@testable import LungfishApp
@testable import LungfishTaxTriageUI
import LungfishIO
import LungfishKit
@testable import LungfishWorkflow

@MainActor
final class TaxTriageRetainedReferenceViewerTests: XCTestCase {
    private static let sampleID = "SRR35517703"
    /// An accession of the fixture BAM with two mapped reads and no M5 in its header.
    private static let accession = "NC_007369.1"
    private static let accessionLength = 1_566

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaxTriageRetainedReference-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAReopenedSingleSampleResultDrawsTheReferenceBases() throws {
        let result = root.appendingPathComponent("taxtriage-single", isDirectory: true)
        let sample = try layOutSample(in: result)
        try TaxTriageResult(
            config: config(outputDirectory: result), runtime: 1, exitCode: 0, outputDirectory: result,
            allOutputFiles: Self.retainedFiles(in: result)
        ).save()

        try assertViewerDrawsReference(resultURL: result, sample: sample)
    }

    func testAReopenedBatchDrawsTheReferenceBasesOfASampleFolder() throws {
        let batch = root.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let folder = batch.appendingPathComponent(Self.sampleID, isDirectory: true)
        let sample = try layOutSample(in: folder)
        let unitResult = TaxTriageResult(
            config: config(outputDirectory: folder), runtime: 1, exitCode: 0, outputDirectory: folder,
            allOutputFiles: Self.retainedFiles(in: folder)
        )
        let unit = AnalysisUnitReport(
            index: 0, label: Self.sampleID, sampleName: Self.sampleID, directory: folder,
            outcome: .completed(TaxTriageUnitResult(result: unitResult))
        )
        _ = try XCTUnwrap(try TaxTriageAnalysisRunTool.publishAggregateResult(
            of: [unit], planned: unitResult.config.samples, root: batch
        ))

        try assertViewerDrawsReference(resultURL: batch, sample: sample)
    }

    // MARK: - Helpers

    private struct LaidOutSample {
        let bam: URL
        let index: URL
        let fasta: URL
        let bases: String
    }

    /// Writes the files a finished sample keeps: the BAM and its index, the alignment reference FASTA in `download/`.
    private func layOutSample(in folder: URL) throws -> LaidOutSample {
        let fm = FileManager.default
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/taxtriage-mini/minimap2", isDirectory: true)
        let name = "\(Self.sampleID).\(Self.sampleID).dwnld.references.bam"
        let minimap = folder.appendingPathComponent("minimap2", isDirectory: true)
        try fm.createDirectory(at: minimap, withIntermediateDirectories: true)
        let bam = minimap.appendingPathComponent(name)
        let index = minimap.appendingPathComponent(name + ".bai")
        try fm.copyItem(at: fixture.appendingPathComponent(name), to: bam)
        try fm.copyItem(at: fixture.appendingPathComponent(name + ".bai"), to: index)

        let bases = String(repeating: "ACGTTGCA", count: Self.accessionLength / 8 + 1).prefix(Self.accessionLength)
        let download = folder.appendingPathComponent("download", isDirectory: true)
        try fm.createDirectory(at: download, withIntermediateDirectories: true)
        let fasta = download.appendingPathComponent("\(Self.sampleID).dwnld.references.fasta")
        try ">\(Self.accession)\n\(bases)\n".write(to: fasta, atomically: true, encoding: .utf8)
        return LaidOutSample(bam: bam, index: index, fasta: fasta, bases: String(bases))
    }

    /// The files of `folder` that the run's collector keeps.
    private static func retainedFiles(in folder: URL) -> [URL] {
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { !$0.hasDirectoryPath }
        return TaxTriageOutputArtifactPolicy.filterRetainedOutputFiles(files, outputDirectory: folder)
    }

    private func config(outputDirectory: URL) -> TaxTriageConfig {
        TaxTriageConfig(
            samples: [TaxTriageSample(sampleId: Self.sampleID, fastq1: root.appendingPathComponent("reads.fastq.gz"))],
            outputDirectory: outputDirectory
        )
    }

    private func assertViewerDrawsReference(resultURL: URL, sample: LaidOutSample, line: UInt = #line) throws {
        let db = try TaxTriageDatabase.create(
            at: resultURL.appendingPathComponent("taxtriage.sqlite"),
            rows: [Self.row(bam: sample.bam, index: sample.index)],
            metadata: ["tool": "taxtriage"]
        )
        let provider = ClassifierAlignmentEvidenceViewportController()
        let vc = TaxTriageResultViewController()
        isolateLayouts(vc)
        vc.classifierAlignmentViewerFactory = { provider }
        _ = vc.view
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 900),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = vc
        vc.configureFromDatabase(db, resultURL: resultURL)
        window.layoutIfNeeded()

        func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        // The first open in a test process can take tens of seconds on a loaded Mac, so the wait is long.
        var deadline = Date().addingTimeInterval(60)
        while vc.testBatchFlatTableView.displayedRows.isEmpty && Date() < deadline { pump(0.02) }
        let rowIndex = try XCTUnwrap(vc.testBatchFlatTableView.displayedRows.firstIndex { $0.sample == Self.sampleID }, line: line)
        vc.testBatchFlatTableView.testTableView.selectRowIndexes(IndexSet(integer: rowIndex), byExtendingSelection: false)
        deadline = Date().addingTimeInterval(10)
        while (provider.status == .loading || provider.status == .idle) && Date() < deadline { pump(0.02) }

        let source = try XCTUnwrap(provider.viewer.viewerView.testDetachedAlignmentSource, "\(provider.status)", line: line)
        XCTAssertEqual(source.contig.name, Self.accession, line: line)
        XCTAssertEqual(source.referenceURL?.standardizedFileURL, sample.fasta.standardizedFileURL, "\(provider.status)", line: line)
        XCTAssertEqual(source.referenceSequence, sample.bases, "the viewer draws the reference, not all mismatches", line: line)
    }

    private static func row(bam: URL, index: URL) -> TaxTriageTaxonomyRow {
        TaxTriageTaxonomyRow(
            sample: sampleID, organism: "Influenza A virus", taxId: 11320, status: nil, tassScore: 0.9,
            readsAligned: 2, uniqueReads: 2, pctReads: nil, pctAlignedReads: nil,
            coverageBreadth: nil, meanCoverage: nil, meanDepth: nil, confidence: "High",
            k2Reads: nil, parentK2Reads: nil, giniCoefficient: nil, meanBaseQ: nil, meanMapQ: nil,
            mapqScore: nil, disparityScore: nil, minhashScore: nil, diamondIdentity: nil,
            k2DisparityScore: nil, siblingsScore: nil, breadthWeightScore: nil, hhsPercentile: nil,
            isAnnotated: nil, annClass: nil, microbialCategory: nil, highConsequence: nil,
            isSpecies: nil, pathogenicSubstrains: nil, sampleType: nil,
            bamPath: bam.path, bamIndexPath: index.path,
            primaryAccession: accession, accessionLength: accessionLength
        )
    }
}
