// AffectedResultsRNASeqAdoptPairsTests.swift - The loose-pair rows stay off an adopt whose plan read single reads only
// (AFFECTED-RNASEQ-KIND-ALL-ADOPTS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane X4-1 row 4 (AFFECTED-RNASEQ-KIND-ALL-ADOPTS, review FIX-ROUTES-5-SWIFT-BIO backlog 3). Every RNA-seq chain names each
/// pair `inputs/pair<n>_R1…` and `inputs/pair<n>_R2…` and each single read `inputs/single<n>…` (`SalmonPlan+Inputs.swift`),
/// and the adopt keeps each step's argv as run. A plan of single reads held no mates, so its result shows neither sentence
/// about R1 and R2 files. A bundle's pair takes the names a loose pair takes, so a paired plan keeps both rows.
final class AffectedResultsRNASeqAdoptPairsTests: XCTestCase {
    private let loosePairRows = ["LOOSE-PAIR-SHORT-MATE", "LOOSE-PAIR-OUT-OF-STEP"]

    /// The trim call of the pinned salmon plan (`Tests/Fixtures/rnaseq/salmon-plan/plan.json`), and the same call on one
    /// single read, as `SalmonPlan.trimStep` writes it.
    private let pairedTrim = ["trim_galore", "--no_poly_g", "--paired", "-o", "trim-pair1", "inputs/pair1_R1.fastq",
                              "inputs/pair1_R2.fastq"]
    private let singleTrim = ["trim_galore", "--no_poly_g", "-o", "trim-singles", "inputs/single1.fastq"]

    private func adopt(app: String = "Lungfish 2026.11.15 (14072)", argvs: [[String]]) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = AffectedResults.RecordName.rnaSeqAdopt
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.steps = argvs.map { argv in
            ProvenanceStep(
                toolName: argv[0], toolVersion: "1", argv: argv, inputs: [], outputs: [], exitStatus: 0, wallTimeSeconds: 1,
                stderr: nil, startedAt: Date(timeIntervalSince1970: 0), completedAt: Date(timeIntervalSince1970: 1)
            )
        }
        return envelope
    }

    /// The loose-pair rows the record shows under the kind it names, as the Inspector asks for them.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID).filter(loosePairRows.contains)
    }

    func testAnAdoptOfSingleReadsShowsNoLoosePairRow() {
        let singles: [(String, ProvenanceEnvelope)] = [
            ("trimmed single reads", adopt(argvs: [singleTrim, ["salmon", "quant", "-r", "trim-singles/single1_trimmed.fq"]])),
            ("untrimmed single reads", adopt(argvs: [["salmon", "quant", "-l", "A", "-r", "inputs/single1.fastq.gz"]])),
        ]
        for (name, envelope) in singles {
            XCTAssertEqual(AffectedResults.kind(of: envelope), .rnaSeqPlanRun, "\(name): the kind is unchanged")
            XCTAssertEqual(shown(envelope), [], name)
        }
    }

    func testAnAdoptOfReadPairsStillShowsBothLoosePairRows() {
        let pairs: [(String, ProvenanceEnvelope)] = [
            ("a trimmed pair", adopt(argvs: [pairedTrim, ["salmon", "quant", "-1", "trim-pair1/pair1_R1_val_1.fq"]])),
            ("an untrimmed pair", adopt(argvs: [["salmon", "quant", "-1", "inputs/pair1_R1.fastq", "-2", "inputs/pair1_R2.fastq"]])),
            ("a record that names no read", adopt(argvs: [])),
            ("Stable 2026.11.14", adopt(app: "Lungfish 2026.11.14 (13927)", argvs: [pairedTrim])),
        ]
        for (name, envelope) in pairs {
            XCTAssertEqual(shown(envelope), loosePairRows, name)
        }
        XCTAssertEqual(shown(adopt(app: "Lungfish 2026.11.16 (14223)", argvs: [pairedTrim])), [], "a build with the fix")
    }
}
