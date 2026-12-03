// ReadExtractionSharedRecordOldBundleTests.swift - An older bundle's shared mapping record speaks only for its own track
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X3-8, row FLUIDIGM-SHARED-RECORD-OLD-BUNDLE. Before 2.13 every `bam adopt-mapping` saved its run's record as the
// shared `alignments/mapped/mapping-provenance.json`, so the file holds the last adopt's run. The score-origin helper read
// that file for any track with no record of its own, so it could read another track's run: a false refusal of one track
// for another's mix, or a miss of a mix. The run whose outputs name the track is its adopt run, and the shared record is
// the track's only when that adopt run gave it the digest it has now (lane 13.16). Otherwise the reads' kind is unknown,
// as for an alignment with no record.

import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishWorkflow

final class ReadExtractionSharedRecordOldBundleTests: XCTestCase {
    private var root: URL!
    private var bundle: URL!
    private var mapped: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "shared-record-old-bundle")
        bundle = root.appendingPathComponent("Older.lungfish/Sample.lungfishref", isDirectory: true)
        mapped = bundle.appendingPathComponent("alignments/mapped", isDirectory: true)
        try FileManager.default.createDirectory(at: mapped, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A two-track bundle written before 2.13: the first track mapped counted reads alone, the second a mix of counted and
    /// measured reads, adopted last, so the shared file holds the second run. Red when the first track is refused with the
    /// second track's words.
    func testTheSharedRecordOfAnOlderBundleIsReadOnlyForTheTrackWhoseAdoptGaveItItsDigest() throws {
        let counted = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "counted", placeholders: true)
        let measured = try ReadExtractionScoreKindFixtures.makeBundle(in: root, named: "measured", placeholders: false)
        let first = try adoptAsBefore213(trackID: "first", mapperRanOn: [counted])
        let second = try adoptAsBefore213(trackID: "second", mapperRanOn: [counted, measured])

        XCTAssertEqual(
            ReadExtractionService.scoreOrigins(ofAlignment: first).counted, [],
            "the shared file holds the second track's run, which says nothing of the first track's reads"
        )
        XCTAssertNil(
            ReadExtractionService.mixedScoreRefusal(ofAlignment: first),
            "the first track is not refused for the second track's mix"
        )
        let words = try XCTUnwrap(
            ReadExtractionService.mixedScoreRefusal(ofAlignment: second)?.errorDescription,
            "the second track, whose adopt gave the shared file its digest, is still refused for its own mix"
        )
        XCTAssertTrue(words.contains("measured reads from measured.lungfishfastq"), "\(words)")
    }

    // MARK: - Fixtures

    /// Adopts a track as builds before 2.13 did: the BAM, the shared record rewritten with this track's run, and an adopt
    /// record whose outputs name the BAM and give the shared file the digest it has now.
    private func adoptAsBefore213(trackID: String, mapperRanOn bundles: [URL]) throws -> URL {
        let bam = mapped.appendingPathComponent("\(trackID).bam")
        try Data("bam-\(trackID)".utf8).write(to: bam)
        try MappingProvenance(
            mapper: .minimap2,
            modeID: "short-read-default",
            sampleName: trackID,
            pairedEnd: false,
            threads: 1,
            minimumMappingQuality: 0,
            includeSecondary: true,
            includeSupplementary: true,
            advancedArguments: [],
            inputFASTQURLs: bundles.map { $0.appendingPathComponent("reads.fastq") },
            referenceFASTAURL: root.appendingPathComponent("reference.fa"),
            mapperInvocation: MappingCommandInvocation(label: "minimap2", argv: ["minimap2", "-a"]),
            normalizationInvocations: [],
            mapperVersion: "test",
            samtoolsVersion: "test",
            wallClockSeconds: 1,
            inputFiles: [],
            exitStatus: 0
        ).save(to: mapped)
        let shared = mapped.appendingPathComponent(MappingProvenance.filename)
        let adoptPath = "alignments/mapped/\(trackID).\(ProvenanceRecorder.adoptRecordExtension)"
        let run = TrackRecordFixtures.run(
            named: "lungfish bam adopt-mapping",
            tool: "lungfish-cli",
            outputs: [
                ProvenanceRecorder.fileRecord(url: bam, format: .bam, role: .output),
                ProvenanceRecorder.fileRecord(url: shared, format: .json, role: .output),
            ],
            parameters: [
                "sourceMappingProvenancePath": .string("alignments/mapped/\(MappingProvenance.filename)"),
                "adoptMappingProvenancePath": .string(adoptPath),
            ]
        )
        try ProvenanceJSON.encoder.encode(run.canonicalEnvelope()).write(to: bundle.appendingPathComponent(adoptPath))
        return bam
    }
}
