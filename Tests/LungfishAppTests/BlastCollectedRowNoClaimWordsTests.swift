// BlastCollectedRowNoClaimWordsTests.swift - What a collected search's row reads when the search named no species
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishCore

/// BLAST-NOTAX-NOCLAIM-WORDS (backlog zero, lane W8-7, UX ruling UX-b). The row of a search the monitor collected reads
/// the words the leaf prints for a search that claimed no name and no tax ID. A pass runs a stand-in `lungfish-cli` that
/// reports the end of the search, and the record it names is on disk, so nothing reaches NCBI.
@MainActor
final class BlastCollectedRowNoClaimWordsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "blast-collected-noclaim")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// One read with a significant hit to another virus, in a record whose search was judged at `basis`.
    private func writeRecord(named claim: Bool, into output: URL) throws {
        let top = BlastHit(
            accession: "AF046996.1", title: "Woolly monkey hepatitis B virus, complete genome",
            organism: "Woolly monkey hepatitis B virus", taxId: 68416,
            hsps: [BlastHSP(bitScore: 20, evalue: 1e-30, identity: 10, alignLength: 10, queryFrom: 1, queryTo: 10)]
        )
        let request = BlastVerificationRequest(
            taxonName: claim ? "Hepatitis B virus" : "NODE_1",
            taxId: claim ? 10407 : 0,
            sequences: [(id: "read_1", sequence: "ACGTACGTAC")],
            acceptedTaxIds: claim ? [10407] : [],
            acceptedTaxonNames: claim ? ["Hepatitis B virus"] : [],
            judgedAt: claim ? .rowTaxId : .names
        )
        let result = try BlastService().buildVerificationResult(
            request: request,
            searchResults: [BlastSearchResult(queryId: "read_1", queryLength: 10, hits: [top])],
            rid: "NOCLAIM1", submittedAt: Date(), completedAt: Date()
        )
        let record = BlastSubmissionRecord(
            savedAt: Date(),
            query: .init(fileName: BlastSubmissionRecord.queryFileName, sha256: "x", sequenceCount: 1),
            lineage: .init(taxId: claim ? 10407 : nil),
            search: .init(request),
            result: result
        )
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try BlastSubmissionRecord.encoder.encode(record).write(to: output.appendingPathComponent(BlastSubmissionRecord.recordFileName))
    }

    /// The words the row takes when a pass of the monitor collects the search saved in a folder.
    private func collectedWords(claim: Bool) async throws -> String {
        let output = folder.appendingPathComponent(claim ? "claimed" : "unclaimed", isDirectory: true)
        try writeRecord(named: claim, into: output)
        let cli = folder.appendingPathComponent("lungfish-cli-collects-\(claim)")
        let complete = #"{"event":"complete","message":"The result is saved.","outputs":["x"],"schemaVersion":2}"#
        try "#!/bin/bash\n/bin/echo '\(complete)'\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)

        let outcome = await BlastInFlightMonitor.Worker.cli(cliURLOverride: cli).pass(output, []) { _ in }

        guard case .collected(_, let words) = outcome else {
            XCTFail("the pass collected nothing: \(outcome)")
            return ""
        }
        return words
    }

    func testTheRowOfASearchThatNamedNoSpeciesReadsTheLeafsWords() async throws {
        let words = try await collectedWords(claim: false)

        XCTAssertEqual(words, "Not judged: this search named no species to check, so its hits are listed without a verdict.")
    }

    /// Green pin. A search that named its species keeps the counts and the line about NCBI Taxonomy.
    func testTheRowOfASearchThatNamedItsSpeciesKeepsItsCountsWords() async throws {
        let words = try await collectedWords(claim: true)

        XCTAssertEqual(words, "not judged, 1 of 1 reads with a significant hit. NCBI Taxonomy is needed to judge them.")
    }
}
