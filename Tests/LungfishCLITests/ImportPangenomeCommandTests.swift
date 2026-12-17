// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishIO
import LungfishWorkflow
import XCTest
@testable import LungfishCLI

private enum PangenomeCapture {
    static func run(in scratch: ImportStreamCapture.Scratch, valid: Bool) async throws -> ImportStreamCapture.Output {
        try scratch.write("Project.lungfish/metadata.json", #"{"name":"CLI example"}"#)
        let input = try scratch.write("graph.gfa", valid
            ? "S\ta\tAC\nS\tb\tGA\nL\ta\t+\tb\t-\t0M\nP\tone\ta+,b-\t*\n"
            : "S\ta\tAC\nL\ta\t+\tmissing\t+\t0M\n")
        let args = ["import", "pangenome", input.path, "--project", scratch.project.path, "--format", "json"]
        let command = try XCTUnwrap(try LungfishCLI.parseAsRoot(args) as? ImportCommand.PangenomeSubcommand)
        return try await ImportStreamCapture.capture(in: scratch) { try await command.run() }
    }
}

extension CLIEventTranscriptCoverageTests {
    static func importPangenomeCaptures() -> [Capture] {
        ["complete", "failed"].map { name in
            Capture(leaf: "import pangenome", name: name) { _ in
                let scratch = try ImportStreamCapture.Scratch()
                defer { scratch.remove() }
                return try await PangenomeCapture.run(in: scratch, valid: name == "complete").standardOutput
            }
        }
    }
}

final class ImportPangenomeCommandTests: XCTestCase {
    func testGraphCompletionPublishesTheBundleAndItsRecordedCommandReplays() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let output = try await PangenomeCapture.run(in: scratch, valid: true)
        XCTAssertNil(output.thrown)
        let last = try XCTUnwrap(output.standardOutput.last)
        let line = try JSONDecoder().decode(CLIEventLine.self, from: Data(last.utf8))
        guard case .complete(let paths, _) = line.event else { return XCTFail("Expected completion.") }
        XCTAssertEqual(paths, ["/work/Project.lungfish/Imports/graph.lungfishpan"])
        XCTAssertEqual(line.artifacts.first?.kind, "pangenome")
        XCTAssertEqual(line.artifacts.first?.path, paths.first)
        let bundle = scratch.resolved(try XCTUnwrap(paths.first))
        let first = try PangenomeBundle.read(bundle)
        guard case .graph(let graph) = first.content else { return XCTFail("Expected graph.") }
        XCTAssertEqual(try graph.sequence(for: XCTUnwrap(graph.paths.first)), "ACTC")

        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: bundle))
        let original = scratch.root.appendingPathComponent("graph.gfa")
        // Portable receipts keep only a label for an external source. Relink the
        // known original before replaying the command into the second project.
        var recorded = record.argv
        guard recorded.count == 8 else { return XCTFail("Unexpected import arguments.") }
        XCTAssertEqual(recorded[3], "<external>/graph.gfa")
        recorded[3] = original.path
        XCTAssertEqual(Array(recorded.prefix(5)), Array(PangenomeImport.command(
            source: original, project: scratch.project
        ).prefix(5)))
        XCTAssertEqual(URL(fileURLWithPath: recorded[5]).standardizedFileURL.path, scratch.project.standardizedFileURL.path)
        XCTAssertEqual(Array(recorded.suffix(2)), ["--format", "json"])
        var arguments = Array(recorded.dropFirst())
        let target = scratch.root.appendingPathComponent("Second Δ.lungfish", isDirectory: true)
        try scratch.write("Second Δ.lungfish/metadata.json", #"{"name":"Second"}"#)
        let projectIndex = try XCTUnwrap(arguments.firstIndex(of: "--project"))
        arguments[projectIndex + 1] = target.path
        let replay = try XCTUnwrap(try LungfishCLI.parseAsRoot(arguments) as? ImportCommand.PangenomeSubcommand)
        let result = try await ImportStreamCapture.capture(in: scratch) { try await replay.run() }
        XCTAssertNil(result.thrown)
        let second = try PangenomeBundle.read(target.appendingPathComponent("Imports/graph.lungfishpan"))
        XCTAssertEqual(first.source, second.source)
        XCTAssertEqual(first.digest, second.digest)
        XCTAssertEqual(first.session, second.session)
    }

    func testInvalidGraphProducesOneFailureAndNoBundle() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let output = try await PangenomeCapture.run(in: scratch, valid: false)
        XCTAssertNotNil(output.thrown)
        let lines = try output.standardOutput.map { try JSONDecoder().decode(CLIEventLine.self, from: Data($0.utf8)) }
        XCTAssertEqual(lines.compactMap(\.eventName), ["start", "progress", "failed"])
        guard case .failed(let message, _) = lines.last?.event else { return XCTFail("Expected failure.") }
        XCTAssertTrue(message.contains("missing"))
        let imports = scratch.project.appendingPathComponent("Imports")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: imports.path)) ?? []
        XCTAssertTrue(files.isEmpty)
    }

    func testBothSourceAndProjectAreRequired() {
        XCTAssertThrowsError(try LungfishCLI.parseAsRoot(["import", "pangenome", "genes.Rtab"]))
        XCTAssertThrowsError(try LungfishCLI.parseAsRoot(["import", "pangenome", "--project", "A.lungfish"]))
    }
}
