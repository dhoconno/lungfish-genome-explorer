// ExtractTopologyAppRoutesTests.swift - Every app extraction route takes the record's topology
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX (S1), the app cases. Only Copy as FASTA read the topology of a downloaded bundle's
// record, so on a circular record a feature across the origin was refused or read as the linear box on the Extract
// Sequence dialog, the FASTA/FASTQ operation, Copy Translation and the sheet. Each case drives the real route. The
// expected bases were read from the same 5,000-base record written as FASTA, with `python3 -I` (lane C-TOPO report).

import AppKit
import ObjectiveC
import XCTest
import LungfishCore
import LungfishIO
import LungfishKit
@testable import LungfishApp

@MainActor
final class ExtractTopologyAppRoutesTests: XCTestCase {
    @MainActor
    private final class WordsRecorder: ViewerRefusalPresenting {
        private(set) var reports: [FailureReport] = []
        func present(_ report: FailureReport, in window: NSWindow?) { reports.append(report) }
    }

    /// A pasteboard of the test's own that answers `NSPasteboard.general` while it stands, so a route that copies lands on
    /// it and nothing else reads or clears it.
    ///
    /// Copy as FASTA, Copy Translation and the sheet's two clipboard modes write `NSPasteboard.general` directly, and
    /// not the viewer's `copyPasteboard`, the seam the other copy routes write (`ViewerViewController+Extraction.swift`
    /// lines 103, 211, 457 and 468). The parallel unit tier runs each test method in a process of its own, so the cases
    /// of this class overlap, and a case that saved, emptied and put back the person's clipboard emptied the text a
    /// route of another case had just written. The gate on 2026-12-08 read "" in `testTheSheetsCopyAsFASTA...` that way
    /// while a case that copies nothing ran beside it. A viewer made while the stand-in stands also takes the pasteboard
    /// as its `copyPasteboard`, whose default is `.general`. The person's clipboard is neither read nor written.
    private final class GeneralPasteboardStandIn {
        let board: NSPasteboard
        private let method: Method
        private let original: IMP

        init() {
            guard let method = class_getClassMethod(NSPasteboard.self, NSSelectorFromString("generalPasteboard")) else {
                preconditionFailure("NSPasteboard no longer answers +generalPasteboard")
            }
            let board = NSPasteboard.withUniqueName()
            self.board = board
            self.method = method
            self.original = method_getImplementation(method)
            // The pasteboard passes through unmanaged, so the stand-in adds no retain or release. This object keeps it.
            let answer = Unmanaged.passUnretained(board)
            let standIn: @convention(block) (AnyClass) -> Unmanaged<NSPasteboard> = { _ in answer }
            method_setImplementation(method, imp_implementationWithBlock(standIn))
        }

        func remove() {
            method_setImplementation(method, original)
            board.releaseGlobally()
        }
    }

    private var root: URL!
    private var retainedController: ViewerViewController?
    private var standIn: GeneralPasteboardStandIn?
    private var dialogRecords: [[String]] = []
    private var operationRecords: [[String]] = []

    /// The pasteboard the routes write, which stands in for the general one.
    private var board: NSPasteboard {
        guard let standIn else { preconditionFailure("setUpWithError puts the pasteboard in place") }
        return standIn.board
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("extract-topology-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        standIn = GeneralPasteboardStandIn()
    }

    override func tearDownWithError() throws {
        retainedController = nil
        standIn?.remove()
        standIn = nil
        try? FileManager.default.removeItem(at: root)
    }

    /// The 5,000 bases of `topo`: x = (x * 1103515245 + 12345) mod 2^31 from 37, each base "ACGT"[(x >> 16) & 3].
    private static let bases: String = {
        var x: UInt64 = 37
        let letters = Array("ACGT")
        return String((0..<5000).map { _ -> Character in
            x = (x &* 1_103_515_245 &+ 12_345) % 2_147_483_648
            return letters[Int((x >> 16) & 3)]
        })
    }()

    /// Bases 4,990 to 5,000 and then 1 to 10.
    private static let acrossTheOrigin = "GTTAGCGCGCCCAACGTGTGA"
    private static let acrossTheOriginHeader = "topo:4990-5000 and topo:1-10 across the origin"

    /// The feature at `join(4990..5000,1..10)` as the viewer reads it from a downloaded bundle's track.
    private func feature(_ type: AnnotationType) -> SequenceAnnotation {
        SequenceAnnotation(
            type: type, name: "geneA", chromosome: "topo",
            intervals: [AnnotationInterval(start: 4989, end: 5000), AnnotationInterval(start: 0, end: 10)], strand: .forward,
            qualifiers: [SequenceAnnotation.rawGenBankLocationQualifierKey: AnnotationQualifier("join(4990..5000,1..10)")]
        )
    }

    /// A viewer that shows a downloaded bundle of the record, whose Record group says circular, with the two dialogs
    /// counted and not shown.
    private func makeViewer() throws -> SequenceViewerView {
        let bundleURL = root.appendingPathComponent("Topo.lungfishref", isDirectory: true)
        let genome = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genome, withIntermediateDirectories: true)
        try ">topo\n\(Self.bases)\n".write(to: genome.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        try "topo\t5000\t6\t5000\t5001\n".write(to: genome.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Topo", identifier: "org.lungfish.tests.topology-app",
            source: SourceInfo(organism: "Test organism", assembly: "topo"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 5000,
                chromosomes: [ChromosomeInfo(name: "topo", length: 5000, offset: 6, lineBases: 5000, lineWidth: 5001)]
            ),
            metadata: [MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: "circular")])],
            recordStore: nil
        )
        try manifest.save(to: bundleURL)
        let controller = ViewerViewController()
        controller.loadView()
        retainedController = controller
        controller.fastaSequenceExtractionDialogPresenterForTesting = { [weak self] records, _, _ in
            self?.dialogRecords.append(records)
        }
        controller.fastaOperationDialogPresenterForTesting = { [weak self] records, _, _, _, _ in
            self?.operationRecords.append(records)
        }
        let viewer = try XCTUnwrap(controller.viewerView)
        viewer.viewController = controller
        viewer.setReferenceBundle(ReferenceBundle(url: bundleURL, manifest: manifest))
        return viewer
    }

    /// The text a route puts on the clipboard and the reports it shows. The clipboard is the stand-in's, emptied first,
    /// so what it holds afterwards is what the route wrote, and the person's own clipboard is never touched.
    private func run(_ viewer: SequenceViewerView, _ route: (SequenceViewerView) -> Void) -> (clipboard: String, reports: [FailureReport]) {
        let recorder = WordsRecorder()
        let board = self.board
        XCTAssertTrue(viewer.copyPasteboard === board, "the viewer's copy seam is the test's own pasteboard")
        board.clearContents()
        ViewerRefusalSeam.$presenter.withValue(recorder) { route(viewer) }
        return (board.string(forType: .string) ?? "", recorder.reports)
    }

    /// The bases of one FASTA record, its header line dropped and its lines joined.
    private func bases(ofFASTA text: String) -> String {
        text.split(separator: "\n").dropFirst().joined()
    }

    private func sheet(_ mode: ExtractionOutputMode) -> ExtractionConfiguration {
        ExtractionConfiguration(
            flank5Prime: 0, flank3Prime: 0, reverseComplement: false, concatenateExons: false, outputMode: mode,
            bundleName: "geneA"
        )
    }

    // MARK: - Routes

    /// The one route that read the topology at the base, kept as the control.
    func testCopyAsFASTAOfADownloadedCircularBundleGivesTheBasesAcrossTheOrigin() throws {
        let viewer = try makeViewer()
        let (clipboard, reports) = run(viewer) { $0.copyAnnotationAsFASTAImpl(self.feature(.gene)) }
        XCTAssertEqual(bases(ofFASTA: clipboard), Self.acrossTheOrigin)
        XCTAssertEqual(reports.count, 0)
    }

    func testTheExtractSequenceDialogGivesTheBasesAcrossTheOrigin() throws {
        let viewer = try makeViewer()
        let (_, reports) = run(viewer) { $0.presentAnnotationSequenceExtractionDialog([self.feature(.gene)]) }
        XCTAssertEqual(reports.map(\.whatHappened), [], "the dialog leaves nothing out")
        XCTAssertEqual(dialogRecords.count, 1, "the dialog opens")
        XCTAssertEqual(dialogRecords.first.map { $0.map(bases(ofFASTA:)) }, [Self.acrossTheOrigin])
    }

    func testTheFASTAOperationGivesTheBasesAcrossTheOrigin() throws {
        let viewer = try makeViewer()
        let (_, reports) = run(viewer) { $0.runAnnotationFASTAOperationImpl(self.feature(.gene)) }
        XCTAssertEqual(reports.map(\.whatHappened), [])
        XCTAssertEqual(operationRecords.first.map { $0.map(bases(ofFASTA:)) }, [Self.acrossTheOrigin])
    }

    func testCopyTranslationNamesTheSpanAcrossTheOrigin() throws {
        let viewer = try makeViewer()
        let (clipboard, reports) = run(viewer) { $0.copyAnnotationTranslationAsFASTAImpl(self.feature(.cds)) }
        XCTAssertEqual(reports.count, 0)
        XCTAssertTrue(clipboard.hasPrefix(">geneA [\(Self.acrossTheOriginHeader), 1-based]"), clipboard)
        XCTAssertTrue(bases(ofFASTA: clipboard).hasPrefix("VSAPNV"), clipboard)
    }

    func testTheSheetsCopyAsFASTAGivesTheBasesAcrossTheOrigin() throws {
        let viewer = try makeViewer()
        let (clipboard, reports) = run(viewer) {
            $0.performExtraction(source: .annotation(self.feature(.gene)), config: self.sheet(.clipboardNucleotide))
        }
        XCTAssertEqual(reports.map(\.whatHappened), [])
        XCTAssertEqual(bases(ofFASTA: clipboard), Self.acrossTheOrigin)
    }

    func testTheSheetsCopyProteinNamesTheSpanAcrossTheOrigin() throws {
        let viewer = try makeViewer()
        let (clipboard, reports) = run(viewer) {
            $0.performExtraction(source: .annotation(self.feature(.cds)), config: self.sheet(.clipboardProtein))
        }
        XCTAssertEqual(reports.map(\.whatHappened), [])
        XCTAssertTrue(clipboard.hasPrefix(">geneA [\(Self.acrossTheOriginHeader), 1-based]"), clipboard)
    }

    /// R-BIO items 1 and 2 on the app, for a feature as a GFF3 or BED import keeps it, ascending parts and no location
    /// text: two parts at both ends of the circular record give the bases across the origin, and three are refused with
    /// words that name the feature, never the box.
    func testAscendingPartsAtBothEndsCrossTheOriginOrAreRefusedWithTheFeaturesName() throws {
        let viewer = try makeViewer()
        func gene(_ name: String, _ parts: [(Int, Int)]) -> SequenceAnnotation {
            SequenceAnnotation(
                type: .gene, name: name, chromosome: "topo",
                intervals: parts.map { AnnotationInterval(start: $0.0, end: $0.1) }, strand: .forward
            )
        }
        let (two, twoReports) = run(viewer) { $0.copyAnnotationAsFASTAImpl(gene("geneA", [(0, 10), (4989, 5000)])) }
        XCTAssertEqual(bases(ofFASTA: two), Self.acrossTheOrigin)
        XCTAssertEqual(twoReports.count, 0)

        let (three, threeReports) = run(viewer) { $0.copyAnnotationAsFASTAImpl(gene("geneB", [(0, 10), (99, 200), (4989, 5000)])) }
        XCTAssertEqual(three, "", "nothing is copied")
        let words = threeReports.map(\.whatHappened).joined(separator: " | ")
        XCTAssertTrue(words.contains("geneB") && words.contains("order of its parts across the origin is not stored"), words)
    }

    /// The Extract Sequence dialog of three ascending parts at both ends of the circular record, as a GFF3 or BED import
    /// keeps them. The feature is left out, and the words name it and say that the order across the origin is not stored,
    /// where the general words of a left-out annotation gave no reason (C-TOPO review SF-1).
    func testTheDialogRefusesThreeAscendingPartsAtBothEndsWithTheReason() throws {
        let viewer = try makeViewer()
        let geneB = SequenceAnnotation(
            type: .gene, name: "geneB", chromosome: "topo",
            intervals: [(0, 10), (99, 200), (4989, 5000)].map { AnnotationInterval(start: $0.0, end: $0.1) }, strand: .forward
        )
        let (_, reports) = run(viewer) { $0.presentAnnotationSequenceExtractionDialog([geneB]) }
        XCTAssertEqual(dialogRecords.count, 0, "the dialog does not open")
        let words = reports.map(\.whatHappened).joined(separator: " | ")
        XCTAssertTrue(words.contains("geneB") && words.contains("order of its parts across the origin is not stored"), words)
    }

    /// An open GenBank file whose LOCUS line says circular, with no bundle, on the dialog.
    func testTheDialogOfAnOpenCircularSequenceGivesTheBasesAcrossTheOrigin() throws {
        let controller = ViewerViewController()
        controller.loadView()
        retainedController = controller
        controller.fastaSequenceExtractionDialogPresenterForTesting = { [weak self] records, _, _ in
            self?.dialogRecords.append(records)
        }
        let viewer = try XCTUnwrap(controller.viewerView)
        viewer.viewController = controller
        var sequence = try LungfishCore.Sequence(name: "topo", alphabet: .dna, bases: Self.bases)
        sequence.isCircular = true
        viewer.sequence = sequence
        let (_, reports) = run(viewer) { $0.presentAnnotationSequenceExtractionDialog([self.feature(.gene)]) }
        XCTAssertEqual(reports.map(\.whatHappened), [])
        XCTAssertEqual(dialogRecords.first.map { $0.map(bases(ofFASTA:)) }, [Self.acrossTheOrigin])
    }
}
