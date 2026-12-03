// DemultiplexPlainOutputsCancelTests.swift - A cancel reaches the gzip pass of a run's plain outputs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// Backlog zero lane X2-1, DEMUX-PLAIN-OUTPUTS-DISK-AND-NO-CANCEL. A run whose adapter file repeats a name keeps every
/// read plain until `gzipPlainDemuxOutputs` gzips one output after another, and that pass never checked for a cancel, so
/// Cancel had no point to act there. The pass now checks between files, and a cancel or a failure removes the plain
/// temporaries. The test runs the system gzip.
final class DemultiplexPlainOutputsCancelTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DemultiplexPlainOutputsCancelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    /// Three plain outputs and a run cancelled before its gzip pass. The pass ends cancelled and no plain file stays.
    func testACancelDuringTheGzipPassEndsCancelledAndLeavesNoPlainFile() async throws {
        for name in ["S1", "S2", "unassigned"] {
            try "@\(name)|0\nACGTACGTACGT\n+\nIIIIIIIIIIII\n"
                .write(to: dir.appendingPathComponent("\(name).fastq"), atomically: true, encoding: .utf8)
        }
        let folder: URL = dir
        let task = Task { () throws -> Void in
            withUnsafeCurrentTask { $0?.cancel() }
            try DemultiplexingPipeline().gzipPlainDemuxOutputs(in: folder)
        }
        var thrown: Error?
        do { try await task.value } catch { thrown = error }
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        print("PLAINCANCEL thrown \(String(describing: thrown)); left \(left)")
        XCTAssertTrue(thrown is CancellationError, "the gzip pass ends cancelled, not \(String(describing: thrown))")
        XCTAssertEqual(left.filter { $0.hasSuffix(".fastq") || $0.hasSuffix(".gz.tmp") }, [], "no plain file stays")
    }
}
