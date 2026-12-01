// GeneiousConcurrentSameNameTests.swift - two Geneious imports that choose one name at once take two names
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-CONCURRENT-SAME-NAME. The final name was only chosen at the start and taken at the last move, so two
/// imports that chose one name at once both ran to the end and the second failed on the move with a bare
/// "File exists". The second must take the next free name, as the name chooser does.
final class GeneiousConcurrentSameNameTests: XCTestCase {
    /// Holds the bundle step of the first import until the second import has finished, so the order is not a race.
    private actor Gate {
        private var isParked = false
        private var isReleased = false
        private var parkedWaiter: CheckedContinuation<Void, Never>?
        private var releaseWaiter: CheckedContinuation<Void, Never>?

        /// Called by the first import's bundle step. It reports that the import is under way, then waits.
        func parkUntilReleased() async {
            markParked()
            if isReleased { return }
            await withCheckedContinuation { releaseWaiter = $0 }
        }

        func markParked() {
            isParked = true
            parkedWaiter?.resume()
            parkedWaiter = nil
        }

        func waitUntilParked() async {
            if isParked { return }
            await withCheckedContinuation { parkedWaiter = $0 }
        }

        func release() {
            isReleased = true
            releaseWaiter?.resume()
            releaseWaiter = nil
        }
    }

    func testTwoImportsThatChooseOneNameAtOnceTakeTwoNames() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try ">ref\nACGT\n".write(to: source.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)
        let gate = Gate()

        // The first import is under way, and holds its name, when the second starts and runs to the end.
        let first = Task { () -> Result<GeneiousImportResult, Error> in
            let service = stageTestService(referenceImporter: { sourceURL, outputDirectory, preferredName in
                await gate.parkUntilReleased()
                return try await stageTestStandInImporter(sourceURL, outputDirectory, preferredName)
            })
            do {
                let result = try await service.importGeneiousExport(sourceURL: source, projectURL: projectURL)
                await gate.markParked()
                return .success(result)
            } catch {
                await gate.markParked()
                return .failure(error)
            }
        }
        await gate.waitUntilParked()
        let second: Result<GeneiousImportResult, Error>
        do {
            second = .success(try await stageTestService().importGeneiousExport(sourceURL: source, projectURL: projectURL))
        } catch {
            second = .failure(error)
        }
        await gate.release()
        let firstOutcome = await first.value

        var names: [String] = []
        for (label, outcome) in [("first", firstOutcome), ("second", second)] {
            switch outcome {
            case .success(let result):
                names.append(result.collectionURL.lastPathComponent)
            case .failure(let error):
                XCTFail("The \(label) import must take a free name and finish, but it failed: \(error.localizedDescription)")
            }
        }
        XCTAssertEqual(names.sorted(), ["Source Geneious Import", "Source Geneious Import 2"])
        let importsURL = projectURL.appendingPathComponent("Geneious Imports")
        XCTAssertEqual(
            ((try? FileManager.default.contentsOfDirectory(atPath: importsURL.path)) ?? []).sorted(),
            ["Source Geneious Import", "Source Geneious Import 2"],
            "Two folders and no stage may be left."
        )
    }
}
