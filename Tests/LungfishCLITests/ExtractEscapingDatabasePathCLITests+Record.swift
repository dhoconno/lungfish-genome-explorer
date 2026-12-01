// ExtractEscapingDatabasePathCLITests+Record.swift - The new bundle's record names a track whose database path leaves the bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-ESCAPING-DB-PATH-NOT-IN-RECORD (S3, backlog-zero X6-7). W12-6 made `extract sequence --bundle` name a track whose
// database path leaves the source bundle on standard error, in the completion line and in the JSON complete event, but
// the new bundle's own record listed only the builder's own left-out tracks, so a later reader of the record, such as a
// check of an Affected result, was not told the track is missing. The record now lists it under `left_out_tracks`, and
// `left_out_track_reasons` says why, one reason for each name in the same order. A joined-exon extract keeps and names no
// source track, so its record lists none (PR-10 row 1). The built lungfish-cli runs against a stand-in bgzip and samtools.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension ExtractEscapingDatabasePathCLITests {
    /// An annotation track whose database path leaves the bundle is named in the record, with the reason.
    func testTheRecordNamesAnAnnotationTrackWhoseDatabasePathLeavesTheBundleAndSaysWhy() throws {
        let bundle = try makeBundleWithAnEscapingTrack()
        let output = root.appendingPathComponent("Extractions/RecordAnnotation.lungfishref", isDirectory: true)

        let run = try runCLI(
            ["extract", "sequence", bundle.path, "chr1:1-60", "--bundle", "--output", output.path],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "the extraction still writes. \(run.stdout) \(run.stderr)")
        let record = try recordedOptions(in: output)
        XCTAssertEqual(
            record["left_out_tracks"], .array([.string("outside genes")]),
            "the record names the track whose path leaves the bundle")
        XCTAssertEqual(
            record["left_out_track_reasons"],
            .array([.string("its annotation database is outside the source bundle and was not read")]),
            "the record says why")
    }

    /// A variant track whose database path leaves the bundle is named in the record as a variant track.
    func testTheRecordNamesAVariantTrackWhoseDatabasePathLeavesTheBundleAndSaysWhy() throws {
        let bundle = try makeBundleWithAnEscapingVariantTrack()
        let output = root.appendingPathComponent("Extractions/RecordVariant.lungfishref", isDirectory: true)

        let run = try runCLI(
            ["extract", "sequence", bundle.path, "chr1:1-60", "--bundle", "--output", output.path],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "the extraction still writes. \(run.stdout) \(run.stderr)")
        let record = try recordedOptions(in: output)
        XCTAssertEqual(record["left_out_tracks"], .array([.string("outside calls")]))
        XCTAssertEqual(
            record["left_out_track_reasons"],
            .array([.string("its variant database is outside the source bundle and was not read")]))
    }

    /// A bundle whose only track escapes builds on the plain path, which keeps no track, and the record still names it.
    func testTheRecordNamesAnEscapingTrackOfABundleWhoseOnlyTrackEscapes() throws {
        let bundle = try makeBundleWithAnEscapingTrack()
        // The manifest keeps the escaping track alone, so the extraction has no track it can read.
        let manifestURL = bundle.appendingPathComponent("manifest.json")
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        fields["annotations"] = (fields["annotations"] as? [[String: Any]] ?? []).filter { ($0["id"] as? String) == "track-out" }
        try JSONSerialization.data(withJSONObject: fields).write(to: manifestURL)
        let output = root.appendingPathComponent("Extractions/RecordOnly.lungfishref", isDirectory: true)

        let run = try runCLI(
            ["extract", "sequence", bundle.path, "chr1:1-60", "--bundle", "--output", output.path],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "the extraction still writes. \(run.stdout) \(run.stderr)")
        XCTAssertEqual(try recordedOptions(in: output)["left_out_tracks"], .array([.string("outside genes")]))
    }

    /// A joined-exon extract keeps and names no source track, so its record lists none, as it did before. This guard
    /// passes at the base.
    func testTheRecordOfAJoinedExonExtractListsNoLeftOutTrack() throws {
        let bundle = try makeBundleWithAnEscapingTrack()
        let output = root.appendingPathComponent("Extractions/RecordJoined.lungfishref", isDirectory: true)

        let run = try runCLI(
            [
                "extract", "sequence", bundle.path, "chr1:1-12,25-36", "--bundle", "--output", output.path,
                "--feature-name", "geneJ", "--feature-type", "gene", "--strand", "+", "--concatenate-exons",
            ],
            environment: ["LUNGFISH_CONDA_ROOT": try stubCondaRoot().path]
        )

        XCTAssertEqual(run.status, 0, "\(run.stdout) \(run.stderr)")
        let record = try recordedOptions(in: output)
        XCTAssertNil(record["left_out_tracks"], "the record lists no left-out track")
        XCTAssertNil(record["left_out_track_reasons"], "the record gives no reason")
    }

    /// The resolved options the new bundle's record holds.
    func recordedOptions(in bundle: URL) throws -> [String: ParameterValue] {
        let envelope = try ProvenanceJSON.decoder.decode(
            ProvenanceEnvelope.self,
            from: Data(contentsOf: bundle.appendingPathComponent(ProvenanceWriter.provenanceFilename)))
        return envelope.options.resolvedDefaults
    }
}
