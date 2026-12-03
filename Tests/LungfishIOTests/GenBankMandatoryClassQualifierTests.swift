// GenBankMandatoryClassQualifierTests.swift - GenBankWriter prints the class qualifier INSDC makes mandatory
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row GENBANK-NCRNA-CLASS-MISSING (backlog-zero 2026-11-29, lane X8-8). INSDC's feature table makes /ncRNA_class
// mandatory on an ncRNA feature, /regulatory_class on a regulatory feature and /mobile_element_type on a
// mobile_element feature, and NCBI's validator flags a file that leaves one out. A stored feature of those three keys
// printed without it. The writer prints the stored value, or `other` when none is stored, which INSDC allows.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO

final class GenBankMandatoryClassQualifierTests: XCTestCase {
    /// Each key, the qualifier INSDC makes mandatory on it and a value that qualifier can hold.
    private static let keys: [(type: AnnotationType, key: String, qualifier: String, stored: String)] = [
        (.ncRNA, "ncRNA", "ncRNA_class", "snoRNA"),
        (.regulatory, "regulatory", "regulatory_class", "promoter"),
        (.mobileElement, "mobile_element", "mobile_element_type", "transposon:Tn5"),
    ]

    func testAnNcRNAWithNoStoredClassPrintsClassOther() throws {
        try assertPrintsOther(Self.keys[0])
    }

    func testARegulatoryFeatureWithNoStoredClassPrintsClassOther() throws {
        try assertPrintsOther(Self.keys[1])
    }

    func testAMobileElementWithNoStoredTypePrintsTypeOther() throws {
        try assertPrintsOther(Self.keys[2])
    }

    /// The stored value is the one that prints, and `other` is not added beside it.
    func testAStoredValuePrintsAloneForEachKey() throws {
        for entry in Self.keys {
            var annotation = Self.annotation(of: entry.type)
            annotation.qualifiers[entry.qualifier] = AnnotationQualifier(entry.stored)
            let printed = try featureLines(of: annotation).filter { $0.contains("/\(entry.qualifier)") }
            XCTAssertEqual(printed, ["                     /\(entry.qualifier)=\"\(entry.stored)\""], entry.key)
        }
    }

    /// A type that already named its class keeps it, so the new `other` leaves lnc_RNA and promoter as they were.
    func testATypeThatNamesItsClassKeepsIt() throws {
        let lncRNA = try featureLines(of: AnnotationDatabaseRecord(
            rowID: 1, name: "l1", type: "lnc_RNA", chromosome: "chr1", start: 0, end: 10, strand: "+", attributes: "ID=l1"
        ).toAnnotation())
        XCTAssertTrue(lncRNA.contains("                     /ncRNA_class=\"lncRNA\""), "\(lncRNA)")
        XCTAssertFalse(lncRNA.contains("                     /ncRNA_class=\"other\""), "\(lncRNA)")
        let promoter = try featureLines(of: Self.annotation(of: .promoter))
        XCTAssertEqual(promoter.filter { $0.contains("/regulatory_class") }, ["                     /regulatory_class=\"promoter\""])
    }

    // MARK: - Helpers

    private func assertPrintsOther(
        _ entry: (type: AnnotationType, key: String, qualifier: String, stored: String),
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let lines = try featureLines(of: Self.annotation(of: entry.type))
        XCTAssertTrue(
            lines.contains("                     /\(entry.qualifier)=\"other\""),
            "\(entry.key) printed \(lines)", file: file, line: line
        )
    }

    private static func annotation(of type: AnnotationType) -> SequenceAnnotation {
        SequenceAnnotation(type: type, name: "f1", chromosome: "chr1", start: 0, end: 10, strand: .forward)
    }

    /// The lines GenBankWriter prints under FEATURES for a record that holds only `annotation`.
    private func featureLines(of annotation: SequenceAnnotation) throws -> [String] {
        let record = GenBankRecord(
            sequence: try Sequence(name: "chr1", alphabet: .dna, bases: String(repeating: "A", count: 100)),
            annotations: [annotation],
            locus: LocusInfo(name: "chr1", length: 100, moleculeType: .dna, topology: .linear)
        )
        let text = GenBankWriter(url: URL(fileURLWithPath: "/dev/null")).format(record)
        return Array(
            text.components(separatedBy: "\n")
                .drop { !$0.hasPrefix("FEATURES") }.dropFirst()
                .prefix { !$0.hasPrefix("ORIGIN") }
        )
    }
}
