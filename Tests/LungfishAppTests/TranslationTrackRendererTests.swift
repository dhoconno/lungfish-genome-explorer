// TranslationTrackRendererTests.swift - Tests for CDS translation track rendering
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishCore

@MainActor
final class TranslationTrackRendererTests: XCTestCase {

    // MARK: - Helpers

    private func makeFrame(start: Double = 0, end: Double = 1000, pixelWidth: Int = 800) -> ReferenceFrame {
        ReferenceFrame(chromosome: "chr1", start: start, end: end, pixelWidth: pixelWidth)
    }

    private func makeBitmapContext(width: Int = 800, height: Int = 100) -> CGContext {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        )!
    }

    /// R3-R3H-8: drawCDSTranslation must not crash when a CDS translation
    /// yields zero amino acids. TranslationEngine.translateCDS returns a
    /// non-nil TranslationResult as soon as at least one exon interval
    /// yields non-empty sequence text, without checking the concatenated
    /// coding sequence is at least 3bp long -- a CDS annotation clipped at
    /// a chromosome boundary, or a malformed/truncated CDS from a GFF3 or
    /// GenBank import, can produce a coding sequence under 3bp, leaving
    /// aminoAcidPositions empty while the result is still non-nil.
    /// Previously `drawIntronConnectors`'s `for i in 1..<positions.count`
    /// trapped with "Range requires lowerBound <= upperBound" whenever
    /// positions.count == 0 (1..<0 is an invalid Range).
    func testDrawCDSTranslationDoesNotCrashWhenAminoAcidPositionsIsEmpty() {
        let frame = makeFrame()
        let ctx = makeBitmapContext()

        // Coding sequence under 3bp: translateCDS/translateFrames' while
        // loop runs zero times, so aminoAcidPositions is empty, but the
        // result itself is still non-nil (mirrors what
        // TranslationEngine.translateCDS returns for a clipped/truncated CDS).
        let emptyResult = TranslationResult(
            protein: "",
            codingSequence: "AT",
            aminoAcidPositions: [],
            codonTable: .standard,
            phaseOffset: 0
        )

        // Must not trap. If this test crashes the process, the fix has
        // regressed.
        TranslationTrackRenderer.drawCDSTranslation(
            result: emptyResult,
            frame: frame,
            context: ctx,
            yOffset: 0
        )
    }

    /// Sanity check that the fix doesn't disturb normal (non-empty)
    /// rendering: a single amino acid still draws without crashing and
    /// without drawing any intron connector (nothing to connect with only
    /// one position).
    func testDrawCDSTranslationRendersSingleAminoAcidWithoutCrashing() {
        let frame = makeFrame()
        let ctx = makeBitmapContext()

        let singleAAResult = TranslationResult(
            protein: "M",
            codingSequence: "ATG",
            aminoAcidPositions: [
                AminoAcidPosition(
                    index: 0,
                    aminoAcid: "M",
                    codon: "ATG",
                    genomicRanges: [GenomicRange(start: 100, end: 103)],
                    isStart: true,
                    isStop: false
                )
            ],
            codonTable: .standard,
            phaseOffset: 0
        )

        TranslationTrackRenderer.drawCDSTranslation(
            result: singleAAResult,
            frame: frame,
            context: ctx,
            yOffset: 0
        )
    }

    /// Amino acid letters are SF Mono Medium sized to the track. Looking that font up per draw
    /// could return nil under load, and CoreText raised on the nil font, so the renderer keeps
    /// the face instead.
    func testAminoAcidLettersDrawWithoutLookingSFMonoMediumUp() throws {
        let frame = makeFrame(start: 0, end: 60, pixelWidth: 600)
        let result = TranslationResult(
            protein: "MK",
            codingSequence: "ATGAAA",
            aminoAcidPositions: [
                AminoAcidPosition(
                    index: 0, aminoAcid: "M", codon: "ATG",
                    genomicRanges: [GenomicRange(start: 9, end: 12)], isStart: true, isStop: false
                ),
                AminoAcidPosition(
                    index: 1, aminoAcid: "K", codon: "AAA",
                    genomicRanges: [GenomicRange(start: 12, end: 15)], isStart: false, isStop: false
                ),
            ],
            codonTable: .standard,
            phaseOffset: 0
        )
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 100, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }

        let lookups = monospacedSystemFontLookups(weight: .medium) {
            TranslationTrackRenderer.drawCDSTranslation(
                result: result, frame: frame, context: graphics.cgContext, yOffset: 0
            )
            TranslationTrackRenderer.drawFrameTranslations(
                frames: [.plus1, .minus1],
                sequence: String(repeating: "ATGAAACCC", count: 6) + "TAA",
                sequenceStart: 0,
                contigLength: 57,
                frame: frame,
                context: graphics.cgContext,
                yOffset: 20
            )
        }
        XCTAssertEqual(lookups, [], "amino acid letters looked SF Mono Medium up while drawing")
    }

    // MARK: - Frames are counted from the sequence, not the fetched stretch

    /// The first 93 bases of the human HBB coding sequence. Its frame +1 reads MVHLTPEEKSAVTALWGKVNVDEVGGEALGR.
    private let hbbCodingStart =
        "ATGGTGCATCTGACTCCTGAGGAGAAGTCTGCCGTTACTGCCCTGTGGGGCAAGGTGAACGTGGATGAAGTTGGTGGTGAGGCCCTGGGCAGG"

    /// TRANSLATION-FRAME-WINDOW-START: the viewer translates the stretch it fetched, which starts wherever
    /// the fetch window starts. For a stretch that starts at base 1, frame +1's first whole codon is the
    /// sequence's codon at base 3, not the stretch's first base.
    func testForwardFrameOfAStretchIsCountedFromTheSequenceStart() throws {
        let stretch = String(hbbCodingStart.dropFirst(1))
        let plus1 = try XCTUnwrap(TranslationTrackRenderer.frameTranslations(
            [.plus1], sequence: stretch, sequenceStart: 1, contigLength: hbbCodingStart.count
        ).first)
        XCTAssertEqual(plus1.codonStarts.first, 3)
        XCTAssertEqual(String(plus1.protein.prefix(8)), "VHLTPEEK")
    }

    /// Frame -1 is counted from the sequence's last base. For a stretch that stops 2 bases short of the end
    /// (bases 1 to 90 of 93), frame -1's first whole codon is the sequence's codon at bases 87 to 89, which
    /// reads GCC (Ala) on the reverse strand.
    func testReverseFrameOfAStretchIsCountedFromTheSequenceEnd() throws {
        let stretch = String(hbbCodingStart.dropFirst(1).dropLast(2))
        let minus1 = try XCTUnwrap(TranslationTrackRenderer.frameTranslations(
            [.minus1], sequence: stretch, sequenceStart: 1, contigLength: hbbCodingStart.count
        ).first)
        XCTAssertEqual(minus1.codonStarts.first, 87)
        XCTAssertEqual(minus1.protein.first, "A")
    }

    /// Each amino acid drawn for a stretch, in all six frames, wherever the stretch starts and ends and
    /// wherever the sequence sits on the axis, is the one a translation of the whole sequence gives for the
    /// same codon, and no whole codon inside the stretch is left out.
    func testEveryFrameOfAStretchMatchesTheWholeSequenceTranslation() {
        let bases = Array(hbbCodingStart)
        let length = bases.count
        var whole: [ReadingFrame: [Character]] = [:]
        for (frame, protein) in TranslationEngine.translateFrames(ReadingFrame.allCases, sequence: hbbCodingStart) {
            whole[frame] = Array(protein)
        }
        let stretches = [(0, length), (1, length), (2, length - 1), (4, length - 2), (5, length - 3), (31, 62)]
        for contigStart in [0, 10] {
            for (from, to) in stretches {
                let translations = TranslationTrackRenderer.frameTranslations(
                    ReadingFrame.allCases,
                    sequence: String(bases[from..<to]),
                    sequenceStart: contigStart + from,
                    contigStart: contigStart,
                    contigLength: length
                )
                XCTAssertEqual(translations.map { $0.frame }, ReadingFrame.allCases)
                for translation in translations {
                    let frame = translation.frame
                    let protein = whole[frame] ?? []
                    // The whole sequence's codons in this frame that lie inside the stretch, in reading order.
                    var expectedStarts: [Int] = []
                    var expectedProtein = ""
                    for k in protein.indices {
                        let start: Int = frame.isReverse ? length - frame.offset - 3 * k - 3 : frame.offset + 3 * k
                        guard start >= from, start + 3 <= to else { continue }
                        expectedStarts.append(start)
                        expectedProtein.append(protein[k])
                    }
                    let place = "frame \(frame.rawValue), bases \(from)..<\(to), sequence at \(contigStart)"
                    XCTAssertEqual(translation.codonStarts.map { $0 - contigStart }, expectedStarts, place)
                    XCTAssertEqual(translation.protein, expectedProtein, place)
                }
            }
        }
    }
}
