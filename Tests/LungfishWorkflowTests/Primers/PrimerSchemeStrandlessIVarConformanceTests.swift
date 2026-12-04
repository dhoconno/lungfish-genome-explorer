// PrimerSchemeStrandlessIVarConformanceTests.swift - The real iVar trims a strandless scheme as its BED6
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// Ruling PRB5-B item 4. LGE's ARTIC V3 cut to 5 columns (ARTIC's `scheme.bed` shape) and to 4 columns, trimmed by the
/// managed iVar through `BAMPrimerTrimPipeline` on `Tests/Fixtures/sarscov2/test.paired_end.sorted.bam`. Before the fix
/// iVar matched primers whatever their direction, and 26 reads were clipped differently from the BED6 trim. With the
/// strand taken from each name, no read differs. The stand-in that runs without iVar is `PrimerSchemeStrandlessBEDTests`.
final class PrimerSchemeStrandlessIVarConformanceTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeStrandlessIVarConformanceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private var sourceBAM: URL {
        PrimerSchemeStrandlessBEDTests.repositoryRoot.appendingPathComponent("Tests/Fixtures/sarscov2/test.paired_end.sorted.bam")
    }

    /// The bundled V3 with column 1 set to the fixture BAM's reference, cut to `shape`, as a bundle anchored there.
    private func bundle(_ shape: PrimerSchemeStrandlessBEDTests.Shape) throws -> PrimerSchemeBundle {
        let lines = try PrimerSchemeStrandlessBEDTests.bundledV3Lines().map { line -> String in
            var columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            columns[0] = "MT192765.1"
            return PrimerSchemeStrandlessBEDTests.cut(columns.joined(separator: "\t"), to: shape)
        }
        return try PrimerSchemeStrandlessBEDTests.makeBundle(in: tempDir, "v3-\(shape)", lines: lines, canonical: "MT192765.1")
    }

    /// Each kept read of the trimmed BAM, by name and flag, with its position and CIGAR.
    private func trimmedReads(_ shape: PrimerSchemeStrandlessBEDTests.Shape, runner: NativeToolRunner) async throws -> [String: String] {
        let output = tempDir.appendingPathComponent("\(shape)/trimmed.bam")
        let request = BAMPrimerTrimRequest(sourceBAMURL: sourceBAM, primerSchemeBundle: try bundle(shape), outputBAMURL: output)
        do {
            _ = try await BAMPrimerTrimPipeline.run(request, targetReferenceName: "MT192765.1", runner: runner)
        } catch let error as NativeToolError {
            switch error {
            case .toolNotFound, .toolsDirectoryNotFound:
                throw XCTSkip("ivar or samtools is not installed in ~/.lungfish: \(error)")
            default:
                throw error
            }
        }
        let view = try await runner.run(.samtools, arguments: ["view", output.path], timeout: 120)
        XCTAssertEqual(view.exitCode, 0, view.stderr)
        var reads: [String: String] = [:]
        for line in view.stdout.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count > 5 else { continue }
            reads["\(fields[0]) \(fields[1])"] = "\(fields[3]) \(fields[5])"
        }
        return reads
    }

    func testAFiveOrFourColumnV3TrimsEveryReadAsTheBED6Does() async throws {
        guard FileManager.default.fileExists(atPath: sourceBAM.path) else {
            throw XCTSkip("sarscov2 test BAM fixture not found at \(sourceBAM.path)")
        }
        let runner = NativeToolRunner()
        let bed6 = try await trimmedReads(.bed6, runner: runner)
        XCTAssertEqual(bed6.count, 183, "reads kept by the BED6 trim (PRB5-B)")
        for shape in [PrimerSchemeStrandlessBEDTests.Shape.bed5Pool, .bed5Number, .bed4] {
            let reads = try await trimmedReads(shape, runner: runner)
            XCTAssertEqual(Set(reads.keys), Set(bed6.keys), "\(shape): the same reads are kept")
            let differing = bed6.filter { reads[$0.key] != $0.value }.count
            XCTAssertEqual(differing, 0, "\(shape): reads trimmed differently from the BED6 trim")
        }
    }
}
