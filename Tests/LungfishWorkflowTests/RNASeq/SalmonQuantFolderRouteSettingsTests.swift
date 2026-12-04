// SalmonQuantFolderRouteSettingsTests.swift - the salmon settings that change NumReads join the route key (backlog-zero lane W9-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// RNASEQ-IMPORT-ROUTE-SETTINGS-PARTIAL: `mapping_type`, `opt_type`, `keep_duplicates` and the four index hashes of
/// `meta_info.json` each change salmon's NumReads, so folders that differ in one are two routes. `num_bootstraps` changes
/// no NumReads and stays out.
final class SalmonQuantFolderRouteSettingsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "salmon-route-settings") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func copy(_ name: String, replacing old: String? = nil, with new: String = "") throws -> URL {
        try SalmonQuantFolderStrandRouteTests.copy("SRR896663", as: name, into: root, replacing: old, with: new)
    }

    private func route(_ folders: [URL]) throws -> RNASeqResultManifest.Route {
        try SalmonQuantFolderReader.route(folders.map { try SalmonQuantFolderReader.read(folder: $0) }, tx2geneName: nil)
    }

    /// salmon's EM and its variational Bayes give different NumReads from the same reads.
    func testTwoFoldersThatDifferOnlyInOptTypeAreRefusedAsTwoRoutes() throws {
        let vb = try copy("S1")
        let em = try copy("S2", replacing: "\"opt_type\": \"vb\"", with: "\"opt_type\": \"em\"")
        XCTAssertThrowsError(try route([vb, em])) { error in
            XCTAssertEqual(
                error as? RNASeqImportError,
                .routesDiffer("optimization method (opt_type) (em in S2; vb in S1. " + Self.step + ")"))
            XCTAssertEqual(
                error.localizedDescription,
                "The salmon folders differ in their optimization method (opt_type) (em in S2; vb in S1. " + Self.step + "), "
                    + "so their counts come from two routes and cannot share one table.")
        }
    }

    /// The step of every route key but the strand, whose step names salmon's -l.
    static let step = "Import the folders of one value at a time, or quantify them again with one setting"

    /// SALMON-ROUTES-DIFFER-OTHER-LABELS-NO-FOLDER: folders of two salmon versions are refused with the samples of each
    /// version and the step, as the strand refusal names them, so a person with many folders can tell which to set apart.
    func testFoldersOfTwoSalmonVersionsAreRefusedNamingTheSamplesOfEachVersionAndTheStep() throws {
        let older = try copy("S1", replacing: "\"salmon_version\": \"2.11.0\"", with: "\"salmon_version\": \"1.10.3\"")
        XCTAssertThrowsError(try route([older, try copy("S2"), try copy("S3")])) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "The salmon folders differ in their salmon version (1.10.3 in S1; 2.11.0 in S2, S3. " + Self.step + "), "
                    + "so their counts come from two routes and cannot share one table.")
        }
    }

    func testTheMappingTypeKeptDuplicatesAndTheOtherIndexHashesAreRouteKeys() throws {
        let cases: [(old: String, new: String, label: String)] = [
            ("\"mapping_type\": \"mapping\"", "\"mapping_type\": \"alignment\"", "mapping type (mapping_type)"),
            ("\"keep_duplicates\": false", "\"keep_duplicates\": true", "duplicate transcripts kept in the index (keep_duplicates)"),
            ("\"index_name_hash\": \"", "\"index_name_hash\": \"0", "index (index_name_hash)"),
            ("\"index_decoy_seq_hash\": \"", "\"index_decoy_seq_hash\": \"0", "index (index_decoy_seq_hash)"),
            ("\"index_decoy_name_hash\": \"", "\"index_decoy_name_hash\": \"0", "index (index_decoy_name_hash)"),
        ]
        for (index, change) in cases.enumerated() {
            let plain = try copy("K\(index)a")
            let changed = try copy("K\(index)b", replacing: change.old, with: change.new)
            XCTAssertThrowsError(try route([plain, changed]), change.label) { error in
                guard case .routesDiffer(let what)? = error as? RNASeqImportError else {
                    return XCTFail("\(change.label): \(error)")
                }
                XCTAssertTrue(what.hasPrefix(change.label + " ("), what)
                XCTAssertTrue(what.contains(" in K\(index)a") && what.contains(" in K\(index)b"), what)
                XCTAssertTrue(what.hasSuffix(". " + Self.step + ")"), what)
            }
        }
    }

    /// Bootstraps add draws beside NumReads and change none, so a folder with 30 and one with none share a route, and the
    /// route states the settings it keys.
    func testNumBootstrapsStaysOutOfTheRouteAndTheRouteStatesItsKeys() throws {
        let none = try copy("S1")
        let thirty = try copy("S2", replacing: "\"num_bootstraps\": 0", with: "\"num_bootstraps\": 30")
        let settings = try route([none, thirty]).settings
        XCTAssertEqual(settings["mappingType"], "mapping")
        XCTAssertEqual(settings["optType"], "vb")
        XCTAssertEqual(settings["keepDuplicates"], "false")
        XCTAssertEqual(settings["indexSeqHash"], "50b7f62d463e1405b746f0b0eb1b46a4a74ee1e4fb4077cc04fc58a24ab09a36")
        XCTAssertEqual(settings["indexNameHash"], "44ba736cdc53a42395820ab2fdd528ed6de302585accf53b97cb2d60ba5f2953")
        XCTAssertEqual(settings["indexDecoySeqHash"], "6d5c78d0c202612d68fdce3fd52615b2afba101da6ce2f5c15e90943d54e64e9")
        XCTAssertEqual(settings["indexDecoyNameHash"], "01c56669eed27669376eefee85477e65d513bd953a64fd8ee76277dbdf8f47d4")
        XCTAssertFalse(settings.keys.contains { $0.lowercased().contains("bootstrap") }, "\(settings.keys.sorted())")
    }
}
