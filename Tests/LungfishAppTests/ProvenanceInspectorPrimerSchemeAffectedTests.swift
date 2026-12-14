// ProvenanceInspectorPrimerSchemeAffectedTests.swift - The Inspector names a primer scheme whose counts an old import got wrong
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFF6, PRIMER-IMPORT-CRLF-COUNT (review CRLF2, Affected row A). An import up to 15288 split a primer BED file only at
// "\n", so a file with CRLF or lone CR line ends recorded 1 primer and 1 amplicon. The import copied the file whole, so the
// Inspector recounts the bundle's own `primers.bed` and names the kind when the count differs from the manifest. Each record
// here is one the import writer made (`PrimerSchemeImportService.importBundle`), under the two names its callers pass
// (`PrimerCommand.swift:150`, `PrimerSchemeImportViewModel.swift:102`). The writer now counts every primer, so the old
// build's count is written into the manifest afterwards.

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class ProvenanceInspectorPrimerSchemeAffectedTests: XCTestCase {
    private let rowID = "PRIMER-IMPORT-CRLF-COUNT"
    private let importNames = ["lungfish primers import", "Lungfish Import Center primer scheme import"]
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff6-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// Three primers of two amplicons with the line end `end`.
    private func threePrimers(_ end: String) -> String {
        ["MN908947.3\t30\t54\tnCoV_1_LEFT\t1\t+", "MN908947.3\t385\t410\tnCoV_1_RIGHT\t1\t-",
         "MN908947.3\t320\t342\tnCoV_2_LEFT\t2\t+"].map { $0 + end }.joined()
    }

    /// A scheme the import writer made from `bed` under `workflow`, with the manifest's counts set to `recorded` when given,
    /// as a build up to 15288 wrote them, and to the writer's count of `bed` otherwise. From F10 the import refuses a BED
    /// with a one-sided amplicon, such as `threePrimers`, which those builds kept. So the writer makes the bundle from a
    /// whole scheme, and the bundle is then given `bed` as its `primers.bed`, as the old import copied it.
    private func scheme(_ name: String, bed: String, workflow: String, recorded: Int? = nil) throws -> URL {
        let bedURL = root.appendingPathComponent("\(name).bed")
        try Data(bed.utf8).write(to: bedURL)
        let whole = root.appendingPathComponent("\(name)-whole.bed")
        try Data("MN908947.3\t30\t54\tnCoV_1_LEFT\t1\t+\nMN908947.3\t385\t410\tnCoV_1_RIGHT\t1\t-\n".utf8).write(to: whole)
        let result = try PrimerSchemeImportService.importBundle(request: PrimerSchemeImportRequest(
            bedURL: whole, fastaURL: nil, attachments: [], outputURL: root.appendingPathComponent("\(name).lungfishprimers"),
            projectURL: nil, displayName: name, canonicalAccession: "MN908947.3", equivalentAccessions: [],
            argv: ["lungfish", "primers", "import", "--bed", bedURL.path], workflowName: workflow, toolVersion: "test"
        ))
        try Data(bed.utf8).write(to: result.bundleURL.appendingPathComponent("primers.bed"))
        let counts = try PrimerSchemeImportService.parseCounts(bedURL: bedURL)
        let manifestURL = result.bundleURL.appendingPathComponent("manifest.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        json["primer_count"] = recorded ?? counts.primerCount
        json["amplicon_count"] = recorded ?? counts.ampliconCount
        try JSONSerialization.data(withJSONObject: json).write(to: manifestURL)
        return result.bundleURL
    }

    /// The bundle's record as the lookup finds it, named as made by `app`.
    private func record(_ bundle: URL, app: String = "Lungfish 2026.11.23 (15288)") throws -> ProvenanceEnvelope {
        var envelope = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: bundle)?.reading.envelope, "the record")
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        return envelope
    }

    private func kind(_ bundle: URL, _ envelope: ProvenanceEnvelope?) -> AffectedResultKind? {
        let item = ProvenanceInspectableItem(url: bundle, sidebarType: .primerSchemeBundle, contentMode: .genomics, displayName: "scheme")
        return ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)
    }

    /// The rows the lookup gives the bundle, read with the bundle as the folder of its record.
    private func shown(_ bundle: URL, _ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = kind(bundle, envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind, recordFolder: bundle).map(\.backlogID)
    }

    func testABundleOfEitherImportThatRecordsOnePrimerOfThreeShowsTheRow() throws {
        for (index, name) in importNames.enumerated() {
            for (end, label) in [("\r\n", "CRLF"), ("\r", "lone CR")] {
                let bundle = try scheme("s\(index)-\(label.count)", bed: threePrimers(end), workflow: name, recorded: 1)
                let envelope = try record(bundle)
                XCTAssertEqual(kind(bundle, envelope)?.rawValue, "primerSchemeImportCounts", "\(name), \(label)")
                XCTAssertEqual(shown(bundle, envelope), [rowID], "\(name), \(label)")
                XCTAssertEqual(shown(bundle, try record(bundle, app: "Lungfish 2026.11.21 (15190)")), [rowID], "Stable 2026.11.21")
            }
        }
    }

    func testASchemeWhoseRecountMatchesOrAnotherRecordShowsNoRow() throws {
        let fixed = try scheme("fixed", bed: threePrimers("\r\n"), workflow: importNames[0])
        XCTAssertNil(kind(fixed, try record(fixed)), "the writer now records 3 of 3")
        let lf = try scheme("lf", bed: threePrimers("\n"), workflow: importNames[1], recorded: 3)
        XCTAssertNil(kind(lf, try record(lf)), "an LF file was counted in full")
        let one = try scheme("one", bed: "MN908947.3\t30\t54\tnCoV_1_LEFT\t1\t+\r\n", workflow: importNames[0], recorded: 1)
        XCTAssertNil(kind(one, try record(one)), "one primer line recounts as 1")
        let designed = try scheme("designed", bed: threePrimers("\r\n"), workflow: "lungfish primers scheme-from-analysis", recorded: 1)
        XCTAssertNil(kind(designed, try record(designed)), "LGE writes a designed scheme's BED file with LF ends")
        let edited = try scheme("edited", bed: threePrimers("\n"), workflow: importNames[0], recorded: 5)
        XCTAssertNil(kind(edited, try record(edited)), "a manifest above the recount is not the line-end fault")
        let old = try scheme("old", bed: threePrimers("\r"), workflow: importNames[0], recorded: 1)
        XCTAssertNil(kind(old, nil), "no record")
        XCTAssertEqual(shown(old, try record(old, app: "Lungfish 2026.11.28 (17400)")), [], "a build after the last affected one")
        XCTAssertEqual(shown(old, try record(old, app: "Lungfish dev")), [], "a build with no number")
        let item = ProvenanceInspectableItem(url: old, sidebarType: .referenceBundle, contentMode: .genomics, displayName: "scheme")
        XCTAssertNil(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: try record(old)), "another sidebar type")
    }

    func testReadingTheSchemeWritesNothing() throws {
        let bundle = try scheme("read", bed: threePrimers("\r"), workflow: importNames[0], recorded: 1)
        let paths = try FileManager.default.contentsOfDirectory(atPath: bundle.path).sorted()
        func stamps() throws -> [String] {
            try paths.map { name in
                let attributes = try FileManager.default.attributesOfItem(atPath: bundle.appendingPathComponent(name).path)
                return "\(name) \(attributes[.size] ?? 0) \(attributes[.modificationDate] ?? "")"
            }
        }
        let before = try stamps()
        _ = shown(bundle, try record(bundle))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bundle.path).sorted(), paths)
        XCTAssertEqual(try stamps(), before)
    }
}
