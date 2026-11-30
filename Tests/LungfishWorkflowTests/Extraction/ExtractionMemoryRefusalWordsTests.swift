// ExtractionMemoryRefusalWordsTests.swift - The memory refusal of Extract by taxon names three taxa and the sample, and a batch refuses first
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// READID-MEM-REFUSAL-MANY-NAMES and READID-MEM-BATCH-LATE-REFUSAL (S3, UX). Extract by taxon refuses a selection whose reads
// the Mac cannot hold, from the counts of the kreport, in words that name the taxa. The words joined every selected name, so a
// selection of hundreds of taxa gave an alert as long as the list, and a batch met the refusal at the first sample whose
// count passed the budget, after the samples before it were extracted, in words that named no sample. Every result below has
// a kreport and no reads, so an extraction of it can end only at the refusal or at a skipped sample.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExtractionMemoryRefusalWordsTests: XCTestCase {

    /// The words that follow the taxa of every refusal below: 60 M reads at 300 B are 17 GB, more than the 8 GiB that half
    /// of a Mac of 16 GiB is.
    private static let ending = " needs about 17 GB of memory, more than half of this Mac's 16 GB. "
        + "Choose a smaller taxon, or extract these reads on a Mac with more memory."

    /// Ten taxa of 6 M reads each, in the order of their taxon IDs.
    private static let tenTaxa: [(id: Int, name: String, reads: Int)] = [
        (287, "Pseudomonas aeruginosa", 6_000_000), (470, "Acinetobacter baumannii", 6_000_000),
        (562, "Escherichia coli", 6_000_000), (573, "Klebsiella pneumoniae", 6_000_000),
        (1280, "Staphylococcus aureus", 6_000_000), (1313, "Streptococcus pneumoniae", 6_000_000),
        (1773, "Mycobacterium tuberculosis", 6_000_000), (5476, "Candida albicans", 6_000_000),
        (9606, "Homo sapiens", 6_000_000), (10090, "Mus musculus", 6_000_000),
    ]

    // MARK: - READID-MEM-REFUSAL-MANY-NAMES

    /// Ten taxa show three names and the count of the rest. Red before the fix, whose words name all ten.
    @MainActor
    func testARefusalOfTenTaxaNamesThreeAndCountsTheRest() async throws {
        let root = try TestTempDirectory.make(prefix: "extraction-refusal-names")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        let project = try ReadIdentityProject(root: root)
        try Self.writeResult(in: project.resultFolder, taxa: Self.tenTaxa)

        let words = await Self.refusal(
            of: project.resultFolder, selections: [ClassifierRowSelector(taxIds: Self.tenTaxa.map(\.id))], in: project
        )

        XCTAssertEqual(
            words,
            "Extracting 60,000,000 reads of Pseudomonas aeruginosa, Acinetobacter baumannii, Escherichia coli and 7 more"
                + Self.ending
        )
    }

    // MARK: - READID-MEM-BATCH-LATE-REFUSAL

    /// The refusal of a batch says which sample is too large. Red before the fix, whose words name no sample.
    @MainActor
    func testABatchRefusalNamesTheSampleThatIsTooLarge() async throws {
        let root = try TestTempDirectory.make(prefix: "extraction-refusal-sample")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        let (project, batch) = try Self.makeBatch(in: root, readsOfS2: 60_000_000)

        let words = await Self.refusal(of: batch, selections: Self.batchSelections, in: project)

        XCTAssertEqual(words, "Extracting 60,000,000 reads of Homo sapiens in sample 'S2'" + Self.ending)
    }

    /// A batch refuses before it takes up its first sample, so a long batch does not extract the samples before the large
    /// one for nothing, and a person watching the progress sees no sample load. Red before the fix, whose first sample is
    /// loaded and then skipped (its reads are not there) before the second one is refused.
    @MainActor
    func testABatchRefusesBeforeItTakesUpItsFirstSample() async throws {
        let root = try TestTempDirectory.make(prefix: "extraction-refusal-first")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        let (project, batch) = try Self.makeBatch(in: root, readsOfS2: 60_000_000)
        let messages = ReadIdentityMessages()

        let words = await Self.refusal(
            of: batch, selections: Self.batchSelections, in: project, progress: { _, message in messages.append(message) }
        )

        XCTAssertTrue(words?.contains("of memory") ?? false, "the batch is refused: \(words ?? "no error")")
        XCTAssertEqual(
            messages.all.filter { $0.contains("S1") || $0.contains("S2") }, [],
            "no sample was taken up before the refusal"
        )
    }

    /// The budget is each sample's alone, since one sample's table is gone before the next one's is filled. Two samples of
    /// 20 M reads, 6 GB each and 12 GB together, pass the 8 GiB that half this Mac is, and end at their missing reads.
    @MainActor
    func testABatchOfSamplesThatEachFitIsNotRefusedForTheirSum() async throws {
        let root = try TestTempDirectory.make(prefix: "extraction-refusal-sum")
        addTeardownBlock { TestTempDirectory.cleanup(root) }
        let (project, batch) = try Self.makeBatch(in: root, readsOfS2: 20_000_000, readsOfS1: 20_000_000)

        let words = await Self.refusal(of: batch, selections: Self.batchSelections, in: project)

        XCTAssertNotNil(words, "the reads are not there, so the batch ends in an error")
        XCTAssertFalse(words?.contains("of memory") ?? false, "each sample fits this Mac: \(words ?? "no error")")
    }

    // MARK: - Helpers

    /// The selection of Homo sapiens in each of the two samples of ``makeBatch(in:readsOfS2:readsOfS1:)``.
    private static let batchSelections = [
        ClassifierRowSelector(sampleId: "S1", taxIds: [9606]),
        ClassifierRowSelector(sampleId: "S2", taxIds: [9606]),
    ]

    /// A project with a batch result of two samples, S1 and S2, each with Homo sapiens at the number of reads given.
    @MainActor
    private static func makeBatch(
        in root: URL, readsOfS2: Int, readsOfS1: Int = 1_000
    ) throws -> (project: ReadIdentityProject, batch: URL) {
        let project = try ReadIdentityProject(root: root)
        let batch = project.project.appendingPathComponent("Analyses/kraken2-batch", isDirectory: true)
        try writeResult(in: batch.appendingPathComponent("S1", isDirectory: true), taxa: [(9606, "Homo sapiens", readsOfS1)])
        try writeResult(in: batch.appendingPathComponent("S2", isDirectory: true), taxa: [(9606, "Homo sapiens", readsOfS2)])
        return (project, batch)
    }

    /// Writes into `folder` a Kraken 2 result whose kreport counts `taxa` under the root, from a reads file that is not there.
    private static func writeResult(in folder: URL, taxa: [(id: Int, name: String, reads: Int)]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let report = folder.appendingPathComponent("classification.kreport")
        let lines = ["100.00\t\(taxa.reduce(0) { $0 + $1.reads })\t0\tR\t1\troot"]
            + taxa.map { "1.00\t\($0.reads)\t\($0.reads)\tS\t\($0.id)\t  \($0.name)" }
        try lines.joined(separator: "\n").appending("\n").write(to: report, atomically: true, encoding: .utf8)
        let output = folder.appendingPathComponent("classification.kraken")
        try "C\tr1\t\(taxa[0].id)\t150\t\(taxa[0].id):116\n".write(to: output, atomically: true, encoding: .utf8)
        let config = ClassificationConfig(
            inputFiles: [folder.appendingPathComponent("absent.fastq")], isPairedEnd: false, databaseName: "TestDB",
            databasePath: URL(fileURLWithPath: "/nonexistent/db", isDirectory: true), outputDirectory: folder
        )
        try ClassificationResult(
            config: config, tree: try KreportParser.parse(url: report), reportURL: report, outputURL: output,
            brackenURL: nil, runtime: 1, toolVersion: "2.1.3", provenanceId: nil
        ).save(to: folder)
    }

    /// The words of the error that Extract of `selections` into a file raises for the result at `resultPath` on a Mac of
    /// 16 GiB, nil when it ends without one.
    @MainActor
    private static func refusal(
        of resultPath: URL, selections: [ClassifierRowSelector], in project: ReadIdentityProject,
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async -> String? {
        let resolver = ClassifierReadResolver(memoryShare: ProcessMemoryShare(physicalMemoryBytes: 16 << 30))
        do {
            _ = try await resolver.resolveAndExtract(
                tool: .kraken2, resultPath: resultPath, selections: selections, options: ExtractionOptions(),
                destination: .file(project.output.appendingPathComponent("out.fastq")), progress: progress
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
