// ReadTrackRendererTests.swift - Tests for alignment read track rendering
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow
@testable import LungfishCore

@MainActor
final class ReadTrackRendererTests: XCTestCase {

    // MARK: - Test Helpers

    /// Creates a simple forward read at a given position with a match-only CIGAR.
    private func makeRead(
        name: String = "read1",
        flag: UInt16 = 99,   // paired, proper pair, mate reverse, first in pair
        chromosome: String = "chr1",
        position: Int = 100,
        mapq: UInt8 = 60,
        cigarLength: Int = 150,
        sequence: String? = nil
    ) -> AlignedRead {
        let cigar = [CIGAROperation(op: .match, length: cigarLength)]
        let seq = sequence ?? String(repeating: "A", count: cigarLength)
        return AlignedRead(
            name: name,
            flag: flag,
            chromosome: chromosome,
            position: position,
            mapq: mapq,
            cigar: cigar,
            sequence: seq,
            qualities: Array(repeating: 30, count: seq.count)
        )
    }

    /// Creates the figure frame of a ReferenceFrame for testing.
    private func makeFrame(
        start: Double = 0,
        end: Double = 10000,
        pixelWidth: Int = 1000
    ) -> ViewerFigureFrame {
        ReferenceFrame(
            chromosome: "chr1",
            start: start,
            end: end,
            pixelWidth: pixelWidth
        ).figureFrame
    }

    // MARK: - Zoom Tier Detection

    func testZoomTierCoverageAboveThreshold() {
        // > 2.0 bp/px -> coverage
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 2.01), .coverage)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 11.0), .coverage)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 100.0), .coverage)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 1000.0), .coverage)
    }

    func testZoomTierCoverageAtThreshold() {
        // Exactly at threshold remains packed.
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 2.0), .packed)
    }

    func testZoomTierPackedBetweenThresholds() {
        // 0.6 < scale <= 2.0 -> packed
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 2.0), .packed)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 1.5), .packed)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 1.0), .packed)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 0.61), .packed)
    }

    func testZoomTierBaseAtAndBelowThreshold() {
        // <= 0.6 → base
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 0.6), .base)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 0.5), .base)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 0.1), .base)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 0.01), .base)
    }

    func testZoomTierBoundaryValues() {
        // Test the exact boundary between packed and base
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 0.600001), .packed)
        XCTAssertEqual(ReadTrackRenderer.zoomTier(scale: 0.6), .base)
    }

    // MARK: - Total Height Calculation

    func testTotalHeightCoverage() {
        // Coverage tier always returns the fixed coverage track height
        XCTAssertEqual(
            ReadTrackRenderer.totalHeight(rowCount: 0, tier: .coverage),
            ReadTrackRenderer.coverageTrackHeight
        )
        XCTAssertEqual(
            ReadTrackRenderer.totalHeight(rowCount: 50, tier: .coverage),
            ReadTrackRenderer.coverageTrackHeight
        )
    }

    func testTotalHeightPacked() {
        let rowCount = 10
        let expected = CGFloat(rowCount) * (ReadTrackRenderer.packedReadHeight + ReadTrackRenderer.rowGap)
        XCTAssertEqual(ReadTrackRenderer.totalHeight(rowCount: rowCount, tier: .packed), expected)
    }

    func testTotalHeightBase() {
        let rowCount = 5
        let expected = CGFloat(rowCount) * (ReadTrackRenderer.baseReadHeight + ReadTrackRenderer.rowGap)
        XCTAssertEqual(ReadTrackRenderer.totalHeight(rowCount: rowCount, tier: .base), expected)
    }

    func testTotalHeightZeroRows() {
        XCTAssertEqual(ReadTrackRenderer.totalHeight(rowCount: 0, tier: .packed), 0)
        XCTAssertEqual(ReadTrackRenderer.totalHeight(rowCount: 0, tier: .base), 0)
    }

    func testTotalHeightSingleRow() {
        let packedExpected = ReadTrackRenderer.packedReadHeight + ReadTrackRenderer.rowGap
        XCTAssertEqual(ReadTrackRenderer.totalHeight(rowCount: 1, tier: .packed), packedExpected)

        let baseExpected = ReadTrackRenderer.baseReadHeight + ReadTrackRenderer.rowGap
        XCTAssertEqual(ReadTrackRenderer.totalHeight(rowCount: 1, tier: .base), baseExpected)
    }

    // MARK: - Pack Reads

    func testPackReadsEmptyInput() {
        let frame = makeFrame()
        let (packed, overflow) = ReadTrackRenderer.packReads([], frame: frame)
        XCTAssertTrue(packed.isEmpty)
        XCTAssertEqual(overflow, 0)
    }

    func testPackReadsSingleRead() {
        let frame = makeFrame(start: 0, end: 10000, pixelWidth: 1000)
        let read = makeRead(position: 100, cigarLength: 150)
        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)

        XCTAssertEqual(packed.count, 1)
        XCTAssertEqual(overflow, 0)
        XCTAssertEqual(packed[0].row, 0)
        XCTAssertEqual(packed[0].read.name, "read1")
    }

    func testPackReadsNonOverlappingSameRow() {
        // Two non-overlapping reads should go in the same row
        let frame = makeFrame(start: 0, end: 10000, pixelWidth: 1000)
        // scale = 10 bp/px, read 1 covers 100-250 (15 px), read 2 covers 1000-1150 (15 px)
        let read1 = makeRead(name: "r1", position: 100, cigarLength: 150)
        let read2 = makeRead(name: "r2", position: 1000, cigarLength: 150)

        let (packed, overflow) = ReadTrackRenderer.packReads([read1, read2], frame: frame)
        XCTAssertEqual(packed.count, 2)
        XCTAssertEqual(overflow, 0)

        // Both should be in row 0 since they don't overlap in pixel space
        let rows = packed.map(\.row)
        XCTAssertTrue(rows.allSatisfy { $0 == 0 })
    }

    func testPackReadsOverlappingDifferentRows() {
        // Overlapping reads should be placed in different rows
        // Scale: 1 bp/px (1000 bp over 1000 px)
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let read1 = makeRead(name: "r1", position: 100, cigarLength: 150)
        let read2 = makeRead(name: "r2", position: 120, cigarLength: 150)

        let (packed, overflow) = ReadTrackRenderer.packReads([read1, read2], frame: frame)
        XCTAssertEqual(packed.count, 2)
        XCTAssertEqual(overflow, 0)

        let rows = Set(packed.map(\.row))
        XCTAssertEqual(rows.count, 2, "Overlapping reads should be on different rows")
    }

    func testPackReadsOverflowWhenTooMany() {
        // Create more reads than maxRows allows
        let maxRows = 3
        // Scale: 1 bp/px so reads are wide enough to render
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)

        // Place 5 fully overlapping reads at the same position
        var reads: [AlignedRead] = []
        for i in 0..<5 {
            reads.append(makeRead(name: "r\(i)", position: 100, cigarLength: 150))
        }

        let (packed, overflow) = ReadTrackRenderer.packReads(reads, frame: frame, maxRows: maxRows)
        XCTAssertEqual(packed.count, maxRows)
        XCTAssertEqual(overflow, 2, "2 reads should overflow with maxRows=3 and 5 overlapping reads")
    }

    func testPackReadsFiltersTooSmallReads() {
        // Reads that are less than minReadPixels wide should be filtered out
        // scale = 100 bp/px (100000 bp / 1000 px), so a 150bp read is 1.5px < minReadPixels (2)
        let frame = makeFrame(start: 0, end: 100000, pixelWidth: 1000)
        let read = makeRead(position: 100, cigarLength: 150)

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        XCTAssertTrue(packed.isEmpty, "A read smaller than minReadPixels should be skipped")
        XCTAssertEqual(overflow, 0, "Filtered reads should not count as overflow")
    }

    func testPackReadsSortsByPosition() {
        // Pack should work even if reads are given out of order
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let read1 = makeRead(name: "r_later", position: 500, cigarLength: 100)
        let read2 = makeRead(name: "r_earlier", position: 100, cigarLength: 100)

        let (packed, _) = ReadTrackRenderer.packReads([read1, read2], frame: frame)

        // Both should be packed (non-overlapping at these positions)
        XCTAssertEqual(packed.count, 2)

        // The first packed read should be the earlier one
        XCTAssertEqual(packed[0].read.name, "r_earlier")
        XCTAssertEqual(packed[1].read.name, "r_later")
    }

    func testPackReadsMaxRowsDefault() {
        // Default maxRows should be 75
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        // Create 76 overlapping reads
        var reads: [AlignedRead] = []
        for i in 0..<76 {
            reads.append(makeRead(name: "r\(i)", position: 100, cigarLength: 150))
        }

        let (packed, overflow) = ReadTrackRenderer.packReads(reads, frame: frame)
        XCTAssertEqual(packed.count, 75)
        XCTAssertEqual(overflow, 1)
    }

    func testPackReadsUnlimitedRowsShowsAllReads() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        var reads: [AlignedRead] = []
        for i in 0..<120 {
            reads.append(makeRead(name: "r\(i)", position: 100, cigarLength: 150))
        }

        let (packed, overflow) = ReadTrackRenderer.packReads(reads, frame: frame, maxRows: nil)
        XCTAssertEqual(packed.count, 120)
        XCTAssertEqual(overflow, 0)
        XCTAssertEqual((packed.map(\.row).max() ?? -1) + 1, 120)
    }

    // MARK: - Layout Constants

    func testLayoutConstants() {
        // Verify the expected constants haven't changed unexpectedly
        XCTAssertEqual(ReadTrackRenderer.packedReadHeight, 6)
        XCTAssertEqual(ReadTrackRenderer.baseReadHeight, 14)
        XCTAssertEqual(ReadTrackRenderer.rowGap, 1)
        XCTAssertEqual(ReadTrackRenderer.coverageTrackHeight, 60)
        XCTAssertEqual(ReadTrackRenderer.maxReadRows, 75)
        XCTAssertEqual(ReadTrackRenderer.minReadPixels, 2)
    }

    func testZoomThresholdConstants() {
        XCTAssertEqual(ReadViewportPolicy.coverageThresholdBpPerPx, 2.0)
        XCTAssertEqual(ReadTrackRenderer.coverageThresholdBpPerPx, ReadViewportPolicy.coverageThresholdBpPerPx)
        XCTAssertEqual(ReadTrackRenderer.baseThresholdBpPerPx, ReadViewportPolicy.baseThresholdBpPerPx)
        XCTAssertEqual(ReadTrackRenderer.matchLetterThresholdPxPerBase, 4.0)
    }

    func testCoverageTierBeginsAboveTwoBpPerPx() {
        XCTAssertEqual(ReadViewportPolicy.coverageThresholdBpPerPx, 2.0)
        XCTAssertEqual(ReadViewportPolicy.zoomTier(scale: 2.01), .coverage)
        XCTAssertEqual(ReadViewportPolicy.zoomTier(scale: 2.0), .packed)
        XCTAssertEqual(ReadViewportPolicy.zoomTier(scale: 0.6), .base)
    }

    func testShouldRenderMatchAsDotWhenZoomIsTight() {
        XCTAssertTrue(ReadTrackRenderer.shouldRenderMatchAsDot(showMismatches: true, pixelsPerBase: 2.5))
    }

    func testShouldRenderMatchAsDotWhenZoomIsWideEnoughForLetters() {
        XCTAssertFalse(ReadTrackRenderer.shouldRenderMatchAsDot(showMismatches: true, pixelsPerBase: 4.0))
        XCTAssertFalse(ReadTrackRenderer.shouldRenderMatchAsDot(showMismatches: true, pixelsPerBase: 8.0))
    }

    func testShouldRenderMatchAsDotWhenMismatchModeDisabled() {
        XCTAssertFalse(ReadTrackRenderer.shouldRenderMatchAsDot(showMismatches: false, pixelsPerBase: 1.0))
    }

    func testLayoutMetricsCompressedMode() {
        let compact = ReadTrackRenderer.layoutMetrics(verticalCompress: true)
        let normal = ReadTrackRenderer.layoutMetrics(verticalCompress: false)
        XCTAssertLessThan(compact.packedReadHeight, normal.packedReadHeight)
        XCTAssertLessThan(compact.baseReadHeight, normal.baseReadHeight)
    }

    // MARK: - Depth Coverage Helpers

    func testDepthAtFindsMatchingPosition() {
        let points: [ReadTrackRenderer.CoveragePoint] = [
            .init(position: 100, depth: 4),
            .init(position: 101, depth: 7),
            .init(position: 110, depth: 2),
        ]
        XCTAssertEqual(ReadTrackRenderer.depthAt(position: 101, in: points), 7)
        XCTAssertEqual(ReadTrackRenderer.depthAt(position: 109, in: points), 0)
    }

    func testSummarizeCoverageUsesSparseDepthOverRegionSpan() {
        let points: [ReadTrackRenderer.CoveragePoint] = [
            .init(position: 10, depth: 5),
            .init(position: 11, depth: 5),
            .init(position: 15, depth: 2),
        ]
        // Span = 10 bases (10..<20), total depth=12, covered bases=3
        let stats = ReadTrackRenderer.summarizeCoverage(
            depthPoints: points,
            regionStart: 10,
            regionEnd: 20
        )

        XCTAssertEqual(stats.maxDepth, 5)
        XCTAssertEqual(stats.coveredBases, 3)
        XCTAssertEqual(stats.meanDepth, 1.2, accuracy: 0.0001)
        XCTAssertEqual(stats.span, 10)
    }

    func testBinnedDepthColumnsFillsZoomedInBaseSpans() {
        // 10 bp rendered across 20 px => 2 px/base.
        // With full per-base depth, every pixel column should be covered.
        let frame = makeFrame(start: 0, end: 10, pixelWidth: 20)
        let points = (0..<10).map { ReadTrackRenderer.CoveragePoint(position: $0, depth: 8) }
        let rect = CGRect(x: 0, y: 0, width: 20, height: 60)

        let bins = ReadTrackRenderer.binnedDepthColumns(
            depthPoints: points,
            regionStart: 0,
            regionEnd: 10,
            frame: frame,
            rect: rect
        )

        XCTAssertEqual(bins.count, 20)
        XCTAssertTrue(bins.allSatisfy { $0 > 0 }, "Expected contiguous non-zero depth across zoomed-in pixel columns")
    }

    // MARK: - ReferenceFrame Extension

    func testGenomicToPixel() {
        let frame = makeFrame(start: 1000, end: 2000, pixelWidth: 1000)
        // scale = (2000-1000)/1000 = 1 bp/px
        // genomicToPixel(pos) = (pos - start) / scale

        XCTAssertEqual(frame.screenPosition(for: 1000), 0, accuracy: 0.01)
        XCTAssertEqual(frame.screenPosition(for: 1500), 500, accuracy: 0.01)
        XCTAssertEqual(frame.screenPosition(for: 2000), 1000, accuracy: 0.01)
    }

    func testGenomicToPixelWithDifferentScale() {
        // 10000 bp over 500 px = 20 bp/px
        let frame = makeFrame(start: 0, end: 10000, pixelWidth: 500)
        // genomicToPixel(5000) = (5000-0) / 20 = 250
        XCTAssertEqual(frame.screenPosition(for: 5000), 250, accuracy: 0.01)
    }

    // MARK: - AlignedRead Properties Used by Renderer

    func testAlignedReadAlignmentEnd() {
        let read = makeRead(position: 100, cigarLength: 150)
        XCTAssertEqual(read.alignmentEnd, 250) // 100 + 150
    }

    func testAlignedReadIsReverse() {
        // Flag 99 = 0x63: paired + proper_pair + mate_reverse + first_in_pair → not reverse
        let forwardRead = makeRead(flag: 99)
        XCTAssertFalse(forwardRead.isReverse)

        // Flag 147 = 0x93: paired + proper_pair + reverse + second_in_pair
        let reverseRead = makeRead(flag: 147)
        XCTAssertTrue(reverseRead.isReverse)
    }

    func testAlignedReadWithDeletion() {
        // 50M5D100M → referenceLength = 50 + 5 + 100 = 155
        let cigar = [
            CIGAROperation(op: .match, length: 50),
            CIGAROperation(op: .deletion, length: 5),
            CIGAROperation(op: .match, length: 100)
        ]
        let read = AlignedRead(
            name: "r1", flag: 99, chromosome: "chr1", position: 100,
            mapq: 60, cigar: cigar,
            sequence: String(repeating: "A", count: 150),
            qualities: Array(repeating: 30, count: 150)
        )
        XCTAssertEqual(read.alignmentEnd, 255) // 100 + 155
    }

    func testAlignedReadWithInsertion() {
        // 50M3I97M → referenceLength = 50 + 97 = 147
        let cigar = [
            CIGAROperation(op: .match, length: 50),
            CIGAROperation(op: .insertion, length: 3),
            CIGAROperation(op: .match, length: 97)
        ]
        let read = AlignedRead(
            name: "r1", flag: 99, chromosome: "chr1", position: 100,
            mapq: 60, cigar: cigar,
            sequence: String(repeating: "A", count: 150),
            qualities: Array(repeating: 30, count: 150)
        )
        XCTAssertEqual(read.alignmentEnd, 247) // 100 + 147
        XCTAssertEqual(read.insertions.count, 1)
        XCTAssertEqual(read.insertions[0].position, 150) // refPos after 50M
        XCTAssertEqual(read.insertions[0].bases.count, 3)
    }

    /// Base-mode insertion labels are SF Mono Semibold, one per insertion. Looking that font up
    /// per draw could return nil under load, and CoreText raised on the nil font, so the
    /// renderer keeps it.
    func testInsertionLabelsDrawWithoutLookingSFMonoSemiboldUp() throws {
        let frame = makeFrame(start: 0, end: 200, pixelWidth: 1000)
        let read = AlignedRead(
            name: "r1", flag: 99, chromosome: "chr1", position: 50, mapq: 60,
            cigar: [
                CIGAROperation(op: .match, length: 20),
                CIGAROperation(op: .insertion, length: 3),
                CIGAROperation(op: .match, length: 27),
            ],
            sequence: String(repeating: "ACGTA", count: 10),
            qualities: Array(repeating: 30, count: 50)
        )
        XCTAssertEqual(read.insertions.count, 1)
        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)

        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 60, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }

        let lookups = monospacedSystemFontLookups(weight: .semibold) {
            ReadTrackRenderer.drawBaseReads(
                packedReads: packed, overflow: overflow, frame: frame,
                referenceSequence: nil, referenceStart: 0,
                context: graphics.cgContext, figureTheme: .light, rect: CGRect(x: 0, y: 0, width: 1000, height: 60)
            )
        }
        XCTAssertEqual(lookups, [], "insertion labels looked SF Mono Semibold up while drawing")
    }

    // MARK: - Drawing Smoke Tests (verifies no crash, not visual output)

    func testDrawCoverageDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 10000, pixelWidth: 200)
        let reads = (0..<20).map { i in
            makeRead(name: "r\(i)", position: i * 100, cigarLength: 150)
        }

        // Create a bitmap context
        let width = 200
        let height = 60
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawCoverage(reads: reads, frame: frame, context: context, figureTheme: .light, rect: rect)
        // If we reach here, no crash occurred
    }

    func testDrawPackedReadsDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        let reads = (0..<10).map { i in
            makeRead(name: "r\(i)", position: i * 50, cigarLength: 100)
        }

        let (packed, overflow) = ReadTrackRenderer.packReads(reads, frame: frame)

        let width = 500
        let height = 200
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawPackedReads(
            packedReads: packed, overflow: overflow,
            frame: frame, context: context, figureTheme: .light, rect: rect
        )
    }

    func testDrawBaseReadsDoesNotCrash() {
        // Scale < 0.6 bp/px for base tier
        let frame = makeFrame(start: 0, end: 200, pixelWidth: 1000)
        let read = makeRead(
            position: 50, cigarLength: 50,
            sequence: "ACGTACGTACGTACGTACGTACGTACGTACGTACGTACGTACGTACGTAC"
                    + "G" // 50 bases
        )

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)

        let width = 1000
        let height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawBaseReads(
            packedReads: packed, overflow: overflow,
            frame: frame, referenceSequence: nil, referenceStart: 0,
            context: context, figureTheme: .light, rect: rect
        )
    }

    func testDrawCoverageEmptyReads() {
        let frame = makeFrame()
        let width = 200
        let height = 60
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawCoverage(reads: [], frame: frame, context: context, figureTheme: .light, rect: rect)
        // Should not crash with empty reads
    }

    func testDrawPackedWithOverflow() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        // Create enough overlapping reads to exceed maxRows=3
        var reads: [AlignedRead] = []
        for i in 0..<5 {
            reads.append(makeRead(name: "r\(i)", position: 100, cigarLength: 150))
        }

        let (packed, overflow) = ReadTrackRenderer.packReads(reads, frame: frame, maxRows: 3)
        XCTAssertEqual(overflow, 2)

        let width = 500
        let height = 200
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawPackedReads(
            packedReads: packed, overflow: overflow,
            frame: frame, context: context, figureTheme: .light, rect: rect
        )
        // Should draw the overflow indicator bar without crash
    }

    func testDrawCoverageZeroWidthRect() {
        let frame = makeFrame()
        let context = CGContext(
            data: nil, width: 1, height: 1,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Zero-width rect should return early without crash
        let rect = CGRect(x: 0, y: 0, width: 0, height: 60)
        ReadTrackRenderer.drawCoverage(reads: [makeRead()], frame: frame, context: context, figureTheme: .light, rect: rect)
    }

    // MARK: - Strand-Based Read Colors

    func testForwardAndReverseReadsDifferentColors() {
        // Just verify the color constants are distinct
        XCTAssertNotEqual(
            ViewerFigureTheme.light.color(.forwardRead).cgColor,
            ViewerFigureTheme.light.color(.reverseRead).cgColor
        )
        XCTAssertNotEqual(
            ViewerFigureTheme.light.color(.forwardCoverage).cgColor,
            ViewerFigureTheme.light.color(.reverseCoverage).cgColor
        )
    }

    // MARK: - Mixed Forward/Reverse Read Packing

    func testPackReadsMixedStrands() {
        // Forward and reverse reads at same position should pack into different rows
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let forwardRead = makeRead(name: "fwd", flag: 99, position: 100, cigarLength: 150)
        let reverseRead = makeRead(name: "rev", flag: 147, position: 100, cigarLength: 150)

        let (packed, overflow) = ReadTrackRenderer.packReads([forwardRead, reverseRead], frame: frame)
        XCTAssertEqual(packed.count, 2)
        XCTAssertEqual(overflow, 0)

        // They overlap, so should be on different rows
        let rows = Set(packed.map(\.row))
        XCTAssertEqual(rows.count, 2)
    }

    // MARK: - Display Settings

    func testDisplaySettingsDefaultValues() {
        let settings = ReadTrackRenderer.DisplaySettings()
        XCTAssertTrue(settings.showMismatches)
        XCTAssertTrue(settings.showSoftClips)
        XCTAssertTrue(settings.showIndels)
    }

    func testDisplaySettingsCustomValues() {
        let settings = ReadTrackRenderer.DisplaySettings(
            showMismatches: false, showSoftClips: true, showIndels: false
        )
        XCTAssertFalse(settings.showMismatches)
        XCTAssertTrue(settings.showSoftClips)
        XCTAssertFalse(settings.showIndels)
    }

    // MARK: - Mismatch Color Constants

    func testMismatchColorConstantsExist() {
        // Verify the color constants are present
        XCTAssertNotNil(ViewerFigureTheme.light.color(.softClip).cgColor)
    }

    // MARK: - Packed Mode Rendering with Reference Sequence

    func testDrawPackedReadsWithMismatchesDoesNotCrash() {
        // Scale: 2 bp/px (packed mode range)
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        // Reference is all As, read has mismatches at known positions
        let refSeq = String(repeating: "A", count: 1000)
        var readSeqChars = Array(repeating: Character("A"), count: 100)
        readSeqChars[10] = "T"  // mismatch at position 110
        readSeqChars[30] = "G"  // mismatch at position 130
        readSeqChars[50] = "C"  // mismatch at position 150
        let readSeq = String(readSeqChars)

        let read = AlignedRead(
            name: "mismatch_read", flag: 99, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: readSeq, qualities: Array(repeating: 30, count: 100)
        )

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        let width = 500, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let settings = ReadTrackRenderer.DisplaySettings(showMismatches: true, showSoftClips: true, showIndels: true)

        ReadTrackRenderer.drawPackedReads(
            packedReads: packed, overflow: overflow, frame: frame,
            referenceSequence: refSeq, referenceStart: 0, settings: settings,
            context: context, figureTheme: .light, rect: rect
        )
        // No crash = success
    }

    func testDrawPackedReadsWithMismatchesDisabledDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        let refSeq = String(repeating: "A", count: 1000)
        let read = makeRead(position: 100, cigarLength: 100)

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        let width = 500, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let settings = ReadTrackRenderer.DisplaySettings(showMismatches: false, showSoftClips: false, showIndels: false)

        ReadTrackRenderer.drawPackedReads(
            packedReads: packed, overflow: overflow, frame: frame,
            referenceSequence: refSeq, referenceStart: 0, settings: settings,
            context: context, figureTheme: .light, rect: rect
        )
    }

    func testDrawPackedReadsWithoutReferenceSequence() {
        // When no reference sequence is available, mismatches should be skipped silently
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        let read = makeRead(position: 100, cigarLength: 100)

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        let width = 500, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        // No referenceSequence → nil, should skip mismatch drawing gracefully
        ReadTrackRenderer.drawPackedReads(
            packedReads: packed, overflow: overflow, frame: frame,
            referenceSequence: nil, referenceStart: 0,
            settings: ReadTrackRenderer.DisplaySettings(showMismatches: true),
            context: context, figureTheme: .light, rect: rect
        )
    }

    // MARK: - Soft Clip Rendering

    func testDrawPackedReadsWithSoftClipsDoesNotCrash() {
        // Read with leading and trailing soft clips: 5S90M5S
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        let cigar = [
            CIGAROperation(op: .softClip, length: 5),
            CIGAROperation(op: .match, length: 90),
            CIGAROperation(op: .softClip, length: 5),
        ]
        let read = AlignedRead(
            name: "clipped", flag: 99, chromosome: "chr1", position: 100,
            mapq: 60, cigar: cigar,
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100)
        )

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        let width = 500, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawPackedReads(
            packedReads: packed, overflow: overflow, frame: frame,
            settings: ReadTrackRenderer.DisplaySettings(showSoftClips: true),
            context: context, figureTheme: .light, rect: rect
        )
    }

    func testDrawPackedReadsWithSoftClipsDisabled() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        let cigar = [
            CIGAROperation(op: .softClip, length: 5),
            CIGAROperation(op: .match, length: 90),
            CIGAROperation(op: .softClip, length: 5),
        ]
        let read = AlignedRead(
            name: "clipped", flag: 99, chromosome: "chr1", position: 100,
            mapq: 60, cigar: cigar,
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100)
        )

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        let width = 500, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawPackedReads(
            packedReads: packed, overflow: overflow, frame: frame,
            settings: ReadTrackRenderer.DisplaySettings(showSoftClips: false),
            context: context, figureTheme: .light, rect: rect
        )
    }

    // MARK: - Base Mode with Display Settings

    func testDrawBaseReadsWithSettingsDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 200, pixelWidth: 1000)
        let read = makeRead(
            position: 50, cigarLength: 50,
            sequence: String(repeating: "ACGT", count: 12) + "AC" // 50 bases
        )
        let refSeq = String(repeating: "A", count: 200)

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        let width = 1000, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let settings = ReadTrackRenderer.DisplaySettings(showMismatches: true, showSoftClips: true, showIndels: true)

        ReadTrackRenderer.drawBaseReads(
            packedReads: packed, overflow: overflow, frame: frame,
            referenceSequence: refSeq, referenceStart: 0, settings: settings,
            context: context, figureTheme: .light, rect: rect
        )
    }

    func testDrawBaseReadsWithAllDisabled() {
        let frame = makeFrame(start: 0, end: 200, pixelWidth: 1000)
        let cigar = [
            CIGAROperation(op: .softClip, length: 5),
            CIGAROperation(op: .match, length: 40),
            CIGAROperation(op: .insertion, length: 3),
            CIGAROperation(op: .match, length: 10),
            CIGAROperation(op: .deletion, length: 2),
            CIGAROperation(op: .match, length: 5),
            CIGAROperation(op: .softClip, length: 5),
        ]
        let read = AlignedRead(
            name: "complex", flag: 99, chromosome: "chr1", position: 50,
            mapq: 60, cigar: cigar,
            sequence: String(repeating: "A", count: 68), // 5+40+3+10+5+5 = 68
            qualities: Array(repeating: 30, count: 68)
        )
        let refSeq = String(repeating: "A", count: 200)

        let (packed, overflow) = ReadTrackRenderer.packReads([read], frame: frame)
        let width = 1000, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let settings = ReadTrackRenderer.DisplaySettings(showMismatches: false, showSoftClips: false, showIndels: false)

        ReadTrackRenderer.drawBaseReads(
            packedReads: packed, overflow: overflow, frame: frame,
            referenceSequence: refSeq, referenceStart: 0, settings: settings,
            context: context, figureTheme: .light, rect: rect
        )
    }

    // MARK: - Mismatch Detection Logic

    func testForEachAlignedBaseDetectsMismatches() {
        // Read sequence "ACGTA" at position 0 with reference "AAGAA"
        // Mismatches at positions 1 (C vs A), 2 (G vs G) — match, 3 (T vs A)
        let read = AlignedRead(
            name: "test", flag: 0, chromosome: "chr1", position: 0,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 5)],
            sequence: "ACGTA", qualities: []
        )
        let reference = "AAGAA"
        let refChars = Array(reference)

        var mismatches: [(Int, Character, Character)] = []
        read.forEachAlignedBase { readBase, refPos, _ in
            let readChar = Character(String(readBase).uppercased())
            if refPos < refChars.count {
                let refChar = refChars[refPos]
                if readChar != refChar {
                    mismatches.append((refPos, readChar, refChar))
                }
            }
        }

        XCTAssertEqual(mismatches.count, 2)
        XCTAssertEqual(mismatches[0].0, 1) // position 1: C vs A
        XCTAssertEqual(mismatches[0].1, "C")
        XCTAssertEqual(mismatches[1].0, 3) // position 3: T vs A
        XCTAssertEqual(mismatches[1].1, "T")
    }

    // MARK: - Packed-tier mismatch ticks without a reference sequence

    /// Classifier evidence BAMs are shown with no reference loaded. Differences
    /// must still be visible at every zoom level that draws individual reads,
    /// so the packed tier falls back to the aligner's MD tag.
    func testForEachPackedMismatchUsesMDTagWhenNoReferenceIsLoaded() {
        var seq = Array(repeating: Character("A"), count: 100)
        seq[10] = "T"
        seq[31] = "G"
        let read = AlignedRead(
            name: "md_read", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(seq), qualities: Array(repeating: 30, count: 100),
            mdTag: "10T20G68"
        )
        let md = ReadTrackRenderer.mismatchPositionsFromMDTag("10T20G68", readStart: 100)

        var reported: [(Int, UInt8)] = []
        ReadTrackRenderer.forEachPackedMismatch(
            read: read, refBytes: nil, referenceStart: 0,
            mdMismatchPositions: md, maskedPositions: []
        ) { pos, base in reported.append((pos, base)) }

        XCTAssertEqual(reported.map(\.0), [110, 131])
        XCTAssertEqual(reported.map { Character(UnicodeScalar($0.1)) }, ["T", "G"])
    }

    func testForEachPackedMismatchReportsExplicitCIGARMismatchWithoutReferenceOrMD() {
        var seq = Array(repeating: Character("A"), count: 100)
        seq[10] = "C"
        let read = AlignedRead(
            name: "x_read", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60,
            cigar: [
                CIGAROperation(op: .seqMatch, length: 10),
                CIGAROperation(op: .seqMismatch, length: 1),
                CIGAROperation(op: .seqMatch, length: 89),
            ],
            sequence: String(seq), qualities: Array(repeating: 30, count: 100)
        )
        var reported: [Int] = []
        ReadTrackRenderer.forEachPackedMismatch(
            read: read, refBytes: nil, referenceStart: 0,
            mdMismatchPositions: nil, maskedPositions: []
        ) { pos, _ in reported.append(pos) }
        XCTAssertEqual(reported, [110])
    }

    func testForEachPackedMismatchReportsNothingWithoutAnyEvidence() {
        let read = makeRead(position: 100, cigarLength: 50)
        var count = 0
        ReadTrackRenderer.forEachPackedMismatch(
            read: read, refBytes: nil, referenceStart: 0,
            mdMismatchPositions: nil, maskedPositions: []
        ) { _, _ in count += 1 }
        XCTAssertEqual(count, 0, "no reference, no MD tag, no X ops: nothing can be called a mismatch")
    }

    func testForEachPackedMismatchPrefersReferenceBytesAndSkipsMaskedPositions() {
        var seq = Array(repeating: Character("A"), count: 20)
        seq[2] = "T"
        seq[5] = "T"
        let read = AlignedRead(
            name: "ref_read", flag: 0, chromosome: "chr1", position: 0,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 20)],
            sequence: String(seq), qualities: Array(repeating: 30, count: 20)
        )
        let refBytes = Array(String(repeating: "A", count: 20).utf8)
        var reported: [Int] = []
        ReadTrackRenderer.forEachPackedMismatch(
            read: read, refBytes: refBytes, referenceStart: 0,
            mdMismatchPositions: nil, maskedPositions: [5]
        ) { pos, _ in reported.append(pos) }
        XCTAssertEqual(reported, [2])
    }

    func testMismatchPositionsFromMDTagParsesSubstitutionsAndDeletions() {
        // MD: 5A3^CC2T
        // start + 5 => mismatch at +5
        // +3 matches then deletion ^CC consumes two reference bases
        // +2 matches => mismatch at +13
        let positions = ReadTrackRenderer.mismatchPositionsFromMDTag("5A3^CC2T", readStart: 100)
        XCTAssertEqual(positions, Set([105, 113]))
    }

    func testMismatchPositionsFromMDTagHandlesLeadingZeroMismatch() {
        // MD: 0T means mismatch at the alignment start.
        let positions = ReadTrackRenderer.mismatchPositionsFromMDTag("0T9", readStart: 42)
        XCTAssertEqual(positions, Set([42]))
    }

    func testForEachAlignedBaseSkipsDeletions() {
        // 3M2D3M — deletions don't yield read bases
        let read = AlignedRead(
            name: "test", flag: 0, chromosome: "chr1", position: 0,
            mapq: 60, cigar: [
                CIGAROperation(op: .match, length: 3),
                CIGAROperation(op: .deletion, length: 2),
                CIGAROperation(op: .match, length: 3),
            ],
            sequence: "AAATTT", qualities: []
        )

        var alignedPositions: [Int] = []
        read.forEachAlignedBase { _, refPos, _ in
            alignedPositions.append(refPos)
        }

        // Should yield: 0,1,2 (3M), skip 3,4 (2D), then 5,6,7 (3M)
        XCTAssertEqual(alignedPositions, [0, 1, 2, 5, 6, 7])
    }

    func testSoftClipPositionsInForEachAlignedBase() {
        // 3S5M2S — soft clips don't consume reference
        let read = AlignedRead(
            name: "test", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [
                CIGAROperation(op: .softClip, length: 3),
                CIGAROperation(op: .match, length: 5),
                CIGAROperation(op: .softClip, length: 2),
            ],
            sequence: "AAACCCCCGG", qualities: []
        )

        var matchPositions: [Int] = []
        read.forEachAlignedBase { _, refPos, op in
            if op == .match {
                matchPositions.append(refPos)
            }
        }

        // Match bases should be at 100-104
        XCTAssertEqual(matchPositions, [100, 101, 102, 103, 104])
    }

    // MARK: - Downsample Tests

    func testDownsampleBelowThresholdReturnsAll() {
        let reads = (0..<100).map { i in makeRead(name: "r\(i)", position: i * 100) }
        let (result, totalCount) = ReadTrackRenderer.downsample(reads, maxReads: 200)
        XCTAssertEqual(result.count, 100, "Below threshold: all reads returned")
        XCTAssertEqual(totalCount, 100)
    }

    func testDownsampleReducesCount() {
        let reads = (0..<1000).map { i in makeRead(name: "r\(i)", position: i * 10) }
        let maxReads = 100
        let (result, totalCount) = ReadTrackRenderer.downsample(reads, maxReads: maxReads)
        XCTAssertEqual(result.count, maxReads, "Should downsample to exactly maxReads")
        XCTAssertEqual(totalCount, 1000)
    }

    func testDownsamplePreservesStrandBalance() {
        // Create 500 forward + 500 reverse reads
        var reads: [AlignedRead] = []
        for i in 0..<500 {
            reads.append(makeRead(name: "fwd\(i)", flag: 99, position: i * 10)) // forward
        }
        for i in 0..<500 {
            reads.append(makeRead(name: "rev\(i)", flag: 147, position: i * 10)) // reverse
        }
        reads.shuffle()

        let (result, totalCount) = ReadTrackRenderer.downsample(reads, maxReads: 200)
        XCTAssertEqual(totalCount, 1000)
        XCTAssertEqual(result.count, 200)

        // Check strand balance (should be roughly 50/50 since input is 50/50)
        let forwardCount = result.filter { !$0.isReverse }.count
        let reverseCount = result.filter { $0.isReverse }.count
        XCTAssertTrue(forwardCount > 60, "Forward reads should be well represented: got \(forwardCount)")
        XCTAssertTrue(reverseCount > 60, "Reverse reads should be well represented: got \(reverseCount)")
    }

    func testDownsampleResultIsSortedByPosition() {
        let reads = (0..<500).map { i in makeRead(name: "r\(i)", position: Int.random(in: 0..<10000)) }
        let (result, _) = ReadTrackRenderer.downsample(reads, maxReads: 100)

        for i in 1..<result.count {
            XCTAssertGreaterThanOrEqual(
                result[i].position, result[i - 1].position,
                "Result should be sorted by position"
            )
        }
    }

    func testDownsampleEdgeCaseExactThreshold() {
        let reads = (0..<100).map { i in makeRead(name: "r\(i)", position: i * 10) }
        let (result, totalCount) = ReadTrackRenderer.downsample(reads, maxReads: 100)
        XCTAssertEqual(result.count, 100, "Exactly at threshold: all reads returned")
        XCTAssertEqual(totalCount, 100)
    }

    func testDownsampleEmptyInput() {
        let (result, totalCount) = ReadTrackRenderer.downsample([], maxReads: 100)
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(totalCount, 0)
    }

    // MARK: - Read Colors Tests

    func testReadColorsStrandMode() {
        let forward = makeRead(flag: 99) // forward
        let reverse = makeRead(flag: 147) // reverse

        let (fwdFill, _) = ReadTrackRenderer.readColors(for: forward, colorMode: .strand, alpha: 1.0, figureTheme: .light)
        let (revFill, _) = ReadTrackRenderer.readColors(for: reverse, colorMode: .strand, alpha: 1.0, figureTheme: .light)

        // Forward and reverse should produce different colors
        XCTAssertNotEqual(fwdFill, revFill, "Forward and reverse should have different fill colors")
    }

    func testReadColorsInsertSizeMode() {
        // Normal insert size
        let normal = AlignedRead(
            name: "r1", flag: 0x63, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100),
            mateChromosome: "chr1", matePosition: 300, insertSize: 400
        )
        let (normalFill, _) = ReadTrackRenderer.readColors(for: normal, colorMode: .insertSize, alpha: 1.0, figureTheme: .light)

        // Too large insert size
        let tooLarge = AlignedRead(
            name: "r2", flag: 0x63, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100),
            mateChromosome: "chr1", matePosition: 5000, insertSize: 5000
        )
        let (largeFill, _) = ReadTrackRenderer.readColors(for: tooLarge, colorMode: .insertSize, alpha: 1.0, figureTheme: .light)

        XCTAssertNotEqual(normalFill, largeFill, "Normal and too-large should have different colors")
    }

    func testReadColorsInsertSizeNotApplicable() {
        // Unpaired read in insertSize mode should fall back to strand colors
        let unpaired = makeRead(flag: 0) // not paired
        let (fill, _) = ReadTrackRenderer.readColors(for: unpaired, colorMode: .insertSize, alpha: 1.0, figureTheme: .light)
        let (strandFill, _) = ReadTrackRenderer.readColors(for: unpaired, colorMode: .strand, alpha: 1.0, figureTheme: .light)

        // Should match strand coloring since insertSize is notApplicable
        XCTAssertEqual(fill, strandFill, "NotApplicable insertSize should fall back to strand colors")
    }

    func testReadColorsMappingQualityMode() {
        let highQ = makeRead(mapq: 60)
        let lowQ = makeRead(mapq: 5)
        let unavailable = makeRead(mapq: 255)

        let (highFill, _) = ReadTrackRenderer.readColors(for: highQ, colorMode: .mappingQuality, alpha: 1.0, figureTheme: .light)
        let (lowFill, _) = ReadTrackRenderer.readColors(for: lowQ, colorMode: .mappingQuality, alpha: 1.0, figureTheme: .light)
        let (unavailFill, _) = ReadTrackRenderer.readColors(for: unavailable, colorMode: .mappingQuality, alpha: 1.0, figureTheme: .light)

        XCTAssertNotEqual(highFill, lowFill, "High and low MAPQ should have different colors")
        XCTAssertNotEqual(highFill, unavailFill, "MAPQ=255 should be distinct from high quality")
        XCTAssertNotEqual(lowFill, unavailFill, "MAPQ=255 should be distinct from low quality")
    }

    func testReadColorsReadGroupMode() {
        let read = AlignedRead(
            name: "r1", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100),
            readGroup: "RG1"
        )

        let colorMap = ["RG1": NSColor.red.cgColor, "RG2": NSColor.blue.cgColor]
        let (fill, _) = ReadTrackRenderer.readColors(for: read, colorMode: .readGroup, alpha: 1.0, figureTheme: .light, readGroupColorMap: colorMap)

        // Should use the mapped color, not default strand colors
        let (strandFill, _) = ReadTrackRenderer.readColors(for: read, colorMode: .strand, alpha: 1.0, figureTheme: .light)
        XCTAssertNotEqual(fill, strandFill, "Read group color should differ from strand color")
    }

    func testReadColorsReadGroupFallback() {
        // Read with no read group should fall back to strand colors
        let read = makeRead(flag: 99)
        let (fill, _) = ReadTrackRenderer.readColors(for: read, colorMode: .readGroup, alpha: 1.0, figureTheme: .light, readGroupColorMap: [:])
        let (strandFill, _) = ReadTrackRenderer.readColors(for: read, colorMode: .strand, alpha: 1.0, figureTheme: .light)
        XCTAssertEqual(fill, strandFill, "Missing read group should fall back to strand colors")
    }

    func testReadColorsFirstOfPairMode() {
        let first = makeRead(flag: 0x43) // paired + first in pair
        let second = makeRead(flag: 0x83) // paired + second in pair

        let (firstFill, _) = ReadTrackRenderer.readColors(for: first, colorMode: .firstOfPair, alpha: 1.0, figureTheme: .light)
        let (secondFill, _) = ReadTrackRenderer.readColors(for: second, colorMode: .firstOfPair, alpha: 1.0, figureTheme: .light)

        XCTAssertNotEqual(firstFill, secondFill, "First and second in pair should have different colors")
    }

    func testReadColorsFirstOfPairUnpaired() {
        // Unpaired read in firstOfPair mode should fall back to strand colors
        let unpaired = makeRead(flag: 0)
        let (fill, _) = ReadTrackRenderer.readColors(for: unpaired, colorMode: .firstOfPair, alpha: 1.0, figureTheme: .light)
        let (strandFill, _) = ReadTrackRenderer.readColors(for: unpaired, colorMode: .strand, alpha: 1.0, figureTheme: .light)
        XCTAssertEqual(fill, strandFill, "Unpaired read should fall back to strand colors")
    }

    func testReadColorsBaseQualityMode() {
        let highQ = AlignedRead(
            name: "r1", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 10)],
            sequence: String(repeating: "A", count: 10),
            qualities: Array(repeating: UInt8(40), count: 10)
        )
        let lowQ = AlignedRead(
            name: "r2", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 10)],
            sequence: String(repeating: "A", count: 10),
            qualities: Array(repeating: UInt8(5), count: 10)
        )

        let (highFill, _) = ReadTrackRenderer.readColors(for: highQ, colorMode: .baseQuality, alpha: 1.0, figureTheme: .light)
        let (lowFill, _) = ReadTrackRenderer.readColors(for: lowQ, colorMode: .baseQuality, alpha: 1.0, figureTheme: .light)

        XCTAssertNotEqual(highFill, lowFill, "High and low base quality should have different colors")
    }

    func testReadColorsBaseQualityEmptyQualities() {
        let noQ = AlignedRead(
            name: "r1", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 10)],
            sequence: String(repeating: "A", count: 10),
            qualities: []
        )

        // Should not crash with empty qualities
        let (fill, stroke) = ReadTrackRenderer.readColors(for: noQ, colorMode: .baseQuality, alpha: 1.0, figureTheme: .light)
        XCTAssertNotNil(fill)
        XCTAssertNotNil(stroke)
    }

    func testReadColorsAlphaApplied() {
        let read = makeRead(flag: 99)
        let (fill1, _) = ReadTrackRenderer.readColors(for: read, colorMode: .strand, alpha: 1.0, figureTheme: .light)
        let (fill05, _) = ReadTrackRenderer.readColors(for: read, colorMode: .strand, alpha: 0.5, figureTheme: .light)

        // Alpha=0.5 fill should differ from alpha=1.0 fill
        XCTAssertNotEqual(fill1, fill05, "Different alpha values should produce different colors")
    }

    // MARK: - Build Read Group Color Map

    func testBuildReadGroupColorMap() {
        let reads = [
            AlignedRead(
                name: "r1", flag: 0, chromosome: "chr1", position: 100,
                mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
                sequence: String(repeating: "A", count: 50), qualities: [],
                readGroup: "RG1"
            ),
            AlignedRead(
                name: "r2", flag: 0, chromosome: "chr1", position: 200,
                mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
                sequence: String(repeating: "A", count: 50), qualities: [],
                readGroup: "RG2"
            ),
            AlignedRead(
                name: "r3", flag: 0, chromosome: "chr1", position: 300,
                mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
                sequence: String(repeating: "A", count: 50), qualities: [],
                readGroup: "RG1" // duplicate
            ),
        ]

        let map = ReadTrackRenderer.buildReadGroupColorMap(from: reads)
        XCTAssertEqual(map.count, 2, "Should have 2 unique read groups")
        XCTAssertNotNil(map["RG1"])
        XCTAssertNotNil(map["RG2"])
        XCTAssertNotEqual(map["RG1"], map["RG2"], "Different read groups should get different colors")
    }

    func testBuildReadGroupColorMapEmpty() {
        let map = ReadTrackRenderer.buildReadGroupColorMap(from: [])
        XCTAssertTrue(map.isEmpty)
    }

    func testBuildReadGroupColorMapNoGroups() {
        let reads = [makeRead(name: "r1"), makeRead(name: "r2")]
        let map = ReadTrackRenderer.buildReadGroupColorMap(from: reads)
        XCTAssertTrue(map.isEmpty, "Reads without read groups should produce empty map")
    }

    // MARK: - Pack Reads Sort Modes

    func testPackReadsSortByReadName() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let readC = makeRead(name: "charlie", position: 100, cigarLength: 50)
        let readA = makeRead(name: "alpha", position: 300, cigarLength: 50)
        let readB = makeRead(name: "bravo", position: 200, cigarLength: 50)

        let (packed, _) = ReadTrackRenderer.packReads([readC, readA, readB], frame: frame, sortMode: .readName)
        XCTAssertEqual(packed[0].read.name, "alpha")
        XCTAssertEqual(packed[1].read.name, "bravo")
        XCTAssertEqual(packed[2].read.name, "charlie")
    }

    func testPackReadsSortByStrand() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let reverse = makeRead(name: "rev", flag: 0x10, position: 100, cigarLength: 50) // reverse strand
        let forward = makeRead(name: "fwd", flag: 0, position: 300, cigarLength: 50) // forward strand

        let (packed, _) = ReadTrackRenderer.packReads([reverse, forward], frame: frame, sortMode: .strand)
        // Forward first, then reverse
        XCTAssertFalse(packed[0].read.isReverse, "Forward reads should come first in strand sort")
        XCTAssertTrue(packed[1].read.isReverse, "Reverse reads should come after forward reads")
    }

    func testPackReadsSortByMappingQuality() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let lowQ = makeRead(name: "lowq", position: 100, mapq: 10, cigarLength: 50)
        let highQ = makeRead(name: "highq", position: 300, mapq: 60, cigarLength: 50)
        let midQ = makeRead(name: "midq", position: 500, mapq: 30, cigarLength: 50)

        let (packed, _) = ReadTrackRenderer.packReads([lowQ, highQ, midQ], frame: frame, sortMode: .mappingQuality)
        // Highest MAPQ first
        XCTAssertEqual(packed[0].read.mapq, 60)
        XCTAssertEqual(packed[1].read.mapq, 30)
        XCTAssertEqual(packed[2].read.mapq, 10)
    }

    func testPackReadsSortByInsertSize() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let large = AlignedRead(
            name: "large", flag: 0x63, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50),
            qualities: Array(repeating: 30, count: 50),
            insertSize: 5000
        )
        let small = AlignedRead(
            name: "small", flag: 0x63, chromosome: "chr1", position: 300,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50),
            qualities: Array(repeating: 30, count: 50),
            insertSize: 200
        )
        let negative = AlignedRead(
            name: "neg", flag: 0x63, chromosome: "chr1", position: 500,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50),
            qualities: Array(repeating: 30, count: 50),
            insertSize: -300
        )

        let (packed, _) = ReadTrackRenderer.packReads([large, small, negative], frame: frame, sortMode: .insertSize)
        // Sort by abs(insertSize), smallest first
        XCTAssertEqual(packed[0].read.name, "small")  // |200|
        XCTAssertEqual(packed[1].read.name, "neg")     // |-300| = 300
        XCTAssertEqual(packed[2].read.name, "large")   // |5000|
    }

    func testPackReadsSortByBaseAtPosition() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        // Create reads with different bases at position 105
        let readWithT = AlignedRead(
            name: "withT", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: "AAAAATAAAA" + String(repeating: "A", count: 40), // T at offset 5 → refPos 105
            qualities: Array(repeating: 30, count: 50)
        )
        let readWithA = AlignedRead(
            name: "withA", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50), // A at position 105
            qualities: Array(repeating: 30, count: 50)
        )

        let (packed, _) = ReadTrackRenderer.packReads(
            [readWithT, readWithA], frame: frame,
            sortMode: .baseAtPosition, sortPosition: 105
        )
        XCTAssertEqual(packed.count, 2)
        // Equal allele counts fall back to base identity ordering.
        XCTAssertEqual(packed[0].read.name, "withA")
        XCTAssertEqual(packed[1].read.name, "withT")
    }

    func testPackReadsSortByBaseAtPositionPrioritizesMinorAllele() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let major1 = AlignedRead(
            name: "major1", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50),
            qualities: Array(repeating: 30, count: 50)
        )
        let major2 = AlignedRead(
            name: "major2", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50),
            qualities: Array(repeating: 30, count: 50)
        )
        let minor = AlignedRead(
            name: "minorT", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: "AAAAATAAAA" + String(repeating: "A", count: 40), // T at refPos 105
            qualities: Array(repeating: 30, count: 50)
        )

        let (packed, _) = ReadTrackRenderer.packReads(
            [major1, major2, minor],
            frame: frame,
            sortMode: .baseAtPosition,
            sortPosition: 105
        )

        XCTAssertEqual(packed.count, 3)
        XCTAssertEqual(packed[0].read.name, "minorT")
    }

    func testPackReadsSortByBaseAtPositionNoPosition() {
        // Without sortPosition, baseAtPosition falls back to position sort
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 1000)
        let read1 = makeRead(name: "r_later", position: 500, cigarLength: 50)
        let read2 = makeRead(name: "r_earlier", position: 100, cigarLength: 50)

        let (packed, _) = ReadTrackRenderer.packReads([read1, read2], frame: frame, sortMode: .baseAtPosition)
        XCTAssertEqual(packed[0].read.name, "r_earlier", "Should fall back to position sort")
        XCTAssertEqual(packed[1].read.name, "r_later")
    }

    // MARK: - Coverage with Introns (N operations)

    func testDrawCoverageWithIntronsDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 10000, pixelWidth: 200)
        // RNA-seq read: 50M10000N50M (50 match, 10kb intron, 50 match)
        let cigar = [
            CIGAROperation(op: .match, length: 50),
            CIGAROperation(op: .skip, length: 10000),
            CIGAROperation(op: .match, length: 50),
        ]
        let reads = [
            AlignedRead(
                name: "rna_read", flag: 0, chromosome: "chr1", position: 100,
                mapq: 60, cigar: cigar,
                sequence: String(repeating: "A", count: 100),
                qualities: Array(repeating: 30, count: 100)
            )
        ]

        let width = 200, height = 60
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawCoverage(reads: reads, frame: frame, context: context, figureTheme: .light, rect: rect)
        // The intron region should not contribute to coverage (N operations are skipped)
    }

    // MARK: - Split Read Indicator Smoke Test

    func testDrawSplitReadIndicatorsDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 10000, pixelWidth: 1000)
        let read = AlignedRead(
            name: "split", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100),
            supplementaryAlignments: "chr1,5000,+,50M50S,40,2;"
        )

        let width = 1000, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        ReadTrackRenderer.drawSplitReadIndicators(
            read: read, frame: frame, context: context, figureTheme: .light,
            y: 10, readHeight: 14, currentChromosome: "chr1"
        )
    }

    func testDrawSplitReadIndicatorsSkipsDifferentChromosome() {
        let frame = makeFrame(start: 0, end: 10000, pixelWidth: 1000)
        let read = AlignedRead(
            name: "split", flag: 0, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100),
            supplementaryAlignments: "chr2,5000,+,50M50S,40,2;" // different chrom
        )

        let width = 1000, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Should not crash; supplementary on chr2 should be skipped for chr1 view
        ReadTrackRenderer.drawSplitReadIndicators(
            read: read, frame: frame, context: context, figureTheme: .light,
            y: 10, readHeight: 14, currentChromosome: "chr1"
        )
    }

    // MARK: - Mate Pair Links Smoke Test

    func testDrawMatePairLinksDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 1000, pixelWidth: 500)
        let read1 = AlignedRead(
            name: "mate", flag: 0x63, chromosome: "chr1", position: 100,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100),
            mateChromosome: "chr1", matePosition: 400
        )
        let read2 = AlignedRead(
            name: "mate", flag: 0xA3, chromosome: "chr1", position: 400,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 100)],
            sequence: String(repeating: "A", count: 100),
            qualities: Array(repeating: 30, count: 100),
            mateChromosome: "chr1", matePosition: 100
        )

        let packed: [(row: Int, read: AlignedRead)] = [(0, read1), (0, read2)]
        let width = 500, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        let rect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        ReadTrackRenderer.drawMatePairLinks(
            packedReads: packed, frame: frame, context: context, figureTheme: .light,
            rect: rect, readHeight: 6
        )
    }

    // MARK: - Base Quality Overlay Smoke Test

    func testDrawBaseQualityOverlayDoesNotCrash() {
        let frame = makeFrame(start: 0, end: 200, pixelWidth: 1000)
        var qualities = Array(repeating: UInt8(30), count: 50)
        qualities[10] = 5  // low quality base
        qualities[20] = 10 // low quality base

        let read = AlignedRead(
            name: "bq_read", flag: 0, chromosome: "chr1", position: 50,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50),
            qualities: qualities
        )

        let width = 1000, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        ReadTrackRenderer.drawBaseQualityOverlay(
            read: read, frame: frame, context: context,
            y: 10, readHeight: 14
        )
    }

    func testDrawBaseQualityOverlayEmptyQualities() {
        let frame = makeFrame(start: 0, end: 200, pixelWidth: 1000)
        let read = AlignedRead(
            name: "noq", flag: 0, chromosome: "chr1", position: 50,
            mapq: 60, cigar: [CIGAROperation(op: .match, length: 50)],
            sequence: String(repeating: "A", count: 50),
            qualities: []
        )

        let width = 1000, height = 100
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!

        // Should return early without crash
        ReadTrackRenderer.drawBaseQualityOverlay(
            read: read, frame: frame, context: context,
            y: 10, readHeight: 14
        )
    }

    // MARK: - Viewport Filtering for Deep Coverage

    /// Verifies that filtering reads to the viewport before packing
    /// ensures visible reads are packed even with deep off-screen coverage.
    ///
    /// Regression test: without filtering, reads far from the visible window
    /// consume all 75 row slots, leaving no rows for visible reads.
    func testPackReadsWithViewportFilteringPreservesVisibleReads() {
        // Simulate deep coverage: 200 reads at position 1000 (far from viewport)
        // plus 20 reads at position 5000 (in the viewport)
        var reads: [AlignedRead] = []

        // Off-screen reads (positions 1000-1050, deep coverage)
        for i in 0..<200 {
            reads.append(makeRead(name: "offscreen_\(i)", position: 1000 + (i % 50), cigarLength: 150))
        }

        // On-screen reads (positions 5000-5050, moderate coverage)
        for i in 0..<20 {
            reads.append(makeRead(name: "visible_\(i)", position: 5000 + (i % 10), cigarLength: 150))
        }

        // Frame zoomed into the on-screen region (base zoom level)
        let frame = makeFrame(start: 4900, end: 5200, pixelWidth: 1000)
        // scale = (5200-4900)/1000 = 0.3 bp/px → base tier

        // Without viewport filtering: pack all 220 reads
        let (allPacked, _) = ReadTrackRenderer.packReads(reads, frame: frame, maxRows: 75)

        // With viewport filtering: only pack reads near viewport
        let viewportStart = 4900 - 300  // 1 viewport width padding
        let viewportEnd = 5200 + 300
        let viewportReads = reads.filter { $0.alignmentEnd > viewportStart && $0.position < viewportEnd }
        let (filteredPacked, filteredOverflow) = ReadTrackRenderer.packReads(viewportReads, frame: frame, maxRows: 75)

        // Viewport filtering should include the 20 visible reads
        XCTAssertEqual(viewportReads.count, 20, "Only on-screen reads should pass viewport filter")

        // Filtered packing should pack all 20 visible reads (they easily fit in 75 rows)
        XCTAssertEqual(filteredPacked.count, 20, "All viewport reads should be packed")
        XCTAssertEqual(filteredOverflow, 0, "No overflow expected for 20 reads in 75 rows")

        // Verify visible reads have valid pixel positions
        for (_, read) in filteredPacked {
            let startPx = frame.screenPosition(for: Double(read.position))
            let endPx = frame.screenPosition(for: Double(read.alignmentEnd))
            // Reads near viewport should have reasonable pixel positions
            XCTAssertGreaterThan(endPx, -1000, "Read should be near visible area")
            XCTAssertLessThan(startPx, 2000, "Read should be near visible area")
        }

        // The unfiltered pack may have fewer visible reads packed due to row exhaustion
        let unfileredVisibleCount = allPacked.filter { $0.read.position >= 4900 && $0.read.position < 5200 }.count
        let filteredVisibleCount = filteredPacked.filter { $0.read.position >= 4900 && $0.read.position < 5200 }.count
        XCTAssertGreaterThanOrEqual(filteredVisibleCount, unfileredVisibleCount,
            "Viewport filtering should pack at least as many visible reads as unfiltered")
    }

    func testPackReadsPrioritizedRegionPreservesVisibleReads() {
        var reads: [AlignedRead] = []
        for i in 0..<120 {
            // Dense off-screen pileup to the left.
            reads.append(makeRead(name: "left_\(i)", position: 1000 + (i % 5), cigarLength: 180))
        }
        for i in 0..<12 {
            // Reads overlapping the viewport.
            reads.append(makeRead(name: "visible_\(i)", position: 5000 + (i % 3), cigarLength: 180))
        }

        let frame = makeFrame(start: 4950, end: 5100, pixelWidth: 900)
        let visible = 4950..<5100

        let (unprioritized, _) = ReadTrackRenderer.packReads(reads, frame: frame, maxRows: 20)
        let (prioritized, _) = ReadTrackRenderer.packReads(
            reads,
            frame: frame,
            maxRows: 20,
            prioritizedRegion: visible
        )

        let unprioritizedVisible = unprioritized.filter {
            $0.read.alignmentEnd > visible.lowerBound && $0.read.position < visible.upperBound
        }.count
        let prioritizedVisible = prioritized.filter {
            $0.read.alignmentEnd > visible.lowerBound && $0.read.position < visible.upperBound
        }.count

        XCTAssertGreaterThan(prioritizedVisible, 0, "Prioritized packing should include visible reads")
        XCTAssertGreaterThanOrEqual(
            prioritizedVisible,
            unprioritizedVisible,
            "Prioritized packing should not regress visible read inclusion"
        )
    }

    func testComputeHighGapMaskedPositionsMasksDeletionDominatedSite() {
        var packed: [(row: Int, read: AlignedRead)] = []

        // Nine reads have a deletion at reference position 105.
        for row in 0..<9 {
            let read = AlignedRead(
                name: "del_\(row)",
                flag: 99,
                chromosome: "chr1",
                position: 100,
                mapq: 60,
                cigar: [
                    CIGAROperation(op: .match, length: 5),
                    CIGAROperation(op: .deletion, length: 1),
                    CIGAROperation(op: .match, length: 4),
                ],
                sequence: String(repeating: "A", count: 9),
                qualities: Array(repeating: 30, count: 9)
            )
            packed.append((row, read))
        }

        // One read aligns through the site with no deletion.
        let fullRead = AlignedRead(
            name: "full",
            flag: 99,
            chromosome: "chr1",
            position: 100,
            mapq: 60,
            cigar: [CIGAROperation(op: .match, length: 10)],
            sequence: String(repeating: "A", count: 10),
            qualities: Array(repeating: 30, count: 10)
        )
        packed.append((9, fullRead))

        let masked = ReadTrackRenderer.computeHighGapMaskedPositions(
            packedReads: packed,
            visibleRegion: 100..<110,
            minDepth: 5,
            gapThreshold: 0.8
        )

        XCTAssertTrue(masked.contains(105), "Deletion-dominated position should be masked")
    }

    func testComputeHighGapMaskedPositionsRespectsMinDepth() {
        // One deletion-only read is not enough to pass minDepth.
        let read = AlignedRead(
            name: "shallow",
            flag: 99,
            chromosome: "chr1",
            position: 100,
            mapq: 60,
            cigar: [
                CIGAROperation(op: .match, length: 2),
                CIGAROperation(op: .deletion, length: 1),
                CIGAROperation(op: .match, length: 2),
            ],
            sequence: "AAAA",
            qualities: [30, 30, 30, 30]
        )
        let masked = ReadTrackRenderer.computeHighGapMaskedPositions(
            packedReads: [(0, read)],
            visibleRegion: 100..<105,
            minDepth: 3,
            gapThreshold: 0.5
        )

        XCTAssertTrue(masked.isEmpty, "Sites below minDepth should not be masked")
    }

    // MARK: - Item 4: Three-Valued Base Render Classifier

    /// Helper: uppercased ASCII byte for a Character.
    private func byte(_ c: Character) -> UInt8 {
        Array(String(c).utf8)[0] & 0xDF
    }

    func testEqualsSignInSEQClassifiesAsMatch() {
        // readByte == '=' (0x3D) is SAM-legal shorthand for "matches the reference base".
        //
        // This MUST go through `resolveBaseRender` — the exact function the production draw
        // loop (`drawReadBases`) calls with the RAW, un-masked SEQ byte — not `classifyBase`
        // directly. The draw loop masks with `& 0xDF` for every other byte, and '=' (0x3D) & 0xDF
        // == 0x1D, which would silently bypass classifyBase's '=' guard if we masked first.
        // Feeding raw 0x3D straight to classifyBase (as this test used to) exercises a byte the
        // production path never actually passes, producing a false green over a real bug.
        let refBytes: [UInt8] = Array("A".utf8)
        let resolved = ReadTrackRenderer.resolveBaseRender(
            rawReadByte: UInt8(ascii: "="),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(resolved.renderClass, .match)
        // Letter-mode rendering must show the reference base ('A'), never a literal '=' glyph
        // and never the masked garbage byte (0x1D) that '= & 0xDF' produces.
        XCTAssertEqual(resolved.upperByte, UInt8(ascii: "A"))
    }

    func testEqualsSignWithNoReferenceFallsBackToNeutralLetterByte() {
        // No reference loaded: still classifies as match (SAM '=' is authoritative), and the
        // letter-mode byte falls back to 'N' (renders as dot via the glyph-cache miss path)
        // rather than leaking the masked 0x1D byte anywhere.
        let resolved = ReadTrackRenderer.resolveBaseRender(
            rawReadByte: UInt8(ascii: "="),
            cigarOp: .match,
            refBytes: nil,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(resolved.renderClass, .match)
        XCTAssertEqual(resolved.upperByte, UInt8(ascii: "N"))
    }

    func testExplicitCigarEqAndXOverrideReferenceCompare() {
        // Explicit CIGAR op wins regardless of what refBytes would say.
        let refBytes: [UInt8] = Array("A".utf8)

        // seqMatch (=) forces match even though refBytes would disagree (byte differs).
        let forcedMatch = ReadTrackRenderer.classifyBase(
            readByte: byte("T"),
            cigarOp: .seqMatch,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(forcedMatch, .match)

        // seqMismatch (X) forces mismatch even though refBytes agree.
        let forcedMismatch = ReadTrackRenderer.classifyBase(
            readByte: byte("A"),
            cigarOp: .seqMismatch,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(forcedMismatch, .mismatch)
    }

    func testReadNNeverRendersAsDotEvenWhenMatching() {
        // Reference is also N (an exact byte match) — still must be neutral N, not a dot.
        let refBytes: [UInt8] = Array("N".utf8)
        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("N"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(result, .neutralN)
    }

    func testReadNNeverRendersAsDotWhenReferenceDiffers() {
        let refBytes: [UInt8] = Array("A".utf8)
        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("N"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(result, .neutralN)
    }

    func testResolveBaseRenderHandlesRawNAndLowercaseNThroughRealPath() {
        // Unlike '=', raw 'N' (0x4E) and 'n' (0x6E) both mask cleanly under & 0xDF to 0x4E, so
        // this path was never broken — but confirm resolveBaseRender (what production actually
        // calls) gets it right end-to-end for both cases, including the letter byte used to draw
        // the neutral N glyph.
        let refBytes: [UInt8] = Array("A".utf8)

        let upperN = ReadTrackRenderer.resolveBaseRender(
            rawReadByte: UInt8(ascii: "N"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(upperN.renderClass, .neutralN)
        XCTAssertEqual(upperN.upperByte, UInt8(ascii: "N"))

        let lowerN = ReadTrackRenderer.resolveBaseRender(
            rawReadByte: UInt8(ascii: "n"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(lowerN.renderClass, .neutralN)
        XCTAssertEqual(lowerN.upperByte, UInt8(ascii: "N"))
    }

    func testReferenceNIsNoCallNeutralNotMismatch() {
        // Read base is a concrete call (A) but reference is N (assembly gap) — no-call, not mismatch.
        let refBytes: [UInt8] = Array("N".utf8)
        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("A"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(result, .match, "Reference N is a no-call: should not render as a false mismatch")
    }

    func testNonACGTUReferenceByteIsNoCall() {
        // Reference byte is some non-ACGTU, non-IUPAC junk (e.g. '-' gap character) — no-call.
        let refBytes: [UInt8] = Array("-".utf8)
        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("A"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(result, .match, "Non-ACGTU reference byte should be treated as no-call, not a mismatch")
    }

    func testIUPACRefCodesDocumentedLimitation() {
        // IUPAC ambiguity codes ARE handled cheaply (byte-switch, no allocation): a read base
        // contained in the ref code's expansion classifies as MATCH. This is not a limitation —
        // named to make the behavior explicit and regression-guarded.
        // R = A or G
        let refBytes: [UInt8] = Array("R".utf8)
        let matchA = ReadTrackRenderer.classifyBase(
            readByte: byte("A"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(matchA, .match, "A is a valid expansion of IUPAC code R (A/G)")

        let matchG = ReadTrackRenderer.classifyBase(
            readByte: byte("G"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(matchG, .match, "G is a valid expansion of IUPAC code R (A/G)")

        let mismatchC = ReadTrackRenderer.classifyBase(
            readByte: byte("C"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 0,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(mismatchC, .mismatch, "C is not in the expansion of IUPAC code R (A/G)")
    }

    func testRefBytesWindowMissFallsBackToMDTag() {
        // referenceStart > 0 and refPos maps outside refBytes bounds -> fall back to MD tag.
        let refBytes: [UInt8] = Array("AAAA".utf8) // covers referenceStart..<referenceStart+4
        let mdMismatchPositions: Set<Int> = [500]

        // refPos=500 is outside the refBytes window (referenceStart=100, count=4 -> covers 100..<104)
        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("T"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 500,
            referenceStart: 100,
            mdMismatchPositions: mdMismatchPositions
        )
        XCTAssertEqual(result, .mismatch, "Position present in MD mismatch set should classify as mismatch")

        let matchResult = ReadTrackRenderer.classifyBase(
            readByte: byte("T"),
            cigarOp: .match,
            refBytes: refBytes,
            refPos: 501,
            referenceStart: 100,
            mdMismatchPositions: mdMismatchPositions
        )
        XCTAssertEqual(matchResult, .match, "Position absent from MD mismatch set should classify as match")
    }

    func testNoReferenceNoMDTagClassifiesAllAsMismatch() {
        // No refBytes and no MD tag: no reliable reference context, surface identity as mismatch letter.
        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("A"),
            cigarOp: .match,
            refBytes: nil,
            refPos: 100,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(result, .mismatch)
    }

    func testNoReferenceNoMDTagStillClassifiesReadNAsNeutral() {
        // Even under total reference blackout, an N base must stay neutral, never a dot/mismatch letter
        // conflated with real mismatches -- though visually it still renders as a letter either way.
        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("N"),
            cigarOp: .match,
            refBytes: nil,
            refPos: 100,
            referenceStart: 0,
            mdMismatchPositions: nil
        )
        XCTAssertEqual(result, .neutralN)
    }

    func testMDFallbackRespectsDeletionRuns() {
        // MD "5^AAA5" — deletion run consumes 3 ref bases without emitting mismatch positions from
        // the digit-run parser; positions after the deletion should not be misclassified as mismatch.
        let mdPositions = ReadTrackRenderer.mismatchPositionsFromMDTag("5^AAA5", readStart: 100)
        // No explicit mismatches recorded in this MD string.
        XCTAssertTrue(mdPositions.isEmpty)

        let result = ReadTrackRenderer.classifyBase(
            readByte: byte("A"),
            cigarOp: .match,
            refBytes: nil,
            refPos: 108, // past the deletion run, still a "match" per absent mdPositions
            referenceStart: 0,
            mdMismatchPositions: mdPositions
        )
        XCTAssertEqual(result, .match)
    }

    // MARK: - Item 4: Degradation Badge Condition

    func testNoReferenceNoMDBadgeConditionTrue() {
        XCTAssertTrue(ReadTrackRenderer.shouldShowNoReferenceBadge(hasReference: false, hasMDTags: false))
    }

    func testNoReferenceNoMDBadgeMessageShown() {
        XCTAssertTrue(ReadTrackRenderer.shouldShowNoReferenceBadge(hasReference: false, hasMDTags: false))
        XCTAssertEqual(
            ReadTrackRenderer.noReferenceBadgeMessage,
            "No reference: all bases shown as mismatches. For a TaxTriage result, run TaxTriage again."
        )
        XCTAssertTrue(
            ReadTrackRenderer.noReferenceBadgeTooltip.contains("reference"),
            "Tooltip should mention loading a reference bundle"
        )
        XCTAssertTrue(
            ReadTrackRenderer.noReferenceBadgeTooltip.lowercased().contains("calmd")
                || ReadTrackRenderer.noReferenceBadgeTooltip.lowercased().contains("md tag"),
            "Tooltip should mention re-running with samtools calmd / MD tags as actionable detail"
        )
    }

    /// TT-NO-REFERENCE-WORDS-NO-STEP. A TaxTriage result made before TAXTRIAGE-REF-FASTA lost the references its alignment
    /// needs, and neither of the two steps above brings them back, so the tooltip also says what to try for such a result.
    /// The badge is every alignment viewer's, so the step names TaxTriage results and leaves the other two standing.
    func testNoReferenceBadgeTooltipSaysToRunTaxTriageAgain() {
        XCTAssertTrue(
            ReadTrackRenderer.noReferenceBadgeTooltip.hasSuffix(
                " For a TaxTriage result, an earlier version of Lungfish may have deleted its references after the run. "
                    + "Run TaxTriage again on its samples in this version, which keeps them."
            ),
            ReadTrackRenderer.noReferenceBadgeTooltip
        )
    }

    func testBadgeAbsentWhenReferenceLoaded() {
        XCTAssertFalse(ReadTrackRenderer.shouldShowNoReferenceBadge(hasReference: true, hasMDTags: false))
    }

    func testBadgeAbsentWhenMDTagsPresent() {
        XCTAssertFalse(ReadTrackRenderer.shouldShowNoReferenceBadge(hasReference: false, hasMDTags: true))
    }

    func testBadgeAbsentWhenBothReferenceAndMDPresent() {
        XCTAssertFalse(ReadTrackRenderer.shouldShowNoReferenceBadge(hasReference: true, hasMDTags: true))
    }

    // MARK: - Overflow bar contrast in Dark Aqua

    /// The "+N reads not shown" overflow bar used to fill with a fixed near-white
    /// (`NSColor(white: 0.88, alpha: 0.9)`) and draw `secondaryLabelColor` text on it. In Dark
    /// Aqua `secondaryLabelColor` resolves to a light gray, so light text landed on a light bar.
    /// `quaternarySystemFill`/`labelColor` are dynamic and must keep readable contrast in both
    /// appearances.
    func testOverflowBarMeetsMinimumContrastInDarkAqua() throws {
        let appearance = try XCTUnwrap(NSAppearance(named: .darkAqua))
        var fillComponents: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) = (0, 0, 0, 0)
        var textComponents: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) = (0, 0, 0, 0)
        appearance.performAsCurrentDrawingAppearance {
            if let fill = NSColor.quaternarySystemFill.usingColorSpace(.sRGB) {
                fillComponents = (fill.redComponent, fill.greenComponent, fill.blueComponent, fill.alphaComponent)
            }
            if let text = NSColor.labelColor.usingColorSpace(.sRGB) {
                textComponents = (text.redComponent, text.greenComponent, text.blueComponent, text.alphaComponent)
            }
        }

        // quaternarySystemFill is translucent; composite it over the window background
        // (near-black in Dark Aqua) to get the effective on-screen fill color, the way it
        // would actually be seen behind the read track's dark background.
        let backdrop: CGFloat = 0.086 // approx NSColor.windowBackgroundColor luminance component in Dark Aqua
        func composite(_ component: CGFloat, alpha: CGFloat) -> CGFloat {
            component * alpha + backdrop * (1 - alpha)
        }
        let effectiveFill = (
            r: composite(fillComponents.r, alpha: fillComponents.a),
            g: composite(fillComponents.g, alpha: fillComponents.a),
            b: composite(fillComponents.b, alpha: fillComponents.a)
        )

        func relativeLuminance(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGFloat {
            func linearize(_ c: CGFloat) -> CGFloat {
                c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
        }

        let fillLuminance = relativeLuminance(effectiveFill.r, effectiveFill.g, effectiveFill.b)
        let textLuminance = relativeLuminance(textComponents.r, textComponents.g, textComponents.b)
        let lighter = max(fillLuminance, textLuminance)
        let darker = min(fillLuminance, textLuminance)
        let contrastRatio = (lighter + 0.05) / (darker + 0.05)

        XCTAssertGreaterThanOrEqual(
            contrastRatio, 4.5,
            "overflow bar text must meet WCAG AA contrast (4.5:1) against its fill in Dark Aqua; got \(contrastRatio)"
        )
    }
}
