// SalmonPlanPeakKeyTests.swift - The salmon peak is held by set and decoys (backlog-zero lane X6-1, SALMON-PLAN-PEAK-KEYED-BY-ASSEMBLY-NAME)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishPortable
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension SalmonPlanTests {
    /// The set whose genome and GTF bytes salmon was measured on, as derive rule 2 names it. `a76ad74c82e6` is the same inputs
    /// under rule 1.
    static let measuredSetID = "macaca_fascicularis-Macaca_fascicularis_6.0-ensembl107-lge-cc438ebc517e"

    func refusal(_ body: () throws -> Void) -> String {
        do { try body(); return "no refusal" } catch { return error.localizedDescription }
    }

    /// SALMON-PLAN-PEAK-KEYED-BY-ASSEMBLY-NAME. The measured peak belongs to one set and one kind of index. Another set on the
    /// same assembly, as another annotation makes, and the measured set's index with no decoys take no peak, so the plan asks
    /// for the person's three figures in words that name the set and its decoys.
    func testTheMeasuredPeakIsKeyedBySetAndDecoysAndNotByTheAssemblyName() async throws {
        let (set, made) = try await stagedMade(threads: 8)
        var measured = set.manifest
        measured.assembly.name = "Macaca_fascicularis_6.0"
        measured.id = Self.measuredSetID
        XCTAssertEqual(try SalmonPlanSubmit.figures(for: measured, made: made).memoryMiB, 8192, "the measured set keeps the rule's figures")

        var other = measured
        other.id = "macaca_fascicularis-Macaca_fascicularis_6.0-ensembl110-lge-0123456789ab"
        let another = refusal { _ = try SalmonPlanSubmit.figures(for: other, made: made) }
        XCTAssertTrue(another.hasPrefix("LGE has no measured figures for salmon on the set \(other.id) with genome decoys at k 31."), another)
        XCTAssertTrue(another.contains("\(Self.measuredSetID) with genome decoys at k 31 only,"), another)
        XCTAssertTrue(another.hasSuffix("Give --request-memory-mib, --request-cpus, --request-disk-gib."), another)

        var bare = made
        bare.index.decoys = .none
        let noDecoys = refusal { _ = try SalmonPlanSubmit.figures(for: measured, made: bare) }
        XCTAssertTrue(noDecoys.hasPrefix("LGE has no measured figures for salmon on the set \(measured.id) with no decoys at k 31."), noDecoys)

        // The person's figures stand for a set with no measurement, as they do for any other genome.
        XCTAssertEqual(try SalmonPlanSubmit.figures(for: other, made: made, memoryMiB: 9000, cpus: 8, diskGiB: 30),
                       SalmonPlanSubmit.Figures(memoryMiB: 9000, cpus: 8, diskGiB: 30))
    }

    /// SALMON-PLAN-PEAK-KEY-NO-K. The peak was measured on an index built with -k 31, and an index of another k holds other
    /// k-mers, so the measured set's index at k 23 takes no peak. The plan asks for the person's three figures in words that
    /// name k, as they name the decoys, and the person's figures stand.
    func testAnIndexOfAnotherKOnTheMeasuredSetTakesNoPeakAndIsRefusedInWordsThatNameK() async throws {
        let (set, made) = try await stagedMade(threads: 8)
        var measured = set.manifest
        measured.assembly.name = "Macaca_fascicularis_6.0"
        measured.id = Self.measuredSetID
        var k23 = made
        k23.index.k = 23
        let words = refusal { _ = try SalmonPlanSubmit.figures(for: measured, made: k23) }
        XCTAssertTrue(words.hasPrefix("LGE has no measured figures for salmon on the set \(measured.id) with genome decoys at k 23."), words)
        XCTAssertTrue(words.contains("\(Self.measuredSetID) with genome decoys at k 31 only,"), words)
        XCTAssertTrue(words.contains("an index with other decoys or another k needs its own"), words)
        XCTAssertTrue(words.hasSuffix("Give --request-memory-mib, --request-cpus, --request-disk-gib."), words)
        XCTAssertEqual(try SalmonPlanSubmit.figures(for: measured, made: k23, memoryMiB: 9000, cpus: 8, diskGiB: 30),
                       SalmonPlanSubmit.Figures(memoryMiB: 9000, cpus: 8, diskGiB: 30), "the person's figures stand, with no warning")
    }
}
