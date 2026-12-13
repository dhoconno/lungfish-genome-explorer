import Foundation
import XCTest
import LungfishWorkflow
@testable import LungfishCLI

final class ReportCollectionTests: XCTestCase {
    func testExportsTablesAndOriginalsAsOneRelocatableGroup() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let input = scratch.appendingPathComponent("input")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        let table = input.appendingPathComponent("depth.tsv")
        let fasta = input.appendingPathComponent("consensus.fa")
        let data = Data(">synthetic\nNNNN\n".utf8)
        try Data("Position\tDepth\n1\t10\n2\t0\n3\t+AT\n4\t-AT\n5\t-0.42\n".utf8).write(to: table)
        try data.write(to: fasta)
        let group = ReportCollection(name: "Review", items: [
            .init(source: "depth.tsv", name: "Depth", format: "csv", layout: .original),
            .init(source: "consensus.fa", name: "Consensus", format: "original", layout: .original)
        ])
        XCTAssertEqual(group.unbound().items.map(\.source), ["", ""])
        XCTAssertEqual(group.unbound().items.map(\.id), group.items.map(\.id))
        let output = scratch.appendingPathComponent("output")
        let command = try BundleExportReport.parse([
            "--input", input.path, "--output", output.path, "--collection-json", try group.json(), "--quiet"
        ])
        try await command.run()
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: output))
        let inputs = record.files.filter { $0.role == .input }
        XCTAssertEqual(inputs.count, 2)
        XCTAssertEqual(record.outputs.count, 3)
        for item in inputs + record.outputs {
            XCTAssertEqual(try ProvenanceFileHasher.sha256(of: URL(fileURLWithPath: item.path)), item.checksumSHA256)
        }
        let moved = scratch.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: output, to: moved)
        let saved = try ReportCollection.open(in: moved)
        XCTAssertEqual(saved.collection.id, group.id)
        XCTAssertEqual(saved.collection.version, 1)
        XCTAssertEqual(saved.files.map(\.fileName), ["Depth.csv", "Consensus.fa"])
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("Consensus.fa")), data)
        XCTAssertEqual(try String(contentsOf: moved.appendingPathComponent("Depth.csv"), encoding: .utf8),
                       "Position,Depth\n1,10\n2,0\n3,+AT\n4,-AT\n5,-0.42\n")
        XCTAssertEqual(try Data(contentsOf: fasta), data)
    }

    func testPreflightRejectsMissingFieldsAndEscapesBeforePublishingAnyOutput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("A\tB\n1\t2\n".utf8).write(to: root.appendingPathComponent("input.tsv"))
        let output = root.appendingPathComponent("output")
        for item in [
            ReportCollection.Item(source: "input.tsv", name: "Workbook", format: "xlsx", layout: .ryan),
            .init(source: "missing.fa", name: "Consensus", format: "original", layout: .original),
            .init(source: "../input.tsv", name: "Table", format: "csv", layout: .original),
            .init(source: "input.tsv", name: "../escape", format: "tsv", layout: .original)
        ] {
            let group = ReportCollection(name: "Invalid", items: [item])
            do {
                let command = try BundleExportReport.parse([
                    "--input", root.path, "--output", output.path, "--collection-json", try group.json(), "--quiet"
                ])
                try await command.run()
                XCTFail("An incompatible collection was exported.")
            } catch {
                XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            }
        }
    }
}
