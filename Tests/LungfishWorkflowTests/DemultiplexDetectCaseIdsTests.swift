// DemultiplexDetectCaseIdsTests.swift - Detect refuses the ids that a Mac disk takes for one name, as a run does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2 lane X5-2, row DEMUX-DETECT-CASE-IDS-UNDERCOUNT (F1 review, BIO check 5, S3). Detect names each
// barcode's output after its id and counts the reads of each file, so a definition whose ids differ only in capital
// letters made one file on a Mac disk. Detect then showed one row and a scanned total below the reads it read. A run of
// that definition is refused before it writes anything (DEMUX-SHARED-NAME-CASE-FOLD), so Detect now refuses it in the
// same words, before it reads a name or starts a tool, which is why these tests need no tool.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexDetectCaseIdsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "demux-detect-case-ids")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
    }

    /// The F1 probe's 13 reads in a project, 6 that start with S1's barcode and 7 that start with s1's.
    private func probeReads() throws -> URL {
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let insert = String(repeating: "GGCCAATT", count: 5)
        var text = ""
        for (name, barcode, count) in [
            ("upper", DemultiplexCaseFoldNamesTests.upperBarcode, 6), ("lower", DemultiplexCaseFoldNamesTests.lowerBarcode, 7),
        ] {
            for index in 1...count {
                let sequence = barcode + insert
                text += "@\(name)\(index)\n\(sequence)\n+\n\(String(repeating: "I", count: sequence.count))\n"
            }
        }
        let url = project.appendingPathComponent("reads.fastq")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The probe's definition S1 and s1 on its 13 reads. At the base Detect ran, showed one row for the one file the two ids
    /// made and scanned fewer than the 13 reads it read. It must refuse the definition in the words of the run's refusal.
    func testDetectRefusesIdsThatDifferOnlyInCaseInsteadOfCountingOneRow() async throws {
        let input = try probeReads()
        do {
            let result = try await DemultiplexingPipeline().scout(
                inputURL: input, kit: try DemultiplexCaseFoldNamesTests.probeKit(), progress: { _, _ in }
            )
            XCTFail("Detect scanned \(result.readsScanned) of 13 reads and showed \(result.detections.count) row(s) for S1 and s1")
        } catch {
            XCTAssertTrue(String(describing: error).hasPrefix("sampleNamesDifferOnlyInCase("), "\(error)")
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("\"S1\" and \"s1\""), words)
            XCTAssertTrue(words.contains("differ only in capital letters"), words)
        }
    }

    /// An id `unassigned` in any case names the file Detect reads as the reads with no barcode, so the barcode's own count
    /// was read as the unassigned reads (F1 review, should-fix 1). Detect refuses it as the run does.
    func testDetectRefusesAnIdThatIsTheUnassignedFile() async throws {
        let input = try probeReads()
        let kit = try DemultiplexCaseFoldNamesTests.definitionKit([
            "Unassigned,\(DemultiplexCaseFoldNamesTests.upperBarcode)", "S2,\(DemultiplexCaseFoldNamesTests.lowerBarcode)",
        ])
        do {
            let result = try await DemultiplexingPipeline().scout(inputURL: input, kit: kit, progress: { _, _ in })
            XCTFail("Detect scanned \(result.readsScanned) of 13 reads and read the barcode Unassigned as the reads with no barcode")
        } catch {
            XCTAssertTrue(String(describing: error).hasPrefix("sampleNameIsTheUnassignedOutput("), "\(error)")
            XCTAssertTrue(error.localizedDescription.contains("\"Unassigned\""), error.localizedDescription)
        }
    }
}
