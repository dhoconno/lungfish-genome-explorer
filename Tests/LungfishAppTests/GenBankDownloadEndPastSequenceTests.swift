// GenBankDownloadEndPastSequenceTests.swift - A feature past a downloaded record's end follows the record's topology
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED, the download routes (C-CLIP review Backlog 3). A GenBank download read no
// topology, so a feature of the record's GFF3, or of its FEATURES when NCBI serves no GFF3, whose end ran past the
// record's length was cut at the last base with no words. It now reads the record's LOCUS topology, which the bundle's
// Record group keeps and the one topology reader reads: two parts across the origin on a circular record, and on any
// other the cut plus one bundle warning that names the feature, in the manifest and the record's stderr. NCBI and the
// tools are stand-ins (`RecordedNCBIEFetchClient`, a bgzip that copies and a samtools that writes the index).

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow
import LungfishIO
import LungfishTestSupport

final class GenBankDownloadEndPastSequenceTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "genbank-end-past")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    static let bases = "ATGGCGTACGATCGTAGCTAGCTACGATCGATCGTAGCTAACGTACGTACGGTACCATGC"

    /// A record of 60 bases with a gene inside it, and, with no GFF3 served, a gene 55..65 past its end in FEATURES.
    static func record(_ topology: String, featurePastTheEnd: Bool) -> String {
        let past = featurePastTheEnd ? "     gene            55..65\n                     /gene=\"wrap\"\n" : ""
        return """
        LOCUS       ZZ000060                  60 bp    DNA     \(topology.padding(toLength: 8, withPad: " ", startingAt: 0)) VRL 01-JAN-2024
        DEFINITION  Lungfish stand-in record of 60 bases.
        ACCESSION   ZZ000060
        VERSION     ZZ000060.1
        FEATURES             Location/Qualifiers
             gene            10..20
                             /gene="inside"
        \(past)ORIGIN
                1 atggcgtacg atcgtagcta gctacgatcg atcgtagcta acgtacgtac ggtaccatgc
        //

        """
    }

    /// NCBI's GFF3 names the record by its accession with version, an alias of the bundle's chromosome.
    static let gff3 = """
    ##gff-version 3
    ZZ000060.1\tGenbank\tgene\t55\t65\t.\t+\t.\tID=wrap;Name=wrap
    ZZ000060.1\tGenbank\tgene\t10\t20\t.\t+\t.\tID=inside;Name=inside

    """

    func download(_ topology: String, gff3: RecordedNCBIEFetchClient.GFF3Answer) async throws -> URL {
        let folder = root.appendingPathComponent("\(topology)-\(UUID().uuidString)", isDirectory: true)
        let home = folder.appendingPathComponent("home", isDirectory: true)
        try Self.tool(home, "htslib", "bgzip", """
            if [ "$1" = "--version" ]; then echo "bgzip (htslib) 1.23"; exit 0; fi
            for a; do f="$a"; done
            cp "$f" "$f.gz"
            """)
        try Self.tool(home, "samtools", "samtools", """
            if [ "$1" = "--version" ]; then echo "samtools 1.23"; exit 0; fi
            if [ "$1" = "faidx" ]; then
              awk 'NR==1{n=substr($1,2)} NR>1{l+=length($0)} END{printf "%s\\t%d\\t%d\\t%d\\t%d\\n", n, l, length(n)+2, l, l+1}' "$2" > "$2.fai"
              exit 0
            fi
            exit 2
            """)
        let client = RecordedNCBIEFetchClient(
            genBank: Self.record(topology, featurePastTheEnd: { if case .missing = gff3 { return true }; return false }()),
            gff3: gff3)
        let builder = GenBankDownloadBundleBuilder(
            ncbiService: NCBIService(apiKey: nil, httpClient: client, environment: [:]),
            toolRunner: NativeToolRunner(toolsDirectory: nil, homeDirectory: home, appIdentity: .preview))
        return try await builder.downloadAndBuild(accession: "ZZ000060.1", outputDirectory: folder)
    }

    static func tool(_ home: URL, _ environment: String, _ name: String, _ body: String) throws {
        let bin = home.appendingPathComponent(".lungfish/conda/envs/\(environment)/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let url = bin.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func row(_ name: String, in bundle: URL) throws -> AnnotationDatabaseRecord {
        let manifest = try BundleManifest.load(from: bundle)
        let path = try XCTUnwrap(manifest.annotations.first?.databasePath)
        let database = try AnnotationDatabase(url: bundle.appendingPathComponent(path))
        return try XCTUnwrap(database.query(nameFilter: name).first { $0.name == name }, "no row named \(name)")
    }

    // MARK: - The GFF3 route

    /// On a circular record the GFF3 gene 55..65 is stored as 1..5 and 55..60, which the reader takes as crossing.
    func testAGFF3GenePastACircularRecordsEndIsStoredAcrossTheOrigin() async throws {
        let bundle = try await download("circular", gff3: .found(Self.gff3))
        XCTAssertTrue(try BundleManifest.load(from: bundle).isCircularRecord(named: "ZZ000060", inBundleAt: bundle),
                      "the one topology reader reads this bundle as circular, as the builder did when it moved the gene")
        let wrap = try row("wrap", in: bundle)
        XCTAssertEqual([wrap.start, wrap.end], [0, 60])
        XCTAssertEqual([wrap.blockSizes, wrap.blockStarts], ["5,6", "0,54"], "two parts, 1..5 and 55..60")
        XCTAssertEqual(try BundleManifest.load(from: bundle).warnings, [])
    }

    /// On a linear record the gene keeps the cut, and the bundle and its record's stderr name it once each.
    func testAGFF3GenePastALinearRecordsEndIsCutAndNamed() async throws {
        let bundle = try await download("linear", gff3: .found(Self.gff3))
        XCTAssertFalse(try BundleManifest.load(from: bundle).isCircularRecord(named: "ZZ000060", inBundleAt: bundle),
                       "the one topology reader reads this bundle as not circular, which the warning says")
        let wrap = try row("wrap", in: bundle)
        XCTAssertEqual([wrap.start, wrap.end], [54, 60])
        try assertNamedOnce("wrap", in: bundle)
    }

    // MARK: - The FEATURES route

    /// With no GFF3 served, the FEATURES gene 55..65 goes through the BED clip, which follows the same rule. A BED route
    /// stores BED12's block lists with their closing comma, as the import route's BED clip writes them
    /// (`NativeBundleBuilder.bedFields`) and as this route writes a joined feature inside the record.
    func testAFeaturesGenePastTheEndFollowsTheRecordsTopology() async throws {
        let circular = try await download("circular", gff3: .missing)
        let across = try row("wrap", in: circular)
        XCTAssertEqual([across.start, across.end], [0, 60])
        XCTAssertEqual([across.blockSizes, across.blockStarts], ["5,6,", "0,54,"])
        XCTAssertEqual(try BundleManifest.load(from: circular).warnings, [])

        let linear = try await download("linear", gff3: .missing)
        let cut = try row("wrap", in: linear)
        XCTAssertEqual([cut.start, cut.end], [54, 60])
        try assertNamedOnce("wrap", in: linear)
    }

    // MARK: - Features inside the record

    /// A gene inside the record is stored the same on a circular and a linear record, on both routes.
    func testAGeneInsideTheRecordIsStoredTheSameOnBothTopologies() async throws {
        for gff3 in [RecordedNCBIEFetchClient.GFF3Answer.found(Self.gff3), .missing] {
            let a = try row("inside", in: try await download("circular", gff3: gff3))
            let b = try row("inside", in: try await download("linear", gff3: gff3))
            XCTAssertEqual([a.type, String(a.start), String(a.end), a.blockSizes ?? "", a.blockStarts ?? "", a.attributes ?? ""],
                           [b.type, String(b.start), String(b.end), b.blockSizes ?? "", b.blockStarts ?? "", b.attributes ?? ""])
        }
    }

    func assertNamedOnce(_ name: String, in bundle: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let named = try BundleManifest.load(from: bundle).warnings.filter { $0.message.contains("\"\(name)\"") }
        XCTAssertEqual(named.count, 1, "one bundle warning names \(name)", file: file, line: line)
        XCTAssertEqual(named.first?.code, "feature_end_past_sequence", file: file, line: line)
        XCTAssertTrue(named.first?.message.contains("ends at base 65, past the end of the sequence at base 60") == true,
                      named.first?.message ?? "no warning", file: file, line: line)
        let record = try String(contentsOf: bundle.appendingPathComponent(".lungfish-provenance.json"), encoding: .utf8)
        XCTAssertTrue(record.contains("ends at base 65, past the end of the sequence at base 60"),
                      "the record's stderr names the feature", file: file, line: line)
    }
}
