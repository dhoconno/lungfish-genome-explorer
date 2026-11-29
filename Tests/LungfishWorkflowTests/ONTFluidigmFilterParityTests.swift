// ONTFluidigmFilterParityTests.swift - The genotyping filter's anchored assignment gives the Swift assigner's sample
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane FLD, ruling FLD-BIO section 1f pin 7. The genotyping pipeline's Python filter
// (`Resources/ONTGenotyping/barcode-demux-filter.py`, `anchored_assign_barcode`) is a line-for-line copy of
// `ONTFluidigmAnchoredBarcodeAssigner`, tried on the read and then on its reverse complement as the amplicon split's matcher
// tries it. The same 12 reads through both must give the same sample or none. The filter imports pysam at the top, which
// this check does not use, so an empty stand-in module sits beside the script. It runs `python3` from the PATH, as the
// filter tests of `ONTBarcodeDemuxGenotypingPipelineTests` do.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class ONTFluidigmFilterParityTests: XCTestCase {
    private typealias Pins = ONTFluidigmRoutePinTests

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "ont-fluidigm-filter-parity")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// The reads of pins 1 and 3 to 6, and the joined reverse-strand read of section 1g, with the sample each goes to.
    private static var reads: [(read: String, sample: String?)] {
        let anchor = Pins.reverseComplement(Pins.cs2)
        var deleted = Array(anchor)
        deleted.remove(at: anchor.count / 2)
        func sample(_ index: Int) -> String { Pins.listed[index].sample }
        return [
            (Pins.top(0), sample(0)),
            (Pins.bottom(0), sample(0)),
            (Pins.top(0, barcode: Pins.substituted(Pins.listed[0].barcode, at: [4])), nil),
            (Pins.top(0, spacer: "ACGTACG"), sample(0)),
            (Pins.top(0, spacer: "ACGTACGT"), nil),
            (Pins.top(0, anchor: Pins.substituted(anchor, at: [3, 17])), sample(0)),
            (Pins.top(0, anchor: Pins.substituted(anchor, at: [3, 10, 17])), nil),
            (Pins.top(0, anchor: String(deleted)), nil),
            (Pins.joined(Pins.top(0), Pins.top(1)), sample(0)),
            (Pins.joined(Pins.top(2), Pins.bottom(3)), sample(2)),
            (Pins.joined(Pins.bottom(4), Pins.top(5)), sample(5)),
            (Pins.joined(Pins.bottom(6), Pins.bottom(7)), sample(7)),
        ]
    }

    /// The Swift assigner on the read as given and then on its reverse complement, as the amplicon split's matcher calls it.
    private static func swiftSample(_ read: String) -> String? {
        let barcodes = Pins.listed.map { (sampleID: $0.sample, barcode: Array($0.barcode.utf8)) }
        let bases = Array(read.utf8)
        for strand in [bases, ONTFluidigmAnchoredBarcodeAssigner.reverseComplementBytes(bases)] {
            if case .success(let assignment) = ONTFluidigmAnchoredBarcodeAssigner.assign(
                bases: strand, forwardPrimer: Array(Pins.cs1.utf8), reversePrimer: Array(Pins.cs2.utf8),
                anchorMismatches: 2, barcodes: barcodes
            ) {
                return assignment.sampleID
            }
        }
        return nil
    }

    /// The filter's `anchored_assign_barcode` on each read, with its defaults of 2 anchor mismatches and an 8-base window.
    private func pythonSamples(_ reads: [String]) throws -> [String?] {
        try ONTBarcodeDemuxGenotypingPipeline.writeFilterScript(to: root.appendingPathComponent("barcode_demux_filter.py"))
        try "".write(to: root.appendingPathComponent("pysam.py"), atomically: true, encoding: .utf8)
        let input: [String: Any] = [
            "reads": reads, "cs1": Pins.cs1, "cs2": Pins.cs2,
            "sheet": Pins.listed.map { ["sample": $0.sample, "barcode": $0.barcode] },
        ]
        let inputURL = root.appendingPathComponent("parity-input.json")
        try JSONSerialization.data(withJSONObject: input).write(to: inputURL)
        let driver = root.appendingPathComponent("parity_driver.py")
        try """
        import json, sys
        sys.path.insert(0, sys.argv[1])
        import barcode_demux_filter as f
        data = json.load(open(sys.argv[2]))
        out = []
        for read in data["reads"]:
            found = f.anchored_assign_barcode(read, data["sheet"], data["cs1"], data["cs2"])
            out.append(found[0] if found else None)
        print(json.dumps(out))
        """.write(to: driver, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", driver.path, root.path, inputURL.path]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        let err = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, err)
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: out) as? [Any], err)
        return parsed.map { $0 as? String }
    }

    /// Pin 7. The same 12 reads through the filter and the Swift assigner give the same sample or none, and that sample is the
    /// one pins 1 to 6 and section 1g name.
    func testPin7FilterAndSwiftAssignerGiveTheSameSampleOnTwelveReads() throws {
        let reads = Self.reads
        XCTAssertEqual(reads.count, 12)
        let swift = reads.map { Self.swiftSample($0.read) }
        XCTAssertEqual(swift, reads.map(\.sample), "the Swift assigner")
        XCTAssertEqual(try pythonSamples(reads.map(\.read)), swift, "the filter gives the Swift assigner's samples")
    }
}
