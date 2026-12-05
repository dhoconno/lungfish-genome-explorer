// RNASeqExportAnimalsTests.swift - The animals rule of a pseudobulk export (Phase 5.2 lane RS-SC-HANDOFF, slice A)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A pseudobulk comparison counts animals and not cells (`docs/formats/rnaseq-bundle.md`, Pseudobulk). The export refuses a
// pseudobulk result whose tested factor has a level with columns of fewer than 3 animals, and a column that holds no animal,
// before any file is written, and both templates run the same rule before the fit. A bulk result is held only to one column of
// each animal in a compared level (`RNASeqExportBulkAnimalsTests`).

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// One column of a result written for these tests: its id, its animal and its group (the label of a pseudobulk column).
struct RNASeqAnimalsColumn {
    var id: String
    var animal: String?
    var group: String?
}

extension RNASeqExportTestCase {
    /// The columns of the given animals in each group, named `<animal>_<group>`.
    func animalColumns(_ groups: [(group: String, animals: [String])]) -> [RNASeqAnimalsColumn] {
        groups.flatMap { entry in
            entry.animals.map { RNASeqAnimalsColumn(id: "\($0)_\(entry.group)", animal: $0, group: entry.group) }
        }
    }

    /// Writes one result of these columns into `analyses` with the one writer, as `RNASeqExportFixture.make` does. The default is
    /// a pseudobulk result, with its origin and the route setting the summing step adds, and `.quantified` makes a bulk result.
    func animalsResult(
        _ name: String, _ columns: [RNASeqAnimalsColumn], kind: RNASeqResultManifest.Origin.Kind = .pseudobulk, geneCount: Int = 4
    ) throws -> URL {
        let scratch = analyses.deletingLastPathComponent().appendingPathComponent("inputs-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let genes = (1...geneCount).map { "G\($0)" }
        var genesText = "gene_id\tname\tbiotype\tcontig\tlength\tnot_host\tmask\tunreliable\n"
        for id in genes { genesText += "\(id)\t\(id)\tprotein_coding\tchr1\t1000\tfalse\t\t\n" }
        let genesURL = scratch.appendingPathComponent("genes.tsv")
        try genesText.write(to: genesURL, atomically: true, encoding: .utf8)
        let ids = columns.map(\.id)
        let rows = genes.enumerated().map { gene, id in
            RNASeqCountTable.Row(id: id, counts: ids.indices.map { column in
                guard geneCount > 4 else { return Double(10 * (gene + 1) + column) }
                // A longer table varies far more than its mean, so DESeq2 can fit a dispersion curve, and the first genes rise in group T.
                let base = 100 * (gene % 5 + 1)
                return Double(base * (10 + (gene * 37 + column * 101) % 23) / 10 + (columns[column].group == "T" && gene < 10 ? base : 0))
            })
        }
        var route = RNASeqExportFixture.salmonReads
        if kind == .pseudobulk { route.settings[RNASeqPseudobulk.routeSetting] = RNASeqPseudobulk.routeSettingValue }
        let request = RNASeqResultWriter.Request(
            name: name, modality: .bulk, origin: .init(kind: kind, tool: "STARsolo", toolVersion: "Not recorded"), route: route,
            referenceSet: RNASeqExportFixture.humanSet,
            samples: columns.map { RNASeqSampleRecord(id: $0.id, animal: $0.animal, group: $0.group, runs: [$0.id]) },
            genes: .referenceSetTable(url: genesURL, keeping: genes),
            counts: [.init(rows: .gene, column: .default, unit: kind == .pseudobulk ? .umis : .estimated, table: RNASeqCountTable(sampleIDs: ids, rows: rows))],
            sourceFiles: [], notHost: [])
        let url = analyses.appendingPathComponent("\(name).lungfishrnaseq", isDirectory: true)
        let envelope = ProvenanceEnvelope(workflowName: "RNA-seq pseudobulk", toolName: "lungfish-cli", toolVersion: "test")
        try RNASeqResultWriter(provenanceWriter: ProvenanceWriter(signingProvider: nil)).write(request, to: url, envelope: envelope)
        return url
    }

    /// RNASEQ-EXPORT-REPEATED-COLUMNS-UNCOMPARED-LEVEL (review W3C-1, row 4): the groups B {A1, A2, A3}, T {A4, A5, A6} and
    /// C {A7, A8, and A9 as A9_C and A9b_C}. group:T:B compares B and T, and A9 gives two columns to C, which no contrast names.
    func repeatInALevelNoContrastCompares() -> [RNASeqAnimalsColumn] {
        animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A4", "A5", "A6"]), ("C", ["A7", "A8", "A9"])])
            + [RNASeqAnimalsColumn(id: "A9b_C", animal: "A9", group: "C")]
    }

    /// The words that refuse two columns of one animal in a level no contrast compares, for a pseudobulk and a bulk export alike.
    func twiceOtherWords(_ found: String) -> String {
        "Every level of the factor a comparison tests enters the scripts' estimate of the noise, compared or not, so each animal may "
            + "give only one column to each level. Two columns of one animal make the noise look smaller than it is, and the scripts "
            + "would report false genes. Here \(found). Export a result that holds one column of each animal in that level, such as "
            + "one tissue, time point or library at a time."
    }
}

final class RNASeqExportAnimalsTests: RNASeqExportTestCase {
    private let intro = "A pseudobulk comparison needs columns of at least 3 animals in each level it compares,"
    private let because = "because tests on single cells give false discoveries, so LGE counts animals and not cells."
    private let advice = "Add animals so that each compared level holds 3 or more, or compare levels that already do."

    private func byGroup(_ factor: String = "group", numerator: String = "T", denominator: String = "B") -> RNASeqExportSettings {
        RNASeqExportSettings(design: [factor], contrasts: [.init(factor: factor, numerator: numerator, denominator: denominator)])
    }

    /// A sheet that gives each column its day, for a design with a second factor.
    private func daySheet(_ days: [String: String]) throws -> URL {
        let sheet = root.appendingPathComponent("sheet.tsv")
        try (["sample\tday"] + days.sorted { $0.key < $1.key }.map { "\($0.key)\t\($0.value)" }).joined(separator: "\n").appending("\n")
            .write(to: sheet, atomically: true, encoding: .utf8)
        return sheet
    }

    @discardableResult
    private func export(_ results: [URL], sheet: URL? = nil, settings: RNASeqExportSettings? = nil, name: String = "out") throws -> URL {
        let out = root.appendingPathComponent(name, isDirectory: true)
        try RNASeqExport.run(
            results: results, sheet: sheet, settings: settings ?? byGroup(), output: out, argv: ["lungfish-cli", "rnaseq", "export"])
        return out
    }

    /// The words of the refusal, and a failure when the export was written.
    private func words(_ results: [URL], sheet: URL? = nil, settings: RNASeqExportSettings? = nil, file: StaticString = #filePath, line: UInt = #line) -> String {
        do {
            try export(results, sheet: sheet, settings: settings)
            XCTFail("the export was written", file: file, line: line)
            return ""
        } catch {
            XCTAssertTrue(error is RNASeqExportRefusal, "\(error)", file: file, line: line)
            return error.localizedDescription
        }
    }

    /// The 3 animals and 3 animals export that both R templates run to the end in the lane's own environments. The case is
    /// skipped unless `RS_SC_HANDOFF_KEEP` names a new folder, so a plain test run writes nothing outside its temporary folder.
    func testWritesAThreeAndThreeExportForTheRChecksWhenAskedTo() throws {
        guard let path = ProcessInfo.processInfo.environment["RS_SC_HANDOFF_KEEP"], !path.isEmpty else {
            throw XCTSkip("RS_SC_HANDOFF_KEEP names no folder")
        }
        let result = try animalsResult("keep", animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"])]), geneCount: 40)
        let kept = URL(fileURLWithPath: path)
        try RNASeqExport.run(results: [result], sheet: nil, settings: byGroup(), output: kept, argv: ["lungfish-cli", "rnaseq", "export"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.appendingPathComponent("deseq2.R").path))
    }

    private func nothingWritten(file: StaticString = #filePath, line: UInt = #line) throws {
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".") || $0 == "out" }
        XCTAssertEqual(left, [], "a refused export leaves no stage and no folder", file: file, line: line)
    }

    private func script(_ name: String, in out: URL) throws -> String {
        try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8)
    }

    func testTwoAnimalsInOneLevelAreRefusedWithTheLevelTheAnimalsAndTheReasonAndNothingIsWritten() throws {
        let result = try animalsResult("pb", animalColumns([("B", ["A1", "A2"]), ("T", ["A1", "A2", "A3"])]))
        let text = words([result])
        XCTAssertTrue(text.hasPrefix("\(intro) \(because) Here the level B of group holds columns of 2 animals (A1, A2)."), text)
        XCTAssertFalse(text.contains("level T"), "a level of 3 animals is not named: \(text)")
        XCTAssertTrue(text.hasSuffix(advice), text)
        try nothingWritten()
    }

    func testEachThinLevelIsNamedOnceInContrastOrderAndInCodePointOrderWithinAContrast() throws {
        let result = try animalsResult(
            "pb", animalColumns([("T", ["A1", "A2", "A3"]), ("B", ["A1"]), ("C", ["A2", "A3"]), ("D", ["A1", "A3"])]))
        // D against C comes first, so C and D come before B. The third contrast names C again, and C is named once.
        let settings = RNASeqExportSettings(design: ["group"], contrasts: [
            .init(factor: "group", numerator: "D", denominator: "C"), .init(factor: "group", numerator: "T", denominator: "B"),
            .init(factor: "group", numerator: "C", denominator: "T"),
        ])
        let text = words([result], settings: settings)
        XCTAssertTrue(text.contains("Here the level C of group holds columns of 2 animals (A2, A3), and the level D of group holds columns of "
            + "2 animals (A1, A3), and the level B of group holds columns of 1 animal (A1). Add animals"), text)
    }

    func testAThinLevelThatNoContrastNamesDoesNotBlockTheComparison() throws {
        let result = try animalsResult("pb", animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"]), ("C", ["A1"])]))
        XCTAssertNoThrow(try export([result]), "group:T:B compares B and T, which hold 3 animals each, and no contrast names C")
    }

    func testAContrastOnAFactorThatIsNotTheLastDesignTermIsCounted() throws {
        // B holds A1 twice and A2, and T holds A3, A4 and A5. Each day holds 3 animals, so only the contrast's own factor finds B thin.
        let columns = [("A1_B", "A1", "B"), ("A1b_B", "A1", "B"), ("A2_B", "A2", "B"), ("A3_T", "A3", "T"), ("A4_T", "A4", "T"), ("A5_T", "A5", "T")]
            .map { RNASeqAnimalsColumn(id: $0.0, animal: $0.1, group: $0.2) }
        let result = try animalsResult("pb", columns)
        let sheet = try daySheet(["A1_B": "D1", "A3_T": "D1", "A4_T": "D1", "A1b_B": "D2", "A2_B": "D2", "A5_T": "D2"])
        let settings = RNASeqExportSettings(design: ["group", "day"], contrasts: [.init(factor: "group", numerator: "T", denominator: "B")])
        let text = words([result], sheet: sheet, settings: settings)
        XCTAssertTrue(text.contains("Here the level B of group holds columns of 2 animals (A1, A2). \(advice)"), text)
        try nothingWritten()
    }

    /// The design check refuses a contrast level that no sample holds before the animals are counted (RNASEQ-EXPORT-BATCH-FACTOR-TIES).
    func testANamedLevelNoColumnHoldsIsRefusedByTheDesignCheckBeforeAnimalsAreCounted() throws {
        let result = try animalsResult("pb", animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"])]))
        let text = words([result], settings: byGroup(numerator: "T", denominator: "Z"))
        XCTAssertTrue(text.contains("compares the level Z of group, and no sample holds that level"), text)
        XCTAssertFalse(text.contains("animals"), text)
        try nothingWritten()
    }

    /// The rule itself still counts a level that no column holds as 0, which an edited export reaches through its own `check_animals`.
    func testTheAnimalsRuleStillReadsZeroAnimalsForALevelNoColumnHolds() {
        let samples = RNASeqExportSampleTable(
            columns: ["sample_id", "animal", "group"], rows: ["A1", "A2", "A3"].map { ["\($0)_T", $0, "T"] })
        XCTAssertThrowsError(try RNASeqExportDesignCheck.checkAnimals(byGroup(numerator: "T", denominator: "Z"), samples: samples)) {
            XCTAssertTrue($0.localizedDescription.contains("Here the level Z of group holds columns of 0 animals (). \(advice)"), "\($0)")
        }
    }

    func testWithNoContrastEveryLevelOfTheLastDesignTermIsCounted() throws {
        let result = try animalsResult("pb", animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"]), ("C", ["A1"])]))
        let text = words([result], settings: RNASeqExportSettings(design: ["group"]))
        XCTAssertTrue(text.contains("Here the level C of group holds columns of 1 animal (A1). \(advice)"), text)
    }

    func testThreeAnimalsInEachLevelPassAndBothScriptsHoldTheRuleBeforeTheFit() throws {
        let result = try animalsResult("pb", animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"])]))
        let out = try export([result])
        for (name, fit) in [("deseq2.R", "DESeqDataSetFromMatrix("), ("edger-limma-dream.R", "DGEList(counts)")] {
            let text = try script(name, in: out)
            XCTAssertTrue(text.contains("min_animals <- 3"), "\(name) holds the minimum")
            let check = try XCTUnwrap(text.range(of: "check_animals(coldata, design_terms, contrasts, min_animals)"), "\(name) calls the check on the contrasts")
            let fitted = try XCTUnwrap(text.range(of: fit), "\(name) fits")
            XCTAssertTrue(check.lowerBound < fitted.lowerBound, "\(name) checks the animals before the fit")
        }
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: out))
        XCTAssertEqual(record.options.resolvedDefaults["minimumAnimals"], .integer(3))
    }

    func testAColumnWithNoAnimalIsRefusedWithTheSheetAndTheSameCallPassesWhenTheSheetGivesTheAnimal() throws {
        var columns = animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"])])
        columns[2].animal = nil
        let result = try animalsResult("pb", columns)
        let text = words([result])
        XCTAssertTrue(text.hasPrefix("The pseudobulk column A3_B holds no animal. LGE counts animals and not cells in a pseudobulk comparison, "
            + "because tests on single cells give false discoveries, so each column needs its animal."), text)
        XCTAssertTrue(text.hasSuffix("Give the animal of each column in the animal column of --sample-sheet."), text)
        try nothingWritten()
        let lines = columns.map { column in "\(column.id)\t\(column.id.prefix { $0 != "_" })" }
        let sheet = root.appendingPathComponent("sheet.tsv")
        try (["sample\tanimal"] + lines).joined(separator: "\n").appending("\n").write(to: sheet, atomically: true, encoding: .utf8)
        let out = try export([result], sheet: sheet)
        let table = try script("samples.tsv", in: out).split(separator: "\n").map { $0.components(separatedBy: "\t") }
        XCTAssertEqual(table.first(where: { $0.first == "A3_B" })?[1], "A3", "the sheet's animal fills the empty cell")
    }

    func testManyColumnsWithNoAnimalNameTheFirstTenAndCountTheRest() throws {
        let columns = (1...12).map { RNASeqAnimalsColumn(id: String(format: "c%02d", $0), animal: nil, group: $0 % 2 == 0 ? "T" : "B") }
        let text = words([try animalsResult("pb", columns)])
        XCTAssertTrue(text.hasPrefix("The pseudobulk columns c01, c02, c03, c04, c05, c06, c07, c08, c09, c10 and 2 more hold no animal."), text)
    }

    /// Moved by lane RNX: a bulk result that names animals carries only the one-column rule of `RNASeqExportBulkAnimalsTests`.
    func testABulkResultWithTwoAnimalsAGroupPassesWithOnlyTheBulkRuleInTheScriptsAndNoMinimumInTheRecord() throws {
        let result = try animalsResult("bulk", animalColumns([("B", ["A1", "A2"]), ("T", ["A1", "A2"])]), kind: .quantified)
        let out = try export([result])
        for name in ["deseq2.R", "edger-limma-dream.R"] {
            let text = try script(name, in: out)
            XCTAssertFalse(text.contains("check_animals(") || text.contains("min_animals"), "\(name) of a bulk result has no pseudobulk rule")
            XCTAssertTrue(text.contains("check_bulk_animals(coldata, design_terms, contrasts)"), "\(name) of a bulk result with animals holds the bulk rule")
        }
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: out))
        XCTAssertNil(record.options.resolvedDefaults["minimumAnimals"], "a bulk record is as it was")
    }

    func testTheContrastNamesTheFactorItsLevelsAreCountedOnAndNoDesignIsNotRefused() throws {
        let result = try animalsResult("pb", animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"])]))
        // Day D1 holds two animals and day D2 one, so the rule bites when a contrast compares days and not when it compares groups.
        let sheet = try daySheet(["A1_B": "D1", "A2_B": "D1", "A3_B": "D2", "A1_T": "D1", "A2_T": "D1", "A3_T": "D2"])
        let day = RNASeqExportSettings(design: ["group", "day"], contrasts: [.init(factor: "day", numerator: "D2", denominator: "D1")])
        let text = words([result], sheet: sheet, settings: day)
        XCTAssertTrue(text.hasPrefix("\(intro) \(because) Here the level D1 of day holds columns of 2 animals (A1, A2), "
            + "and the level D2 of day holds columns of 1 animal (A3). \(advice)"), text)
        try nothingWritten()
        let group = RNASeqExportSettings(design: ["day", "group"], contrasts: [.init(factor: "group", numerator: "T", denominator: "B")])
        XCTAssertNoThrow(try export([result], sheet: sheet, settings: group, name: "group-last"))
        let none = try animalsResult("one", animalColumns([("B", ["A1"]), ("T", ["A1"])]))
        XCTAssertNoThrow(try export([none], settings: RNASeqExportSettings(), name: "no-design"), "no design, no tested factor, nothing to count")
    }

    func testARealPseudobulkOfTheStarsoloCutHoldsOneAnimalAndIsRefused() throws {
        let single = try RNASeqPseudobulkTests.singleCellResult([RNASeqPseudobulkTests.starsolo], name: "solo", in: root)
        let labels = RNASeqPseudobulkTests.fixture.appendingPathComponent("labels-starsolo.tsv")
        let outcome = try RNASeqPseudobulk.sum(result: single, labels: labels, name: "pb")
        let url = analyses.appendingPathComponent("pb.lungfishrnaseq", isDirectory: true)
        let envelope = ProvenanceEnvelope(workflowName: "RNA-seq pseudobulk", toolName: "lungfish-cli", toolVersion: "test")
        try RNASeqResultWriter(provenanceWriter: ProvenanceWriter(signingProvider: nil)).write(outcome.request, to: url, envelope: envelope)
        let text = words([url])
        for level in ["B", "T"] { XCTAssertTrue(text.contains("the level \(level) of group holds columns of 1 animal (A1)"), text) }
        XCTAssertFalse(text.contains("level ten"), "group:T:B names no level ten: \(text)")
        try nothingWritten()
    }

    // MARK: - One column an animal a compared level (RNASEQ-PSEUDOBULK-ANIMAL-NOT-MODELED, ruling W2-X1-7-F1)

    private let twiceIntro = "A pseudobulk comparison takes one column from each animal in each level it compares, because two columns of one "
        + "animal are not two animals and the scripts would report false genes."
    private let twiceAdvice = "Make a pseudobulk of one label at a time and export each, or compare levels that each animal gives one column, such as two labels."

    /// X1-7's layout: animals A1 to A6, each with a column of the label T and one of B (s1 to s12, T first), the first half of the
    /// animals in the condition ctl and the rest in trt, and the sheet that gives each column its `ct` and `cond`.
    private func labelsOfAnimals(_ count: Int = 6, labels: [String] = ["T", "B"], name: String = "pb") throws -> (result: URL, sheet: URL) {
        var columns: [RNASeqAnimalsColumn] = []
        var lines = ["sample\tct\tcond"]
        for index in 0..<count {
            for (offset, label) in ["T", "B"].enumerated() where labels.contains(label) {
                let id = "s\(2 * index + offset + 1)"
                columns.append(RNASeqAnimalsColumn(id: id, animal: "A\(index + 1)", group: label))
                lines.append("\(id)\t\(label)\t\(index < count / 2 ? "ctl" : "trt")")
            }
        }
        let sheet = root.appendingPathComponent("sheet-\(name).tsv")
        try lines.joined(separator: "\n").appending("\n").write(to: sheet, atomically: true, encoding: .utf8)
        return (try animalsResult(name, columns), sheet)
    }

    private func byCondition(design: [String] = ["ct", "cond"]) -> RNASeqExportSettings {
        RNASeqExportSettings(design: design, contrasts: [.init(factor: "cond", numerator: "trt", denominator: "ctl")])
    }

    func testAnAnimalWithTwoColumnsInAComparedLevelIsRefusedWithTheAnimalItsColumnsAndTheLevelAndNothingIsWritten() throws {
        let six = try labelsOfAnimals()
        let text = words([six.result], sheet: six.sheet, settings: byCondition())
        let found = (1...6).map { "the animal A\($0) gives 2 columns (s\(2 * $0 - 1), s\(2 * $0)) to the level \($0 <= 3 ? "ctl" : "trt") of cond" }
        XCTAssertEqual(text, "\(twiceIntro) Here \(found.joined(separator: ", and ")). \(twiceAdvice)")
        XCTAssertTrue(text.contains("the animal A4 gives 2 columns (s7, s8) to the level trt of cond"), text)
        try nothingWritten()
    }

    func testAContrastWithinEachAnimalAndAPseudobulkOfOneLabelStillExport() throws {
        let six = try labelsOfAnimals()
        let withinAnimals = RNASeqExportSettings(design: ["ct", "cond"], contrasts: [.init(factor: "ct", numerator: "B", denominator: "T")])
        XCTAssertNoThrow(try export([six.result], sheet: six.sheet, settings: withinAnimals), "ct:B:T takes one column of each animal in B and in T")
        let one = try labelsOfAnimals(labels: ["T"], name: "one")
        XCTAssertNoThrow(try export([one.result], sheet: one.sheet, settings: byCondition(design: ["cond"]), name: "one-label"), "one label gives one column an animal")
    }

    /// Every level of the tested factor enters the estimate of the noise, so a level no contrast names is checked too (W3C-1 row 4).
    func testAnAnimalWithTwoColumnsInALevelNoContrastComparesIsRefused() throws {
        let text = words([try animalsResult("pb", repeatInALevelNoContrastCompares())])
        XCTAssertTrue(text.contains("the animal A9 gives 2 columns (A9_C, A9b_C) to the level C of group"), text)
        XCTAssertEqual(text, twiceOtherWords("the animal A9 gives 2 columns (A9_C, A9b_C) to the level C of group"))
        try nothingWritten()
    }

    func testBothScriptsOfEachKindHoldTheRuleForALevelNoContrastComparesBeforeTheFit() throws {
        let columns = animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A4", "A5", "A6"])])
        let kinds: [(String, RNASeqResultManifest.Origin.Kind)] = [("pb", .pseudobulk), ("bulk", .quantified)]
        for (name, kind) in kinds {
            let out = try export([try animalsResult(name, columns, kind: kind)], name: "out-\(name)")
            for (file, fit) in [("deseq2.R", "DESeqDataSetFromMatrix("), ("edger-limma-dream.R", "DGEList(counts)")] {
                let text = try script(file, in: out)
                let rule = try XCTUnwrap(text.range(of: twiceOtherWords("%1$s")), "\(file) of the \(name) export holds the words")
                let fitted = try XCTUnwrap(text.range(of: fit), "\(file) of the \(name) export fits")
                XCTAssertTrue(rule.lowerBound < fitted.lowerBound, "\(file) of the \(name) export holds the rule before the fit")
            }
        }
    }

    func testTooFewAnimalsAreRefusedBeforeTwoColumnsOfOneAnimal() throws {
        let four = try labelsOfAnimals(4)
        let text = words([four.result], sheet: four.sheet, settings: byCondition())
        XCTAssertEqual(text, "\(intro) \(because) Here the level ctl of cond holds columns of 2 animals (A1, A2), "
            + "and the level trt of cond holds columns of 2 animals (A3, A4). \(advice)")
    }

    func testMoreThanTenAnimalsWithTwoColumnsNameTheFirstTenAndCountTheRest() {
        let rows = (1...12).flatMap { animal in
            ["T", "B"].map { ["A\(String(format: "%02d", animal))_\($0)", "A\(String(format: "%02d", animal))", $0, animal <= 6 ? "ctl" : "trt"] }
        }
        let samples = RNASeqExportSampleTable(columns: ["sample_id", "animal", "ct", "cond"], rows: rows)
        XCTAssertThrowsError(try RNASeqExportDesignCheck.checkAnimals(byCondition(), samples: samples)) {
            let text = $0.localizedDescription
            XCTAssertTrue(text.contains("the animal A10 gives 2 columns (A10_T, A10_B) to the level trt of cond, and 2 more. \(twiceAdvice)"), text)
            XCTAssertFalse(text.contains("A11"), text)
        }
    }

    func testBothScriptsOfAPseudobulkHoldTheOneColumnRuleBeforeTheFit() throws {
        let out = try export([try animalsResult("pb", animalColumns([("B", ["A1", "A2", "A3"]), ("T", ["A1", "A2", "A3"])]))])
        for (name, fit) in [("deseq2.R", "DESeqDataSetFromMatrix("), ("edger-limma-dream.R", "DGEList(counts)")] {
            let text = try script(name, in: out)
            let rule = try XCTUnwrap(text.range(of: "the animal %1$s gives %2$s columns (%3$s) to the level %4$s of %5$s"), "\(name) holds the rule")
            XCTAssertTrue(text.contains(#"\#(twiceIntro) Here %1$s. \#(twiceAdvice)"#), "\(name) holds the words")
            let fitted = try XCTUnwrap(text.range(of: fit), "\(name) fits")
            XCTAssertTrue(rule.lowerBound < fitted.lowerBound, "\(name) holds the rule before the fit")
        }
    }

    /// Ruling W2-X1-7-F1 Scope 3: the random_terms comment no longer offers the animal. dream with (1|animal) still credits about
    /// 22 df to a contrast between 6 animals (FDR 50.7% on X1-7's E3r), and a bulk export has no animals rule.
    func testTheRandomTermsCommentNoLongerOffersTheAnimal() {
        let line = "random_terms <- character()   # columns of samples.tsv that dream fits as random intercepts. "
            + "It does not let two columns of one animal in one compared level count as one animal"
        for minimum in [nil, RNASeqExportDesignCheck.minimumAnimals] as [Int?] {
            let text = RNASeqExportTemplates.edgerLimmaDream(RNASeqExportSettings(), minimumAnimals: minimum)
            XCTAssertTrue(text.contains(line), "edger-limma-dream.R holds the ruling's comment, minimumAnimals \(String(describing: minimum))")
            XCTAssertFalse(text.contains("such as the animal"), "edger-limma-dream.R no longer offers the animal, minimumAnimals \(String(describing: minimum))")
        }
    }
}
