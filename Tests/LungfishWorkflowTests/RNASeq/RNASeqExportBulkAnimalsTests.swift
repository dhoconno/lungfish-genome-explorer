// RNASeqExportBulkAnimalsTests.swift - One column of each animal in a compared level of a bulk export (lane RNX)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE (ruling SCR2/rulings/RNX-adjudication.md). A bulk export refuses a compared level in which
// one animal gives two or more columns, as a pseudobulk export does, since no script fits the animal and each column would count
// as an animal. A column with no animal is not counted and there is no minimum. With `animal` a `--design` term the fit holds the
// animal, so nothing is refused. A bulk export whose samples name no animal writes its scripts as before.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqExportBulkAnimalsTests: RNASeqExportTestCase {
    private let intro = "With no animal in the design, a comparison takes one column from each animal in each level it compares, because two "
        + "columns of one animal are not two animals and the scripts would report false genes."
    private let advice = "Export a result that holds one tissue or time point at a time, or add animal to the design when you compare levels "
        + "within each animal, such as two tissues."

    /// X1-7's sheet (SCR2/rulings/tmp-X1-7/sheet.tsv): animals A1 to A6, each with a column of the label T and one of B (s1 to s12,
    /// T first), the first three animals in the condition ctl and the rest in trt.
    private let sim7 = """
        sample\tanimal\tcell\tgrp\ta\tb\tbatch\tct\tcond
        s1\tA1\tCD4+\tx\tx\tp\t1\tT\tctl
        s2\tA1\tCD4+\ty\tx\tq\t1\tB\tctl
        s3\tA2\tCD4+\tx\tx\tp\t1\tT\tctl
        s4\tA2\tCD4+\ty\tx\tq\t1\tB\tctl
        s5\tA3\tCD4-\tx\tx\tp\t2\tT\tctl
        s6\tA3\tCD4-\ty\tx\tq\t2\tB\tctl
        s7\tA4\tCD4-\tx\ty\tp\t1\tT\ttrt
        s8\tA4\tCD4-\ty\ty\tq\t1\tB\ttrt
        s9\tA5\tCD14+\tx\ty\tp\t2\tT\ttrt
        s10\tA5\tCD14+\ty\ty\tq\t2\tB\ttrt
        s11\tA6\tCD14+\tx\ty\tp\t2\tT\ttrt
        s12\tA6\tCD14+\ty\ty\tq\t2\tB\ttrt

        """

    /// A bulk result of the columns s1 to s12, with no animal of its own, so the sheet gives each column its animal.
    private func sim7Result() throws -> URL {
        try animalsResult("bulk", (1...12).map { RNASeqAnimalsColumn(id: "s\($0)", animal: nil, group: nil) }, kind: .quantified)
    }

    private func sheet(_ text: String, name: String = "sheet") throws -> URL {
        let url = root.appendingPathComponent("\(name).tsv")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The sim7 sheet with each animal cell replaced by `animals(row)`, empty for a blank cell.
    private func sim7Sheet(animals: (Int) -> String, name: String) throws -> URL {
        let lines = sim7.split(separator: "\n").enumerated().map { index, line -> String in
            guard index > 0 else { return String(line) }
            var cells = line.components(separatedBy: "\t")
            cells[1] = animals(index)
            return cells.joined(separator: "\t")
        }
        return try sheet(lines.joined(separator: "\n") + "\n", name: name)
    }

    private func settings(_ design: [String], _ factor: String, _ numerator: String, _ denominator: String) -> RNASeqExportSettings {
        RNASeqExportSettings(design: design, contrasts: [.init(factor: factor, numerator: numerator, denominator: denominator)])
    }

    @discardableResult
    private func export(_ result: URL, sheet: URL?, settings: RNASeqExportSettings, name: String = "out") throws -> URL {
        let out = root.appendingPathComponent(name, isDirectory: true)
        try RNASeqExport.run(results: [result], sheet: sheet, settings: settings, output: out, argv: ["lungfish-cli", "rnaseq", "export"])
        return out
    }

    /// The words of the refusal, and a failure when the export was written.
    private func words(_ result: URL, sheet: URL?, settings: RNASeqExportSettings, file: StaticString = #filePath, line: UInt = #line) -> String {
        do {
            try export(result, sheet: sheet, settings: settings)
            XCTFail("the export was written", file: file, line: line)
            return ""
        } catch {
            XCTAssertTrue(error is RNASeqExportRefusal, "\(error)", file: file, line: line)
            return error.localizedDescription
        }
    }

    private func nothingWritten(file: StaticString = #filePath, line: UInt = #line) throws {
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".") || $0 == "out" }
        XCTAssertEqual(left, [], "a refused export leaves no stage and no folder", file: file, line: line)
    }

    private func script(_ name: String, in out: URL) throws -> String {
        try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8)
    }

    func testTheSim7ColumnsComparedByConditionAreRefusedForABulkResultWithEachAnimalAndNothingIsWritten() throws {
        let text = words(try sim7Result(), sheet: try sheet(sim7), settings: settings(["ct", "cond"], "cond", "trt", "ctl"))
        let found = (1...6).map { "the animal A\($0) gives 2 columns (s\(2 * $0 - 1), s\(2 * $0)) to the level \($0 <= 3 ? "ctl" : "trt") of cond" }
        XCTAssertEqual(text, "\(intro) Here \(found.joined(separator: ", and ")). \(advice)")
        XCTAssertFalse(text.contains("pseudobulk"), "a bulk refusal names no pseudobulk: \(text)")
        try nothingWritten()
    }

    func testABlankAnimalIsNotCountedAndANamedAnimalWithTwoColumnsIsStillRefused() throws {
        // Only s1 and s2 name an animal, A1, and both are in the level ctl. The ten blank columns are neither counted nor refused.
        let partial = try sim7Sheet(animals: { $0 <= 2 ? "A1" : "" }, name: "partial")
        let text = words(try sim7Result(), sheet: partial, settings: settings(["ct", "cond"], "cond", "trt", "ctl"))
        XCTAssertEqual(text, "\(intro) Here the animal A1 gives 2 columns (s1, s2) to the level ctl of cond. \(advice)")
        try nothingWritten()
    }

    /// Every level of the tested factor enters the estimate of the noise, so a level no contrast names is checked too (W3C-1 row 4).
    func testAnAnimalWithTwoColumnsInALevelNoContrastComparesIsRefusedForABulkResult() throws {
        let result = try animalsResult("bulk", repeatInALevelNoContrastCompares(), kind: .quantified)
        let text = words(result, sheet: nil, settings: settings(["group"], "group", "T", "B"))
        XCTAssertTrue(text.contains("the animal A9 gives 2 columns (A9_C, A9b_C) to the level C of group"), text)
        XCTAssertEqual(text, twiceOtherWords("the animal A9 gives 2 columns (A9_C, A9b_C) to the level C of group"))
        try nothingWritten()
    }

    func testAContrastWithinEachAnimalExportsAndBothScriptsHoldTheBulkRuleBeforeTheFit() throws {
        let out = try export(try sim7Result(), sheet: try sheet(sim7), settings: settings(["ct"], "ct", "B", "T"))
        for (name, fit) in [("deseq2.R", "DESeqDataSetFromMatrix("), ("edger-limma-dream.R", "DGEList(counts)")] {
            let text = try script(name, in: out)
            let call = try XCTUnwrap(text.range(of: "check_bulk_animals(coldata, design_terms, contrasts)\n"), "\(name) calls the bulk rule")
            let fitted = try XCTUnwrap(text.range(of: fit), "\(name) fits")
            XCTAssertTrue(call.lowerBound < fitted.lowerBound, "\(name) checks the animals before the fit")
            XCTAssertTrue(text.contains(#"\#(intro) Here %1$s. \#(advice)"#), "\(name) holds the bulk words")
            XCTAssertTrue(text.contains("the animal %1$s gives %2$s columns (%3$s) to the level %4$s of %5$s"), "\(name) names each animal")
            XCTAssertTrue(text.contains(#""animal" %in% design_terms"#), "\(name) skips the rule when the design holds the animal")
            XCTAssertFalse(text.contains("min_animals"), "\(name) of a bulk export holds no minimum")
        }
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: out))
        XCTAssertNil(record.options.resolvedDefaults["minimumAnimals"], "a bulk record names no minimum")
    }

    func testAnimalAsADesignTermIsNotRefusedForTheSim7ColumnsOrABlockedDesignOfTwoTissues() throws {
        XCTAssertNoThrow(
            try export(try sim7Result(), sheet: try sheet(sim7), settings: settings(["animal", "cond"], "cond", "trt", "ctl"), name: "sim7-animal"),
            "with animal in the design the fit holds the animal, and R stops on the lost rank in its own words")
        // Two tissues of each of four animals at days d0 and d7, so each animal gives two columns to d0 and to d7.
        var columns: [RNASeqAnimalsColumn] = []
        var lines = ["sample\ttissue\ttime"]
        for animal in ["A1", "A2", "A3", "A4"] {
            for tissue in ["liver", "spleen"] {
                for day in ["d0", "d7"] {
                    columns.append(RNASeqAnimalsColumn(id: "\(animal)_\(tissue)_\(day)", animal: animal, group: nil))
                    lines.append("\(animal)_\(tissue)_\(day)\t\(tissue)\t\(day)")
                }
            }
        }
        let blocked = try animalsResult("blocked", columns, kind: .quantified)
        let out = try export(blocked, sheet: try sheet(lines.joined(separator: "\n") + "\n", name: "blocked"),
                             settings: settings(["animal", "tissue", "time"], "time", "d7", "d0"), name: "blocked")
        XCTAssertTrue(try script("deseq2.R", in: out).contains(#""animal" %in% design_terms"#), "the script skips the rule as Swift does")
    }

    /// A bulk export whose samples name no animal writes the scripts as before the rule, with no check, byte for byte.
    func testABulkExportWithNoAnimalWritesTheScriptsAsBefore() throws {
        let blank = try sim7Sheet(animals: { _ in "" }, name: "blank")
        let byCondition = settings(["ct", "cond"], "cond", "trt", "ctl")
        let out = try export(try sim7Result(), sheet: blank, settings: byCondition)
        XCTAssertEqual(try script("deseq2.R", in: out), RNASeqExportTemplates.deseq2(byCondition))
        XCTAssertEqual(try script("edger-limma-dream.R", in: out), RNASeqExportTemplates.edgerLimmaDream(byCondition))
        for name in ["deseq2.R", "edger-limma-dream.R"] {
            let text = try script(name, in: out)
            XCTAssertFalse(text.contains("check_bulk_animals") || text.contains("check_animals") || text.contains("min_animals"), "\(name) holds no rule")
        }
    }
}
