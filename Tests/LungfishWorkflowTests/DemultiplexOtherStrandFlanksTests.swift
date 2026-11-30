// DemultiplexOtherStrandFlanksTests.swift - At Both Ends the other strand's lines mirror the two Distances
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W10-1, row DEMUX-REVERSE-UNEQUAL-FLANKS (ruling BIO-a L3). The 5' and 3' Distances describe the strand
// that reads i7 first. A molecule with 52 bases before i7 and 47 after i5 reads, on its other strand, 47 bases before i5
// and 52 after rc(i7). Both strands' lines took the same offsets, so at 5' 52 and 3' 47 the other-strand read fell past
// the 3' Distance and went to Unassigned (cutadapt 5.2). The other strand's lines now take the 3' Distance before i5 and
// the 5' Distance after rc(i7), on the observed route of a Custom Definition and on the linked writer of a built-in dual
// kit or a sample sheet.

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexOtherStrandFlanksTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-other-strand-flanks")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func adapterLines(_ config: DemultiplexConfig) async throws -> [(name: String, text: String)] {
        let work = root.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        // As written, so the test reads no read to choose the secondary form.
        let adapters = try await DemultiplexingPipeline().createAdapterConfiguration(
            for: config, workDirectory: work, readsSecondaryForm: false
        )
        var name = ""
        var lines: [(name: String, text: String)] = []
        for line in try String(contentsOf: adapters.adapterFASTA, encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix(">") { name = String(line.dropFirst()) } else { lines.append((name, String(line))) }
        }
        return lines
    }

    private func config(kit: BarcodeKitDefinition, fivePrime: Int, threePrime: Int) -> DemultiplexConfig {
        DemultiplexConfig(
            inputURL: root.appendingPathComponent("reads.fastq"),
            barcodeKit: kit,
            outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            barcodeLocation: .bothEnds,
            maxDistanceFrom5Prime: fivePrime,
            maxDistanceFrom3Prime: threePrime
        )
    }

    /// The offsets `(a, b)` of the lines `^N{a}front...backN{b}$` among `lines`.
    private func offsets(_ lines: [String], front: String, back: String) -> Set<[Int]> {
        func count(_ wildcard: Substring) -> Int? {
            if wildcard.isEmpty { return 0 }
            guard wildcard.hasPrefix("N{"), wildcard.hasSuffix("}") else { return nil }
            return Int(wildcard.dropFirst(2).dropLast())
        }
        var found: Set<[Int]> = []
        for line in lines where line.hasPrefix("^") && line.hasSuffix("$") {
            let body = line.dropFirst().dropLast()
            guard let start = body.range(of: front + "..." + back) else { continue }
            if let a = count(body[..<start.lowerBound]), let b = count(body[start.upperBound...]) { found.insert([a, b]) }
        }
        return found
    }

    private func grid(_ fivePrime: Int, _ threePrime: Int) -> Set<[Int]> {
        Set((0...fivePrime).flatMap { a in (0...threePrime).map { b in [a, b] } })
    }

    func testACustomDualDefinitionAt52And47PlacesTheOtherStrandOfA52And47Molecule() async throws {
        let (i7, i5) = ("CTATACGTATATCTAT", "CACTCACGTGTGATAT")
        let kit = BarcodeKitDefinition(
            id: "custom-pair", displayName: "custom pair", vendor: "custom", kitType: .custom,
            isDualIndexed: true, pairingMode: .fixedDual, barcodes: [BarcodeEntry(id: "P01", i7Sequence: i7, i5Sequence: i5)]
        )
        let lines = try await adapterLines(config(kit: kit, fivePrime: 52, threePrime: 47))
        let forward = lines.filter { $0.name == "P01__lge_forward" }.map(\.text)
        let other = lines.filter { $0.name == "P01__lge_reverse_complement" }.map(\.text)
        let (rcI5, rcI7) = (PlatformAdapters.reverseComplement(i5), PlatformAdapters.reverseComplement(i7))
        XCTAssertEqual(offsets(forward, front: i7, back: i5), grid(52, 47), "the strand as written: 52 before i7, 47 after i5")
        // The other strand of a 52/47 molecule reads 47 bases, i5, the insert, rc(i7) and 52 bases.
        XCTAssertTrue(other.contains("^N{47}\(rcI5)...\(rcI7)N{52}$"), "the other strand of a 52/47 molecule has a line")
        XCTAssertEqual(offsets(other, front: rcI5, back: rcI7), grid(47, 52), "the other strand: 47 before i5, 52 after rc(i7)")
        XCTAssertEqual(other.count, forward.count, "both strands write one line for each two offsets")
    }

    func testABuiltInDualKitAtUnequalDistancesMirrorsThemOnTheOtherStrand() async throws {
        let kit = BarcodeKitRegistry.truseqHTDual
        let pair = kit.barcodes[0]
        let (i7, i5) = (pair.i7Sequence, try XCTUnwrap(pair.i5Sequence))
        let (rcI5, rcI7) = (PlatformAdapters.reverseComplement(i5), PlatformAdapters.reverseComplement(i7))
        let lines = try await adapterLines(config(kit: kit, fivePrime: 2, threePrime: 1))
            .filter { $0.name == pair.id }.map(\.text)
        XCTAssertEqual(offsets(lines, front: i7, back: rcI5), grid(2, 1), "the strand that reads i7 first: 2 before i7, 1 after rc(i5)")
        XCTAssertEqual(offsets(lines, front: i5, back: rcI7), grid(1, 2), "the other strand: 1 before i5, 2 after rc(i7)")
    }

    func testEqualDistancesWriteTheSameBytesOnBothRoutes() async throws {
        // Mirroring changes nothing when the two Distances are equal, so every run at 0/0, the default, keeps its lines.
        let kit = BarcodeKitRegistry.truseqHTDual
        let pair = kit.barcodes[0]
        let (i7, i5) = (pair.i7Sequence, try XCTUnwrap(pair.i5Sequence))
        let lines = try await adapterLines(config(kit: kit, fivePrime: 1, threePrime: 1)).filter { $0.name == pair.id }.map(\.text)
        let (rcI5, rcI7) = (PlatformAdapters.reverseComplement(i5), PlatformAdapters.reverseComplement(i7))
        let expected = ["", "N{1}"].flatMap { a in ["", "N{1}"].map { b in "^\(a)\(i7)...\(rcI5)\(b)$" } }
            + ["", "N{1}"].flatMap { a in ["", "N{1}"].map { b in "^\(a)\(i5)...\(rcI7)\(b)$" } }
        XCTAssertEqual(lines, expected, "the order and the bytes stay as they were")
    }
}
