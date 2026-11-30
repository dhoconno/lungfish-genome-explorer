// FrameTranslationLengthTests.swift - Reverse reading frames count from the sequence's own length (TRANSLATION-REVERSE-NO-LENGTH)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
import LungfishTestSupport

/// Row TRANSLATION-REVERSE-NO-LENGTH (tsv:291). A reverse frame counts from the last base of the whole sequence, so
/// the translation overlay needs that sequence's length. With none in the manifest, the draw fell back to the end of
/// the cached stretch, so a reverse frame could sit under the wrong label after a scroll. The length now comes from
/// the manifest, then from the sequence index (the `.fai`), and a sequence with neither draws no reverse frames.
@MainActor
final class FrameTranslationLengthTests: XCTestCase {
    private enum Kind {
        /// The manifest lists the sequence with its length.
        case listed
        /// The manifest holds a genome but lists no sequence, while the sequence index holds the length.
        case indexOnly
        /// The manifest holds no genome, so there is no sequence index either.
        case noGenome
    }

    private let chromosome = "chr1"
    /// 20,001 is one more than a multiple of 3 above the stretch below, so the end of the stretch and the end of the
    /// sequence put the reverse frames on different bases.
    private let length = 20_001
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "FrameTranslationLength")
    }

    override func tearDown() async throws {
        TestTempDirectory.cleanup(root)
        root = nil
        try await super.tearDown()
    }

    func testTheSequenceIndexGivesTheLengthWhenTheManifestListsNoSequence() throws {
        let bundle = try makeBundle(.indexOnly)

        XCTAssertNil(bundle.chromosomeLength(named: chromosome), "the manifest lists no sequence")
        XCTAssertEqual(bundle.indexedChromosomeLength(named: chromosome), Int64(length))
        XCTAssertNil(bundle.indexedChromosomeLength(named: "chr2"), "the index holds no such sequence")
    }

    func testABundleWithNoGenomeHasNoIndexedLength() throws {
        XCTAssertNil(try makeBundle(.noGenome).indexedChromosomeLength(named: chromosome))
    }

    func testTheFramesCountFromTheManifestLengthWhenItHasOne() throws {
        let viewer = makeViewer(frames: [.plus1, .minus1])

        let plan = viewer.frameTranslationPlan(bundle: try makeBundle(.listed), chromosome: chromosome)

        XCTAssertEqual(plan.frames, [.plus1, .minus1])
        XCTAssertEqual(plan.contigLength, length)
    }

    func testTheFramesCountFromTheIndexLengthWhenTheManifestHasNone() throws {
        let viewer = makeViewer(frames: [.plus1, .minus1])

        let plan = viewer.frameTranslationPlan(bundle: try makeBundle(.indexOnly), chromosome: chromosome)

        XCTAssertEqual(plan.frames, [.plus1, .minus1], "both strands are drawn when the index gives the length")
        XCTAssertEqual(plan.contigLength, length, "the length is the sequence's, not the end of the cached stretch")
        // A stretch of 600 bases at 5000. Counted from the true end, frame -1's first codon starts at 5595. Counted
        // from the end of the stretch it started at 5597, which is another frame under the same label.
        let stretch = String(repeating: "ACGTTGCA", count: 75)
        let placed = TranslationTrackRenderer.frameTranslations(
            plan.frames, sequence: stretch, sequenceStart: 5000, contigLength: plan.contigLength
        )
        XCTAssertEqual(placed[1].codonStarts.first, 5595)
    }

    func testNoReverseFramesAreDrawnWhenNeitherTheManifestNorTheIndexHasALength() throws {
        let viewer = makeViewer(frames: [.plus1, .minus1, .plus2, .minus3])

        let plan = viewer.frameTranslationPlan(bundle: try makeBundle(.noGenome), chromosome: chromosome)

        XCTAssertEqual(plan.frames, [.plus1, .plus2], "forward frames count from the first base and stay right")
    }

    // MARK: - Fixture

    private func makeViewer(frames: [ReadingFrame]) -> SequenceViewerView {
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        viewer.frameTranslationFrames = frames
        return viewer
    }

    private func makeBundle(_ kind: Kind) throws -> ReferenceBundle {
        let bundleURL = root.appendingPathComponent("\(kind).lungfishref", isDirectory: true)
        var genome: GenomeInfo?
        if kind != .noGenome {
            let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
            try FileManager.default.createDirectory(at: genomeDir, withIntermediateDirectories: true)
            let bases = String(repeating: "ACGTTGCA", count: length / 8) + "A"
            let header = ">\(chromosome)\n"
            try "\(header)\(bases)\n".write(
                to: genomeDir.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8
            )
            let offset = header.utf8.count
            try "\(chromosome)\t\(bases.count)\t\(offset)\t\(bases.count)\t\(bases.count + 1)\n"
                .write(to: genomeDir.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
            genome = GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(bases.count),
                chromosomes: kind == .listed
                    ? [ChromosomeInfo(name: chromosome, length: Int64(bases.count), offset: Int64(offset), lineBases: bases.count, lineWidth: bases.count + 1)]
                    : []
            )
        }
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Frame Length Reference",
            identifier: "org.lungfish.tests.frame-translation-length",
            source: SourceInfo(organism: "Test organism", assembly: "frame-length"),
            genome: genome
        )
        return ReferenceBundle(url: bundleURL, manifest: manifest)
    }
}
