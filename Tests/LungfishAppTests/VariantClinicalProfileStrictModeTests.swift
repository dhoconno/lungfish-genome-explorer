// VariantClinicalProfileStrictModeTests.swift - Lane VARS1, row VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR (rank 5),
// ruling bio-s1-2026-12-11 BIO-RANKS section 5
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Once the variant databases of a bundle total 25 GB, the drawer filters only through the token tables every track holds.
// The Clinical profile is PASS plus ClinVar Pathogenic. Before the fix, `applyFilterProfile` dropped the ClinVar token
// with no words when a track lacked a current `_tok_clinvar`, and listed every PASS row, Benign and Conflicting included,
// under the name Clinical. The size is set with a sparse file of the threshold's length, so no test seam is needed.
//
// Fixture. Four PASS records, CLNSIG Pathogenic, Benign, Conflicting_classifications_of_pathogenicity, Benign.

import XCTest
import SQLite3
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations
import LungfishWorkflow

@MainActor
final class VariantClinicalProfileStrictModeTests: XCTestCase {

    private nonisolated(unsafe) var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vars1-clinical-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        super.tearDown()
    }

    private static let clinvarVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=CLNSIG,Number=.,Type=String,Description="ClinVar significance">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t100\t.\tA\tG\t40\tPASS\tCLNSIG=Pathogenic
        chr1\t200\t.\tC\tT\t40\tPASS\tCLNSIG=Benign
        chr1\t300\t.\tG\tA\t40\tPASS\tCLNSIG=Conflicting_classifications_of_pathogenicity
        chr1\t400\t.\tT\tC\t40\tPASS\tCLNSIG=Benign

        """

    private static let plainVCF = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=DP,Number=1,Type=Integer,Description="Depth">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        chr1\t150\t.\tA\tG\t40\tPASS\tDP=20

        """

    // MARK: - The smallest failing input

    /// One track with CLNSIG and no current `_tok_clinvar`, in a set of 25 GB. Clinical is not applied as PASS alone.
    func testClinicalOnALargeSetWithoutAClinVarTableIsNotAppliedAsPassAlone() throws {
        let dbURL = try importDatabase(Self.clinvarVCF, name: "clinvar")
        try execute(dbURL, "DROP TABLE _tok_clinvar")
        let drawer = makeLargeDrawer(tracks: [("clinvar", dbURL)])
        XCTAssertTrue(drawer.isMaterializedOnlyModeEnabled(), "the set reads as 25 GB")
        XCTAssertFalse(drawer.materializedTokenNamesAcrossTracks.contains(SmartToken.clinvarPathogenic.rawValue))
        let words = drawer.applyFilterProfile(.clinical)
        XCTAssertNotEqual(drawer.activeSmartTokens, [.passOnly], "the PASS-only list is not shown under the name Clinical")
        XCTAssertEqual(drawer.activeSmartTokens, [], "the list is unchanged")
        XCTAssertEqual(words, Self.clinicalRefusal)
    }

    /// The words the drawer gives when Clinical cannot run its ClinVar filter.
    static let clinicalRefusal = "The Clinical profile was not applied, so the list is unchanged. "
        + "\(SmartToken.clinvarPathogenic.label) cannot run here. Variant tracks that total 25 GB or more filter only "
        + "through tables built at import, and one or more of these tracks has no current table for this filter. "
        + "Turn on the filters you need from the chips. Importing a variant file again builds its missing table "
        + "when the file holds the field the filter reads."

    /// Below the threshold the profile applies in full and gives no words.
    func testClinicalOnASmallSetAppliesInFull() throws {
        let dbURL = try importDatabase(Self.clinvarVCF, name: "small")
        let drawer = makeLargeDrawer(tracks: [("small", dbURL)])
        drawer.variantTrackDatabaseURLs = [dbURL]
        XCTAssertNil(drawer.applyFilterProfile(.clinical))
        XCTAssertEqual(drawer.activeSmartTokens, [.passOnly, .clinvarPathogenic])
    }

    /// Two tracks, one without ClinVar. The token is ready in one track only, so the profile is not applied as PASS alone.
    func testClinicalOnALargeSetWhereOneTrackLacksClinVarIsNotAppliedAsPassAlone() throws {
        let clinvar = try importDatabase(Self.clinvarVCF, name: "with-clinvar")
        let plain = try importDatabase(Self.plainVCF, name: "without-clinvar")
        let drawer = makeLargeDrawer(tracks: [("with", clinvar), ("without", plain)])
        XCTAssertFalse(drawer.materializedTokenNamesAcrossTracks.contains(SmartToken.clinvarPathogenic.rawValue))
        let words = drawer.applyFilterProfile(.clinical)
        XCTAssertNotEqual(drawer.activeSmartTokens, [.passOnly], "the PASS-only list is not shown under the name Clinical")
        XCTAssertEqual(words, Self.clinicalRefusal)
    }

    /// Open question 9(a). A new import the ultra-low-memory way, then the INFO materialization every import route runs,
    /// holds a current `_tok_clinvar`, so a single new track with CLNSIG keeps its ClinVar token in strict mode. The
    /// reach to new imports is the second track without ClinVar (above) and a database whose materialization did not end.
    func testANewUltraLowMemoryImportHoldsACurrentClinVarTable() throws {
        let vcfURL = directory.appendingPathComponent("ulm.vcf")
        try Self.clinvarVCF.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("ulm.db")
        _ = try VariantDatabase.createFromVCF(
            vcfURL: vcfURL, outputURL: dbURL, parseGenotypes: false, sourceFile: nil,
            progressHandler: nil, shouldCancel: nil, importProfile: .ultraLowMemory
        )
        XCTAssertNotEqual(try VariantDatabase(url: dbURL).tokenCacheState["clinvarPathogenic"]?.ready, true,
                          "before the materialization the database holds no ClinVar table")
        _ = try VariantDatabase.materializeVariantInfo(existingDBURL: dbURL)
        XCTAssertEqual(try VariantDatabase(url: dbURL).tokenCacheState["clinvarPathogenic"]?.count, 1)
    }

    // MARK: - Lane VARS2, finding F2. Filters turned off when a set reaches 25 GB

    /// A set that reaches 25 GB with ClinVar Pathogenic on and a typed rule, as a view saved before the set grew holds
    /// them. The drawer turns both off, since it cannot run them, and its words name each and say why. Before the fix it
    /// turned them off with no words, and the list showed the rows they had hidden.
    func testFiltersASetOfTwentyFiveGBCannotRunAreTurnedOffInWords() throws {
        let dbURL = try importDatabase(Self.clinvarVCF, name: "clinvar")
        try execute(dbURL, "DROP TABLE _tok_clinvar")
        let drawer = makeLargeDrawer(tracks: [("clinvar", dbURL)])
        drawer.activeSmartTokens = [.passOnly, .clinvarPathogenic]
        drawer.variantFilterText = "QUAL > 30"
        let result = drawer.enforceMaterializedOnlyRestrictionsIfNeeded() as Any
        XCTAssertEqual(drawer.activeSmartTokens, [.passOnly], "PASS has its table in every track, so it stays on")
        XCTAssertEqual(drawer.variantFilterText, "")
        XCTAssertEqual(result as? String, Self.filtersTurnedOff)
        XCTAssertNil(drawer.enforceMaterializedOnlyRestrictionsIfNeeded() as Any as? String, "nothing is left to turn off")
    }

    /// The words the drawer gives when it turns off ClinVar Pathogenic, whose table a track lacks, and a typed rule.
    static let filtersTurnedOff = "The filters these tracks cannot run were turned off, so the list may now show rows "
        + "they hid. \(SmartToken.clinvarPathogenic.label) cannot run here. Variant tracks that total 25 GB or more "
        + "filter only through tables built at import. One or more tracks here have no table for this filter. "
        + "Importing a variant file again builds a missing table when the file holds the field the filter reads. "
        + "The typed rules \"QUAL > 30\" were cleared, since tracks that total 25 GB or more take no typed rules. "
        + "Turn on the filters you need from the chips."

    // MARK: - Lane VARS2, finding F1. A ClinVar table an earlier release built

    /// A track whose `_tok_clinvar` an earlier release built and stamped `no-conflicting`, as every database imported
    /// before lane VARS1 holds. The profile's words and the ClinVar chip's help name that cause and say to import the
    /// file again. Before the fix the profile said only that a track had no current table, and the chip said the token
    /// was not pre-materialized.
    func testAClinVarTableFromAnEarlierReleaseIsNamedWithItsRemedy() throws {
        let dbURL = try importDatabase(Self.clinvarVCF, name: "clinvar")
        try execute(dbURL, "INSERT OR REPLACE INTO db_metadata VALUES ('clinvar_match', 'no-conflicting')")
        let drawer = makeLargeDrawer(tracks: [("clinvar", dbURL)])
        XCTAssertFalse(drawer.materializedTokenNamesAcrossTracks.contains(SmartToken.clinvarPathogenic.rawValue))
        drawer.activeTab = .variants
        drawer.rebuildChipButtons()
        XCTAssertEqual(drawer.applyFilterProfile(.clinical),
                       "The Clinical profile was not applied, so the list is unchanged. \(Self.earlierReleaseClinVar) "
                           + "Turn on the filters you need from the chips.")
        XCTAssertEqual(drawer.activeSmartTokens, [], "the list is unchanged")
        XCTAssertEqual(drawer.smartTokenButtons[.clinvarPathogenic]?.toolTip, Self.earlierReleaseClinVar)
    }

    /// The words for a ClinVar table an earlier release built in the track named clinvar.
    static let earlierReleaseClinVar = "\(SmartToken.clinvarPathogenic.label) cannot run here. Variant tracks that "
        + "total 25 GB or more filter only through tables built at import. In clinvar, an earlier release built the "
        + "table for \(SmartToken.clinvarPathogenic.label) with a rule this release corrected, so that table is not "
        + "used. Import that track's variant file again to build the table with the current rule."

    // MARK: - Helpers

    private func importDatabase(_ vcf: String, name: String) throws -> URL {
        let vcfURL = directory.appendingPathComponent("\(name).vcf")
        try vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        let dbURL = directory.appendingPathComponent("\(name).db")
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: dbURL)
        return dbURL
    }

    /// A drawer over a bundle in `directory` with the tracks given, whose databases read as 25 GB in all: the size the
    /// drawer adds up is that of a sparse file as long as the threshold.
    private func makeLargeDrawer(tracks: [(id: String, url: URL)]) -> AnnotationTableDrawerView {
        let infos = tracks.map {
            VariantTrackInfo(id: $0.id, name: $0.id, path: "\($0.id).bcf", indexPath: "\($0.id).bcf.csi",
                             databasePath: $0.url.lastPathComponent)
        }
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Large set",
            identifier: "test.vars1.clinical-profile",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "seq.fa.gz", indexPath: "seq.fa.gz.fai", totalLength: 1_000, chromosomes: []),
            variants: infos
        )
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: ReferenceBundle(url: directory, manifest: manifest), chromosomes: [])
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(index)
        let sparse = directory.appendingPathComponent("large.sparse")
        FileManager.default.createFile(atPath: sparse.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: sparse) {
            try? handle.truncate(atOffset: AnnotationTableDrawerView.materializedOnlyThreshold)
            try? handle.close()
        }
        drawer.variantTrackDatabaseURLs = [sparse]
        return drawer
    }

    private func execute(_ dbURL: URL, _ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        XCTAssertEqual(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK, sql)
    }
}
