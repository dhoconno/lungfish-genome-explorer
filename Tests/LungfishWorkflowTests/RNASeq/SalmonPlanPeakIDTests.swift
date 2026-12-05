// SalmonPlanPeakIDTests.swift - The salmon peak's set id is the one the Ensembl 107 inputs make (backlog-zero lane W3B-8, SALMON-PLAN-PEAK-ID-UNPINNED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishWorkflow

extension SalmonPlanTests {
    /// The manifest of the Ensembl 107 set of Macaca_fascicularis_6.0, salmon's measured set, with its real input digests.
    static let ensembl107Manifest = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/rnaseq/refset-v1/ensembl-107.reference-set.json")

    /// SALMON-PLAN-PEAK-ID-UNPINNED. The peak is keyed by set id, and the id holds the gffread version and LGE's derive rules,
    /// so raising either gives the measured set a new id with no peak, and every salmon plan on it without figures is refused.
    /// This builds the id from the fixture's genome and GTF digests and gffread version, as the owner builds it, so such a
    /// raise turns it red until the peak's key moves too. The id holds no mitochondrial contig line, though the manifest lists
    /// MT, since the same list under rule 1 gives the fixture's own id, a76ad74c82e6.
    func testTheMeasuredPeakIsKeyedByTheIdTheEnsembl107InputsMake() throws {
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Self.ensembl107Manifest)) as? [String: Any])
        func object(_ key: String, in parent: [String: Any]) throws -> [String: Any] {
            try XCTUnwrap(parent[key] as? [String: Any], key)
        }
        func text(_ key: String, in parent: [String: Any]) throws -> String {
            try XCTUnwrap(parent[key] as? String, key)
        }
        func content(_ role: String) throws -> ReferenceSetID.Content {
            let file = try object(role, in: manifest)
            return .init(role: role, fileName: URL(fileURLWithPath: try text("path", in: file)).lastPathComponent,
                         sha256: try text("sha256", in: file))
        }
        let (annotation, transcripts) = (try object("annotation", in: manifest), try object("transcripts", in: object("derived", in: manifest)))
        XCTAssertEqual(try text("tool", in: transcripts), "gffread")
        XCTAssertEqual(try text("version", in: transcripts), ManagedToolLock.bundled.packTool(packID: "rna-seq", id: "gffread")?.version,
                       "a set built with the locked gffread makes its id with that version, so a lock raise moves the measured set's id and its peak key must move too")
        XCTAssertEqual(try text("kind", in: object("layout", in: manifest)), "lge")
        let id = ReferenceSetID.make(
            species: try text("species", in: manifest), assembly: try text("name", in: object("assembly", in: manifest)),
            annotationSource: try text("source", in: annotation), annotationRelease: try text("release", in: annotation),
            layout: .lge, contents: [try content("genome"), try content("annotation")],
            deriveVersion: try text("version", in: transcripts))
        XCTAssertNotNil(SalmonPlanSubmit.measuredPeakBytes[id]?[.genome],
                        "the measured set's inputs make \(id), which holds no salmon peak, so a salmon plan on it needs all three figures")
    }
}
