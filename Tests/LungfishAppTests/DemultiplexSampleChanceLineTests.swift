// DemultiplexSampleChanceLineTests.swift - A demultiplexed sample's own view says when its barcode lies within chance
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W13-2, row DEMUX-CHANCE-ONE-READ-SAMPLES (ruling UX-a). The run's record names the barcodes whose reads
// lie within chance (`chanceFloor.barcodesWithinChance`), and only the Operations row said so. A person who opened one of
// those samples later saw its reads with no word. The sample's own view now shows the floor's line for its barcode, in the
// Operations row's words, on the dashboard's status line, which already shows the sample's record ("Derived: ...").

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

@MainActor
final class DemultiplexSampleChanceLineTests: XCTestCase {
    private var root: URL!
    private var split: MainSplitViewController!
    private var window: NSWindow!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "demux-sample-chance-line")
        // The main split writes the taxonomy drawer's open state to the host defaults, so it goes back after the test.
        restoreHostDefaultsAfterTest(keys: ["taxaCollectionsDrawerOpen"])
        let controller = MainSplitViewController()
        let host = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        host.contentViewController = controller
        host.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        split = controller
        window = host
    }

    override func tearDown() async throws {
        window.contentViewController = nil
        window = nil
        split = nil
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    /// The line the Operations row shows for D703 with 3 reads on random bases (`FASTQDemultiplexFloorNoticeTests`).
    private static let d703Line = "Could be chance matches: D703 (3 reads). Reads that carry no barcode match a barcode by chance at "
        + "this error rate, and each of these holds no more reads than chance gives. The chance is worked out as if "
        + "A, C, G and T were equally likely, because the Unassigned reads could not measure it. Their files were "
        + "kept, so check them against the samples you expect."

    private var runFolder: URL { root.appendingPathComponent("demultiplex-run", isDirectory: true) }

    /// The record `lungfish-cli fastq demultiplex` writes at the run folder's root, with a `chanceFloor` block that names
    /// D703 within chance, as `FASTQDemultiplexFloorNoticeTests` writes it.
    private func writeRunRecord() throws {
        try FileManager.default.createDirectory(at: runFolder, withIntermediateDirectories: true)
        let output = runFolder.appendingPathComponent("reads.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: output, atomically: true, encoding: .utf8)
        let floor: [String: ParameterValue] = [
            "kitTail": .number(1e-6), "chanceTrials": .integer(2_000), "null": .string("random-bases"),
            "margin": .number(1), "compositionReads": .integer(0),
            "barcodesWithinChance": .dictionary(["D703": .integer(3)]),
        ]
        let parameters: [String: ParameterValue] = ["engine": .string("cutadapt"), "chanceFloor": .dictionary(floor)]
        let argv = ["lungfish-cli", "fastq", "demultiplex", "reads.fastq", "--output", runFolder.path]
        let envelope = try ProvenanceRunBuilder(
            workflowName: "lungfish fastq demultiplex", workflowVersion: "2026.11",
            toolName: "lungfish fastq demultiplex", toolVersion: "2026.11"
        )
        .argv(argv)
        .options(explicit: parameters, defaults: [:], resolved: parameters)
        .output(output, format: .fastq, role: .output)
        .step(
            ProvenanceStep(
                toolName: "lungfish fastq demultiplex", toolVersion: "2026.11", argv: argv,
                outputs: [try ProvenanceFileDescriptor.file(url: output, format: .fastq, role: .output)],
                exitStatus: 0, wallTimeSeconds: 1
            )
        )
        .runtime(ProvenanceRuntimeIdentity())
        .complete(exitStatus: 0, startedAt: Date(timeIntervalSince1970: 80), endedAt: Date(timeIntervalSince1970: 81))
        try ProvenanceWriter(signingProvider: nil).write(envelope, to: runFolder)
    }

    /// A sample bundle of the run, as the demultiplex writes it: `<run>/<barcode>.lungfishfastq` with a virtual payload.
    private func makeSample(_ barcodeID: String) throws -> (bundle: URL, manifest: FASTQDerivedBundleManifest) {
        let bundle = runFolder.appendingPathComponent("\(barcodeID).\(FASTQBundle.directoryExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let operation = FASTQDerivativeOperation(kind: .demultiplex, toolUsed: "cutadapt", toolVersion: nil)
        let manifest = FASTQDerivedBundleManifest(
            name: barcodeID, parentBundleRelativePath: "../pool.lungfishfastq",
            rootBundleRelativePath: "../pool.lungfishfastq", rootFASTQFilename: "reads.fastq",
            payload: .demuxedVirtual(
                barcodeID: barcodeID, readIDListFilename: "read-ids.txt", previewFilename: "preview.fastq",
                trimPositionsFilename: nil, orientMapFilename: nil
            ),
            lineage: [operation], operation: operation,
            cachedStatistics: .countsOnlyFixture(readCount: 3, baseCount: 300), pairingMode: nil
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: bundle)
        return (bundle, manifest)
    }

    private func open(_ sample: (bundle: URL, manifest: FASTQDerivedBundleManifest)) {
        split.viewerController.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 3, baseCount: 300), records: [], fastqURL: nil,
            fastqSourceURL: sample.bundle, fastqDerivativeManifest: sample.manifest
        )
    }

    /// Every label's words on the dashboard that shows.
    private func dashboardWords() -> [String] {
        guard let view = split.viewerController.fastqDatasetController?.view else { return [] }
        var words: [String] = []
        var stack: [NSView] = [view]
        while let next = stack.popLast() {
            if let field = next as? NSTextField { words.append(field.stringValue) }
            stack.append(contentsOf: next.subviews)
        }
        return words
    }

    /// Base: the dashboard read no record and said only "Derived: Demultiplex → D703".
    func testOpeningASampleTheRecordNamesWithinChanceShowsTheFloorLine() async throws {
        try writeRunRecord()
        open(try makeSample("D703"))

        await waitUntil(timeout: WaitBudget.lookup.duration) { self.dashboardWords().contains(Self.d703Line) }

        XCTAssertTrue(
            dashboardWords().contains(Self.d703Line),
            "the sample's view shows the floor's line: \(dashboardWords().filter { !$0.isEmpty })"
        )
    }

    /// The control, added with the fix: a sample of the same run whose barcode the record does not name gets no line, and
    /// a sample folder with no record gets none.
    func testASampleTheRecordDoesNotNameGetsNoLine() throws {
        try writeRunRecord()
        let sample = try makeSample("D701")

        XCTAssertNil(ViewerViewController.sampleChanceLine(bundleURL: sample.bundle, barcodeID: "D701"))
        XCTAssertEqual(ViewerViewController.sampleChanceLine(bundleURL: sample.bundle, barcodeID: "D703"), Self.d703Line)
        let elsewhere = root.appendingPathComponent("no-record/D703.lungfishfastq", isDirectory: true)
        XCTAssertNil(ViewerViewController.sampleChanceLine(bundleURL: elsewhere, barcodeID: "D703"))
    }
}
