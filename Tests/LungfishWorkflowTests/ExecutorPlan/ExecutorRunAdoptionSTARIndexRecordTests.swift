// ExecutorRunAdoptionSTARIndexRecordTests.swift - The STAR chains' adopt names the index record that the plan's index key
// finds on this Mac, with the run that built the index and its executor build (BULK-STAR-ADOPT-NAMES-NO-INDEX-RECORD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The same line as the STARsolo adopt's (`ExecutorRunAdoptionSoloIndexRecordTests`), on the two chains that count with
// STAR GeneCounts and with featureCounts.

import XCTest
import Foundation
import LungfishCore
import LungfishIO
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionSTARIndexRecordTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionSTARIndexRecord") }
    override func tearDownWithError() throws { if let root { try? FileManager.default.removeItem(at: root) } }

    private var storageRoot: URL { root.appendingPathComponent("storage", isDirectory: true) }
    private var project: URL { root.appendingPathComponent("project", isDirectory: true) }

    /// A schema 2 record of the set and key in the storage root, as `rnaseq index-adopt` keeps it, and the SHA-256 of its
    /// bytes and of the run record it names.
    private func plantRecord(setID: String, key: String) throws -> (sha256: String, runRecordSHA256: String) {
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(STARIndexPlanTests.bulkRecordBytes.utf8)) as? [String: Any])
        var indexKey = try XCTUnwrap(record["key"] as? [String: Any])
        indexKey["folderName"] = key
        indexKey["setID"] = setID
        let run = String(repeating: "7", count: 64)
        record["key"] = indexKey
        record["setID"] = setID
        record["schemaVersion"] = 2
        record["run"] = ["runRecordSHA256": run, "runRecordBytes": 4_096, "executor": STARIndexPlanTests.executorObject(),
                         "batch": "idx", "sample": STARIndexPlan.sampleName] as [String: Any]
        let url = try STARIndexRecordStore(storageRoot: storageRoot).url(setID: setID, key: key)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try bytes.write(to: url)
        return (PortableDigest.sha256Hex(of: bytes), run)
    }

    /// The counting step's lines in the record of the result that the adopt of the returned `chain` wrote, with the index
    /// record planted in the storage root first when `planting`.
    private func adopted(_ chain: String, planting: Bool) async throws -> (lines: [String: ParameterValue], planted: (sha256: String, runRecordSHA256: String)?) {
        _ = try await ReferenceSetMitoFixture.build(.lge, root: storageRoot, deriver: StandInTranscriptDeriver())
        let folder = root.appendingPathComponent("returned/\(chain)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: ExecutorRunAdoptionSTARTests.fixtures.appendingPathComponent(chain, isDirectory: true), to: folder)
        let plan = try ExecutionPlan.decode(Data(contentsOf: folder.appendingPathComponent("S1/plan.json")))
        let key = try XCTUnwrap(plan.pipeline?.route?.settings["index"])
        let planted = planting ? try plantRecord(setID: ExecutorRunAdoptionSTARTests.setID, key: key) : nil
        let result = try ExecutorRunAdoption.adoptCounts(
            resultFolder: folder, projectDirectory: project, name: chain, storageRoot: storageRoot, policy: .release,
            provenanceWriter: ProvenanceWriter(signingProvider: nil))
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: result))
        let counting = try XCTUnwrap(record.steps.first { ($0.resolvedOptions as [String: ParameterValue]?)?["countsSummary"] != nil })
        return (try XCTUnwrap(counting.resolvedOptions as [String: ParameterValue]?), planted)
    }

    private func line(_ planted: (sha256: String, runRecordSHA256: String)) -> ParameterValue {
        .string("Index record SHA-256 \(planted.sha256), run record SHA-256 \(planted.runRecordSHA256), "
            + "built by the executor dev-e65d22fcaeec")
    }

    /// With a schema 2 record of the plan's set and key in the storage root, the counting step of the GeneCounts chain
    /// names the record's SHA-256, the run record's SHA-256 and the executor build.
    func testTheGeneCountsChainNamesTheIndexRecordTheRunAndTheExecutorBuild() async throws {
        let (lines, planted) = try await adopted("star-2711-genecounts", planting: true)
        XCTAssertEqual(lines["indexRecord"], line(try XCTUnwrap(planted)))
    }

    /// The featureCounts chain's counting step names the same line.
    func testTheFeatureCountsChainNamesTheIndexRecordTheRunAndTheExecutorBuild() async throws {
        let (lines, planted) = try await adopted("star-2711-featurecounts", planting: true)
        XCTAssertEqual(lines["indexRecord"], line(try XCTUnwrap(planted)))
    }

    /// With no record of the key on this Mac, the line says so, and the adopt goes on.
    func testWithNoRecordOfTheKeyOnThisMacTheLineSaysSo() async throws {
        let (lines, _) = try await adopted("star-2711-genecounts", planting: false)
        XCTAssertEqual(lines["indexRecord"], .string("Not recorded on this Mac"))
    }
}
