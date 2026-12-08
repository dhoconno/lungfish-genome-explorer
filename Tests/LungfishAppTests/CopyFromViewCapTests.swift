// CopyFromViewCapTests.swift - Command-C with nothing selected takes at most 1,000,000 bases of the view (COPY-SELECTION-CAP-AND-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishTestSupport

/// Row COPY-SELECTION-CAP-AND-WORDS (md:38), ruling R-17 of the 2026-11-30 backlog-zero wave.
///
/// With nothing selected, Command-C took the visible region at any zoom, so zoomed out on a 249 Mbp chromosome it put
/// 249 MB on the pasteboard with no words. The ruling caps that copy at 1,000,000 bases, refuses over the cap in words
/// that name the way past it, and never caps an explicit selection (Command-A included). The failed-read words said
/// "cut" and "indexed", and a bundle with no genome got the missing-file advice.
///
/// Failure messages carry counts and never the pasteboard text, since a copy over the cap is a megabyte.
@MainActor
final class CopyFromViewCapTests: XCTestCase {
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
        root = try TestTempDirectory.make(prefix: "CopyFromViewCap")
    }

    override func tearDown() async throws {
        retained = []
        TestTempDirectory.cleanup(root)
        root = nil
        try await super.tearDown()
    }

    // MARK: - The cap on a reference bundle view

    func testNothingSelectedOverTheCapOnABundleRefusesAndCopiesNothing() async throws {
        let (viewer, pasteboard) = try makeBundleViewer(bases: 1_200_000, viewEnd: Self.cap + 1)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.keyDown(with: commandKey("c", keyCode: 8)) }
        // The head copies the view off the main actor and lands it on the pasteboard, so wait for either outcome.
        await waitUntil(budget: .standard) { Self.holdsSentinel(pasteboard) == false || !recorder.reports.isEmpty }

        let copied = pasteboard.string(forType: .string)?.count ?? 0
        XCTAssertTrue(Self.holdsSentinel(pasteboard), "Command-C over the cap put \(copied) bases on the pasteboard")
        XCTAssertNil(viewer.selectionRange, "a refused copy must not leave the view selected, as a second Command-C would copy it")
        XCTAssertEqual(recorder.reports.count, 1, "one refusal is shown")
        let report = try XCTUnwrap(recorder.reports.first)
        XCTAssertEqual(report.failedStep, "Copy the selection")
        XCTAssertTrue(report.whatHappened.contains("more than the \(Self.cap.formatted())"), report.whatHappened)
        XCTAssertTrue(report.whatHappened.contains("\((Self.cap + 1).formatted()) bases"), report.whatHappened)
        XCTAssertTrue(report.whatHappened.contains("Nothing was copied"), report.whatHappened)
        XCTAssertTrue(report.nextStep.contains("zoom in and copy again"), report.nextStep)
        XCTAssertTrue(report.nextStep.contains("press Command-A, then Command-C"), report.nextStep)
    }

    func testNothingSelectedAtExactlyTheCapOnABundleCopiesTheView() async throws {
        let (viewer, pasteboard) = try makeBundleViewer(bases: 1_200_000, viewEnd: Self.cap)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.keyDown(with: commandKey("c", keyCode: 8)) }
        // The sentinel going is not the copy landing: the head clears the pasteboard and then writes the bases, so a
        // wait that ends when the sentinel is gone can read a pasteboard with no text. Wait for the whole copy.
        await waitUntil(budget: .standard) { Self.holdsCopy(pasteboard, bases: Self.cap) || !recorder.reports.isEmpty }

        XCTAssertEqual(pasteboard.string(forType: .string)?.count, Self.cap, "the view at the cap is copied whole")
        XCTAssertTrue(recorder.reports.isEmpty, "a copy at the cap shows no refusal, but the viewer said \(recorder.reports.map(\.whatHappened))")
    }

    // MARK: - The same cap on the in-memory route

    func testNothingSelectedOverTheCapInMemoryRefusesAndCopiesNothing() throws {
        let (viewer, pasteboard) = try makeSequenceViewer(bases: Self.cap + 1, viewEnd: Self.cap + 1)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionToClipboard() }

        let copied = pasteboard.string(forType: .string)?.count ?? 0
        XCTAssertTrue(Self.holdsSentinel(pasteboard), "Copy over the cap put \(copied) bases on the pasteboard")
        XCTAssertNil(viewer.selectionRange)
        let report = try XCTUnwrap(recorder.reports.first)
        XCTAssertTrue(report.whatHappened.contains("more than the \(Self.cap.formatted())"), report.whatHappened)
        XCTAssertTrue(report.nextStep.contains("press Command-A, then Command-C"), report.nextStep)
    }

    func testNothingSelectedAtExactlyTheCapInMemoryCopiesTheView() throws {
        let (viewer, pasteboard) = try makeSequenceViewer(bases: Self.cap + 1, viewEnd: Self.cap)
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionToClipboard() }

        XCTAssertEqual(pasteboard.string(forType: .string)?.count, Self.cap)
        XCTAssertTrue(recorder.reports.isEmpty, "\(recorder.reports.map(\.whatHappened))")
    }

    // MARK: - An explicit selection is never capped, and Command-A is the way to it

    /// The refusal tells the person to press Command-A, then Command-C. This pins that the key reaches Select All in a
    /// bundle view and that a copy of that selection is whole, whatever its length.
    func testCommandAThenCommandCCopiesTheWholeSequenceAboveTheCap() async throws {
        let (viewer, pasteboard) = try makeBundleViewer(bases: 1_200_000, viewEnd: 60)
        let recorder = Recorder()

        viewer.keyDown(with: commandKey("a", keyCode: 0))
        XCTAssertEqual(viewer.selectionRange, 0..<1_200_000, "Command-A selects the whole sequence")
        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.keyDown(with: commandKey("c", keyCode: 8)) }
        // The sentinel going is not the copy landing (see the cap case above). Wait for the whole sequence.
        await waitUntil(budget: .standard) { Self.holdsCopy(pasteboard, bases: 1_200_000) || !recorder.reports.isEmpty }

        XCTAssertTrue(
            pasteboard.string(forType: .string) == Self.allBases,
            "Command-A then Command-C left \(pasteboard.string(forType: .string)?.count ?? 0) bases of 1200000 on the pasteboard"
        )
        XCTAssertTrue(recorder.reports.isEmpty, "\(recorder.reports.map(\.whatHappened))")
    }

    // MARK: - The failed-read words

    func testFailedReadWordsDoNotSayCutOrIndexed() async throws {
        let (viewer, pasteboard) = try makeBundleViewer(bases: 20_000, viewEnd: 60)
        try FileManager.default.removeItem(at: root.appendingPathComponent("copy.lungfishref/genome/sequence.fa"))
        viewer.selectionRange = 100..<5000
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionToClipboard() }
        await waitUntil(budget: .standard) { !recorder.reports.isEmpty }

        let report = try XCTUnwrap(recorder.reports.first)
        XCTAssertTrue(report.whatHappened.contains("could not read the selected bases"), report.whatHappened)
        XCTAssertTrue(report.whatHappened.contains("may be missing"), report.whatHappened)
        XCTAssertFalse(report.whatHappened.contains("cut"), report.whatHappened)
        XCTAssertFalse(report.whatHappened.contains("indexed"), report.whatHappened)
        XCTAssertTrue(report.nextStep.contains("import the original FASTA"), report.nextStep)
        XCTAssertTrue(Self.holdsSentinel(pasteboard), "a failed read leaves the pasteboard as it was")
    }

    func testABundleWithNoGenomeSaysItHoldsNoSequence() async throws {
        let (viewer, pasteboard) = try makeBundleViewer(bases: 20_000, viewEnd: 60, withGenome: false)
        viewer.selectionRange = 10..<20
        let recorder = Recorder()

        ViewerRefusalSeam.$presenter.withValue(recorder) { viewer.copySelectionToClipboard() }
        await waitUntil(budget: .standard) { !recorder.reports.isEmpty }

        XCTAssertEqual(recorder.reports.count, 1, "one refusal is shown")
        let report = try XCTUnwrap(recorder.reports.first)
        XCTAssertTrue(report.whatHappened.contains("holds no genome sequence"), "the words were: \(report.whatHappened)")
        XCTAssertTrue(report.nextStep.contains("Open a reference that holds a genome sequence"), report.nextStep)
        XCTAssertFalse(report.nextStep.contains("import the original FASTA"), "no missing-file advice for a bundle that never had a genome")
        XCTAssertTrue(Self.holdsSentinel(pasteboard))
    }

    // MARK: - Fixtures

    private static func holdsSentinel(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.string(forType: .string) == sentinel
    }

    /// True when the pasteboard holds a string of `count` bases. A pasteboard that was cleared and not yet written, or
    /// that still holds the sentinel, does not, so a wait on this ends only when the copy is there.
    private static func holdsCopy(_ pasteboard: NSPasteboard, bases count: Int) -> Bool {
        (pasteboard.string(forType: .string)?.utf8.count ?? 0) == count
    }

    private func commandKey(_ letter: String, keyCode: UInt16) -> NSEvent {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
            context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: keyCode
        ) else { preconditionFailure("AppKit made no key event for Command-\(letter)") }
        return event
    }

    private func freshPasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString(Self.sentinel, forType: .string)
        addTeardownBlock { pasteboard.releaseGlobally() }
        return pasteboard
    }

    /// A viewer on a reference bundle of `bases` generated bases (or none), framed over `[0, viewEnd)`, with a test
    /// pasteboard holding the sentinel.
    private func makeBundleViewer(
        bases count: Int, viewEnd: Int, withGenome: Bool = true
    ) throws -> (SequenceViewerView, NSPasteboard) {
        let bundle = try makeBundle(bases: count, withGenome: withGenome)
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

    private func makeBundle(bases count: Int, withGenome: Bool) throws -> ReferenceBundle {
        let bundleURL = root.appendingPathComponent("copy.lungfishref", isDirectory: true)
        var genome: GenomeInfo?
        if withGenome {
            let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
            try FileManager.default.createDirectory(at: genomeDir, withIntermediateDirectories: true)
            let header = ">\(Self.chromosome)\n"
            try "\(header)\(Self.allBases.prefix(count))\n".write(
                to: genomeDir.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8
            )
            let offset = header.utf8.count
            try "\(Self.chromosome)\t\(count)\t\(offset)\t\(count)\t\(count + 1)\n"
                .write(to: genomeDir.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
            genome = GenomeInfo(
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
        }
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Copy Cap Reference",
            identifier: "org.lungfish.tests.copy-cap",
            source: SourceInfo(organism: "Test organism", assembly: "copy-cap"),
            genome: genome
        )
        return ReferenceBundle(url: bundleURL, manifest: manifest)
    }
}
