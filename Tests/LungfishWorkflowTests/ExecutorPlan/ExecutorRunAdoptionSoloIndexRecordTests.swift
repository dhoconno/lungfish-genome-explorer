// ExecutorRunAdoptionSoloIndexRecordTests.swift - The STARsolo adopt's record names the index record that the plan's index
// key finds on this Mac, with the run that built the index and its executor build (SOLO-ADOPT-NAMES-NO-INDEX-RECORD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishCore
import LungfishIO
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionSoloIndexRecordTests: XCTestCase {
    private typealias Fixture = SchemaTwoReturnedFolder
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionSoloIndexRecord") }
    override func tearDownWithError() throws { if let root { try? FileManager.default.removeItem(at: root) } }

    private var storageRoot: URL { root.appendingPathComponent("storage", isDirectory: true) }
    private var project: URL { root.appendingPathComponent("project", isDirectory: true) }

    /// The set and index key the pinned 3' v3 plan names, with the refset-mito set built under the storage root.
    private func pinnedPlan() async throws -> (plan: ExecutionPlan, setID: String, key: String) {
        _ = try await ReferenceSetMitoFixture.build(.lge, root: storageRoot, deriver: StandInTranscriptDeriver())
        let plan = try ExecutorRunAdoptionSoloTests.pinned("tenx-3p-v3")
        let pipeline = try XCTUnwrap(plan.pipeline)
        return (plan, pipeline.referenceSet.id, try XCTUnwrap(pipeline.route?.settings["index"]))
    }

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

    /// The counting step's lines in the record of the result that the adopt of `plan` wrote.
    private func adoptedLines(_ plan: ExecutionPlan) throws -> [String: ParameterValue] {
        let returned = try Fixture.make(root: root, name: "S1", plan: plan, contents: ExecutorRunAdoptionSoloTests.soloFiles())
        let result = try ExecutorRunAdoption.adoptCounts(
            resultFolder: returned.folder, projectDirectory: project, name: "solo", storageRoot: storageRoot, policy: .release,
            provenanceWriter: ProvenanceWriter(signingProvider: nil))
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: result))
        return try XCTUnwrap(record.steps.first?.resolvedOptions)
    }

    /// With a schema 2 record of the plan's set and key in the storage root, the line beside `index` names the record's
    /// SHA-256, the run record's SHA-256 and the executor build, so the result names the run that built its index.
    func testTheCountingStepNamesTheIndexRecordTheRunAndTheExecutorBuild() async throws {
        let (plan, setID, key) = try await pinnedPlan()
        let planted = try plantRecord(setID: setID, key: key)
        let lines = try adoptedLines(plan)
        XCTAssertEqual(lines["index"], .string(key))
        XCTAssertEqual(lines["indexRecord"], .string("Index record SHA-256 \(planted.sha256), run record SHA-256 "
            + "\(planted.runRecordSHA256), built by the executor dev-e65d22fcaeec"))
    }

    /// With no record of the key on this Mac, the line says so, and the adopt goes on.
    func testWithNoRecordOfTheKeyOnThisMacTheLineSaysSo() async throws {
        let (plan, _, _) = try await pinnedPlan()
        XCTAssertEqual(try adoptedLines(plan)["indexRecord"], .string("Not recorded on this Mac"))
    }
}
