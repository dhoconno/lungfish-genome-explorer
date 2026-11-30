// RNASeqResultWriterNameTests.swift - The folder name the writer accepts, and where it stages outside a project (backlog zero lane W10-7)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-RESULT-FOLDER-NAME-UNSANITIZED (ARCH 4). The writer takes the folder's name from its caller, and a name such as
// `a:b` fails on an ExFAT drive with a system message. The writer refuses a stem that the one sample sanitizer
// (`SampleFolderNaming.sanitizedDirectoryName`) would change, in words, before it makes a stage. Import, quant and adopt
// name their folders through `AnalysesFolder.batchSampleFileURL`, whose names the sanitizer leaves as they are, and a
// test below holds that, so the refusal never reaches them.
//
// RNASEQ-WRITER-OUTSIDE-PROJECT. A destination outside a project stages in a hidden sibling on the same volume and
// renames at the end, as `import fastq` does. The writer has done this for any destination, so its test is a pin.

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// What the stage observer saw, kept for the asserts after the write.
private final class StageSighting: @unchecked Sendable {
    var calls = 0
    var parent = ""
    var name = ""
}

extension RNASeqResultWriterTests {
    func testAFolderNameTheSampleRuleWouldChangeIsRefusedBeforeAnyFileIsWritten() throws {
        let request = try salmonRequest(quantTable())
        let cases: [(name: String, suggested: String)] = [
            ("a:b", "a_b"), ("what?", "what"), ("my run", "my_run"), (".hidden", "hidden"), ("-lead", "lead"),
        ]
        for (name, suggested) in cases {
            let result = analyses.appendingPathComponent("\(name).lungfishrnaseq", isDirectory: true)
            let seen = StageSighting()
            let writer = RNASeqResultWriter(provenanceWriter: unsigned, stageObserver: { _, _ in seen.calls += 1 })
            XCTAssertThrowsError(try writer.write(request, to: result, envelope: envelope()), "\(name) is refused") { error in
                XCTAssertTrue(error is RNASeqResultWriterError, "\(name) gave \(error)")
                let words = error.localizedDescription
                XCTAssertTrue(words.contains("\(name).lungfishrnaseq"), "the words name the folder asked for. \(words)")
                XCTAssertTrue(words.contains("\(suggested).lungfishrnaseq"), "the words name the folder the rule gives. \(words)")
            }
            XCTAssertEqual(seen.calls, 0, "\(name) made no stage")
            XCTAssertEqual(try names(in: analyses), [], "\(name) wrote nothing, not a stage and not a result")
            // A base that wrote the folder must not hide the next case.
            try? FileManager.default.removeItem(at: result)
        }
    }

    func testTheWordsOfTheRefusalNameTheRuleAndWhatToDo() {
        let words = RNASeqResultWriterError.folderNameWouldChange(name: "a:b.lungfishrnaseq", suggested: "a_b.lungfishrnaseq")
            .localizedDescription
        XCTAssertEqual(
            words,
            "A result folder name holds letters, digits, dots, hyphens and underscores, and starts and ends with a letter or digit. "
                + "a:b.lungfishrnaseq would be a_b.lungfishrnaseq, so the RNA-seq result was not written. "
                + "Use a_b.lungfishrnaseq or choose another name.")
    }

    /// Import, quant and adopt call `AnalysesFolder.batchSampleFileURL`. Its names are fixed points of the rule, so the
    /// refusal never reaches a person who typed an awkward `--name`, and a drift between the two policies shows here.
    func testEveryFolderNameTheCallersBuildFromAnAwkwardNamePassesTheRule() throws {
        let request = try salmonRequest(quantTable())
        let writer = RNASeqResultWriter(provenanceWriter: unsigned)
        let awkward = ["a:b", "what?", "my run", ".hidden", "x__y", "a.b", "-lead", "trail_", "naïve", "日本語", "..", "", "  padded  "]
        for raw in awkward {
            let url = AnalysesFolder.batchSampleFileURL(
                named: raw, extension: RNASeqResultBundle.directoryExtension, in: analyses)
            XCTAssertNoThrow(try writer.write(request, to: url, envelope: envelope()), "\(raw) became \(url.lastPathComponent)")
            try? FileManager.default.removeItem(at: url)
        }
    }

    func testAWriteToAFolderOutsideAProjectStagesAsAHiddenSiblingAndLeavesTheResultAndNoStage() throws {
        // A folder the person chose. It is no project and no Analyses folder, and its own name has a space the rule
        // never looks at, since the rule reads the result's name alone.
        let chosen = tempRoot.appendingPathComponent("my output", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let result = chosen.appendingPathComponent("counts.lungfishrnaseq", isDirectory: true)
        let seen = StageSighting()
        let writer = RNASeqResultWriter(provenanceWriter: unsigned, stageObserver: { stage, url in
            guard stage == .recordWritten else { return }
            seen.parent = url.deletingLastPathComponent().standardizedFileURL.path
            seen.name = url.lastPathComponent
        })
        try writer.write(try salmonRequest(quantTable()), to: result, envelope: envelope())
        XCTAssertEqual(seen.parent, chosen.standardizedFileURL.path, "the stage is a sibling of the result, so the rename stays on one volume")
        XCTAssertTrue(seen.name.hasPrefix("."), "the stage is hidden. \(seen.name)")
        XCTAssertTrue(seen.name.contains("counts"), "the stage carries the result's name. \(seen.name)")
        XCTAssertNotNil(UUID(uuidString: String(seen.name.suffix(36))), "the stage ends in a UUID. \(seen.name)")
        XCTAssertEqual(try names(in: chosen), ["counts.lungfishrnaseq"], "the result is there and no stage is left")
        XCTAssertTrue(try RNASeqResultBundle.verifyChecksums(of: result).isEmpty)
    }

    func testAThrowWhileWritingOutsideAProjectLeavesNeitherStageNorResult() throws {
        struct Boom: Error {}
        let chosen = tempRoot.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let writer = RNASeqResultWriter(provenanceWriter: unsigned, stageObserver: { stage, _ in
            if stage == .tablesWritten { throw Boom() }
        })
        let request = try salmonRequest(quantTable())
        XCTAssertThrowsError(try writer.write(request, to: chosen.appendingPathComponent("x.lungfishrnaseq"), envelope: envelope())) {
            XCTAssertTrue($0 is Boom)
        }
        XCTAssertEqual(try names(in: chosen), [])
    }
}
