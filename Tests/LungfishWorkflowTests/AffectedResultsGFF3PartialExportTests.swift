// AffectedResultsGFF3PartialExportTests.swift - The affected row of a GenBank file exported from a GFF3 partial CDS (C-TOPO-AFF)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane C-TOPO-AFF, review C-GFF3 ruling 4 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results).
/// GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE: up to 18076, `lungfish convert` of a bundle to GenBank, which the app's sequence
/// export runs too, wrote a GFF3 CDS that is partial at one end as complete, with no `<` or `>`, and one whose first whole
/// codon starts at its second or third base with no `/codon_start`. The old file keeps a trace of the first fault, the GFF3
/// attribute names `partial`, `start_range` and `end_range` printed as qualifiers (`P-GFF3.md`, the exported lines), so a
/// record shows the row when its output file holds a CDS with one of them and no mark in its location.
///
/// The new kind is read through ``AffectedResults/kind(of:)``, so the tests build where it does not exist yet.
final class AffectedResultsGFF3PartialExportTests: XCTestCase {
    private let rowID = "GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("gff3partial-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// A one-record GenBank file of 100 bases with `features` as its FEATURES lines, each given with its own qualifier lines.
    private func genBank(_ features: String) -> String {
        "LOCUS       probe1                   100 bp    DNA     linear   SYN 04-DEC-2026\n"
            + "FEATURES             Location/Qualifiers\n     source          1..100\n"
            + "                     /mol_type=\"other DNA\"\n" + features
            + "ORIGIN\n        1 gatgaaagct tggcgtaacg gattcacgta cgtacgtacg tacgtacgta cgtacgtacg tacgtacgta cgtacgtacg\n"
            + "       81 tacgtacgta cgtacgtacg\n//\n"
    }

    /// The CDS lines the build before the fix wrote for a GFF3 CDS that is partial at its 5' end (`P-GFF3.md`, cds1).
    private let oldCDS = """
         CDS             1..25
                         /ID="cds1"
                         /Name="cds1"
                         /partial="true"
                         /product="probe protein cds1"
                         /start_range=".,1"

    """

    /// The record of `lungfish convert` of a bundle to GenBank with annotations, whose output holds `output` (none when nil).
    private func convertRecord(
        output: String?, app: String = "Lungfish 2026.11.25 (18076)", inputFormat: String = "lungfishref",
        toFormat: String = "genbank", includeAnnotations: Bool = true
    ) throws -> ProvenanceEnvelope {
        let outputURL = root.appendingPathComponent("out-\(UUID().uuidString).gb")
        if let output { try Data(output.utf8).write(to: outputURL) }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = "lungfish convert"
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: [
            "inputFormat": .string(inputFormat), "toFormat": .string(toFormat), "includeAnnotations": .boolean(includeAnnotations),
        ])
        envelope.files = [
            ProvenanceFileDescriptor(
                path: root.appendingPathComponent("Source.lungfishref").path, checksumSHA256: nil, fileSize: 1, format: nil,
                role: .input
            ),
            ProvenanceFileDescriptor(path: outputURL.path, checksumSHA256: nil, fileSize: 1, format: nil, role: .output),
        ]
        return envelope
    }

    /// Whether the GenBank file the record names shows the row, under the kind the record names.
    private func shown(_ envelope: ProvenanceEnvelope) -> Bool {
        guard let kind = AffectedResults.kind(of: envelope) else { return false }
        return AffectedResults.rows(for: envelope, kind: kind).contains { $0.backlogID == rowID }
    }

    func testAnOldExportOfAGFF3PartialCDSShowsTheRow() throws {
        XCTAssertTrue(shown(try convertRecord(output: genBank(oldCDS))), "a partial CDS with no < or > and its GFF3 attributes")
        let atTheEnd = """
             CDS             complement(69..100)
                             /ID="cds3"
                             /end_range="100,."
                             /product="probe protein cds3"

        """
        XCTAssertTrue(shown(try convertRecord(output: genBank(atTheEnd))), "end_range alone, on the minus strand")
        let partialOnly = """
             CDS             join(1..25,31..60)
                             /partial="true"

        """
        XCTAssertTrue(shown(try convertRecord(output: genBank(partialOnly))), "partial=true alone, on a join")
    }

    func testTheAppsExportOfAnOldBundleShowsTheRowToo() throws {
        // The app's sequence export runs `convert` (`SequenceExportRoute.swift:50`), so its record has the same root.
        var envelope = try convertRecord(output: genBank(oldCDS))
        envelope.argv = ["/Applications/Lungfish.app/Contents/MacOS/lungfish-cli", "convert", "Source.lungfishref"]
        XCTAssertTrue(shown(envelope))
    }

    func testTheRowIsAbsentAfterTheFixOrWhenTheOutputHoldsTheMarkOrNoGFF3Attribute() throws {
        XCTAssertFalse(shown(try convertRecord(output: genBank(oldCDS), app: "Lungfish 2026.12.1 (99999)")), "after lastBuild")
        let marked = oldCDS.replacingOccurrences(of: "1..25", with: "<1..25")
        XCTAssertFalse(shown(try convertRecord(output: genBank(marked))), "the mark is in the location")
        let plain = """
             CDS             1..25
                             /product="probe protein cds1"
                             /codon_start=1

        """
        XCTAssertFalse(shown(try convertRecord(output: genBank(plain))), "a CDS with no partial attribute")
        let gene = oldCDS.replacingOccurrences(of: "CDS", with: "gene")
        XCTAssertFalse(shown(try convertRecord(output: genBank(gene))), "a feature that is not a CDS")
        XCTAssertFalse(shown(try convertRecord(output: nil)), "an output that is gone")
    }

    func testOnlyABundleToGenBankConvertWithAnnotationsNamesTheKind() throws {
        XCTAssertFalse(shown(try convertRecord(output: genBank(oldCDS), inputFormat: "gb")), "the input is a GenBank file")
        XCTAssertFalse(shown(try convertRecord(output: genBank(oldCDS), toFormat: "fasta")), "the output is not GenBank")
        XCTAssertFalse(shown(try convertRecord(output: genBank(oldCDS), includeAnnotations: false)), "no annotations written")
    }

    func testABundleExportShowsOnlyItsOwnRow() throws {
        // The circular row reads a GenBank input, so a bundle export that holds a join(L,1) shows only the partial row.
        let envelope = try convertRecord(output: genBank(oldCDS + "     misc_feature    join(100,1)\n"))
        let kind = try XCTUnwrap(AffectedResults.kind(of: envelope), "the record names a kind")
        XCTAssertEqual(AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID), [rowID])
    }

    /// A CDS as the writer prints it: key at column 6, the location from column 22 and wrapped over `location`, then one line
    /// for each qualifier from column 22.
    private func cds(_ location: [String], _ qualifiers: [String]) -> String {
        let pad = String(repeating: " ", count: 21)
        let first = "     CDS" + String(repeating: " ", count: 13) + location[0]
        return ([first] + location.dropFirst().map { pad + $0 } + qualifiers.map { pad + $0 }).joined(separator: "\n") + "\n"
    }

    /// The scan reads a location that wraps over lines, a quoted note that holds a qualifier's name, and each feature on its own.
    func testTheScanReadsWrappedLocationsQuotedNotesAndEachFeatureOnItsOwn() throws {
        let partial = ["/partial=\"true\""]
        let markOnTheSecondLine = cds(["join(1..25,", "<31..60)"], partial)
        XCTAssertFalse(shown(try convertRecord(output: genBank(markOnTheSecondLine))), "the mark is in the wrapped location")
        let unmarkedWrapped = cds(["join(1..25,", "31..60)"], partial)
        XCTAssertTrue(shown(try convertRecord(output: genBank(unmarkedWrapped))), "no mark on either line of the location")
        let note = cds(["1..25"], ["/note=\"a first line", "/partial=\"true\" is only text\""])
        XCTAssertFalse(shown(try convertRecord(output: genBank(note))), "a name inside a quoted note is text")
        let twoCDS = cds(["<1..25"], partial) + cds(["31..60"], partial)
        XCTAssertTrue(shown(try convertRecord(output: genBank(twoCDS))), "the second CDS is unmarked though the first is marked")
    }

    func testTheRowNamesItsBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertNil(row.firstBuild, "unsettled, as the rows of docs/reports/2026.11.24-technical.md are")
        XCTAssertEqual(row.lastBuild, 18076, "Preview 2026.11.25 lacks 423642d75")
        XCTAssertEqual(row.fixCommit, "423642d75")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["423642d75"], 18098)
        XCTAssertEqual(row.sentence, "If this GenBank file was made from a bundle whose annotations came from a GFF3 or GTF file, "
            + "a CDS that is partial at one end was written as complete, and a CDS whose first whole codon starts at its "
            + "second or third base was written without /codon_start, so it reads in the wrong frame.")
        XCTAssertEqual(row.whatToDo, "Export the bundle to GenBank again with this version, after you import the GFF3 file "
            + "again and remove the old track if a CDS has several lines in that file.")
    }
}
