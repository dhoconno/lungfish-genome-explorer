// ExtractTaxaCollectionRecordNamePinTests.swift - The root record `extract taxa-collection` writes names the command
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCLI

/// Row TAXA-COLLECTION-RECORDNAME-UNPINNED. `ExtractTaxaCollectionCommand.swift` writes the folder's root record with its
/// own literal for the command's name (`recordCompletedRun` and `recordCancelledRun`), and a rename there ends the
/// PAIRING-RECORD-LOST notice for a person who ingests extraction files. This runs the extraction on the
/// `interleaved-sra-names` fixture and reads the `workflowName` of the record it wrote.
final class ExtractTaxaCollectionRecordNamePinTests: XCTestCase {
    func testTheFoldersRootRecordIsNamedForTheCommandThatRan() async throws {
        let workspace = try TaxaCollectionPairingWorkspace()
        defer { workspace.cleanup() }
        let outputs = try await workspace.extract("10298,children,HSV-1")
        XCTAssertEqual(outputs.map(\.lastPathComponent), ["HSV-1_taxid10298.fastq.gz"])

        let record = workspace.output.appendingPathComponent(".lungfish-provenance.json")
        let document = try JSONSerialization.jsonObject(with: try Data(contentsOf: record))
        let names = Self.values(of: "workflowName", in: document)
        XCTAssertTrue(names.contains("lungfish extract taxa-collection"), "the record's workflowName values: \(names)")
    }

    /// Every string value that `key` holds anywhere in a decoded JSON document.
    private static func values(of key: String, in node: Any) -> [String] {
        if let object = node as? [String: Any] {
            return object.flatMap { name, value in
                (name == key ? [value as? String].compactMap { $0 } : []) + values(of: key, in: value)
            }
        }
        if let array = node as? [Any] { return array.flatMap { values(of: key, in: $0) } }
        return []
    }
}
