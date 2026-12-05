// SalmonPlanVirtualBundleTests.swift - A salmon plan refuses a virtual bundle, whose reads the resolver writes into
// scratch (row SALMON-PLAN-VIRTUAL-BUNDLE-REFUSAL-UNTESTED, lane W10-4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

/// A virtual bundle holds no read file of its own. The resolver writes its reads into the plan's scratch folder, and a
/// plan pins each read by the Mac file it names, so a file of scratch is refused (`SalmonPlan+Reads.swift:21`). The
/// bundle here is a trim derivative of the single-read root, which the CLI materializer cuts in Swift with no tool.
final class SalmonPlanVirtualBundleTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "salmon-plan-virtual")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testAVirtualBundleWhoseReadsTheResolverWritesIntoScratchIsRefusedInWordsThatNameMaterialize() async throws {
        let fixtures = try ReadSetFixtures(in: root)
        let parent = "@/Imports/\(fixtures.singleRoot.lastPathComponent)"
        let trimmed = fixtures.importsURL.appendingPathComponent("single-trim.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: trimmed, withIntermediateDirectories: true)
        try FASTQTrimPositionFile.write(
            ["s1", "s2", "s3"].map { FASTQTrimRecord(readID: $0, trimStart: 2, trimEnd: 8) },
            to: trimmed.appendingPathComponent("trim-positions.tsv"))
        try FASTQBundle.saveDerivedManifest(
            FASTQDerivedBundleManifest(
                name: "single-trim",
                parentBundleRelativePath: parent,
                rootBundleRelativePath: parent,
                rootFASTQFilename: "single.fastq",
                payload: .trim(trimPositionFilename: "trim-positions.tsv"),
                lineage: [FASTQDerivativeOperation(kind: .fixedTrim)],
                operation: FASTQDerivativeOperation(kind: .fixedTrim),
                cachedStatistics: .countsOnlyFixture(readCount: 3, baseCount: 18),
                pairingMode: nil,
                readClassification: nil,
                sequenceFormat: .fastq
            ),
            in: trimmed)
        let scratch = root.appendingPathComponent("scratch", isDirectory: true)
        do {
            let sample = try await SalmonPlan.sample(bundle: trimmed, scratch: scratch)
            XCTFail("a virtual bundle has no plan, but its sample pins \(sample.singles.map(\.name))")
        } catch {
            // A failed materialization says other words, so these hold only when the guard refused a file of scratch.
            let words = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(words.contains("single-trim.lungfishfastq holds no read file of its own"), words)
            XCTAssertTrue(words.contains("Materialize the bundle first"), words)
        }
        // RNASEQ-STAR-CHAIN-INTERLEAVED-REFUSED-AFTER-INDEX: the STAR chains' pre-check refuses it in the same words before
        // any index is read.
        do {
            try await SalmonPlan.checkLayout(
                bundles: [trimmed], scratch: root.appendingPathComponent("scratch-check", isDirectory: true),
                chain: "star-2.7.11b-genecounts", pairsOnly: false)
            XCTFail("the STAR pre-check passed a virtual bundle")
        } catch {
            let words = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(words.contains("single-trim.lungfishfastq holds no read file of its own"), words)
            XCTAssertTrue(words.contains("Materialize the bundle first"), words)
        }
    }
}
