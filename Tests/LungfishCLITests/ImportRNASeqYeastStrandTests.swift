// ImportRNASeqYeastStrandTests.swift - `import rnaseq` keys salmon's -l strand, not the detected type (backlog-zero lane W9-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ImportRNASeqYeastStrandTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "import-rnaseq-yeast-strand") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private static let samples = ["RAP1_IAA_30M_REP1", "RAP1_UNINDUCED_REP1", "RAP1_UNINDUCED_REP2", "WT_REP1", "WT_REP2"]

    /// RNASEQ-IMPORT-LIBTYPE-REFUSED: nf-core's yeast run gave `-l SR` to the two single-read samples and `-l ISR` to the
    /// three paired ones, so salmon states SR and ISR. The import refused the five as two library types. They are one
    /// strand, SR, and import as one result.
    func testTheFiveYeastFoldersImportAsOneResultWithStrandSR() async throws {
        let project = root.appendingPathComponent("yeast.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let folders = Self.samples.map {
            RNASeqFixtures.root.appendingPathComponent("nfcore-rnaseq-yeast/salmon/\($0)", isDirectory: true).path
        }
        let command = try ImportCommand.RNASeqSubcommand.parse(folders + ["--project", project.path, "--name", "yeast", "--quiet"])
        try await command.run()

        let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: analyses.path)
            .filter { $0.hasSuffix(".lungfishrnaseq") && !$0.hasPrefix(".") }
        XCTAssertEqual(names.count, 1, "\(names)")
        let result = analyses.appendingPathComponent(try XCTUnwrap(names.first), isDirectory: true)
        let manifest = try JSONDecoder().decode(
            RNASeqResultManifest.self, from: Data(contentsOf: result.appendingPathComponent(RNASeqResultManifest.filename)))
        XCTAssertEqual(manifest.route.settings["libraryStrand"], "SR")
        XCTAssertNil(manifest.route.settings["libraryStrandWarning"])
    }
}
