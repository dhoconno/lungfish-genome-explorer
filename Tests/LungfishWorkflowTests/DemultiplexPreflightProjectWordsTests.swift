// DemultiplexPreflightProjectWordsTests.swift - A run outside a project is refused in words that say what to do
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2 lane X5-1, row DEMUX-PREFLIGHT-PROJECT-TEMP-WORDS. The preflight of a Cutadapt run and `fastq scout`
// keep their work files in a project and threw ProjectTempError, whose words were "Project context required but no
// .lungfish root found above <path>" and named no step. The words now say what a project is, how to make one and what to
// put in it.

import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class DemultiplexPreflightProjectWordsTests: XCTestCase {
    private func assertSaysWhatToDo(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        for needed in [".lungfish", "File > New Project", "mkdir", "nothing was run", "run again"] {
            XCTAssertTrue(words.contains(needed), "\(needed): \(words)", file: file, line: line)
        }
        XCTAssertFalse(words.contains("Project context required"), words, file: file, line: line)
    }

    /// The preflight of a Cutadapt run whose output folder is in no project.
    func testPreflightOutsideAProjectSaysWhatToDo() async throws {
        let root = try TestTempDirectory.make(prefix: "demux-preflight-project-words")
        defer { TestTempDirectory.cleanup(root) }
        let kit = try BarcodeKitRegistry.loadCustomKit(text: "BC01,ACGGTCATAC\nBC02,GCTAAGTCGA\nBC03,TGACCATGTT\n", name: "Three")
        let input = root.appendingPathComponent("reads.fastq")
        try "@r1\nACGGTCATACGGAGAGAGAGAG\n+\nIIIIIIIIIIIIIIIIIIIIII\n".write(to: input, atomically: true, encoding: .utf8)
        let config = DemultiplexConfig(
            inputURL: input, barcodeKit: kit, outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            engine: .cutadapt
        )
        do {
            try await DemultiplexingPipeline().preflight(config: config)
            XCTFail("preflight accepted an output folder outside a project")
        } catch let error as ProjectTempError {
            assertSaysWhatToDo(error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains(root.path), error.localizedDescription)
        }
    }

    /// `fastq scout` makes its work folder beside the input file and throws the same error, with no context at all for
    /// the call that names none.
    func testTheErrorSaysWhatToDoWithAPathAndWithNone() {
        assertSaysWhatToDo(ProjectTempError.projectContextRequired(contextURL: URL(fileURLWithPath: "/tmp/reads.fastq")).localizedDescription)
        // X5-1 review SF-1: the check looked at one path, so the step names that path and not "the input file or the output folder".
        XCTAssertTrue(
            ProjectTempError.projectContextRequired(contextURL: URL(fileURLWithPath: "/tmp/reads.fastq")).localizedDescription
                .contains("put /tmp/reads.fastq inside it"))
        assertSaysWhatToDo(ProjectTempError.projectContextRequired(contextURL: nil).localizedDescription)
    }
}
