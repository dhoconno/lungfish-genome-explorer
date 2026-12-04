// GenBankDownloadRemotePartConformanceTests.swift - A downloaded record with one remote-location feature still builds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow
import LungfishIO
import LungfishTestSupport

/// GENBANK-STRICT-READ-STOPS-ON-ONE-FEATURE (backlog-zero W3A-3 row 2), the download builder's twin of
/// `ConvertGenBankRemotePartTests`. A record whose CDS on line 8 names bases in AB123456.1 builds a bundle with the
/// gene alone, and the builder's warnings, which its provenance record keeps, name the CDS and line 8. The builder runs
/// the managed bgzip and samtools faidx on a recorded NCBI answer, so the class skips without them unless
/// `LUNGFISH_REQUIRE_TOOLS=1`.
final class GenBankDownloadRemotePartConformanceTests: XCTestCase {
    func testADownloadWithARemotePartBuildsWithoutThatFeatureAndSaysSo() async throws {
        let client = RecordedNCBIEFetchClient(genBank: Self.record, gff3: .missing)
        let builder = GenBankDownloadBundleBuilder(
            ncbiService: NCBIService(apiKey: nil, httpClient: client, environment: [:]))
        do {
            try await builder.validateTools()
        } catch {
            try ToolAvailability.skipOrFail("Managed bgzip and samtools are required: \(error)")
        }
        let root = try TestTempDirectory.make(prefix: "genbank-remote-part")
        defer { TestTempDirectory.cleanup(root) }

        let bundle = try await builder.downloadAndBuild(
            accession: "ZZ000002.1", outputDirectory: root, includeGFF3Annotations: false)

        let database = try AnnotationDatabase(
            url: bundle.appendingPathComponent("annotations/ncbi_genbank_annotations.db"), readWrite: false)
        XCTAssertEqual(database.query(limit: 10).map(\.type), ["gene"])
        let kept = try Self.texts(under: bundle).filter { $0.contains("names bases in another record (AB123456.1)") }
        XCTAssertEqual(kept.count, 1, "the provenance record keeps the warning")
        XCTAssertTrue(kept.first?.contains("feature CDS") ?? false)
        XCTAssertTrue(kept.first?.contains("line 8") ?? false)
    }

    /// The text of every JSON file under `folder`.
    static func texts(under folder: URL) throws -> [String] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "json" } ?? []
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// An EFetch `rettype=gb` answer whose gene reads and whose CDS, on line 8, names bases in another record.
    static let record = """
        LOCUS       ZZ000002                  20 bp    DNA     linear   VRL 01-JAN-2024
        DEFINITION  Lungfish stand-in record with one remote part.
        ACCESSION   ZZ000002
        VERSION     ZZ000002.1
        FEATURES             Location/Qualifiers
             gene            1..20
                             /gene="g1"
             CDS             join(AB123456.1:1..5,7..9)
                             /gene="g1"
        ORIGIN
                1 atgcatgcat gcatgcatgc
        //

        """
}
