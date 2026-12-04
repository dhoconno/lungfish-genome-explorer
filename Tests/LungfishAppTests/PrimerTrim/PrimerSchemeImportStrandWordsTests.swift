// PrimerSchemeImportStrandWordsTests.swift - The Import Center's line for a BED file with no strand column
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp

/// PRIMER-BED-NO-STRAND-WRONG-TRIM (P5-UX.md P3 test c). The Import Center's view model holds the same line as
/// `lungfish primers import` for a 5-column BED file, and keeps the file as given.
@MainActor
final class PrimerSchemeImportStrandWordsTests: XCTestCase {
    func testTheViewModelShowsThatDirectionsComeFromTheNames() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeImportStrandWordsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let bed = root.appendingPathComponent("scheme.bed")
        let bytes = Data("MN908947.3\t30\t54\tnCoV-2019_1_LEFT\tnCoV-2019_1\nMN908947.3\t385\t410\tnCoV-2019_1_RIGHT\tnCoV-2019_1\n".utf8)
        try bytes.write(to: bed)

        let viewModel = PrimerSchemeImportViewModel()
        let result = try viewModel.performImport(
            bedURL: bed, fastaURL: nil, attachments: [], name: "scheme5", displayName: "Scheme 5",
            canonicalAccession: "MN908947.3", equivalentAccessions: [], projectURL: root)

        let line = "This BED file has no strand column. Primer trim and Viral Recon will take each primer's direction "
            + "from the end of its name, such as _LEFT or _RIGHT."
        XCTAssertEqual(result.notices, [line])
        XCTAssertEqual(viewModel.importNotices, [line])
        XCTAssertEqual(try Data(contentsOf: result.bundleURL.appendingPathComponent("primers.bed")), bytes)
    }
}
