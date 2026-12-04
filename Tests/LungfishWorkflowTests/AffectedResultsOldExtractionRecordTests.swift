// AffectedResultsOldExtractionRecordTests.swift - An older extraction record of a FASTA input is no bundle source
// (AFFECTED-OLD-EXTRACTION-RECORD-READ-AS-BUNDLE-SOURCE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane X4-1 row 5 (AFFECTED-OLD-EXTRACTION-RECORD-READ-AS-BUNDLE-SOURCE, review AFFECTED-ANNOT AA-1). `--bundle` is the
/// output flag of `lungfish extract sequence` (`SequenceExtractionPipeline.cliArguments`), not its source. A record with no
/// `source_bundle` key that names a FASTA input made a bundle that kept no track, so it shows neither extraction row.
final class AffectedResultsOldExtractionRecordTests: XCTestCase {
    private typealias Name = AffectedResults.RecordName
    private let rows = ["ANNOT-EXPORT-MISSING-TRACK", "EXTRACT-SAME-SITE-DEDUP"]

    private func record(
        _ workflow: String = Name.extractSequence, explicit: [String: ParameterValue] = [:], argv: [String],
        inputs: [String] = []
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.16 (14223)")
        envelope.options = ProvenanceOptions(explicit: explicit)
        envelope.argv = argv
        envelope.files = inputs.map {
            ProvenanceFileDescriptor(
                path: $0, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: .input
            )
        }
        return envelope
    }

    private func command(_ input: String) -> [String] {
        ["lungfish-cli", "extract", "sequence", input, "chr1:3-6", "--bundle", "--output", "/p/Region.lungfishref"]
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testAnOlderRecordOfAFASTAInputIsNoBundleSource() {
        let fasta: [(String, ProvenanceEnvelope)] = [
            ("the FASTA as the input option", record(
                explicit: ["input": .file(URL(fileURLWithPath: "/p/seq.fasta"))], argv: command("/p/seq.fasta")
            )),
            ("the FASTA as an input file", record(argv: command("/p/seq.fa.gz"), inputs: ["/p/seq.fa.gz"])),
        ]
        for (name, envelope) in fasta {
            XCTAssertNil(AffectedResults.kind(of: envelope), name)
            XCTAssertEqual(shown(envelope), [], name)
        }
    }

    func testAnOlderRecordOfASourceBundleStillShowsBothRows() {
        let bundles: [(String, ProvenanceEnvelope)] = [
            ("the command's route", record(argv: command("/p/Source.lungfishref"))),
            ("the command's route with the bundle's own sequence file", record(
                argv: command("/p/Source.lungfishref"), inputs: ["/p/Source.lungfishref/genome/sequence.fa.gz"]
            )),
            ("the window's route", record(
                Name.guiSequenceExtraction, argv: ["lungfish-cli", "sequence", "extract-bundle", "--source-bundle", "/p/S"]
            )),
        ]
        for (name, envelope) in bundles {
            XCTAssertEqual(AffectedResults.kind(of: envelope), .sequenceExtractionBundle, name)
            XCTAssertEqual(shown(envelope), rows, name)
        }
    }
}
