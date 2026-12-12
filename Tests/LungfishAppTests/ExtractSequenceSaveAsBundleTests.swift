// ExtractSequenceSaveAsBundleTests.swift - Save as Bundle in the Extract Sequence dialog runs the command a person asked for
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishTestSupport

/// EXTRACTBUNDLE (walk of Preview 2026.11.28, W2 b). On a reference bundle, the Inspector's "Extract Sequence...", and
/// every other route to the Extract Sequence dialog of a feature, ran `extract contigs --contigs <the .lungfishref
/// folder> --contig <the feature's name>` for Save as Bundle, which failed on every bundle with "The file
/// "alias60.lungfishref" doesn't exist." These tests run the real route and the real dialog on a real window, and read
/// the command its row begins through `BundleCommandLaunchSeam`, so no `lungfish-cli` runs.
@MainActor
final class ExtractSequenceSaveAsBundleTests: XCTestCase {
    /// The commands the seam was given, in order.
    @MainActor
    private final class CommandRecorder {
        var commands: [[String]] = []
    }

    private var scratch: URL!
    private var windows: [NSWindow] = []
    private let chromosome = "NC_045512.2"
    /// 60 bases, as `alias60` of the walk.
    private let bases = String(repeating: "ACGTTGCA", count: 7) + "ACGT"

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("extract-save-as-bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        await MainActor.run {
            for window in windows {
                if let sheet = window.attachedSheet { window.endSheet(sheet) }
                window.contentViewController = nil
                window.orderOut(self)
            }
            windows = []
        }
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    /// A project `T.lungfish` with the 60-base bundle `alias60.lungfishref` under Reference Sequences, open in a viewer
    /// on a window, as the app shows it: the controller's bundle and the viewer's reference bundle are the same folder.
    private func makeViewerInAProject() throws -> (viewer: SequenceViewerView, window: NSWindow, bundleURL: URL) {
        let projectURL = scratch.appendingPathComponent("T.lungfish", isDirectory: true)
        let bundleURL = projectURL.appendingPathComponent("Reference Sequences/alias60.lungfishref", isDirectory: true)
        let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genomeDir, withIntermediateDirectories: true)
        let header = ">\(chromosome)\n"
        try "\(header)\(bases)\n".write(to: genomeDir.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8)
        try "\(chromosome)\t\(bases.count)\t\(header.utf8.count)\t\(bases.count)\t\(bases.count + 1)\n"
            .write(to: genomeDir.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "alias60", identifier: "org.lungfish.tests.extract-save-as-bundle",
            source: SourceInfo(organism: "Test organism", assembly: "alias60"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: Int64(bases.count),
                chromosomes: [
                    ChromosomeInfo(
                        name: chromosome, length: Int64(bases.count), offset: Int64(header.utf8.count),
                        lineBases: bases.count, lineWidth: bases.count + 1
                    )
                ]
            )
        )
        try manifest.save(to: bundleURL)
        let bundle = ReferenceBundle(url: bundleURL, manifest: manifest)

        let controller = ViewerViewController()
        controller.loadView()
        let viewer = try XCTUnwrap(controller.viewerView)
        viewer.viewController = controller
        viewer.setReferenceBundle(bundle)
        controller.currentBundleURL = bundleURL
        controller.currentReferenceBundle = bundle
        let window = NSWindow(contentViewController: controller)
        windows.append(window)
        return (viewer, window, bundleURL)
    }

    /// A one-part feature on `NC_045512.2`, 0-based `start..<end`, as the annotation table gives it.
    private func feature(_ name: String, _ start: Int, _ end: Int, strand: Strand = .forward) -> SequenceAnnotation {
        SequenceAnnotation(
            type: .gene, name: name, chromosome: chromosome,
            intervals: [AnnotationInterval(start: start, end: end, strand: strand)], strand: strand
        )
    }

    /// Runs `body` with the seam bound, and returns the argv of each bundle command a row began. Each row is ended.
    private func commandsBegun(_ body: () throws -> Void) rethrows -> [[String]] {
        let recorder = CommandRecorder()
        try BundleCommandLaunchSeam.$launch.withValue({ arguments, operationID in
            recorder.commands.append(arguments)
            _ = OperationCenter.shared.fail(id: operationID, detail: "Ended by the test", errorMessage: "Ended by the test")
        }) {
            try body()
        }
        return recorder.commands
    }

    /// Opens the Extract Sequence dialog for `features` on the real route and presses its primary button with the
    /// destination it opens on, and returns the commands that began.
    private func saveAsBundle(_ features: [SequenceAnnotation], viewer: SequenceViewerView, window: NSWindow) throws -> [[String]] {
        viewer.presentAnnotationSequenceExtractionDialog(features)
        let host = try XCTUnwrap(
            window.attachedSheet?.contentViewController as? NSHostingController<FASTASequenceExtractionDialog>,
            "the real route opens the Extract Sequence dialog on the window"
        )
        XCTAssertEqual(host.rootView.model.destination, .bundle, "the dialog opens on Save as Bundle")
        return commandsBegun { host.rootView.onPrimary() }
    }

    /// The walk's case: `aliasRegion`, bases 10 to 24 on the plus strand of `alias60`. Save as Bundle runs `extract
    /// sequence <bundle> NC_045512.2:10-24 --bundle` from the open bundle, which records the feature and the source, and
    /// never `extract contigs` with the bundle folder as a FASTA and the feature's name as a sequence.
    func testSaveAsBundleOfAFeatureRunsExtractSequenceOfItsRegionFromTheOpenBundle() throws {
        let (viewer, window, bundleURL) = try makeViewerInAProject()
        let commands = try saveAsBundle([feature("aliasRegion", 9, 24)], viewer: viewer, window: window)

        XCTAssertEqual(commands.count, 1, "one command begins: \(commands)")
        let command = try XCTUnwrap(commands.first)
        XCTAssertEqual(
            Array(command.prefix(5)), ["extract", "sequence", bundleURL.path, "\(chromosome):10-24", "--bundle"],
            "Save as Bundle extracts the feature's region from the open bundle: \(command)"
        )
        XCTAssertTrue(command.contains("--feature-name=aliasRegion"), "the record names the feature: \(command)")
        XCTAssertFalse(command.contains("--reverse-complement"), "a plus-strand feature is not reversed: \(command)")
        XCTAssertTrue(command.contains("--name=aliasRegion"), "the bundle takes the name in the dialog: \(command)")
        let output = try XCTUnwrap(command.firstIndex(of: "--output").map { command[$0 + 1] })
        XCTAssertTrue(
            output.hasPrefix(scratch.appendingPathComponent("T.lungfish/Extractions").path),
            "the new bundle goes to the project's Extractions folder: \(output)"
        )
    }

    /// A minus-strand feature is extracted on its strand, as the dialog's other destinations write it.
    func testSaveAsBundleOfAMinusFeatureExtractsItsReverseComplement() throws {
        let (viewer, window, bundleURL) = try makeViewerInAProject()
        let commands = try saveAsBundle([feature("orfMinus", 29, 45, strand: .reverse)], viewer: viewer, window: window)

        let command = try XCTUnwrap(commands.first, "one command begins")
        XCTAssertEqual(Array(command.prefix(4)), ["extract", "sequence", bundleURL.path, "\(chromosome):30-45"])
        XCTAssertTrue(command.contains("--reverse-complement"), "a minus-strand feature is reversed: \(command)")
    }

    /// Several features never go to `extract contigs`, which would read each feature's name as a sequence of the bundle.
    func testSaveAsBundleOfSeveralFeaturesNeverAsksForTheirNamesAsSequences() throws {
        let (viewer, window, _) = try makeViewerInAProject()
        let commands = try saveAsBundle(
            [feature("aliasRegion", 9, 24), feature("second", 30, 50)], viewer: viewer, window: window
        )

        XCTAssertEqual(
            commands.filter { Array($0.prefix(2)) == ["extract", "contigs"] }, [],
            "no feature's name goes to extract contigs as a sequence"
        )
    }

    /// A whole sequence of a reference bundle goes to `extract contigs` with the bundle's genome FASTA, which is the
    /// file `--contigs` reads, as the navigator's Extract Sequences does, and not with the bundle folder.
    func testSaveAsBundleOfAWholeSequenceReadsTheBundlesGenomeFASTA() throws {
        let (viewer, _, bundleURL) = try makeViewerInAProject()
        let controller = try XCTUnwrap(viewer.viewController)
        let commands = commandsBegun {
            controller.createReferenceBundle(from: [">\(chromosome)\n\(bases)\n"], suggestedName: chromosome)
        }

        let command = try XCTUnwrap(commands.first, "one command begins")
        XCTAssertEqual(
            Array(command.prefix(6)),
            ["extract", "contigs", "--contigs", bundleURL.appendingPathComponent("genome/sequence.fa").path, "--contig", chromosome],
            "the whole sequence is read from the bundle's genome FASTA: \(command)"
        )
    }

    /// SF1 of review EXTRACTBUNDLE. A loose single-sequence FASTA file in a project, open as a document, with a feature
    /// whose name is its sequence's name, as Add Annotation lets a person type it. From 755ac803b (build 3727) to C2 Save
    /// as Bundle ran `extract contigs --contigs contigs.fa --contig NC_045512.2`, which built the whole 60-base sequence
    /// under the feature's name with no words. Save as Bundle now extracts the feature's region, bases 10 to 24.
    func testSaveAsBundleOfAFeatureOnALooseFASTANamedLikeItsSequenceNeverRunsExtractContigs() async throws {
        let projectURL = scratch.appendingPathComponent("T.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
        let fastaURL = projectURL.appendingPathComponent("contigs.fa")
        try ">\(chromosome)\n\(bases)\n".write(to: fastaURL, atomically: true, encoding: .utf8)
        let sequence = try Sequence(name: chromosome, alphabet: .dna, bases: bases)
        let document = LoadedDocument(url: fastaURL, type: .fasta)
        document.sequences = [sequence]
        let controller = ViewerViewController()
        controller.loadView()
        let viewer = try XCTUnwrap(controller.viewerView)
        viewer.viewController = controller
        viewer.setSequence(sequence)
        controller.currentDocument = document
        XCTAssertNil(controller.currentReferenceBundle)
        XCTAssertNil(controller.currentBundleURL)
        let window = NSWindow(contentViewController: controller)
        windows.append(window)

        viewer.presentAnnotationSequenceExtractionDialog([feature(chromosome, 9, 24)])
        let host = try XCTUnwrap(
            window.attachedSheet?.contentViewController as? NSHostingController<FASTASequenceExtractionDialog>,
            "the real route opens the Extract Sequence dialog on the window"
        )
        XCTAssertEqual(host.rootView.model.destination, .bundle, "the dialog opens on Save as Bundle")
        // The document's route begins its row inside a Task, which keeps the seam bound, so the test waits for the command.
        let recorder = CommandRecorder()
        BundleCommandLaunchSeam.$launch.withValue({ arguments, operationID in
            recorder.commands.append(arguments)
            _ = OperationCenter.shared.fail(id: operationID, detail: "Ended by the test", errorMessage: "Ended by the test")
        }) {
            host.rootView.onPrimary()
        }
        let begun = await waitUntil(timeout: WaitBudget.standard.duration) { !recorder.commands.isEmpty }
        XCTAssertTrue(begun, "a bundle command begins")

        let commands = recorder.commands
        XCTAssertEqual(
            commands.filter { Array($0.prefix(2)) == ["extract", "contigs"] }, [],
            "the feature's name never goes to extract contigs as a sequence of the file: \(commands)"
        )
        let command = try XCTUnwrap(commands.first, "one command begins")
        XCTAssertEqual(Array(command.prefix(2)), ["extract", "sequence"], "\(command)")
        XCTAssertEqual(command.count > 3 ? command[3] : nil, "\(chromosome):10-24", "the feature's region, not the whole sequence: \(command)")
    }
}
