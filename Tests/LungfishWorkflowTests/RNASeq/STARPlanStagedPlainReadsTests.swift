// STARPlanStagedPlainReadsTests.swift - Staged plain reads count at their listed size (backlog-zero lane X6-1, STAR-PLAN-STAGED-PLAIN-READS-GZIP-RATE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishPortable
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension STARPlanTests {
    /// STAR-PLAN-STAGED-PLAIN-READS-GZIP-RATE. Plain reads named in a `--staged-reads` list are never opened, so their pairs
    /// were their bytes over the gzip rate of 140, and a plain 2x150 bp sample of 50 M pairs (36.8 GB) asked for 35,840 MiB and
    /// 220 GiB. A listed plain file counts its listed bytes at the bytes of a 2x150 bp record, so the sample asks for what the
    /// same reads ask for when this Mac holds them, 29,696 MiB and 100 GiB, and gzip reads keep the rate of 140.
    func testStagedPlainReadsCountAtTheirListedSizeAndNotAtTheGzipRate() async throws {
        func read(_ name: String) -> SalmonPlanStagedRead {
            SalmonPlanStagedRead(path: "\(Self.staging)/reads/\(name)", size: 18_400_000_000, sha256: String(repeating: "e", count: 64))
        }
        let sample = SalmonPlan.stagedSample(name: "SRR1", pairs: [(read("SRR1_1.fastq"), read("SRR1_2.fastq"))])
        let (set, plain) = try await self.made(.featureCounts, star: "2.7.11b", sample: sample)
        XCTAssertNil(plain.sources["inputs/pair1_R1.fastq"], "LGE holds no copy of a staged read")
        var macaque = set.manifest
        macaque.assembly.name = "Macaca_fascicularis_6.0"
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: plain),
                       SalmonPlanSubmit.Figures(memoryMiB: 29_696, cpus: 8, diskGiB: 100))
        // A person's million pairs still wins, and the plain bytes beyond 140 a pair of those 100 M are the disk's added term.
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: plain, millionPairs: 100).diskGiB, 130)
        // Gzip reads keep the rate: 7 GB of them are 50 M pairs.
        let gzip = try await self.made(.featureCounts, star: "2.7.11b", sample: stagedSample(pairs: 1, size: 3_500_000_000)).made
        XCTAssertEqual(try STARPlanSubmit.figures(for: macaque, made: gzip), SalmonPlanSubmit.Figures(memoryMiB: 29_696, cpus: 8, diskGiB: 60))
    }
}
