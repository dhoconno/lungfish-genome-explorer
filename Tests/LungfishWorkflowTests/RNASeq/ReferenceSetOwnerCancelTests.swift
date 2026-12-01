// ReferenceSetOwnerCancelTests.swift - A cancelled build stops at the next chunk of a hash or a copy (lane X5-8, REFSET-CANCEL-SLOW-IN-HASH-COPY)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// The files the hasher began to read, in order, as `ProvenanceFileHasher.readObserver` tells it.
private final class ReadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var read: [String] = []

    var names: [String] { lock.withLock { read } }

    func record(_ url: URL) { lock.withLock { read.append(url.lastPathComponent) } }
}

/// Cancels the task this runs in, as a SIGTERM to the CLI or a stop in the app does.
private func cancelCurrentTask() {
    withUnsafeCurrentTask { (task: UnsafeCurrentTask?) -> Void in task?.cancel() }
}

/// The hasher checks for cancellation before each chunk it reads (`FileDigest.sha256(of:chunkSize:cancellationCheck:)`), so a
/// task cancelled while it hashes stops at the next chunk and never reads on to the end of a file or to the next input.
final class ReferenceSetOwnerCancelTests: XCTestCase {
    var base: URL!

    var inputs: URL { base.appendingPathComponent("inputs", isDirectory: true) }

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("refset-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: inputs, withIntermediateDirectories: true)
        try Data(ReferenceSetOwnerTests.genome.utf8).write(to: inputs.appendingPathComponent("genome.fa"))
        try Data(ReferenceSetOwnerTests.annotation.utf8).write(to: inputs.appendingPathComponent("genes.gtf"))
        try Data(ReferenceSetOwnerTests.virus.utf8).write(to: inputs.appendingPathComponent("virus.fa"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func owner() -> ReferenceSetOwner {
        ReferenceSetOwner(
            storageRoot: base.appendingPathComponent("root", isDirectory: true), deriver: StandInTranscriptDeriver(),
            provenanceWriter: ProvenanceWriter(signingProvider: nil))
    }

    private func request() -> ReferenceSetRequest {
        let virus = ReferenceSetExtraInput(name: "virus", kind: .virus, fasta: inputs.appendingPathComponent("virus.fa"))
        return ReferenceSetRequest(
            name: "Test set", species: "Testus examplus", assemblyName: "T1", annotationSource: "TestDB", annotationRelease: "7",
            genome: inputs.appendingPathComponent("genome.fa"), annotation: inputs.appendingPathComponent("genes.gtf"),
            extras: [virus], layout: .lge)
    }

    /// The task cancels itself as the hasher opens the genome, the first input. The hasher stops at its check before the
    /// first chunk, so the annotation and the extra are never opened.
    func testACancelledTaskStopsHashingAtTheFirstChunkOfTheFirstInput() async throws {
        let (owner, request, log) = (owner(), request(), ReadLog())
        let ended = await Task { () -> String in
            ProvenanceFileHasher.$readObserver.withValue({ url in
                log.record(url)
                cancelCurrentTask()
            }) {
                do {
                    _ = try owner.hashInputs(request)
                    return "finished"
                } catch is CancellationError {
                    return "cancelled"
                } catch {
                    return "\(error)"
                }
            }
        }.value
        XCTAssertEqual(log.names, ["genome.fa"], "the annotation and the extra are never opened")
        XCTAssertEqual(ended, "cancelled")
    }

    /// A task that is cancelled before it copies starts no copy, since one copy of a large genome on a slow disk outlasts
    /// the app's grace.
    func testACancelledTaskCopiesNothing() async throws {
        let (owner, source) = (owner(), inputs.appendingPathComponent("genome.fa"))
        let sha = try ProvenanceFileHasher.sha256(of: source)
        let stage = base.appendingPathComponent("stage", isDirectory: true)
        let ended = await Task { () -> String in
            cancelCurrentTask()
            do {
                _ = try owner.copyChecked(source, to: "genome/genome.fa", in: stage, sha: sha)
                return "finished"
            } catch is CancellationError {
                return "cancelled"
            } catch {
                return "\(error)"
            }
        }.value
        XCTAssertEqual(ended, "cancelled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.appendingPathComponent("genome/genome.fa").path), "no copy is started")
    }

    /// The task cancels itself as the hasher opens the copy to read it back. It stops at its check before the first chunk.
    func testACancelledTaskStopsReadingTheCopyBackAtItsFirstChunk() async throws {
        let (owner, source, log) = (owner(), inputs.appendingPathComponent("genome.fa"), ReadLog())
        let sha = try ProvenanceFileHasher.sha256(of: source)
        let stage = base.appendingPathComponent("stage", isDirectory: true)
        let ended = await Task { () -> String in
            ProvenanceFileHasher.$readObserver.withValue({ url in
                log.record(url)
                cancelCurrentTask()
            }) {
                do {
                    _ = try owner.copyChecked(source, to: "genome/genome.fa", in: stage, sha: sha)
                    return "finished"
                } catch is CancellationError {
                    return "cancelled"
                } catch {
                    return "\(error)"
                }
            }
        }.value
        XCTAssertEqual(ended, "cancelled", "the read-back of the copy checks before its first chunk")
        XCTAssertEqual(log.names, ["genome.fa"], "the copy was opened to be read back, once")
    }
}
