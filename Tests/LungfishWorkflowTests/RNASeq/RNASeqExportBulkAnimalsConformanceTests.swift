// RNASeqExportBulkAnimalsConformanceTests.swift - check_bulk_animals of the scripts run by the real R (lane RNX)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE. `RNASeqExportBulkAnimalsTests` holds the Swift rule and is the default. This class runs the
// settings block, the read and the bulk animals check of the two scripts, as a bulk export whose samples name an animal writes
// them, with the R of env-r-sva (`LGE_RNASEQ_ENV`, else /Volumes/lge_scratch/lge/rnaseq/env-r-sva). R has to pass where Swift
// passes, `animal` in the design among them, and stop with exit 1 and the words of the Swift refusal where Swift refuses. A
// missing R is a skip in words, and a failure with LUNGFISH_REQUIRE_TOOLS=1.

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqExportBulkAnimalsConformanceTests: RNASeqExportTestCase {
    private var rscript: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["LGE_RNASEQ_ENV"] ?? "/Volumes/lge_scratch/lge/rnaseq/env-r-sva", isDirectory: true)
            .appendingPathComponent("bin/Rscript")
    }

    /// X1-7's sim7 layout: animals A1 to A6, each with a column of the label T and one of B, the first three in ctl and the rest
    /// in trt. `blank` empties the animal of the columns it names.
    private func sim7(blank: Set<String> = []) -> RNASeqExportSampleTable {
        let rows = (0..<6).flatMap { index in
            ["T", "B"].enumerated().map { offset, label -> [String] in
                let id = "s\(2 * index + offset + 1)"
                return [id, blank.contains(id) ? "" : "A\(index + 1)", label, index < 3 ? "ctl" : "trt"]
            }
        }
        return RNASeqExportSampleTable(columns: ["sample_id", "animal", "ct", "cond"], rows: rows)
    }

    /// Two tissues of each of four animals at days d0 and d7.
    private func blocked() -> RNASeqExportSampleTable {
        let rows = ["A1", "A2", "A3", "A4"].flatMap { animal in
            ["liver", "spleen"].flatMap { tissue in ["d0", "d7"].map { ["\(animal)_\(tissue)_\($0)", animal, tissue, $0] } }
        }
        return RNASeqExportSampleTable(columns: ["sample_id", "animal", "tissue", "time"], rows: rows)
    }

    private func settings(_ design: [String], _ factor: String, _ numerator: String, _ denominator: String) -> RNASeqExportSettings {
        RNASeqExportSettings(design: design, contrasts: [.init(factor: factor, numerator: numerator, denominator: denominator)])
    }

    /// Writes the folder's three tables and a script of the settings block, the read and the bulk check, then runs it.
    private func runR(_ samples: RNASeqExportSampleTable, _ settings: RNASeqExportSettings, name: String) throws -> (status: Int32, output: String) {
        guard FileManager.default.isExecutableFile(atPath: rscript.path) else {
            try ToolAvailability.skipOrFail("No Rscript at \(rscript.path), so the bulk animals check of the scripts was not run in R. Mount the scratch disk or set LGE_RNASEQ_ENV to the RNA-seq environment.")
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ids = samples.rows.map { $0[0] }
        let files = [
            "samples.tsv": ([samples.columns] + samples.rows).map { $0.joined(separator: "\t") }.joined(separator: "\n") + "\n",
            "counts.tsv": "gene_id\t" + ids.joined(separator: "\t") + "\nG1\t" + ids.map { _ in "1" }.joined(separator: "\t") + "\n",
            "genes.tsv": "gene_id\tnot_host\nG1\tfalse\n",
            "check.R": RNASeqExportTemplates.settingsBlock(settings) + "\n" + RNASeqExportTemplates.readBlock + "\n"
                + RNASeqExportTemplates.animalsCheck(nil, bulkAnimals: true) + "cat(\"animals pass\\n\")\n",
        ]
        for (file, text) in files { try Data(text.utf8).write(to: folder.appendingPathComponent(file)) }
        let log = folder.appendingPathComponent("rscript.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = rscript
        process.arguments = ["--vanilla", "check.R"]
        process.currentDirectoryURL = folder
        process.standardOutput = handle
        process.standardError = handle
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        if finished.wait(timeout: .now() + WaitBudget.lookup.seconds) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + WaitBudget.standard.seconds)
        }
        return (process.terminationStatus, try String(contentsOf: log, encoding: .utf8))
    }

    /// R and Swift agree: both pass, or both refuse in the same words.
    private func assertAgree(
        _ samples: RNASeqExportSampleTable, _ settings: RNASeqExportSettings, name: String, refused: Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        var words: String?
        do { try RNASeqExportDesignCheck.checkBulkAnimals(settings, samples: samples) } catch { words = error.localizedDescription }
        XCTAssertEqual(words != nil, refused, "Swift: \(words ?? "passes")", file: file, line: line)
        let run = try runR(samples, settings, name: name)
        if let words {
            XCTAssertEqual(run.status, 1, run.output, file: file, line: line)
            XCTAssertTrue(run.output.contains(words), "R stops with the Swift words \(words):\n\(run.output)", file: file, line: line)
        } else {
            XCTAssertEqual(run.status, 0, run.output, file: file, line: line)
            XCTAssertTrue(run.output.contains("animals pass"), run.output, file: file, line: line)
        }
    }

    func testTheSim7ColumnsComparedByConditionAreRefusedInRAsInSwift() throws {
        try assertAgree(sim7(), settings(["ct", "cond"], "cond", "trt", "ctl"), name: "sim7", refused: true)
    }

    func testABlankAnimalIsNotCountedInRAsInSwift() throws {
        let blank = Set((3...12).map { "s\($0)" })
        try assertAgree(sim7(blank: blank), settings(["ct", "cond"], "cond", "trt", "ctl"), name: "partial", refused: true)
        try assertAgree(sim7(blank: blank.union(["s2"])), settings(["ct", "cond"], "cond", "trt", "ctl"), name: "one-named", refused: false)
    }

    func testAContrastWithinEachAnimalPassesInRAsInSwift() throws {
        try assertAgree(sim7(), settings(["ct"], "ct", "B", "T"), name: "within", refused: false)
    }

    func testAnimalInTheDesignPassesInRAsInSwiftForTheSim7ColumnsAndABlockedDesign() throws {
        try assertAgree(sim7(), settings(["animal", "cond"], "cond", "trt", "ctl"), name: "sim7-animal", refused: false)
        try assertAgree(blocked(), settings(["animal", "tissue", "time"], "time", "d7", "d0"), name: "blocked", refused: false)
    }

    func testTheBlockedDesignWithoutTheAnimalIsRefusedInRAsInSwift() throws {
        try assertAgree(blocked(), settings(["tissue", "time"], "time", "d7", "d0"), name: "blocked-no-animal", refused: true)
    }

    // MARK: - RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN

    /// `table` with its animal column moved to the end under `column`, and a blank animal column left in its place, as the export
    /// writes a sheet that keeps each animal there, or with no animal column at all, as an edited samples.tsv can be.
    private func moved(_ table: RNASeqExportSampleTable, to column: String, keepBlankAnimal: Bool = true) -> RNASeqExportSampleTable {
        let columns = table.columns.map { $0 == "animal" ? (keepBlankAnimal ? "animal" : nil) : $0 }.compactMap { $0 } + [column]
        let rows = table.rows.map { row in
            zip(table.columns, row).compactMap { name, cell in name == "animal" ? (keepBlankAnimal ? "" : nil) : cell } + [row[1]]
        }
        return RNASeqExportSampleTable(columns: columns, rows: rows)
    }

    func testADonorSubjectOrIndividualColumnIsReadInRAsInSwiftWhenNoSampleNamesAnAnimal() throws {
        for column in ["donor", "subject", "individual"] {
            try assertAgree(moved(sim7(), to: column), settings(["ct", "cond"], "cond", "trt", "ctl"), name: "\(column)-cond", refused: true)
            try assertAgree(moved(sim7(), to: column), settings(["ct"], "ct", "B", "T"), name: "\(column)-within", refused: false)
            try assertAgree(moved(sim7(), to: column), settings([column, "cond"], "cond", "trt", "ctl"), name: "\(column)-design", refused: false)
        }
        try assertAgree(moved(sim7(), to: "donor", keepBlankAnimal: false), settings(["ct", "cond"], "cond", "trt", "ctl"),
                        name: "donor-no-animal-column", refused: true)
        try assertAgree(moved(blocked(), to: "donor"), settings(["tissue", "time"], "time", "d7", "d0"), name: "blocked-donor", refused: true)
    }

    /// A9 gives two columns to C, which group:T:B does not compare, so R and Swift refuse it with the donor column named.
    func testTwoColumnsOfOneDonorInALevelNoContrastComparesAreRefusedInRAsInSwift() throws {
        let animals = ["A1", "A2", "A3", "A4", "A5", "A6", "A7", "A8", "A9", "A9"]
        let groups = ["B", "B", "B", "T", "T", "T", "C", "C", "C", "C"]
        let table = RNASeqExportSampleTable(
            columns: ["sample_id", "animal", "group", "donor"],
            rows: animals.indices.map { ["s\($0 + 1)", "", groups[$0], animals[$0]] })
        try assertAgree(table, settings(["group"], "group", "T", "B"), name: "donor-other", refused: true)
    }

    /// With two columns that name animals, the first of donor, subject and individual is the one read, in R as in Swift. A later
    /// column that shows repeats is not read when the first shows none, and the words name the column read.
    func testTheFirstColumnThatNamesAnAnimalIsTheOneReadInRAsInSwift() throws {
        let conds = ["ctl", "ctl", "ctl", "trt", "trt", "trt"]
        let twice = ["D1", "D1", "D2", "D3", "D3", "D4"]   // D1 gives two columns to ctl and D3 two to trt
        let once = ["U1", "U2", "U3", "U4", "U5", "U6"]
        func table(donor: [String], subject: [String]) -> RNASeqExportSampleTable {
            RNASeqExportSampleTable(
                columns: ["sample_id", "animal", "donor", "subject", "cond"],
                rows: conds.indices.map { ["s\($0 + 1)", "", donor[$0], subject[$0], conds[$0]] })
        }
        let byCondition = settings(["cond"], "cond", "trt", "ctl")
        try assertAgree(table(donor: twice, subject: once), byCondition, name: "donor-repeats-subject-once", refused: true)
        try assertAgree(table(donor: once, subject: twice), byCondition, name: "donor-once-subject-repeats", refused: false)
        try assertAgree(table(donor: Array(repeating: "", count: 6), subject: twice), byCondition, name: "donor-blank-subject-repeats", refused: true)
    }
}
