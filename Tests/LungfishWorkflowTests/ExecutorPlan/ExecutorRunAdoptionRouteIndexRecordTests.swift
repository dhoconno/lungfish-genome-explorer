// ExecutorRunAdoptionRouteIndexRecordTests.swift - The UMI branch and LGE's default route, salmon on STAR's alignments,
// name the index record that the plan's index key finds on this Mac, as the STAR chains do
// (RNASEQ-ADOPT-DEFAULT-ROUTE-NO-INDEX-RECORD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The same `indexRecord` line as `ExecutorRunAdoptionSTARIndexRecordTests` and `ExecutorRunAdoptionSoloIndexRecordTests`,
// on the two routes that map with STAR and count with umi_tools or salmon.

import XCTest
import Foundation
import LungfishCore
import LungfishIO
import LungfishPortable
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionRouteIndexRecordTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionRouteIndexRecord") }
    override func tearDownWithError() throws { if let root { try? FileManager.default.removeItem(at: root) } }

    private var storageRoot: URL { root.appendingPathComponent("storage", isDirectory: true) }
    private var project: URL { root.appendingPathComponent("project", isDirectory: true) }

    /// EX-UMI M2's sample S1, whose UMI layout check passed (its S2's failed, so it has no counts).
    static let umiSample = RNASeqFixtures.root.appendingPathComponent("umi-adopt/umi-2711/S1", isDirectory: true)

    /// The sample S1 of one of the M3 gate's two returned batches of the default route.
    static func defaultRouteSample(_ chain: String) -> URL {
        ExecutorRunAdoptionDefaultRouteTests.fixtures.appendingPathComponent("\(chain)/S1", isDirectory: true)
    }

    private func buildSet() async throws {
        let (outcome, _, _) = try await ReferenceSetMitoFixture.build(.lge, root: storageRoot, deriver: StandInTranscriptDeriver())
        XCTAssertEqual(outcome.manifest.id, ExecutorRunAdoptionSTARTests.setID)
    }

    /// The plan's `index` key of a returned sample folder.
    private func indexKey(_ sample: URL) throws -> String {
        let plan = try ExecutionPlan.decode(Data(contentsOf: sample.appendingPathComponent("plan.json")))
        return try XCTUnwrap(plan.pipeline?.route?.settings["index"])
    }

    /// A schema 2 record of the set and key in the storage root, as `rnaseq index-adopt` keeps it, and the line the STAR
    /// counts adopt writes for it, which must be the store's own line.
    private func plantRecord(key: String) throws -> ParameterValue {
        let setID = ExecutorRunAdoptionSTARTests.setID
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
        let store = STARIndexRecordStore(storageRoot: storageRoot)
        let url = try store.url(setID: setID, key: key)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try bytes.write(to: url)
        let words = "Index record SHA-256 \(PortableDigest.sha256Hex(of: bytes)), run record SHA-256 \(run), "
            + "built by the executor dev-e65d22fcaeec"
        XCTAssertEqual(try store.recordLine(setID: setID, key: key), words)
        return .string(words)
    }

    /// A returned batch at `name` whose samples `S1` and `S2` are each a copy of `sample`, with S2's plan naming S2.
    private func batchOfTwo(_ sample: URL, as name: String) throws -> URL {
        let batch = root.appendingPathComponent("returned/\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: batch.appendingPathComponent("S1", isDirectory: true))
        let second = batch.appendingPathComponent("S2", isDirectory: true)
        try FileManager.default.copyItem(at: sample, to: second)
        try ReturnedFolderEdits.editPlan(second) { plan in
            var named = try XCTUnwrap(plan["sample"] as? [String: Any])
            named["sampleName"] = "S2"
            plan["sample"] = named
        }
        return batch
    }

    /// Each sample's `indexRecord` line in the counts adopt of `folder`, by the plan's sample name.
    private func indexRecordLines(_ folder: URL) throws -> [String: ParameterValue?] {
        let adoption = try ExecutorRunAdoption.prepareCounts(folder, storageRoot: storageRoot, name: "adopted", policy: .release)
        return Dictionary(uniqueKeysWithValues: adoption.samples.map { ($0.name, $0.payloadLines["indexRecord"]) })
    }

    /// The `indexRecord` line of the counting step in the record of the result that the adopt of one copied `sample` wrote.
    private func recordedLine(_ sample: URL, as name: String) throws -> ParameterValue? {
        let copy = root.appendingPathComponent("single/\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: copy)
        let result = try ExecutorRunAdoption.adoptCounts(
            resultFolder: copy, projectDirectory: project, name: name, storageRoot: storageRoot, policy: .release,
            provenanceWriter: ProvenanceWriter(signingProvider: nil))
        let record = try XCTUnwrap(try ProvenanceEnvelopeReader.loadCanonical(from: result))
        return try XCTUnwrap(record.steps.last).resolvedOptions["indexRecord"]
    }

    /// With a schema 2 record of the plan's set and key in the storage root, each UMI sample's lines name the record's
    /// SHA-256, the run record's SHA-256 and the executor build, and so does the counting step of the result's record.
    func testEachUMISampleNamesTheIndexRecordTheRunAndTheExecutorBuild() async throws {
        try await buildSet()
        let line = try plantRecord(key: try indexKey(Self.umiSample))
        XCTAssertEqual(try indexRecordLines(try batchOfTwo(Self.umiSample, as: "umi")), ["S1": line, "S2": line])
        XCTAssertEqual(try recordedLine(Self.umiSample, as: "umi-S1"), line)
    }

    /// Each sample of the default route, STAR then salmon on STAR's transcriptome alignments, names the record of the STAR
    /// index its plan mapped with, on both returned chains.
    func testEachSalmonOnSTARSampleNamesTheIndexRecordTheRunAndTheExecutorBuild() async throws {
        try await buildSet()
        let line = try plantRecord(key: try indexKey(Self.defaultRouteSample("star-salmon-none")))
        XCTAssertEqual(try indexRecordLines(try batchOfTwo(Self.defaultRouteSample("star-salmon-none"), as: "none")), ["S1": line, "S2": line])
        for chain in ExecutorRunAdoptionDefaultRouteTests.chains.keys.sorted() {
            XCTAssertEqual(try indexKey(Self.defaultRouteSample(chain)), try indexKey(Self.defaultRouteSample("star-salmon-none")), chain)
            XCTAssertEqual(try recordedLine(Self.defaultRouteSample(chain), as: chain), line, chain)
        }
    }

    /// With no record of the key on this Mac, the UMI and the default route's lines say so, and the adopt goes on.
    func testWithNoRecordOfTheKeyOnThisMacTheLineSaysSo() async throws {
        try await buildSet()
        let none = ParameterValue.string("Not recorded on this Mac")
        XCTAssertEqual(try indexRecordLines(try batchOfTwo(Self.umiSample, as: "umi")), ["S1": none, "S2": none])
        XCTAssertEqual(try recordedLine(Self.umiSample, as: "umi-S1"), none)
        XCTAssertEqual(try recordedLine(Self.defaultRouteSample("star-salmon-none"), as: "star-salmon-none"), none)
    }

    func testADamagedIndexRecordRefusesTheUMIAndDefaultRouteAdoptsBeforeAnyFolder() async throws {
        try await buildSet()
        for sample in [Self.umiSample, Self.defaultRouteSample("star-salmon-none")] {
            let url = try STARIndexRecordStore(storageRoot: storageRoot).url(setID: ExecutorRunAdoptionSTARTests.setID, key: try indexKey(sample))
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{\"trunc".utf8).write(to: url)
            XCTAssertThrowsError(try recordedLine(sample, as: sample.deletingLastPathComponent().lastPathComponent)) { error in
                XCTAssertTrue(error is STARIndexError, "\(error)")
                XCTAssertTrue(error.localizedDescription.contains("Remove that file and adopt the index again"), error.localizedDescription)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: project.appendingPathComponent("Analyses").path))
        }
    }
}
