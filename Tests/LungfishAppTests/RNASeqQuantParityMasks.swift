// RNASeqQuantParityMasks.swift - What the four masks of the RNA-seq result family hide, and what they leave as written
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Sub-phase 5.4, lane RS-DIALOG began these masks as a policy of the parity case of `rnaseq quant`, and lane RS-GLUE kept the clock of
// `rnaseq-result.json` for `import rnaseq` in a policy of its own. Mask M-7 of docs/contracts/CLI-EQUIVALENCE.md names them as one
// reviewed row, so they live in Tests/Support/LungfishTestSupport/OutputEquivalence+ResultSidecarMasks.swift and `MaskPolicy.standard`
// applies them, with no policy of the family's own. Each mask hides one kind of value that the Masks row names, which is a
// wall-clock time, an identifier derived from a UUID, or the checksum and size that a record states for a file compared on its own.
// The tests here hold what each mask hides and what it leaves as written. Any other difference stays a difference.

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishIO

final class RNASeqQuantParityMaskTests: XCTestCase {
    private func context(_ name: String, folder: String = "", compared: Set<String> = []) -> OutputEquivalence.MaskContext {
        OutputEquivalence.MaskContext(
            rootA: URL(fileURLWithPath: "/a", isDirectory: true), rootB: URL(fileURLWithPath: "/b", isDirectory: true),
            contentComparedPaths: compared, recordFolder: folder, recordName: name)
    }

    private func result(
        createdAt: String = "2026-11-18T19:00:00Z", name: String = "pair", kind: String = RNASeqResultManifest.kindName,
        files: String = "[]"
    ) -> String {
        "{\"schemaVersion\":1,\"kind\":\"\(kind)\",\"name\":\"\(name)\",\"createdAt\":\"\(createdAt)\",\"sourceFiles\":\(files)}"
    }

    func testTheCreatedAtMaskHidesTheClockOfTheResultRecordAndNothingElse() {
        let mask = OutputEquivalence.Masks.rnaSeqResultCreatedAt
        let named = context(RNASeqResultManifest.filename)
        let first = mask(result(), context: named)
        XCTAssertEqual(first, mask(result(createdAt: "2026-11-18T19:00:01Z"), context: named), "two seconds of one run read the same")
        XCTAssertEqual(first, mask(result(createdAt: "2026-11-18T19:00:01.250Z"), context: named), "a fraction of a second reads the same")
        XCTAssertTrue(first.contains("<TIMESTAMP>"), first)
        XCTAssertNotEqual(first, mask(result(name: "another"), context: named), "every other value is compared as written")
        for text in [result(createdAt: "yesterday"), result(createdAt: ""), result(kind: "other-result"), "not json"] {
            XCTAssertEqual(mask(text, context: named), text, "no date-time, another kind of record or no JSON")
        }
        XCTAssertEqual(mask(result(), context: context("rnaseq-result.json.bak")), result(), "another file")
    }

    func testTheSourceDigestMaskHidesTheDigestAndSizeOfAFileComparedOnItsOwnAndNoOther() {
        let mask = OutputEquivalence.Masks.quantResultSourceDigests
        let folder = "P.lungfish/Analyses/r.lungfishrnaseq"
        let named = context(RNASeqResultManifest.filename, folder: folder, compared: [folder + "/source/A_1/cmd_info.json"])
        func files(_ digest: String, _ size: Int, quant: String = "q") -> String {
            "[{\"path\":\"source/A_1/quant.sf\",\"sha256\":\"\(quant)\",\"size\":9},"
                + "{\"path\":\"source/A_1/cmd_info.json\",\"sha256\":\"\(digest)\",\"size\":\(size)}]"
        }
        let first = mask(result(files: files("aa", 10)), context: named)
        XCTAssertEqual(first, mask(result(files: files("bb", 11)), context: named), "the digest and size of cmd_info.json read the same")
        XCTAssertTrue(first.contains("<CONTENT-SHA256>") && first.contains("<SIZE>"), first)
        XCTAssertNotEqual(first, mask(result(files: files("aa", 10, quant: "r")), context: named), "quant.sf keeps its digest")
        let alone = context(RNASeqResultManifest.filename, folder: folder)
        XCTAssertEqual(mask(result(files: files("aa", 10)), context: alone), result(files: files("aa", 10)), "a file one tree lacks keeps both")
        XCTAssertEqual(mask(result(files: files("aa", 10)), context: context("other.json", folder: folder)), result(files: files("aa", 10)))
    }

    func testTheSalmonClockMaskHidesTheThreeClockKeysOfMetaInfoOnly() {
        let mask = OutputEquivalence.Masks.salmonRunClock
        let meta = context("meta_info.json", folder: "P/r/source/A_1/aux_info")
        func text(_ start: String, mapped: Int = 900) -> String {
            "{\"num_mapped\":\(mapped),\"start_time\":\"\(start)\",\"end_time\":\"\(start)\",\"total_time_seconds\":1.5}"
        }
        XCTAssertEqual(mask(text("Wed Nov 18 19:00:00 2026"), context: meta), mask(text("Wed Nov 18 19:00:09 2026"), context: meta))
        XCTAssertNotEqual(mask(text("a"), context: meta), mask(text("a", mapped: 901), context: meta), "a count is compared as written")
        XCTAssertEqual(mask(text("a"), context: context("meta_info.json", folder: "P/r/source/A_1")), text("a"), "another folder")
        XCTAssertEqual(mask(text("a"), context: context("cmd_info.json", folder: "P/r/source/A_1/aux_info")), text("a"), "another file")
    }

    func testTheStageFolderMaskHidesTheUUIDOfTheStageFolderOnly() {
        let mask = OutputEquivalence.Masks.quantStageFolder
        let info = context("cmd_info.json", folder: "P/r/source/A_1")
        func text(_ stage: String, other: String = "11111111-2222-3333-4444-555555555555") -> String {
            "{\"output\":\"<ROOT>/P.lungfish/.tmp/rnaseq-quant-\(stage)/A_1\",\"id\":\"\(other)\"}"
        }
        let one = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", two = "00000000-1111-2222-3333-444444444444"
        XCTAssertEqual(mask(text(one), context: info), mask(text(two), context: info), "two stage folders read the same")
        XCTAssertNotEqual(
            mask(text(one), context: info), mask(text(one, other: "99999999-2222-3333-4444-555555555555"), context: info),
            "a UUID that names no stage folder is compared as written")
        XCTAssertEqual(mask(text(one), context: context("quant.sf", folder: "P/r/source/A_1")), text(one), "another file")
    }

    func testTheStandardPolicyHoldsEachMaskOfTheFamilyOnceInPayloadTextAndNowhereElse() {
        let standard = OutputEquivalence.MaskPolicy.standard
        for name in ["rnaSeqResultCreatedAt", "quantResultSourceDigests", "salmonRunClock", "quantStageFolder"] {
            XCTAssertEqual(standard.payloads.filter { $0.name == name }.count, 1, name)
            XCTAssertFalse(standard.provenance.contains { $0.name == name }, "\(name) is no provenance mask")
            XCTAssertFalse(standard.records.contains { $0.name == name }, "\(name) is no record mask")
            XCTAssertFalse(standard.names.contains { $0.name == name }, "\(name) is no name mask")
        }
    }
}
