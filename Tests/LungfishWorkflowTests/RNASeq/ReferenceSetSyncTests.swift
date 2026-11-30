// ReferenceSetSyncTests.swift - A set cut short by a crash is not settled (lane W9-3, REFSET-COPIES-NOT-SYNCED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// Builds the set of `ReferenceSetOwnerTests` with no extras and the annotation given, under `root`. The inputs go in `inputs`.
func buildSyncTestSet(
    root: URL, inputs: URL, annotation: String, deriver: StandInTranscriptDeriver = StandInTranscriptDeriver()
) async throws -> ReferenceSetOutcome {
    try Data(ReferenceSetOwnerTests.genome.utf8).write(to: inputs.appendingPathComponent("genome.fa"))
    try Data(annotation.utf8).write(to: inputs.appendingPathComponent("genes.gtf"))
    let request = ReferenceSetRequest(
        name: "Test set", species: "Testus examplus", assemblyName: "T1", annotationSource: "TestDB", annotationRelease: "7",
        genome: inputs.appendingPathComponent("genome.fa"), annotation: inputs.appendingPathComponent("genes.gtf"), extras: [],
        layout: .lge)
    return try await ReferenceSetOwner(storageRoot: root, deriver: deriver, provenanceWriter: ProvenanceWriter(signingProvider: nil))
        .build(request)
}

/// A file one byte shorter, as a crash leaves a file whose last bytes never reached the disk.
func cutFileShort(_ url: URL) throws {
    let handle = try FileHandle(forUpdating: url)
    defer { try? handle.close() }
    let size = try handle.seekToEnd()
    try handle.truncate(atOffset: size - 1)
}

final class ReferenceSetSyncTests: XCTestCase {
    var base: URL!
    var root: URL!
    var inputs: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("refset-sync-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("root", isDirectory: true)
        inputs = base.appendingPathComponent("inputs", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: inputs, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    /// A copy that the set's record names is as long as the file it came from. The manifest holds no genome size, so the
    /// record's input of the genome's sha256 gives it.
    func testSettledRefusesAGenomeCopyShorterThanTheRecordSays() async throws {
        let set = try await buildSyncTestSet(root: root, inputs: inputs, annotation: ReferenceSetOwnerTests.annotation)
        let owner = ReferenceSetOwner(storageRoot: root)
        XCTAssertNoThrow(try owner.settled(set.url, id: set.manifest.id), "a whole set settles")
        try cutFileShort(set.url.appendingPathComponent(set.manifest.genome.path))
        XCTAssertThrowsError(try owner.settled(set.url, id: set.manifest.id), "a genome copy cut short must not settle") { error in
            XCTAssertEqual(error as? ReferenceSetError,
                           .publishedSetDiffers(id: set.manifest.id, file: set.manifest.genome.path, folder: set.url.path))
        }
    }

    /// The transcripts' size is in the manifest, and `settled` compared it before this lane. The test keeps it so.
    func testSettledRefusesATranscriptFileShorterThanTheManifestSays() async throws {
        let set = try await buildSyncTestSet(root: root, inputs: inputs, annotation: ReferenceSetOwnerTests.annotation)
        try cutFileShort(set.url.appendingPathComponent(set.manifest.derived.transcripts.path))
        XCTAssertThrowsError(try ReferenceSetOwner(storageRoot: root).settled(set.url, id: set.manifest.id)) { error in
            XCTAssertEqual(error as? ReferenceSetError,
                           .publishedSetDiffers(id: set.manifest.id, file: set.manifest.derived.transcripts.path, folder: set.url.path))
        }
    }
}
