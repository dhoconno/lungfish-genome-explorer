// SalmonQuantFolderStrandRouteTests.swift - the strand of salmon's -l as the route key (backlog-zero lane W9-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// RNASEQ-IMPORT-LIBTYPE-REFUSED: the route key is the strand part of salmon's `libType` as the run gave it (`A`, `U`,
/// `SF` or `SR`). The type salmon detected stays a per-sample quality column, and under `-l A` a record warning names the
/// samples of each strand when the detected strands differ.
final class SalmonQuantFolderStrandRouteTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "salmon-strand-route") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    static let yeastSamples = ["RAP1_IAA_30M_REP1", "RAP1_UNINDUCED_REP1", "RAP1_UNINDUCED_REP2", "WT_REP1", "WT_REP2"]

    static func yeastFolder(_ sample: String) -> URL {
        RNASeqFixtures.root.appendingPathComponent("nfcore-rnaseq-yeast/salmon/\(sample)", isDirectory: true)
    }

    /// A copy of the salmon-c1 run `run` named `name` under `root`, with `old` replaced by `new` in `file` when given.
    static func copy(
        _ run: String, as name: String, into root: URL, file: String = "aux_info/meta_info.json",
        replacing old: String? = nil, with new: String = ""
    ) throws -> URL {
        let copy = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.copyItem(at: RNASeqFixtures.salmonRun(run), to: copy)
        guard let old else { return copy }
        let url = copy.appendingPathComponent(file)
        let text = try String(contentsOf: url, encoding: .utf8)
        _ = try XCTUnwrap(text.range(of: old), "\(run)/\(file) holds \(old)")
        try text.replacingOccurrences(of: old, with: new).write(to: url, atomically: true, encoding: .utf8)
        return copy
    }

    /// nf-core ran the two single-read samples with `-l SR` and the three paired ones with `-l ISR`, so salmon states SR and
    /// ISR. Both are reverse-stranded reads counted on one route, so the five folders make one route with strand SR.
    func testTheFiveYeastFoldersMakeOneRouteWithStrandSR() throws {
        let folders = try Self.yeastSamples.map { try SalmonQuantFolderReader.read(folder: Self.yeastFolder($0)) }
        XCTAssertEqual(folders.map(\.quality.libTypeOption), ["ISR", "SR", "SR", "ISR", "ISR"])
        let route = try SalmonQuantFolderReader.route(folders, tx2geneName: nil)
        XCTAssertEqual(route.settings["libraryStrand"], "SR")
        XCTAssertNil(route.settings["libraryStrandWarning"], "the run gave -l, so salmon detected nothing to warn of")
        XCTAssertEqual(try SalmonQuantFolderReader.transcriptCounts(folders).sampleIDs, Self.yeastSamples)
        let quality = SalmonQuantFolderReader.qualityTable(folders)
        let column = try XCTUnwrap(quality.columns.firstIndex(of: "library_type"))
        XCTAssertEqual(quality.rows.map { $0.values[column] }, ["ISR", "SR", "SR", "ISR", "ISR"], "the detected type stays a per-sample column")
    }

    /// Two runs that asked salmon for two strands count reads two ways, so they stay two routes.
    func testFoldersRunWithTwoStrandsAreRefusedAsTwoRoutes() throws {
        let reverse = try Self.copy("SRR896663", as: "S1", into: root, file: "cmd_info.json",
                                    replacing: "\"libType\": \"A\"", with: "\"libType\": \"ISR\"")
        let unstranded = try Self.copy("SRR896663", as: "S2", into: root, file: "cmd_info.json",
                                       replacing: "\"libType\": \"A\"", with: "\"libType\": \"IU\"")
        let folders = try [reverse, unstranded].map { try SalmonQuantFolderReader.read(folder: $0) }
        XCTAssertThrowsError(try SalmonQuantFolderReader.route(folders, tx2geneName: nil)) { error in
            XCTAssertEqual(
                error as? RNASeqImportError,
                .routesDiffer("library strand set by salmon's -l (SR in S1; U in S2. Import one strand at a time, or run salmon again with one -l for all)"))
        }
    }

    /// Under `-l A` salmon detects each sample's type. Strands that differ are one route, since every run asked the same,
    /// and the record's warning names the samples of each strand.
    func testDetectedStrandsThatDifferUnderOptionAAreNamedInAWarning() throws {
        let first = try Self.copy("SRR896663", as: "S1", into: root)
        let stranded = try Self.copy("SRR896663", as: "S2", into: root, replacing: "\"IU\"", with: "\"ISR\"")
        let third = try Self.copy("SRR896663", as: "S3", into: root)
        let folders = try [first, stranded, third].map { try SalmonQuantFolderReader.read(folder: $0) }
        XCTAssertEqual(folders.map(\.quality.libTypeOption), ["A", "A", "A"])
        XCTAssertEqual(folders.map(\.quality.libraryType), ["IU", "ISR", "IU"])
        let route = try SalmonQuantFolderReader.route(folders, tx2geneName: nil)
        XCTAssertEqual(route.settings["libraryStrand"], "A")
        XCTAssertEqual(
            route.settings["libraryStrandWarning"],
            "salmon ran with -l A and detected more than one strand: SR in S2; U in S1, S3. "
                + "Check that these libraries were made the same way before you compare them.")
    }

    /// Detected types that differ only in the orientation of paired reads share a strand, so there is nothing to warn of.
    func testDetectedTypesOfOneStrandUnderOptionAGiveNoWarning() throws {
        let paired = try Self.copy("SRR896663", as: "S1", into: root, replacing: "\"IU\"", with: "\"ISR\"")
        let single = try Self.copy("SRR896663", as: "S2", into: root, replacing: "\"IU\"", with: "\"SR\"")
        let folders = try [paired, single].map { try SalmonQuantFolderReader.read(folder: $0) }
        let route = try SalmonQuantFolderReader.route(folders, tx2geneName: nil)
        XCTAssertEqual(route.settings["libraryStrand"], "A")
        XCTAssertNil(route.settings["libraryStrandWarning"])
    }

    /// -l A against an explicit -l is two routes, even when salmon detected the explicit type (W9-2 review SF2).
    func testOptionAAndAnExplicitTypeAreRefusedAsTwoRoutes() throws {
        let auto = try Self.copy("SRR896663", as: "S1", into: root)
        let explicit = try Self.copy("SRR896663", as: "S2", into: root, file: "cmd_info.json",
                                     replacing: "\"libType\": \"A\"", with: "\"libType\": \"IU\"")
        let folders = try [auto, explicit].map { try SalmonQuantFolderReader.read(folder: $0) }
        XCTAssertEqual(folders.map(\.quality.libTypeOption), ["A", "IU"])
        XCTAssertEqual(folders.map(\.quality.libraryType), ["IU", "IU"])
        XCTAssertThrowsError(try SalmonQuantFolderReader.route(folders, tx2geneName: nil)) { error in
            XCTAssertEqual(
                error as? RNASeqImportError,
                .routesDiffer("library strand set by salmon's -l (A in S1; U in S2. Import one strand at a time, or run salmon again with one -l for all)"))
        }
    }

    /// LGE runs salmon with -l A, so a run whose samples detected two strands is the common case. The adopted run's record
    /// names the samples of each strand, as the import's record does, and not only the detected types (W9-2 review SF1).
    /// Red before the fix, where the facts the adoption copies into the route's settings leave the warning out.
    func testAnAdoptedRunOfTwoDetectedStrandsCarriesTheWarning() throws {
        let first = try Self.copy("SRR896663", as: "S1", into: root)
        let stranded = try Self.copy("SRR896663", as: "S2", into: root, replacing: "\"IU\"", with: "\"ISR\"")
        let third = try Self.copy("SRR896663", as: "S3", into: root)
        let folders = try [first, stranded, third].map { try SalmonQuantFolderReader.read(folder: $0) }
        let route = try SalmonQuantFolderReader.route(folders, tx2geneName: nil)
        let facts = try ExecutorRunAdoption.salmonRunFacts(folders, salmon: route)
        XCTAssertEqual(facts["detectedLibraryType"], "ISR and IU")
        XCTAssertNotNil(facts["libraryStrandWarning"], "the adopted run's record names the samples of each strand")
        XCTAssertEqual(facts["libraryStrandWarning"], route.settings["libraryStrandWarning"])
    }
}
