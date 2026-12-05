// PrimerSchemeSidebarProvenanceRouteTests.swift - A primer scheme chosen in the sidebar loads its record into the Inspector
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane AFFR, AFF6-ROUTE (ruling AFF6R items 2-6). Lane AFF6 named a primer scheme whose recorded primer count an old import
// got wrong (PRIMER-IMPORT-CRLF-COUNT), but only on an item a test built by hand. The sidebar's route,
// `displayPrimerSchemeBundleFromSidebar(at:)`, cleared the Inspector and never loaded the scheme's record again, so the
// Inspector showed only Bundle and Selected Item and no warning. The walk saw "1 Primers" for a primer BED file of 4 CRLF
// lines. This test drives that route on a bundle like the walk's.

import AppKit
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class PrimerSchemeSidebarProvenanceRouteTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "affr-scheme-route")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        try await super.tearDown()
    }

    /// A scheme like the walk's: a `primers.bed` of 4 CRLF lines, a manifest that records 1 primer and 1 amplicon, and the
    /// record of `lungfish primers import` made by lungfish-cli 2026.11.23.
    private func walkScheme() throws -> URL {
        let bedURL = root.appendingPathComponent("b74b-old.bed")
        let lines = ["MN908947.3\t30\t54\tnCoV_1_LEFT\t1\t+", "MN908947.3\t385\t410\tnCoV_1_RIGHT\t1\t-",
                     "MN908947.3\t320\t342\tnCoV_2_LEFT\t2\t+", "MN908947.3\t704\t726\tnCoV_2_RIGHT\t2\t-"]
        try Data(lines.map { $0 + "\r\n" }.joined().utf8).write(to: bedURL)
        let result = try PrimerSchemeImportService.importBundle(request: PrimerSchemeImportRequest(
            bedURL: bedURL, fastaURL: nil, attachments: [], outputURL: root.appendingPathComponent("b74b-old.lungfishprimers"),
            projectURL: nil, displayName: "b74b-old", canonicalAccession: "MN908947.3", equivalentAccessions: [],
            argv: ["lungfish", "primers", "import", "--bed", bedURL.path], workflowName: "lungfish primers import",
            toolVersion: "2026.11.23"
        ))
        let bundle = result.bundleURL
        let manifestURL = bundle.appendingPathComponent("manifest.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        json["primer_count"] = 1
        json["amplicon_count"] = 1
        try JSONSerialization.data(withJSONObject: json).write(to: manifestURL)
        var envelope = try XCTUnwrap(ProvenanceRecorder.findProvenanceReading(for: bundle)?.reading.envelope, "the record")
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "lungfish-cli 2026.11.23")
        _ = try ProvenanceWriter().write(envelope, to: bundle)
        return bundle
    }

    func testChoosingTheSchemeInTheSidebarLoadsItsRecordAndOffersTheProvenanceTab() async throws {
        _ = NSApplication.shared
        let bundle = try walkScheme()
        let split = MainSplitViewController()
        split.loadViewIfNeeded()
        let model = split.inspectorController.viewModel
        let provenance = model.provenanceSectionViewModel

        split.displayPrimerSchemeBundleFromSidebar(at: bundle)

        XCTAssertNotNil(model.documentSectionViewModel.primerSchemeDocument, "the Bundle tab shows the scheme")
        guard let item = provenance.currentItem else {
            return XCTFail("the route left the Inspector's provenance model empty")
        }
        XCTAssertEqual(item.url?.standardizedFileURL, bundle.standardizedFileURL)
        XCTAssertEqual(item.sidebarType, .primerSchemeBundle)
        XCTAssertTrue(model.availableTabs.contains(.provenance), "tabs: \(model.availableTabs)")

        let title = ProvenanceInspectorViewModel.affectedResultsWarningTitle
        let found = await LungfishTestSupport.waitUntil(timeout: WaitBudget.lookup.duration) {
            !provenance.isLoading && provenance.warnings.contains { $0.title == title }
        }
        XCTAssertTrue(found, "no Affected result row; warnings: \(provenance.warnings.map(\.title))")
        let envelope = try XCTUnwrap(provenance.resolvedEnvelope, "the lookup found the record")
        XCTAssertEqual(
            ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope)?.rawValue, "primerSchemeImportCounts"
        )
        let words = AffectedResults.rows(for: envelope, kind: .primerSchemeImportCounts, recordFolder: bundle).map(\.words)
        XCTAssertEqual(provenance.warnings.filter { $0.title == title }.map(\.message), words)
        XCTAssertFalse(words.isEmpty)
        // Item 4. The Bundle tab shows the same sentences under the counts.
        XCTAssertEqual(model.primerSchemeAffectedWords, words)

        // Item 6. The route leaves the viewport empty, and the match holds under that mode.
        XCTAssertEqual(model.contentMode, .empty)
        let emptyItem = ProvenanceInspectableItem(
            url: bundle, sidebarType: .primerSchemeBundle, contentMode: .empty, displayName: "b74b-old"
        )
        XCTAssertEqual(
            ProvenanceInspectorViewModel.affectedResultKind(for: emptyItem, envelope: envelope)?.rawValue, "primerSchemeImportCounts"
        )
    }
}
