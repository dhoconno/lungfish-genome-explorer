// AffectedResultsAFF4Tests.swift - The affected rows of the RNA-seq export scripts and of a broader BLAST name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// Lane AFF4 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results). One row for each result fault the brief names, each
/// shown only on the results the fault could reach.
///
/// - RNASEQ-PSEUDOBULK-ANIMAL-NOT-MODELED (ruling BIO-A row A): an `RNA-seq export` folder whose record names `minimumAnimals`,
///   where one animal of its `samples.tsv` gives two or more rows to a level a contrast compares, builds 13317 to 15288.
/// - RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE (row D, ruling RNX-adjudication): the bulk twin, where `animal` is not a design term.
/// - RNASEQ-EXPORT-COMBAT-SEQ-MODEL, RNASEQ-EXPORT-FILTER-LAST-TERM and RNASEQ-EXPORT-R-NAME-EDGES (ruling BIO-C): the R1 and
///   R3 faults of the exported scripts, read from the record, `samples.tsv` and `counts.tsv`, builds 13317 to 15288.
/// - BLAST-NOTAXID-CONTAINMENT (BIO-A row B): a saved BLAST badge, builds up to 15288, only where a `blast-verifications`
///   folder is.
///
/// New kinds are read by raw value, so the tests build where they do not exist yet.
final class AffectedResultsAFF4Tests: RNASeqExportTestCase {
    private static let preview23 = "Lungfish 2026.11.23 (15288)"
    /// The root workflow name `RNASeqExport.run` writes (`RNASeqExportFolder.swift:113`).
    private static let exportName = "RNA-seq export"
    private let animalRow = "RNASEQ-PSEUDOBULK-ANIMAL-NOT-MODELED"
    private let bulkRow = "RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE"
    private let comBatRow = "RNASEQ-EXPORT-COMBAT-SEQ-MODEL"
    private let filterRow = "RNASEQ-EXPORT-FILTER-LAST-TERM"
    private let namesRow = "RNASEQ-EXPORT-R-NAME-EDGES"
    private let blastRow = "BLAST-NOTAXID-CONTAINMENT"
    private var newRows: [String] { [animalRow, bulkRow, comBatRow, filterRow, namesRow, blastRow] }

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), "the kind \(raw)")
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id)
    }

    private typealias Made = (envelope: ProvenanceEnvelope, folder: URL)

    /// An export folder holding `samples.tsv`, `counts.tsv` and the record `RNASeqExport.run` writes, in its shape: the
    /// comparison in the resolved options and the folder as `output` (`RNASeqExportFolder.swift:95-114`).
    private func exportFolder(
        _ name: String, app: String = preview23, workflow: String = exportName, design: [String], contrasts: [String],
        batch: String = "none", batchCorrection: String = "none", minimumAnimals: Int? = nil, sheet: [[String]],
        geneIDs: [String] = ["G1", "G2"]
    ) throws -> Made {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (sheet.map { $0.joined(separator: "\t") }.joined(separator: "\n") + "\n")
            .write(to: folder.appendingPathComponent("samples.tsv"), atomically: true, encoding: .utf8)
        let samples = sheet.dropFirst().map { $0[0] }
        let counts = [(["gene_id"] + samples).joined(separator: "\t")]
            + geneIDs.map { ([$0] + samples.map { _ in "5" }).joined(separator: "\t") }
        try (counts.joined(separator: "\n") + "\n")
            .write(to: folder.appendingPathComponent("counts.tsv"), atomically: true, encoding: .utf8)
        var resolved: [String: ParameterValue] = [
            "design": .array(design.map(ParameterValue.string)), "contrasts": .array(contrasts.map(ParameterValue.string)),
            "batch": .string(batch), "batchCorrection": .string(batchCorrection),
        ]
        if let minimumAnimals { resolved["minimumAnimals"] = .integer(minimumAnimals) }
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.options = ProvenanceOptions(explicit: ["output": .file(folder)], resolvedDefaults: resolved)
        return (envelope, folder)
    }

    /// The rows the folder's record shows, as the Inspector asks for them: the kind its record names, then the rows read with
    /// the folder that holds the record (`ProvenanceInspectorViewModel.swift:568-581`).
    private func shown(_ made: Made) -> [String] {
        guard let kind = AffectedResults.kind(of: made.envelope) else { return [] }
        return AffectedResults.rows(for: made.envelope, kind: kind, recordFolder: made.folder).map(\.backlogID)
    }

    /// The sheet of the saved X1-7 folders (`rulings/tmp-W2-X1-7-F1/E3r/samples.tsv`): six animals of two columns each, `ct` T
    /// and B, and `cond` by animal, ctl for A1 to A3 and trt for A4 to A6.
    private let twoLabelSheet: [[String]] = [["sample_id", "animal", "species", "origin", "group", "runs", "ct", "cond", "route", "reference_set"]]
        + (1...6).flatMap { animal in
            ["T", "B"].enumerated().map { index, label in
                ["s\(2 * animal - 1 + index)", "A\(animal)", "", "", "", "", label, animal <= 3 ? "ctl" : "trt", "r", "Not recorded"]
            }
        }

    // MARK: - Row A, RNASEQ-PSEUDOBULK-ANIMAL-NOT-MODELED

    func testThePseudobulkAnimalRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row(animalRow)
        XCTAssertEqual(row.kinds, [try kind("rnaSeqPseudobulkExportAnimalTwice")])
        XCTAssertEqual(row.firstBuild, 13317, "224e7e981, the export's templates")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks d1206913d")
        XCTAssertEqual(row.fixCommit, "36c663422", "the last code commit of X1-7F after d1206913d")
        XCTAssertEqual(row.sentence, "An animal gives two or more columns to a level this export compares, and the version that "
            + "wrote these R scripts counted each column as an animal, so the gene lists they make can hold many false genes.")
        XCTAssertEqual(row.whatToDo, "Make a pseudobulk of one label at a time, export each with this version, and run its "
            + "scripts again.")
    }

    func testATwoLabelPseudobulkComparedByConditionShowsTheAnimalRowInItsBuildsOnly() throws {
        for app in [Self.preview23, "Lungfish 2026.11.10 (13603)", "Lungfish 2026.11.21 (15190)"] {
            let made = try exportFolder("pb-\(app.hashValue)", app: app, design: ["ct", "cond"], contrasts: ["cond:trt:ctl"],
                                        minimumAnimals: 3, sheet: twoLabelSheet)
            XCTAssertEqual(AffectedResults.kind(of: made.envelope)?.rawValue, "rnaSeqExport", app)
            XCTAssertTrue(shown(made).contains(animalRow), app)
            XCTAssertFalse(shown(made).contains(bulkRow), "a pseudobulk export never shows the bulk row, \(app)")
        }
        for app in ["Lungfish 2026.11.9 (13300)", "Lungfish 2026.11.25 (17400)", "Lungfish 2026.11.23 (dev)"] {
            let made = try exportFolder("out-\(app.hashValue)", app: app, design: ["ct", "cond"], contrasts: ["cond:trt:ctl"],
                                        minimumAnimals: 3, sheet: twoLabelSheet)
            XCTAssertEqual(shown(made), [], app)
        }
    }

    func testAPseudobulkComparedByLabelOrABulkComparedWithinAnimalsShowsNoAnimalRow() throws {
        // Each animal gives one T and one B column, so a contrast of ct gives each animal one column a level.
        let byLabel = try exportFolder("label", design: ["ct"], contrasts: ["ct:B:T"], minimumAnimals: 3, sheet: twoLabelSheet)
        XCTAssertEqual(shown(byLabel), [])
        let bulk = try exportFolder("bulk", design: ["ct"], contrasts: ["ct:B:T"], sheet: twoLabelSheet)
        XCTAssertEqual(shown(bulk), [])
        // Another root with the same folder names no kind.
        let other = try exportFolder("import", workflow: "RNA-seq import", design: ["ct", "cond"], contrasts: ["cond:trt:ctl"],
                                     minimumAnimals: 3, sheet: twoLabelSheet)
        XCTAssertEqual(shown(other), [])
    }

    // MARK: - Row D, RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE

    func testTheBulkAnimalRowNamesItsKindBuildsAndWords() throws {
        let row = try row(bulkRow)
        XCTAssertEqual(row.kinds, [try kind("rnaSeqBulkExportAnimalTwice")])
        XCTAssertEqual(row.firstBuild, 13317, "224e7e981 wrote the animal of a bulk sample into samples.tsv")
        XCTAssertEqual(row.lastBuild, 15288)
        XCTAssertEqual(row.sentence, "An animal gives two or more columns to a level this export compares and animal is not in "
            + "its design, so the version that wrote these R scripts counted each column as an animal and the gene lists they make "
            + "can hold many false genes.")
        XCTAssertEqual(row.whatToDo, "Add animal to the design if you compare levels within each animal, or else use a result with "
            + "one column of each animal in each level you compare, such as one that holds one tissue or time point, then export "
            + "again with this version and run the new scripts.")
    }

    /// The writer's own folder: a bulk result of two tissues of each animal, compared by condition, exports at the base with no
    /// words (RNX-adjudication question 1), and its record, read as Preview 2026.11.23's, shows the bulk row.
    func testABulkExportOfTwoTissuesAnAnimalComparedByConditionShowsTheBulkRow() throws {
        let result = try animalsResult("bulk", animalColumns([("B", ["A1", "A2", "A3", "A4"]), ("T", ["A1", "A2", "A3", "A4"])]),
                                       kind: .quantified)
        let sheet = root.appendingPathComponent("sheet.tsv")
        let byAnimal = ["A1": "ctl", "A2": "ctl", "A3": "trt", "A4": "trt"]
        let lines = ["sample\tcond"] + byAnimal.keys.sorted().flatMap { animal in
            ["B", "T"].map { "\(animal)_\($0)\t\(byAnimal[animal] ?? "")" }
        }
        try (lines.joined(separator: "\n") + "\n").write(to: sheet, atomically: true, encoding: .utf8)
        func exported(_ name: String, _ contrast: RNASeqExportSettings.Contrast) throws -> Made {
            let out = root.appendingPathComponent(name, isDirectory: true)
            try RNASeqExport.run(
                results: [result], sheet: sheet, settings: RNASeqExportSettings(design: ["group", "cond"], contrasts: [contrast]),
                output: out, argv: ["lungfish-cli", "rnaseq", "export"])
            var record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: out))
            record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: Self.preview23)
            return (record, out)
        }
        // Compared by tissue, each animal gives one column to each level.
        let byTissue = try exported("by-tissue", .init(factor: "group", numerator: "T", denominator: "B"))
        XCTAssertFalse(shown(byTissue).contains(bulkRow), "\(shown(byTissue))")
        // Lane RNX's export refuses the comparison by condition, so the folder a build before it wrote is the by-tissue
        // folder, the same samples.tsv, whose record names that contrast.
        var defaults = byTissue.envelope.options.resolvedDefaults
        defaults["contrasts"] = .array([.string("cond:trt:ctl")])
        var byCondition = byTissue
        byCondition.envelope.options = ProvenanceOptions(explicit: byTissue.envelope.options.explicit, resolvedDefaults: defaults)
        XCTAssertEqual(AffectedResults.kind(of: byCondition.envelope)?.rawValue, "rnaSeqExport")
        XCTAssertTrue(shown(byCondition).contains(bulkRow), "\(shown(byCondition))")
        XCTAssertFalse(shown(byCondition).contains(animalRow))
    }

    func testABulkExportWithAnimalInItsDesignOrNoAnimalShowsNoBulkRow() throws {
        let inDesign = try exportFolder("in-design", design: ["animal", "ct", "cond"], contrasts: ["cond:trt:ctl"], sheet: twoLabelSheet)
        XCTAssertFalse(shown(inDesign).contains(bulkRow))
        let blank = twoLabelSheet.enumerated().map { index, line in index == 0 ? line : [line[0], ""] + line.dropFirst(2) }
        let noAnimal = try exportFolder("no-animal", design: ["ct", "cond"], contrasts: ["cond:trt:ctl"], sheet: blank)
        XCTAssertEqual(shown(noAnimal), [])
        let before = try exportFolder("before", app: "Lungfish 2026.11.9 (13300)", design: ["ct", "cond"],
                                      contrasts: ["cond:trt:ctl"], sheet: twoLabelSheet)
        XCTAssertEqual(shown(before), [])
    }

    // MARK: - RNASEQ-EXPORT-REPEATED-COLUMNS-UNCOMPARED-LEVEL (ruling AFF9)

    /// Ruling AFF9 Q3. The scripts let every column into the estimate of the noise, so an animal that gives two or more columns
    /// to a level no contrast compares makes the gene lists hold false genes, which rows A and D, reading compared levels only,
    /// never showed (lane RREP's 87f791ec3). The kind is named only where neither row A nor row D is.
    private let otherLevelRow = "RNASEQ-EXPORT-REPEATED-COLUMNS-UNCOMPARED-LEVEL"

    /// ctl A1 to A4, trt A5 to A8, and four columns of O3 in `oth`, which `cond:trt:ctl` does not compare (ruling AFF9 Q3).
    private let otherLevelSheet: [[String]] = [["sample_id", "animal", "cond"]]
        + (1...8).map { ["s\($0)", "A\($0)", $0 <= 4 ? "ctl" : "trt"] } + (9...12).map { ["s\($0)", "O3", "oth"] }

    func testTheUncomparedLevelRowNamesItsKindBuildsFixAndWords() throws {
        let row = try row(otherLevelRow)
        XCTAssertEqual(row.kinds, [try kind("rnaSeqExportAnimalTwiceOtherLevel")])
        XCTAssertEqual(row.firstBuild, 13317, "224e7e981 wrote the animal into samples.tsv with no repeat rule")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks 87f791ec3")
        XCTAssertEqual(row.fixCommit, "87f791ec3")
        XCTAssertEqual(row.sentence, "An animal gives two or more columns to a level that no comparison of this export names, and "
            + "the version that wrote these R scripts let those columns into its estimate of the noise, so the gene lists they make "
            + "can hold many false genes.")
        XCTAssertEqual(row.whatToDo, "Use a result with one column of each animal in each level of the factor you compare, such as "
            + "one tissue or time point, then export again with this version and run the new scripts.")
        let ids = AffectedResults.rows.map(\.backlogID)
        XCTAssertEqual(ids.firstIndex(of: otherLevelRow), ids.firstIndex(of: bulkRow).map { $0 + 1 }, "right after row D")
    }

    func testFourColumnsOfOneAnimalInAnUncomparedLevelShowTheRowAndNotRowD() throws {
        let made = try exportFolder("other-level", design: ["cond"], contrasts: ["cond:trt:ctl"], sheet: otherLevelSheet)
        let kinds = AffectedResults.narrowerKindsOfAnRNASeqExport(made.envelope, recordFolder: made.folder)
        XCTAssertTrue(kinds.contains(try kind("rnaSeqExportAnimalTwiceOtherLevel")), "\(kinds)")
        XCTAssertFalse(kinds.contains(.rnaSeqBulkExportAnimalTwice))
        XCTAssertEqual(shown(made), [otherLevelRow])
        let inDesign = try exportFolder("other-level-animal", design: ["animal", "cond"], contrasts: ["cond:trt:ctl"],
                                        sheet: otherLevelSheet)
        XCTAssertEqual(AffectedResults.narrowerKindsOfAnRNASeqExport(inDesign.envelope, recordFolder: inDesign.folder), [],
                       "animal in the design holds neither kind")
        let pseudobulk = try exportFolder("other-level-pb", design: ["cond"], contrasts: ["cond:trt:ctl"], minimumAnimals: 3,
                                          sheet: otherLevelSheet)
        XCTAssertEqual(shown(pseudobulk), [otherLevelRow], "a pseudobulk record")
        let later = try exportFolder("other-level-later", app: "Lungfish 2026.11.25 (17400)", design: ["cond"],
                                     contrasts: ["cond:trt:ctl"], sheet: otherLevelSheet)
        XCTAssertEqual(shown(later), [], "a build with the fix")
    }

    func testAnExportShowsAtMostOneAnimalSentenceAndACleanOneNone() throws {
        let both = try exportFolder("other-and-d", design: ["cond"], contrasts: ["cond:trt:ctl"],
                                    sheet: otherLevelSheet + [["s13", "A1", "ctl"]])
        XCTAssertEqual(shown(both), [bulkRow], "row D alone where a compared level holds A1 twice")
        let compared = try exportFolder("other-compared", design: ["cond"], contrasts: ["cond:trt:ctl", "cond:oth:ctl"],
                                        sheet: otherLevelSheet)
        XCTAssertEqual(shown(compared), [bulkRow], "oth is compared, so row D")
        let once = otherLevelSheet.enumerated().map { index, line in index > 9 ? [line[0], "O\(index)", line[2]] : line }
        let clean = try exportFolder("other-once", design: ["cond"], contrasts: ["cond:trt:ctl"], sheet: once)
        XCTAssertEqual(shown(clean), [], "one column of each animal in oth")
        let blank = otherLevelSheet.enumerated().map { index, line in index > 8 ? [line[0], "", line[2]] : line }
        XCTAssertEqual(shown(try exportFolder("other-blank", design: ["cond"], contrasts: ["cond:trt:ctl"], sheet: blank)), [])
    }

    // MARK: - The R1 and R3 rows (ruling BIO-C)

    func testTheThreeScriptRowsNameTheirKindsBuildsFixesAndWords() throws {
        let expected: [(id: String, kind: String, fix: String, sentence: String, whatToDo: String)] = [
            (comBatRow, "rnaSeqExportComBatSeq", "0c6347b1c",
             "This export set batch correction to ComBat-seq, and the version that wrote its R scripts shielded only the last "
                + "design column from that step and then left the batch out of the model, so their p values run too low and a "
                + "comparison of another column can lose most of its genes.",
             "Export the result again with this version and run the new scripts."),
            (filterRow, "rnaSeqExportFilterOnLastTerm", "2a123290d",
             "A contrast of this export tests a column that is not the last design column and has a smaller group than that "
                + "column, and the version that wrote its R scripts filtered genes on the last column, so genes changed only in "
                + "that smaller group could be missing from the edgeR, limma voom and dream tables.",
             "Export the result again with this version and run the new edgeR, limma and dream script."),
            (namesRow, "rnaSeqExportNameEdges", "b6df64113",
             "If two design columns join with their levels into one name, such as a with bc and ab with c, two contrasts differ "
                + "only in capital letters, sva ran on a sheet with a column named like SV1, or gene ids start with 0, the version "
                + "that wrote these R scripts could put one comparison's numbers under another's name or give genes a wrong id.",
             "Export the result again with this version and run the new scripts."),
        ]
        for item in expected {
            let row = try row(item.id)
            XCTAssertEqual(row.kinds, [try kind(item.kind)], item.id)
            XCTAssertEqual(row.firstBuild, 13317, "\(item.id): 224e7e981 wrote the scripts and the record")
            XCTAssertEqual(row.lastBuild, 15288, item.id)
            XCTAssertEqual(row.fixCommit, item.fix, item.id)
            XCTAssertEqual(row.sentence, item.sentence, item.id)
            XCTAssertEqual(row.whatToDo, item.whatToDo, item.id)
        }
    }

    /// One column a level and the tested factor last, so only the case under test can show a row.
    private let plainSheet: [[String]] = [["sample_id", "animal", "a", "b", "cond"]]
        + (1...6).map { ["s\($0)", "A\($0)", $0 <= 2 ? "y" : "x", $0 % 2 == 0 ? "p" : "q", $0 <= 3 ? "ctl" : "trt"] }

    func testAComBatSeqExportShowsTheComBatRowAndNoOtherCorrectionDoes() throws {
        let combat = try exportFolder("combat", design: ["cond"], contrasts: ["cond:trt:ctl"], batch: "b",
                                      batchCorrection: "combat-seq", sheet: plainSheet)
        XCTAssertEqual(shown(combat), [comBatRow])
        for correction in ["none", "sva"] {
            let other = try exportFolder("c-\(correction)", design: ["cond"], contrasts: ["cond:trt:ctl"], batch: "b",
                                         batchCorrection: correction, sheet: plainSheet)
            XCTAssertEqual(shown(other), [], correction)
        }
        let later = try exportFolder("combat-later", app: "Lungfish 2026.11.25 (17400)", design: ["cond"],
                                     contrasts: ["cond:trt:ctl"], batch: "b", batchCorrection: "combat-seq", sheet: plainSheet)
        XCTAssertEqual(shown(later), [])
    }

    /// BIO-C's walk: `--design a --design b --contrast a:y:x`, where `y` holds 2 samples and each level of `b` 3, filtered on
    /// `b`, and the same with `--design b --design a` filtered on `a` itself.
    func testAContrastOfASmallerGroupThanTheLastTermShowsTheFilterRow() throws {
        let smaller = try exportFolder("filter", design: ["a", "b"], contrasts: ["a:y:x"], sheet: plainSheet)
        XCTAssertEqual(shown(smaller), [filterRow])
        let last = try exportFolder("filter-last", design: ["b", "a"], contrasts: ["a:y:x"], sheet: plainSheet)
        XCTAssertEqual(shown(last), [])
        let larger = try exportFolder("filter-larger", design: ["b", "a"], contrasts: ["b:p:q"], sheet: plainSheet)
        XCTAssertEqual(shown(larger), [], "b's levels hold 3 each and a's smallest 2, so the filter kept b's genes")
    }

    func testEachOfTheFourNameCasesShowsTheNameRow() throws {
        let clashSheet: [[String]] = [["sample_id", "animal", "ab", "a"]]
            + (1...4).map { ["s\($0)", "A\($0)", $0 % 2 == 0 ? "c" : "d", $0 <= 2 ? "bc" : "x"] }
        let clash = try exportFolder("clash", design: ["ab", "a"], contrasts: ["a:bc:x"], sheet: clashSheet)
        XCTAssertEqual(shown(clash), [namesRow], "ab with c and a with bc are both abc")
        let caseOnly = try exportFolder("case", design: ["cond"], contrasts: ["cond:trt:ctl", "cond:Trt:ctl"], sheet: plainSheet)
        XCTAssertEqual(shown(caseOnly), [namesRow])
        let svSheet = plainSheet.enumerated().map { index, line in line + [index == 0 ? "SV1" : "\(index % 2)"] }
        let sva = try exportFolder("sva", design: ["cond"], contrasts: ["cond:trt:ctl"], batch: "b", batchCorrection: "sva",
                                   sheet: svSheet)
        XCTAssertEqual(shown(sva), [namesRow])
        let zeros = try exportFolder("zeros", design: ["cond"], contrasts: ["cond:trt:ctl"], sheet: plainSheet,
                                     geneIDs: ["001", "002", "3"])
        XCTAssertEqual(shown(zeros), [namesRow])
    }

    func testNamesThatStayApartShowNoNameRow() throws {
        let plain = try exportFolder("apart", design: ["cond"], contrasts: ["cond:trt:ctl"], sheet: plainSheet)
        XCTAssertEqual(shown(plain), [])
        let numbers = try exportFolder("numbers", design: ["cond"], contrasts: ["cond:trt:ctl"], sheet: plainSheet,
                                       geneIDs: ["1", "2", "30"])
        XCTAssertEqual(shown(numbers), [], "ids R prints as written")
        let mixed = try exportFolder("mixed", design: ["cond"], contrasts: ["cond:trt:ctl"], sheet: plainSheet,
                                     geneIDs: ["007", "G2"])
        XCTAssertEqual(shown(mixed), [], "a column with a name in it stays text in R")
        let svaPlain = try exportFolder("sva-plain", design: ["cond"], contrasts: ["cond:trt:ctl"], batch: "b",
                                        batchCorrection: "sva", sheet: plainSheet)
        XCTAssertEqual(shown(svaPlain), [])
    }

    /// A single-cell export names no comparison (`RNASeqExportCells.swift:41-47`), so it shows none of the export rows.
    func testASingleCellExportShowsNoExportRow() throws {
        var made = try exportFolder("cells", design: [], contrasts: [], sheet: twoLabelSheet)
        made.envelope.options = ProvenanceOptions(
            explicit: ["output": .file(made.folder)], resolvedDefaults: ["modality": .string("single-cell")])
        XCTAssertEqual(shown(made), [])
    }

    // MARK: - Row B, BLAST-NOTAXID-CONTAINMENT

    private static let blastKinds: [AffectedResultKind] = [.naoMgs, .esViritu, .taxTriage, .nvd, .kraken2]

    func testTheBlastBroaderNameRowNamesItsKindsBuildsFixAndWords() throws {
        let row = try row(blastRow)
        XCTAssertEqual(row.kinds, Self.blastKinds)
        XCTAssertNil(row.firstBuild, "the two-way name rule is older than the BLAST rows")
        XCTAssertEqual(row.lastBuild, 15288, "b0271d80f is in no tag")
        XCTAssertEqual(row.fixCommit, "b0271d80f")
        XCTAssertEqual(row.sentence, "A Verify with BLAST… badge that an earlier version saved on this result could count a read "
            + "as supporting when its best match had no tax ID and named a broader group than the row, such as Rotavirus on a "
            + "Rotavirus A row.")
        XCTAssertEqual(row.whatToDo, "Run Verify with BLAST… again on any row that read Supported or Mixed.")
        XCTAssertTrue(AffectedResults.blastBadgeRowIDs.contains(blastRow))
    }

    func testTheBlastBroaderNameRowShowsOnlyOnAResultThatHoldsVerdicts() throws {
        let verified = root.appendingPathComponent("verified", isDirectory: true)
        let unverified = root.appendingPathComponent("unverified", isDirectory: true)
        try FileManager.default.createDirectory(
            at: verified.appendingPathComponent(BlastVerificationArchive.directoryName), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unverified, withIntermediateDirectories: true)
        for kind in Self.blastKinds {
            for app in [Self.preview23, "Lungfish 2026.8.1 (4192)"] {
                var record = ProvenanceEnvelope.fixture()
                record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
                func ids(_ folder: URL) -> [String] {
                    AffectedResults.rows(for: record, kind: kind, recordFolder: folder).map(\.backlogID)
                }
                XCTAssertTrue(ids(verified).contains(blastRow), "\(kind) at \(app)")
                XCTAssertFalse(ids(unverified).contains(blastRow), "\(kind) at \(app) holds no badge")
            }
            var later = ProvenanceEnvelope.fixture()
            later.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.25 (17400)")
            XCTAssertFalse(AffectedResults.rows(for: later, kind: kind, recordFolder: verified).map(\.backlogID).contains(blastRow))
        }
    }

    // MARK: - No new row on MHC, Fluidigm or exact-bare demultiplex results

    func testNoNewRowShowsOnTheGenotypingFluidigmOrDemultiplexKinds() {
        let kept: [AffectedResultKind] = [
            .genotypeCheckpointReuse, .ontFluidigmSampleSplit, .fastqDemultiplex, .fastqDemultiplexExactBareNames,
            .fastqDemultiplexExactBareFluidigm, .fastqDemultiplexOutputNamesCouldClash, .rnaSeqCountTableImport, .rnaSeqPlanRun,
        ]
        for kind in kept {
            for build in [4192, 13603, 15288] {
                let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.23 (\(build))", kind: kind).map(\.backlogID)
                XCTAssertTrue(Set(ids).isDisjoint(with: newRows), "\(kind) at \(build)")
            }
        }
    }
}
