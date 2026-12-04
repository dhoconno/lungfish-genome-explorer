// CopyVisibleRegionCapTests.swift - Copy Visible Region as FASTA takes at most 1,000,000 bases (COPY-VISIBLE-REGION-FASTA-UNCAPPED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishTestSupport

/// Row COPY-VISIBLE-REGION-FASTA-UNCAPPED, ruling UX-probes-2 of the 2026-11-29 backlog-zero wave.
///
/// Sequence > Copy Visible Region as FASTA (Command-Shift-C) and the viewer's context-menu item of the same name read,
/// format and paste the whole visible region on the main actor at any zoom, so a 249 Mbp view stalled the app with no
/// words and then put 253 MB on the pasteboard. The ruling caps it at Command-C's cap, `copyFromViewCap`, and refuses
/// over it in words that do not say "Nothing is selected", since this route reads the view and not the selection.
///
/// Failure messages carry counts and never the pasteboard text, since a copy at the cap is a megabyte.
@MainActor
final class CopyVisibleRegionCapTests: XCTestCase {
    @MainActor
    private final class Recorder: ViewerRefusalPresenting {
        private(set) var reports: [FailureReport] = []

        func present(_ report: FailureReport, in window: NSWindow?) {
            reports.append(report)
        }
    }

    private static let chromosome = "chr1"
    private static let sentinel = "sentinel-before-copy"
    private static let cap = 1_000_000
    private static let step = "Copy the visible region as FASTA"
    /// 1,200,000 bases from a fixed generator. A smaller fixture takes a prefix of them.
    private static let allBases: String = {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let letters = Array("ACGT")
        return String((0..<1_200_000).map { _ -> Character in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return letters[Int((state >> 33) % 4)]
        })
    }()

    /// `SequenceViewerView.viewController` is weak, so the test keeps each owner alive.
    private var retained: [ViewerViewController] = []
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "CopyVisibleRegionCap")
    }

    override func tearDown() async throws {
        retained = []
        TestTempDirectory.cleanup(root)
        root = nil
        try await super.tearDown()
    }

    // MARK: - A reference bundle view

    func testOverTheCapOnABundleRefusesInWordsAndCopiesNothing() throws {
        let (viewer, pasteboard) = try makeBundleViewer(bases: 1_200_000, viewEnd: Self.cap + 1)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionAsFASTA(nil) }

        try assertRefusal(recorder, pasteboard, viewBases: Self.cap + 1)
    }

    func testExactlyTheCapOnABundleCopiesOneRecordOfTheView() throws {
        let (viewer, pasteboard) = try makeBundleViewer(bases: 1_200_000, viewEnd: Self.cap)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionAsFASTA(nil) }

        assertOneRecordOfTheCap(recorder, pasteboard)
    }

    // MARK: - An in-memory sequence

    func testOverTheCapInMemoryRefusesInWordsAndCopiesNothing() throws {
        let (viewer, pasteboard) = try makeSequenceViewer(bases: Self.cap + 1, viewEnd: Self.cap + 1)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionAsFASTA(nil) }

        try assertRefusal(recorder, pasteboard, viewBases: Self.cap + 1)
    }

    func testExactlyTheCapInMemoryCopiesOneRecordOfTheView() throws {
        let (viewer, pasteboard) = try makeSequenceViewer(bases: Self.cap + 1, viewEnd: Self.cap)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionAsFASTA(nil) }

        assertOneRecordOfTheCap(recorder, pasteboard)
    }

    // MARK: - Checks

    private func assertRefusal(
        _ recorder: Recorder, _ pasteboard: NSPasteboard, viewBases: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let copied = pasteboard.string(forType: .string)?.count ?? 0
        XCTAssertTrue(
            Self.holdsSentinel(pasteboard),
            "Copy Visible Region as FASTA over the cap put \(copied) characters on the pasteboard",
            file: file, line: line
        )
        XCTAssertEqual(recorder.reports.count, 1, "one refusal is shown", file: file, line: line)
        let report = try XCTUnwrap(recorder.reports.first, file: file, line: line)
        XCTAssertEqual(report.failedStep, Self.step, file: file, line: line)
        XCTAssertEqual(
            report.whatHappened,
            "The view shows \(viewBases.formatted()) bases, more than the \(Self.cap.formatted()) that Copy takes from the view. Nothing was copied.",
            file: file, line: line
        )
        XCTAssertFalse(report.whatHappened.contains("Nothing is selected"), "this route reads the view, not the selection", file: file, line: line)
        XCTAssertEqual(report.nextStep, "Zoom in and copy again.", file: file, line: line)
    }

    private func assertOneRecordOfTheCap(
        _ recorder: Recorder, _ pasteboard: NSPasteboard, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(recorder.reports.isEmpty, "a copy at the cap shows no refusal, but the viewer said \(recorder.reports.map(\.whatHappened))", file: file, line: line)
        let fasta = pasteboard.string(forType: .string) ?? ""
        let lines = fasta.split(separator: "\n", omittingEmptySubsequences: true)
        let headers = lines.filter { $0.hasPrefix(">") }
        XCTAssertEqual(headers.count, 1, "the copy is one FASTA record, but the pasteboard held \(fasta.count) characters", file: file, line: line)
        XCTAssertTrue(lines.first?.hasPrefix(">") == true, "the record starts with its header", file: file, line: line)
        let bases = lines.dropFirst().joined()
        XCTAssertEqual(bases.count, Self.cap, "the record holds the whole view", file: file, line: line)
        XCTAssertTrue(bases == String(Self.allBases.prefix(Self.cap)), "the record holds the view's own bases", file: file, line: line)
    }

    // MARK: - Fixtures

    private static func holdsSentinel(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.string(forType: .string) == sentinel
    }

    private func freshPasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString(Self.sentinel, forType: .string)
        addTeardownBlock { pasteboard.releaseGlobally() }
        return pasteboard
    }

    /// A viewer on a reference bundle of `bases` generated bases, framed over `[0, viewEnd)`, with a test pasteboard
    /// holding the sentinel.
    private func makeBundleViewer(bases count: Int, viewEnd: Int) throws -> (SequenceViewerView, NSPasteboard) {
        let bundle = try makeBundle(bases: count)
        let controller = ViewerViewController()
        controller.loadView()
        retained.append(controller)
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        viewer.viewController = controller
        viewer.setReferenceBundle(bundle)
        controller.referenceFrame = ReferenceFrame(
            chromosome: Self.chromosome, start: 0, end: Double(viewEnd), pixelWidth: 800, sequenceLength: count
        )
        let pasteboard = freshPasteboard()
        viewer.copyPasteboard = pasteboard
        return (viewer, pasteboard)
    }

    /// A viewer on one in-memory sequence of `bases` generated bases, framed over `[0, viewEnd)`.
    private func makeSequenceViewer(bases count: Int, viewEnd: Int) throws -> (SequenceViewerView, NSPasteboard) {
        let controller = ViewerViewController()
        controller.loadView()
        retained.append(controller)
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        viewer.viewController = controller
        viewer.setSequence(try Sequence(name: "memory", alphabet: .dna, bases: String(Self.allBases.prefix(count))))
        controller.referenceFrame = ReferenceFrame(
            chromosome: "memory", start: 0, end: Double(viewEnd), pixelWidth: 800, sequenceLength: count
        )
        let pasteboard = freshPasteboard()
        viewer.copyPasteboard = pasteboard
        return (viewer, pasteboard)
    }

    private func makeBundle(bases count: Int) throws -> ReferenceBundle {
        let bundleURL = root.appendingPathComponent("copy.lungfishref", isDirectory: true)
        let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genomeDir, withIntermediateDirectories: true)
        let header = ">\(Self.chromosome)\n"
        try "\(header)\(Self.allBases.prefix(count))\n".write(
            to: genomeDir.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8
        )
        let offset = header.utf8.count
        try "\(Self.chromosome)\t\(count)\t\(offset)\t\(count)\t\(count + 1)\n"
            .write(to: genomeDir.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        let genome = GenomeInfo(
            path: "genome/sequence.fa",
            indexPath: "genome/sequence.fa.fai",
            totalLength: Int64(count),
            chromosomes: [
                ChromosomeInfo(
                    name: Self.chromosome, length: Int64(count), offset: Int64(offset),
                    lineBases: count, lineWidth: count + 1
                )
            ]
        )
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Copy Visible Region Cap Reference",
            identifier: "org.lungfish.tests.copy-visible-region-cap",
            source: SourceInfo(organism: "Test organism", assembly: "copy-visible-region-cap"),
            genome: genome
        )
        return ReferenceBundle(url: bundleURL, manifest: manifest)
    }
}
