// BlastSubmitNoClaimWordsTests.swift - What `blast submit` prints for a search that named no species
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest

/// BLAST-NOTAX-NOCLAIM-WORDS (backlog zero, lane W8-7, UX ruling UX-b). A search that claimed no name and no tax ID, as a
/// contig, a FASTA selection or a 12S read sends, has no species for NCBI Taxonomy to give. The leaf's line says that, and
/// no longer blames a lookup for "this row's species". The built `lungfish-cli` runs against the loopback stand-in, so
/// nothing reaches NCBI.
final class BlastSubmitNoClaimWordsTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("blast-noclaim-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    /// Answers a submission with an RID, a status poll with READY and a fetch with the recorded reply of one read that
    /// hits SARS-CoV-2 at E 0.
    private func standIn() throws -> LoopbackHTTPStandIn {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let reply = try Data(contentsOf: tests.appendingPathComponent("Fixtures/blast-replies/sars-cov-2-one-read-send-a.json"))
        return try LoopbackHTTPStandIn.start { request in
            guard request.path == "/blast/Blast.cgi" else { return .notFound }
            if request.method == "POST" {
                return .text("<!--QBlastInfoBegin\n    RID = NOCLAIM1\n    RTOE = 1\nQBlastInfoEnd-->")
            }
            if request.queryItems.contains(URLQueryItem(name: "FORMAT_OBJECT", value: "SearchInfo")) {
                return .text("<!--QBlastInfoBegin\n    Status=READY\nQBlastInfoEnd-->")
            }
            return LoopbackHTTPResponse(contentType: "application/json", body: reply)
        }
    }

    /// What the leaf prints, in text mode, for the one read of the recorded reply sent with `claim` as its options.
    private func printed(claim: [String]) async throws -> String {
        let cli = try XCTUnwrap(CLISIGTERMHarness.cliBinaryURL(for: Self.self), "build lungfish-cli first")
        let server = try standIn()
        defer { server.stop() }
        let query = scratch.appendingPathComponent("query.fasta")
        try Data(">NODE_1_length_500_cov_10.0\n\(String(repeating: "ACGTT", count: 100))\n".utf8).write(to: query)
        let output = scratch.appendingPathComponent("result-\(UUID().uuidString.prefix(8))", isDirectory: true)
        // A throwaway key signs the record, so the run writes no key of its own.
        let environment = [
            "LUNGFISH_BLAST_STAND_IN_ORIGIN": server.baseURL.absoluteString,
            "LUNGFISH_PROVENANCE_SIGNING_KEY": "w8-7-sign-throwaway-\(UUID().uuidString)",
        ]
        let result = try await ToolProcess.run(ToolProcessSpec(
            executableURL: cli,
            arguments: ["blast", "submit", "--query", query.path, "--output", output.path, "--no-progress"] + claim,
            environment: CLISIGTERMHarness.childEnvironment(overriding: environment),
            timeout: .seconds(90)
        ))
        XCTAssertEqual(result.status, 0, result.stderrText)
        return result.stdoutText
    }

    func testASearchThatNamedNoSpeciesSaysSoAndBlamesNoLookup() async throws {
        let text = try await printed(claim: [])

        XCTAssertTrue(text.contains("verdict=not-judged"), text)
        XCTAssertFalse(text.contains("this row's species"), "there is no row and no species to look up: \(text)")
        let line = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("Not judged:") }, text)
        XCTAssertTrue(
            line.hasPrefix(
                "Not judged: this search named no species to check, so its hits are listed without a verdict. The hits are saved in "
            ),
            String(line)
        )
        XCTAssertTrue(line.hasSuffix("/blast-result.json."), String(line))
    }

    /// Green pin. A search that did name its species and got no lineage keeps the words about NCBI Taxonomy.
    func testASearchThatNamedItsSpeciesKeepsTheTaxonomyWords() async throws {
        let text = try await printed(claim: [
            "--name", "Severe acute respiratory syndrome coronavirus 2", "--taxid", "2697049", "--accepted-taxid", "2697049",
        ])

        XCTAssertTrue(text.contains("verdict=not-judged"), text)
        XCTAssertTrue(text.contains("Not judged: NCBI Taxonomy did not give this row's species"), text)
        XCTAssertFalse(text.contains("named no species"), text)
    }
}
