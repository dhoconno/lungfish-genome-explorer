// ImportedBundleTopologyConformanceTests.swift - The topology reader on bundles that a real import wrote (C-TOPO review SF-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishTestSupport
import XCTest
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

/// Review C-TOPO should-fix 2. Every route case of lane C-TOPO runs on a hand-made manifest, and the one store case on a
/// hand-built bundle (`ExtractTopologyAllRoutesTests.testAnImportedGenBankBundleReadsCircularFromItsRecordStore...`, the
/// stand-in beside this class). The widest population, every GenBank import since 2026-07-13, rests on two facts that only
/// a real import shows: the manifest's `recordStore.databasePath` resolves to a file inside the bundle, and the store's
/// `records.sequence_name` is the name the bundle gives the chromosome. These cases import with the managed tools, so the
/// class is a Conformance class. A bundle with no store, as a FASTA plus GFF3 import makes, reads as linear (R-BIO item 5).
final class ImportedBundleTopologyConformanceTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        if let missing = await NativeBundleBuilder().checkRequiredTools() {
            try ToolAvailability.skipOrFail("Native reference bundle tools are unavailable: \(missing.description)")
        }
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportedBundleTopology-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// One GenBank record of 60 bases named `name` whose LOCUS line says `topology`, with one gene across the first bases.
    private func record(_ name: String, _ topology: String) -> String {
        "LOCUS       \(name.padding(toLength: 12, withPad: " ", startingAt: 0))      60 bp    DNA     \(topology) SYN 04-DEC-2026\n"
            + "DEFINITION  A test record.\nACCESSION   \(name)\nVERSION     \(name).1\n"
            + "FEATURES             Location/Qualifiers\n     source          1..60\n"
            + "                     /organism=\"synthetic construct\"\n     gene            5..20\n"
            + "                     /gene=\"g\(name)\"\n"
            + "ORIGIN\n        1 acgtacgtac gtacgtacgt acgtacgtac gtacgtacgt acgtacgtac gtacgtacgt\n//\n"
    }

    private func importGenBank(_ text: String, name: String) async throws -> (bundle: URL, manifest: BundleManifest) {
        let source = root.appendingPathComponent("\(name).gb")
        try Data(text.utf8).write(to: source)
        let out = root.appendingPathComponent("out-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let result = try await ReferenceBundleImportService.shared.importAsReferenceBundle(
            sourceURL: source, outputDirectory: out, preferredBundleName: name
        )
        return (result.bundleURL, try BundleManifest.load(from: result.bundleURL))
    }

    func testAnImportedGenBankBundleReadsEachRecordsTopologyFromItsStore() async throws {
        let (bundle, manifest) = try await importGenBank(record("ring", "circular") + record("line", "linear"), name: "two")
        XCTAssertNil(manifest.metadata?.first { $0.name == BundleManifest.recordMetadataGroupName }, "an import writes no Record group")
        let store = try XCTUnwrap(manifest.recordStore?.databasePath, "the import keeps its GenBank record store")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.appendingPathComponent(store).path), "the store lies in the bundle")
        let names = manifest.genome?.chromosomes.map(\.name).sorted()
        XCTAssertEqual(names, ["line", "ring"], "the store's sequence names are the chromosome names")
        XCTAssertTrue(manifest.isCircularRecord(named: "ring", inBundleAt: bundle), "the circular record of the real import")
        XCTAssertFalse(manifest.isCircularRecord(named: "line", inBundleAt: bundle), "the linear record of the same import")
    }

    func testAnImportedGenBankBundleOfOneCircularRecordReadsCircular() async throws {
        let (bundle, manifest) = try await importGenBank(record("solo", "circular"), name: "one")
        XCTAssertTrue(manifest.isCircularRecord(named: "solo", inBundleAt: bundle))
        let unknown = manifest.isCircularRecord(named: "other", inBundleAt: bundle)
        XCTAssertFalse(unknown, "a record the store does not hold reads as linear")
    }

    func testAFASTAPlusGFF3ImportReadsLinear() async throws {
        let fasta = root.appendingPathComponent("topo.fasta")
        try Data(">topo\nacgtacgtacgtacgtacgtacgtacgtacgtacgtacgtacgtacgtacgtacgtacgt\n".utf8).write(to: fasta)
        let gff = root.appendingPathComponent("topo.gff3")
        try Data("##gff-version 3\n##sequence-region topo 1 60\ntopo\ttest\tgene\t5\t20\t.\t+\t.\tID=geneA;Name=geneA\n".utf8)
            .write(to: gff)
        let out = root.appendingPathComponent("out-gff", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let bundle = try await NativeBundleBuilder().build(configuration: BuildConfiguration(
            name: "Topo Gff", identifier: "org.lungfish.tests.topo-gff", fastaURL: fasta,
            annotationFiles: [AnnotationInput(url: gff, name: "genes")], outputDirectory: out,
            source: SourceInfo(organism: "Test organism", assembly: "topo")
        ))
        let manifest = try BundleManifest.load(from: bundle)
        XCTAssertEqual(manifest.annotations.count, 1, "the GFF3 track is attached")
        XCTAssertNil(manifest.recordStore, "a FASTA plus GFF3 import keeps no GenBank record store")
        XCTAssertNil(manifest.metadata?.first { $0.name == BundleManifest.recordMetadataGroupName })
        XCTAssertFalse(manifest.isCircularRecord(named: "topo", inBundleAt: bundle), "no topology is stored, so the record is linear")
    }
}
