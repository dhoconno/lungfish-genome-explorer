// AffectedResultsRNASeqAnimalColumnTests.swift - The affected row of a bulk export that kept each animal under another column
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN (ruling o182 BIO-UNDER-RATED, section 9, lane ANIMAL). From 224e7e981 (13317) a bulk export
/// wrote a sheet's donor, subject or individual column into `samples.tsv`, and no build up to Stable 2026.11.27 (18228) read the
/// animal from it, so two columns of one animal in a level of a tested factor counted as two animals in its R scripts. The row
/// shows on a bulk export whose `samples.tsv` names no animal in its animal column and repeats one, in a level of a contrasted
/// factor, under the first of donor, subject and individual that names one, when the design holds neither animal nor that
/// column. Rows A and D and the uncompared-level row read the animal column only, so no export shows two of these sentences.
///
/// The kind is read by raw value, so the tests build before it exists.
final class AffectedResultsRNASeqAnimalColumnTests: RNASeqExportTestCase {
    private static let stable27 = "Lungfish 2026.11.27 (18228)"
    private static let exportName = "RNA-seq export"
    private let rowID = "RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN"
    private let bulkRow = "RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE"
    private let otherLevelRow = "RNASEQ-EXPORT-REPEATED-COLUMNS-UNCOMPARED-LEVEL"

    private typealias Made = (envelope: ProvenanceEnvelope, folder: URL)

    /// An export folder holding `samples.tsv`, `counts.tsv` and a record in the shape `RNASeqExport.run` writes, the comparison in
    /// the resolved options and the folder as `output`, as `AffectedResultsAFF4Tests` makes one.
    private func exportFolder(
        _ name: String, app: String = stable27, design: [String], contrasts: [String], minimumAnimals: Int? = nil, sheet: [[String]]
    ) throws -> Made {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (sheet.map { $0.joined(separator: "\t") }.joined(separator: "\n") + "\n")
            .write(to: folder.appendingPathComponent("samples.tsv"), atomically: true, encoding: .utf8)
        let samples = sheet.dropFirst().map { $0[0] }
        let counts = [(["gene_id"] + samples).joined(separator: "\t")] + ["G1", "G2"].map { ([$0] + samples.map { _ in "5" }).joined(separator: "\t") }
        try (counts.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("counts.tsv"), atomically: true, encoding: .utf8)
        var resolved: [String: ParameterValue] = [
            "design": .array(design.map(ParameterValue.string)), "contrasts": .array(contrasts.map(ParameterValue.string)),
            "batch": .string("none"), "batchCorrection": .string("none"),
        ]
        if let minimumAnimals { resolved["minimumAnimals"] = .integer(minimumAnimals) }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = Self.exportName
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: ["output": .file(folder)], resolvedDefaults: resolved)
        return (envelope, folder)
    }

    /// The rows the folder's record shows, as the Inspector asks for them.
    private func shown(_ made: Made) -> [String] {
        guard let kind = AffectedResults.kind(of: made.envelope) else { return [] }
        return AffectedResults.rows(for: made.envelope, kind: kind, recordFolder: made.folder).map(\.backlogID)
    }

    /// The sim7 layout as an export writes it from a sheet that keeps each animal under `column`: A1 to A6 each give a column
    /// of the label T and one of B, A1 to A3 in ctl and A4 to A6 in trt, and the animal column blank. `animal` fills it.
    private func sim7(under column: String, animal: (Int) -> String = { _ in "" }) -> [[String]] {
        [["sample_id", "animal", "species", "origin", "group", "runs", "ct", "cond", column, "route", "reference_set"]]
            + (1...6).flatMap { index in
                ["T", "B"].enumerated().map { offset, label in
                    let row = 2 * index - 1 + offset
                    return ["s\(row)", animal(row), "", "", "", "", label, index <= 3 ? "ctl" : "trt", "A\(index)", "r", "Not recorded"]
                }
            }
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds, [try XCTUnwrap(AffectedResultKind(rawValue: "rnaSeqBulkExportAnimalInOtherColumn"))])
        XCTAssertEqual(row.firstBuild, 13317, "224e7e981 wrote the sheet's other columns into samples.tsv")
        XCTAssertEqual(row.lastBuild, 18228, "Stable 2026.11.27, the newest published build, lacks the fix")
        XCTAssertEqual(row.fixCommit, "50596be36", "lane ANIMAL's fix as it landed, 50596be36dda1d9bc3c2c02ee1061b4de8750eb6")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["50596be36"], 18251, "git rev-list --count 50596be36")
        XCTAssertEqual(row.sentence, "This export's sample sheet left animal blank and kept each animal under donor, subject or "
            + "individual, where one animal gives two or more columns to a level of a factor the export tests, so the version "
            + "that wrote these R scripts counted each column as an animal, their p values run too low and the gene lists they "
            + "make can hold many false genes.")
        XCTAssertEqual(row.whatToDo, "Export again with this version, which reads the animal from that column and says what to "
            + "change, then run the new scripts.")
        let ids = AffectedResults.rows.map(\.backlogID)
        XCTAssertEqual(ids.firstIndex(of: rowID), ids.firstIndex(of: otherLevelRow).map { $0 + 1 }, "right after the uncompared-level row")
    }

    func testASheetThatKeepsEachAnimalUnderDonorSubjectOrIndividualShowsTheRowInItsBuildsOnly() throws {
        for column in ["donor", "subject", "individual"] {
            for app in [Self.stable27, "Lungfish 2026.11.10 (13603)", "Lungfish 2026.11.23 (15288)", "Lungfish 2026.11.25 (18076)"] {
                let made = try exportFolder("\(column)-\(app.hashValue)", app: app, design: ["ct", "cond"], contrasts: ["cond:trt:ctl"],
                                            sheet: sim7(under: column))
                XCTAssertEqual(AffectedResults.kind(of: made.envelope)?.rawValue, "rnaSeqExport", app)
                XCTAssertEqual(shown(made), [rowID], "\(column) at \(app)")
            }
            for app in ["Lungfish 2026.11.9 (13300)", "Lungfish 2026.11.27 (dev)"] {
                let made = try exportFolder("\(column)-out-\(app.hashValue)", app: app, design: ["ct", "cond"], contrasts: ["cond:trt:ctl"],
                                            sheet: sim7(under: column))
                XCTAssertEqual(shown(made), [], "\(column) at \(app)")
            }
        }
    }

    func testAComparisonWithinEachAnimalTheColumnInTheDesignOrAPseudobulkRecordShowsNoRow() throws {
        XCTAssertEqual(shown(try exportFolder("within", design: ["ct"], contrasts: ["ct:B:T"], sheet: sim7(under: "donor"))), [])
        XCTAssertEqual(shown(try exportFolder("in-design", design: ["donor", "cond"], contrasts: ["cond:trt:ctl"], sheet: sim7(under: "donor"))), [])
        XCTAssertEqual(shown(try exportFolder("pseudobulk", design: ["ct", "cond"], contrasts: ["cond:trt:ctl"], minimumAnimals: 3,
                                              sheet: sim7(under: "donor"))), [], "a pseudobulk export reads the animal column only")
        XCTAssertEqual(shown(try exportFolder("Donor", design: ["ct", "cond"], contrasts: ["cond:trt:ctl"], sheet: sim7(under: "Donor"))), [],
                       "Donor is not donor, as the sheet reader matches animal")
    }

    /// A9 gives two columns to C, which group:T:B does not compare, and every level of a tested factor enters the noise estimate.
    func testARepeatInALevelNoContrastComparesShowsTheRow() throws {
        let animals = ["A1", "A2", "A3", "A4", "A5", "A6", "A7", "A8", "A9", "A9"]
        let groups = ["B", "B", "B", "T", "T", "T", "C", "C", "C", "C"]
        let sheet = [["sample_id", "animal", "group", "donor"]] + animals.indices.map { ["s\($0 + 1)", "", groups[$0], animals[$0]] }
        XCTAssertEqual(shown(try exportFolder("other", design: ["group"], contrasts: ["group:T:B"], sheet: sheet)), [rowID])
        let once = sheet.enumerated().map { index, line in index == 10 ? [line[0], line[1], line[2], "A10"] : line }
        XCTAssertEqual(shown(try exportFolder("other-once", design: ["group"], contrasts: ["group:T:B"], sheet: once)), [])
    }

    /// The rule reads the animal column first, so a sheet in which it names an animal keeps the older rows and never this one.
    func testAnAnimalColumnThatNamesAnAnimalKeepsTheOlderRowsAndNeverThisOne() throws {
        let both = try exportFolder("both", app: "Lungfish 2026.11.23 (15288)", design: ["ct", "cond"], contrasts: ["cond:trt:ctl"],
                                    sheet: sim7(under: "donor", animal: { "A\(($0 + 1) / 2)" }))
        XCTAssertEqual(shown(both), [bulkRow])
        let own = try exportFolder("own", design: ["ct", "cond"], contrasts: ["cond:trt:ctl"], sheet: sim7(under: "donor", animal: { "N\($0)" }))
        XCTAssertEqual(shown(own), [], "the animal column names a new animal for each column, and the rule reads it first")
    }
}
