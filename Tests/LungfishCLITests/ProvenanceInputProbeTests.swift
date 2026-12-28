// ProvenanceInputProbeTests.swift - Discover a data file's record without loading the payload as JSON
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ProvenanceInputProbeTests: XCTestCase {
    func testOrdinaryPayloadsStopInTheFirstFourBytes() throws {
        let root = try TestTempDirectory.make(prefix: "ProvenanceInputProbe")
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("unknown")
        let prefixes = [Data("@toy".utf8), Data(">toy".utf8), Data("BAM".utf8), Data([0x1f, 0x8b]), Data([0, 0, 0, 0])]
        for prefix in prefixes {
            try (prefix + Data(repeating: 0, count: 128 * 1024)).write(to: file)
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            XCTAssertFalse(try ProvenanceCommand.hasJSONObjectPrefix(handle))
            XCTAssertLessThanOrEqual(try handle.offset(), 4)
        }
    }

    func testDataFileStillResolvesAndExportsItsAdjacentRecord() throws {
        let root = try TestTempDirectory.make(prefix: "ProvenanceInputData")
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("sample.fastq")
        try Data("@toy\nNNNN\n+\n!!!!\n".utf8).write(to: file)
        let descriptor = try ProvenanceFileDescriptor.file(url: file, format: .fastq, role: .output)
        let record = ProvenanceEnvelope(
            workflowName: "Synthetic output", toolName: "fixture", toolVersion: "1",
            files: [descriptor], output: descriptor, outputs: [descriptor], exitStatus: 0
        )
        let adjacent = ProvenanceRecorder.fileSidecarURL(for: file)
        try ProvenanceWriter(signingProvider: nil).write(record, toSidecar: adjacent)
        let selected = try ProvenanceCommand.resolveProvenanceReading(file)
        XCTAssertEqual(selected.reading.envelope.id, record.id)
        XCTAssertEqual(selected.sidecarURL.path, adjacent.path)
        let output = root.appendingPathComponent("report", isDirectory: true)
        _ = try ProvenanceCommand.ExportSubcommand.exportReport(.init(
            input: file.path, exportFormat: "json", output: output.path, allowUnpinned: false, processArguments: []
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.appendingPathComponent("provenance.json").path))
    }

    func testCustomNamedRecordWinsButPrimitiveDataStillDefersToItsSidecar() throws {
        let root = try TestTempDirectory.make(prefix: "ProvenanceInputCustom")
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("custom.fastq")
        let writer = ProvenanceWriter(signingProvider: nil)
        let direct = ProvenanceEnvelope(workflowName: "Direct", toolName: "fixture")
        let external = ProvenanceEnvelope(workflowName: "Adjacent", toolName: "fixture")
        try writer.write(external, toSidecar: ProvenanceRecorder.fileSidecarURL(for: file))
        try writer.write(direct, toSidecar: file)
        var padded = Data(repeating: 0x20, count: 9000)
        padded.append(try Data(contentsOf: file))
        try padded.write(to: file)
        let own = try ProvenanceCommand.resolveProvenanceReading(file)
        XCTAssertEqual(own.sidecarURL.path, file.path)
        XCTAssertEqual(own.reading.envelope.id, direct.id)
        try Data("{}".utf8).write(to: file)
        let found = try ProvenanceCommand.resolveProvenanceReading(file)
        XCTAssertEqual(found.reading.envelope.id, external.id)

        let directory = ProvenanceEnvelope(workflowName: "Directory", toolName: "fixture")
        try writer.write(directory, to: root)
        XCTAssertEqual(try ProvenanceCommand.resolveProvenanceReading(root).reading.envelope.id, directory.id)
    }

    func testUTFByteOrderMarksAndWhitespaceDoNotHideObjects() throws {
        let root = try TestTempDirectory.make(prefix: "ProvenanceInputEncoding")
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("history")
        let formats: [(String.Encoding, [UInt8])] = [
            (.utf8, [0xef, 0xbb, 0xbf]), (.utf16LittleEndian, [0xff, 0xfe]), (.utf16BigEndian, [0xfe, 0xff]),
            (.utf32LittleEndian, [0xff, 0xfe, 0, 0]), (.utf32BigEndian, [0, 0, 0xfe, 0xff]),
        ]
        for (encoding, mark) in formats {
            let body = try XCTUnwrap(" \t\r\n{}".data(using: encoding))
            for content in [body, Data(mark) + body] {
                try content.write(to: file)
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                XCTAssertTrue(try ProvenanceCommand.hasJSONObjectPrefix(handle))
            }
        }
    }
}
