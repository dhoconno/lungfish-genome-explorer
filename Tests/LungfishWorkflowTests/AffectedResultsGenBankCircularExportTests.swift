// AffectedResultsGenBankCircularExportTests.swift - The affected row of a GenBank file exported from a circular record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF8 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results), review W3A-3 Affected judgement and W3A-3-S1.
/// GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN: up to 15288, `lungfish convert` of a GenBank file to GenBank, which the app's
/// GenBank export runs on a copy of the open file, wrote a circular record as linear and a site across the origin, such as
/// `20^1`, as the two bases `join(20,1)`. A record shows the row when its input still holds its recorded digest, says
/// circular and holds a reversed span or the site `L^1` (case 1), or, without that input, when its output holds exactly
/// `join(L,1)` or `complement(join(L,1))` (case 2).
///
/// The new kind is read through ``AffectedResults/kind(of:)``, so the tests build where it does not exist yet.
final class AffectedResultsGenBankCircularExportTests: XCTestCase {
    private let rowID = "GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff8-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A one-record GenBank file of 20 bases whose LOCUS line says `topology`, with one `misc_feature` at each location.
    private func genBank(_ topology: String, _ locations: [String]) -> String {
        var text = "LOCUS       ring                      20 bp    DNA     \(topology)   SYN 04-DEC-2026\n"
        text += "FEATURES             Location/Qualifiers\n"
        text += "     source          1..20\n                     /mol_type=\"other DNA\"\n"
        for location in locations {
            text += "     misc_feature    \(location)\n                     /note=\"a feature\n                     here\"\n"
        }
        return text + "ORIGIN\n        1 acgtacgtac ggttaaccgg\n//\n"
    }

    /// The record of `lungfish convert` made by `app` of `ring.gb` in `folder` to GenBank with annotations, whose output
    /// holds `output`. The input holds `input` with its digest recorded, or is gone when `input` is nil.
    private func convertRecord(
        input: String?, output: String, folder: String = "in", app: String = "Lungfish 2026.11.23 (15288)"
    ) throws -> ProvenanceEnvelope {
        let inputFolder = root.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: inputFolder, withIntermediateDirectories: true)
        let inputURL = inputFolder.appendingPathComponent("ring-\(UUID().uuidString).gb")
        let outputURL = root.appendingPathComponent("out-\(UUID().uuidString).gb")
        try Data(output.utf8).write(to: outputURL)
        let bytes = Data((input ?? genBank("circular", ["20^1"])).utf8)
        if input != nil { try bytes.write(to: inputURL) }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish convert"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: [
            "inputFormat": .string("gb"), "toFormat": .string("genbank"), "includeAnnotations": .boolean(true),
        ])
        envelope.files = [
            ProvenanceFileDescriptor(path: inputURL.path, checksumSHA256: digest, fileSize: 1, format: nil, role: .input),
            ProvenanceFileDescriptor(path: outputURL.path, checksumSHA256: nil, fileSize: 1, format: nil, role: .output),
        ]
        return envelope
    }

    /// Whether the GenBank file the record names shows the row, under the kind the record names.
    private func shown(_ envelope: ProvenanceEnvelope) -> Bool {
        guard let kind = AffectedResults.kind(of: envelope) else { return false }
        return AffectedResults.rows(for: envelope, kind: kind).contains { $0.backlogID == rowID }
    }

    private var oldOutput: String { genBank("linear", ["join(20,1)"]) }

    func testTheRowNamesItsBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.firstBuild, 8, "c6ff746eb, the oldest commit of the LOCUS writer at aca14db9d")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks c456bab93")
        XCTAssertEqual(row.fixCommit, "c456bab93")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["c456bab93"], 17256)
        XCTAssertEqual(row.sentence, "If this GenBank file came from a circular record, the version that wrote it marked it as "
            + "linear and wrote any site across the origin, such as 20^1, as the two bases join(20,1).")
        XCTAssertEqual(row.whatToDo, "Convert the original GenBank file again, or open it and export it again, with this "
            + "version, which keeps the record circular and writes each feature as it was read.")
    }

    func testAConvertOfACircularInputThatHoldsAnOriginSiteShowsTheRow() throws {
        XCTAssertTrue(shown(try convertRecord(input: genBank("circular", ["20^1"]), output: oldOutput)), "case 1, 20^1")
        XCTAssertTrue(shown(try convertRecord(input: genBank("circular", ["complement(16..5)"]), output: genBank(
            "linear", ["complement(join(16..20,1..5))"]
        ))), "case 1, a reversed span on the circular record")
    }

    func testTheRowIsAbsentAfterTheFixOnALinearInputWithNoOriginFeatureOrWithNoJoinInTheOutput() throws {
        XCTAssertFalse(shown(try convertRecord(
            input: genBank("circular", ["20^1"]), output: oldOutput, app: "Lungfish 2026.12.1 (99999)"
        )), "after lastBuild")
        XCTAssertFalse(shown(try convertRecord(input: genBank("linear", ["join(20,1)"]), output: oldOutput)), "a linear input")
        XCTAssertFalse(shown(try convertRecord(input: genBank("circular", ["2..5", "8^9"]), output: genBank(
            "linear", ["2..5", "8^9"]
        ))), "no feature across the origin")
        XCTAssertFalse(shown(try convertRecord(input: nil, output: genBank("linear", ["join(16..20,1..5)", "2..5"]))),
                       "the input gone and no join(L,1) in the output")
    }

    func testWithoutTheInputAnOutputThatHoldsTheSitesPrintedFormShowsTheRow() throws {
        XCTAssertTrue(shown(try convertRecord(input: nil, output: oldOutput)), "case 2, join(20,1)")
        XCTAssertTrue(shown(try convertRecord(input: nil, output: genBank("linear", ["complement(join(20,1))"]))),
                      "case 2, complement(join(20,1))")
        XCTAssertTrue(shown(try convertRecord(input: genBank("circular", ["2..5"]), output: oldOutput).changingInput()),
                      "case 2, an input edited since the record")
        // The app's GenBank export runs convert on a copy of the open file that its own writer staged, already linear with
        // `join(20,1)` (`SequenceExportStaging.swift:16-21`), so that copy is not the input the person gave.
        XCTAssertTrue(shown(try convertRecord(
            input: oldOutput, output: oldOutput, folder: ".tmp/sequence-export-\(UUID().uuidString)"
        )), "case 2, the app's staged copy")
        XCTAssertFalse(shown(try convertRecord(input: nil, output: genBank("linear", ["join(19,1)", "join(20,2)"]))),
                       "a join that is not the site's printed form")
    }

    func testOnlyAGenBankToGenBankConvertWithAnnotationsNamesTheKind() throws {
        for (key, value) in [("inputFormat", ParameterValue.string("fasta")), ("toFormat", .string("fasta")),
                             ("includeAnnotations", .boolean(false))] {
            var envelope = try convertRecord(input: nil, output: oldOutput)
            var explicit: [String: ParameterValue] = [
                "inputFormat": .string("gb"), "toFormat": .string("genbank"), "includeAnnotations": .boolean(true),
            ]
            explicit[key] = value
            envelope.options = ProvenanceOptions(explicit: explicit)
            XCTAssertFalse(shown(envelope), "\(key) \(value)")
        }
    }
}

private extension ProvenanceEnvelope {
    /// This record with its input's bytes changed after the record was written.
    func changingInput() throws -> ProvenanceEnvelope {
        let input = try XCTUnwrap(files.first { $0.role == .input })
        try Data("LOCUS       edited 20 bp    DNA     circular\n//\n".utf8).write(to: URL(fileURLWithPath: input.path))
        return self
    }
}
