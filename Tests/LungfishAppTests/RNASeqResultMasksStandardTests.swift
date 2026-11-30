// RNASeqResultMasksStandardTests.swift - The RNA-seq result family on MaskPolicy.standard (RNASEQ-RESULT-MASKS-NO-ROW)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A parity case of `rnaseq quant` or `import rnaseq` runs its sides at different seconds, so the clock in `rnaseq-result.json`,
// the checksum and size it states for a file compared on its own, salmon's three clock keys and the UUID of the stage folder
// differ in every run. The contract names them in one reviewed Masks row (M-7) and `MaskPolicy.standard` hides them, so a case
// of the family needs no policy of its own. Each test below asks for the standard policy alone and nothing added to it.

import Foundation
import XCTest
import LungfishTestSupport
import LungfishIO

final class RNASeqResultMasksStandardTests: XCTestCase {
    private func context(_ name: String, folder: String = "", compared: Set<String> = []) -> OutputEquivalence.MaskContext {
        OutputEquivalence.MaskContext(
            rootA: URL(fileURLWithPath: "/a", isDirectory: true), rootB: URL(fileURLWithPath: "/b", isDirectory: true),
            contentComparedPaths: compared, recordFolder: folder, recordName: name)
    }

    /// The text of one payload file after the masks of the standard policy, which is all a comparison applies to payload text.
    private func standardPayload(_ text: String, _ context: OutputEquivalence.MaskContext) -> String {
        OutputEquivalence.MaskPolicy.standard.payloads.reduce(text) { $1($0, context: context) }
    }

    private func result(
        createdAt: String = "2026-11-18T19:00:00Z", name: String = "pair", files: String = "[]"
    ) -> String {
        "{\"schemaVersion\":1,\"kind\":\"\(RNASeqResultManifest.kindName)\",\"name\":\"\(name)\","
            + "\"createdAt\":\"\(createdAt)\",\"sourceFiles\":\(files)}"
    }

    private func tree(_ named: String, resultText: String, in base: URL) throws -> URL {
        let folder = base.appendingPathComponent(named, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(resultText.utf8).write(to: folder.appendingPathComponent(RNASeqResultManifest.filename))
        return folder
    }

    /// The case the row names: two runs of one command, one second apart, compared as bundles on the standard policy.
    func testTwoRunsOneSecondApartCompareEqualOnTheStandardPolicy() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("rnaseq-masks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let first = try tree("a", resultText: result(createdAt: "2026-11-18T19:00:00Z"), in: base)
        let second = try tree("b", resultText: result(createdAt: "2026-11-18T19:00:01Z"), in: base)
        XCTAssertEqual(try OutputEquivalence.differences(first, second, kind: .bundle, masks: .standard), [])
    }

    func testAnotherValueOfTheResultRecordStillDiffersOnTheStandardPolicy() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("rnaseq-masks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let first = try tree("a", resultText: result(name: "pair"), in: base)
        let second = try tree("b", resultText: result(name: "other"), in: base)
        XCTAssertFalse(try OutputEquivalence.differences(first, second, kind: .bundle, masks: .standard).isEmpty)
    }

    func testTheStandardPolicyHidesTheSalmonClockOfMetaInfoAndNotItsCounts() {
        let meta = context("meta_info.json", folder: "P/r/source/A_1/aux_info")
        func text(_ start: String, total: Double, mapped: Int = 900) -> String {
            "{\"num_mapped\":\(mapped),\"start_time\":\"\(start)\",\"end_time\":\"\(start)\",\"total_time_seconds\":\(total)}"
        }
        XCTAssertEqual(
            standardPayload(text("Wed Nov 18 19:00:00 2026", total: 1.5), meta),
            standardPayload(text("Wed Nov 18 19:00:09 2026", total: 2.5), meta), "the three clock keys read the same")
        XCTAssertNotEqual(
            standardPayload(text("a", total: 1.5), meta), standardPayload(text("a", total: 1.5, mapped: 901), meta),
            "a count is compared as written")
    }

    func testTheStandardPolicyHidesTheUUIDOfTheStageFolderAndNoOtherUUID() {
        let info = context("cmd_info.json", folder: "P/r/source/A_1")
        func text(_ stage: String, other: String = "11111111-2222-3333-4444-555555555555") -> String {
            "{\"output\":\"<ROOT>/P.lungfish/.tmp/rnaseq-quant-\(stage)/A_1\",\"id\":\"\(other)\"}"
        }
        let one = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", two = "00000000-1111-2222-3333-444444444444"
        XCTAssertEqual(standardPayload(text(one), info), standardPayload(text(two), info), "two stage folders read the same")
        XCTAssertNotEqual(
            standardPayload(text(one), info), standardPayload(text(one, other: "99999999-2222-3333-4444-555555555555"), info),
            "a UUID that names no stage folder is compared as written")
    }

    func testTheStandardPolicyHidesTheDigestOfAFileComparedOnItsOwnAndNoOther() {
        let folder = "P.lungfish/Analyses/r.lungfishrnaseq"
        let named = context(RNASeqResultManifest.filename, folder: folder, compared: [folder + "/source/A_1/cmd_info.json"])
        func files(_ digest: String, _ size: Int, quant: String = "q") -> String {
            "[{\"path\":\"source/A_1/quant.sf\",\"sha256\":\"\(quant)\",\"size\":9},"
                + "{\"path\":\"source/A_1/cmd_info.json\",\"sha256\":\"\(digest)\",\"size\":\(size)}]"
        }
        XCTAssertEqual(
            standardPayload(result(files: files("aa", 10)), named), standardPayload(result(files: files("bb", 11)), named),
            "the digest and size of cmd_info.json read the same")
        XCTAssertNotEqual(
            standardPayload(result(files: files("aa", 10)), named), standardPayload(result(files: files("aa", 10, quant: "r")), named),
            "quant.sf is compared by its bytes and keeps its digest")
    }
}
