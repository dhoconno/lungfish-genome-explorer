// ReadIDBundleSeqKitTests.swift - Real managed SeqKit with occupied would-be intermediate names
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishCLI

final class ReadIDBundleSeqKitTests: XCTestCase {
    func testFreshNamedBundlePreservesBothStandaloneMatesAndRecordsThenRefusesRetry() async throws {
        let root = try TestTempDirectory.make(prefix: "bundle-seqkit")
        defer { TestTempDirectory.cleanup(root) }
        let fm = FileManager.default
        let project = root.resolvingSymlinksInPath().appendingPathComponent("Toy.lungfish", isDirectory: true)
        let output = project.appendingPathComponent("Exports", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let ids = project.appendingPathComponent("ids.txt")
        try Data("pair\n".utf8).write(to: ids)
        var arguments = ["--by-id", "--ids", ids.path, "--bundle-name", "Fixture", "--quiet"]
        var original = [URL: Data]()
        for mate in [1, 2] {
            let input = project.appendingPathComponent("input\(mate).fastq")
            let bases = String(repeating: "N", count: mate + 3)
            let quality = String(repeating: "!", count: bases.count)
            try Data("@pair\n\(bases)\n+\n\(quality)\n".utf8).write(to: input)
            arguments += ["--source", input.path]
            let loose = output.appendingPathComponent("x_R\(mate).fastq.gz")
            for entry in [loose] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: loose) {
                let bytes = Data("preserve \(entry.lastPathComponent)".utf8)
                try bytes.write(to: entry, options: .withoutOverwriting)
                original[entry] = bytes
            }
        }

        let request = try ExtractReadsSubcommand.parse(arguments + ["--output", output.appendingPathComponent("x.fastq").path])
        let first = try await request.extract()
        XCTAssertEqual(first.readCount, 2)
        let leaf = ExtractionBundleNaming.bundleName(source: "Fixture", selection: "extract") + ".lungfishfastq"
        let bundle = output.appendingPathComponent(leaf, isDirectory: true)
        XCTAssertEqual(first.outputs, [bundle.path])
        for (entry, bytes) in original { XCTAssertEqual(try Data(contentsOf: entry), bytes) }
        for mate in [1, 2] {
            let payload = bundle.appendingPathComponent("x_R\(mate).fastq.gz")
            let record = try XCTUnwrap(ProvenanceRecorder.findProvenanceEnvelope(for: payload))
            let descriptor = try XCTUnwrap(record.envelope.output)
            XCTAssertEqual(descriptor.path, payload.standardizedFileURL.path)
            XCTAssertEqual(descriptor.checksumSHA256, try ProvenanceFileHasher.sha256(of: payload))
        }
        let marker = bundle.appendingPathComponent("keep-me")
        try Data("first".utf8).write(to: marker, options: .withoutOverwriting)
        let before = Set(try fm.contentsOfDirectory(atPath: output.path))
        XCTAssertFalse(before.contains { $0.hasPrefix(".extract-bundle-") })
        let retry = try ExtractReadsSubcommand.parse(arguments + ["--output", output.appendingPathComponent("different.fastq").path])
        do {
            _ = try await retry.extract()
            XCTFail("Expected an occupied bundle refusal even though --output changed")
        } catch let refusal as ExtractReadsRefusal {
            XCTAssertTrue(refusal.message.contains(leaf), refusal.message)
        }
        XCTAssertEqual(try Data(contentsOf: marker), Data("first".utf8))
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: output.path)), before)
        for (entry, bytes) in original { XCTAssertEqual(try Data(contentsOf: entry), bytes) }
    }
}
