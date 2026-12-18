// SPDX-License-Identifier: MIT
import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest

final class MapPangenomeInputTests: XCTestCase {
    func testTwoFileBundleNeverSilentlyMapsOnlyR1() async throws {
        let cli = try XCTUnwrap(CLISIGTERMHarness.cliBinaryURL(for: Self.self))
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let project = root.appendingPathComponent("Practice.lungfish", isDirectory: true)
        let graph = project.appendingPathComponent("Imports/Graph.lungfishpan", isDirectory: true)
        let bundle = project.appendingPathComponent("Reads/Sample.lungfishfastq", isDirectory: true)
        for directory in [graph, bundle] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        // Input refusal must precede loading the graph or probing the local vg installation.
        try Data("{}".utf8).write(to: project.appendingPathComponent("metadata.json"))
        try Data("{}".utf8).write(to: graph.appendingPathComponent("manifest.json"))
        try Data("placeholder".utf8).write(to: graph.appendingPathComponent("dataset.pan"))
        for end in [1, 2] {
            try Data("@same/\(end)\nACGT\n+\nIIII\n".utf8)
                .write(to: bundle.appendingPathComponent("sample_R\(end).fastq"))
        }
        let result = try await ToolProcess.run(ToolProcessSpec(
            executableURL: cli,
            arguments: ["map-pangenome", bundle.path, "--project", project.path, "--graph", graph.path, "--format", "json"],
            environment: CLISIGTERMHarness.childEnvironment(overriding: [
                "LUNGFISH_STORAGE_ROOT": root.appendingPathComponent("storage").path,
                "LUNGFISH_CONDA_ROOT": root.appendingPathComponent("conda").path
            ]), timeout: .seconds(60)))
        XCTAssertNotEqual(result.status, 0)
        let events = try result.stdoutText.split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        XCTAssertEqual(events.compactMap { $0["event"] as? String }, ["start", "failed"])
        let message = try XCTUnwrap(events.last?["error"] as? String)
        XCTAssertTrue(message.contains("R1 and R2") && message.contains("--paired"), message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("Analyses").path))
    }
}
