// ReferenceSetGTFTranscriptIDTests.swift - A transcript line of a GTF with no transcript id is refused (lane W9-3, REFSET-GTF-LINE-OTHER-THAN-GENE-EMPTY-ID)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

final class ReferenceSetGTFTranscriptIDTests: XCTestCase {
    var base: URL!
    var root: URL!
    var inputs: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("refset-gtf-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("root", isDirectory: true)
        inputs = base.appendingPathComponent("inputs", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inputs, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    func entries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("rnaseq-reference-sets").path).sorted()
    }

    /// The words of the refusal of a build over `annotation`, and a failure when the build is not refused.
    private func refusal(of annotation: String, deriver: StandInTranscriptDeriver) async throws -> String {
        do {
            _ = try await buildSyncTestSet(root: root, inputs: inputs, annotation: annotation, deriver: deriver)
        } catch let error as ReferenceSetError {
            return error.localizedDescription
        }
        XCTFail("a line of a transcript with no transcript id must be refused")
        return ""
    }

    /// Line 5 of `ReferenceSetOwnerTests.annotation` is the second exon of T1.
    func testAnExonLineWithAnEmptyTranscriptIDIsRefusedAtItsLineBeforeGffreadRuns() async throws {
        let line = "chr1\tt\texon\t21\t30\t.\t+\t.\tgene_id \"G1\"; transcript_id \"T1\";"
        let broken = ReferenceSetOwnerTests.annotation.replacingOccurrences(
            of: line, with: "chr1\tt\texon\t21\t30\t.\t+\t.\tgene_id \"G1\"; transcript_id \"\";")
        XCTAssertNotEqual(broken, ReferenceSetOwnerTests.annotation)
        let deriver = StandInTranscriptDeriver()
        let words = try await refusal(of: broken, deriver: deriver)
        XCTAssertEqual(words, "Line 5 of the annotation (feature type exon) has an empty or missing transcript_id, so the set was not "
            + "built. Give that line the id of its transcript or remove it, then build the set again.")
        XCTAssertEqual(deriver.runCount, 0, "gffread never ran")
        XCTAssertEqual(try entries(), [], "the refused build leaves no stage and no set")
    }

    /// Line 7 is the CDS of ND1, which has no transcript_id attribute here, as GTF2.2 allows no line to lack one.
    func testACDSLineWithNoTranscriptIDAttributeIsRefusedAtItsLine() async throws {
        let broken = ReferenceSetOwnerTests.annotation.replacingOccurrences(
            of: "gene_id \"ND1\"; transcript_id \"ND1-T\";\nMT\tt\tstop_codon", with: "gene_id \"ND1\";\nMT\tt\tstop_codon")
        XCTAssertNotEqual(broken, ReferenceSetOwnerTests.annotation)
        let words = try await refusal(of: broken, deriver: StandInTranscriptDeriver())
        XCTAssertTrue(words.hasPrefix("Line 7 of the annotation (feature type CDS) has an empty or missing transcript_id"), words)
    }

    /// Each type of the list is refused at its line, and the list holds no gene-level type (W9-3 review, SF1).
    func testEveryTranscriptLineTypeWithAnEmptyTranscriptIDIsRefused() async throws {
        XCTAssertEqual(ReferenceSetAnnotationReader.transcriptLineTypes, [
            "transcript", "exon", "CDS", "UTR", "5UTR", "3UTR", "five_prime_utr", "three_prime_utr", "start_codon", "stop_codon",
        ])
        let line = "chr1\tt\texon\t21\t30\t.\t+\t.\tgene_id \"G1\"; transcript_id \"T1\";"
        for type in ReferenceSetAnnotationReader.transcriptLineTypes.sorted() {
            let broken = ReferenceSetOwnerTests.annotation.replacingOccurrences(
                of: line, with: "chr1\tt\t\(type)\t21\t30\t.\t+\t.\tgene_id \"G1\"; transcript_id \"\";")
            XCTAssertNotEqual(broken, ReferenceSetOwnerTests.annotation)
            let words = try await refusal(of: broken, deriver: StandInTranscriptDeriver())
            XCTAssertTrue(words.hasPrefix("Line 5 of the annotation (feature type \(type)) has an empty or missing transcript_id"), "\(type): \(words)")
        }
    }

    /// RefSeq writes `transcript_id ""` on a gene line and the set build already drops it, so a gene line stays no refusal.
    func testAGeneLineWithAnEmptyTranscriptIDStillBuilds() async throws {
        let line = "chr1\tt\tgene\t1\t30\t.\t+\t.\tgene_id \"G1\"; gene_name \"Alpha\"; gene_biotype \"protein_coding\";"
        let withEmpty = ReferenceSetOwnerTests.annotation.replacingOccurrences(of: line, with: line + " transcript_id \"\";")
        XCTAssertNotEqual(withEmpty, ReferenceSetOwnerTests.annotation)
        let set = try await buildSyncTestSet(root: root, inputs: inputs, annotation: withEmpty)
        XCTAssertEqual(set.manifest.derived.transcripts.path, "derived/transcripts.fa")
    }
}
