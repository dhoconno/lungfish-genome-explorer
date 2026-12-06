// ProvenanceInspectorOriginExtractionAffectedTests.swift - A loose file reads the kinds of lane C-TOPO-AFF from its record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX and GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE. A loose file, such as the FASTA of an
// extraction or the GenBank file of an export, has the sidebar type `.sequence` and reads only the kinds that
// `ProvenanceInspectorViewModel+Affected.swift` lists, so no other record shows a row on a file it did not show before.
// Ruling R-BIO Q-B4 item 8 adds the extraction kind to that list for the FASTA an extraction writes with its own record.

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

final class ProvenanceInspectorOriginExtractionAffectedTests: XCTestCase {
    private let extractionRow = "CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX"
    private let exportRow = "GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE"

    /// A source bundle of one circular record `topo` of 5,000 bases, which the manifest alone describes.
    private func makeSource(in folder: URL) throws -> URL {
        let bundle = folder.appendingPathComponent("Source.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try BundleManifest(
            formatVersion: "1.0", name: "Source", identifier: "org.lungfish.tests.origin-affected",
            source: SourceInfo(organism: "Test organism", assembly: "topo"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 5000,
                chromosomes: [ChromosomeInfo(name: "topo", length: 5000, offset: 6, lineBases: 5000, lineWidth: 5001)]
            ),
            metadata: [MetadataGroup(name: "Record", items: [MetadataItem(label: "Topology", value: "circular")])],
            recordStore: nil
        ).save(to: bundle)
        return bundle
    }

    /// The record of `lungfish extract sequence` from `source` for `region`, naming the feature `geneA` when `feature` is true,
    /// made by Preview 2026.11.25. `fasta` is its output file.
    private func extractionRecord(source: URL, fasta: URL, region: String, feature: Bool = true) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture(
            workflowName: "lungfish extract sequence",
            argv: ["lungfish-cli", "extract", "sequence", source.path, region, "--bundle"]
                + (feature ? ["--feature-name", "geneA", "--feature-type", "gene"] : []) + ["-o", fasta.path]
        )
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.25 (18076)")
        envelope.options = ProvenanceOptions(explicit: ["source_bundle": .file(source)])
        envelope.files = [ProvenanceFileDescriptor(path: fasta.path, checksumSHA256: nil, fileSize: 1, format: nil, role: .output)]
        return envelope
    }

    private func looseItem(_ url: URL) -> ProvenanceInspectableItem {
        ProvenanceInspectableItem(url: url, sidebarType: .sequence, contentMode: .fastq, displayName: url.lastPathComponent)
    }

    /// R-BIO Q-B4 item 8 and the brief's red test: a FASTA that a CLI extraction wrote with its own record, whose record names
    /// a feature of ascending parts at both ends of a circular source, reads the extraction kind. A loose file shows that
    /// row alone and not the rows of the extraction bundle, which speak of a bundle.
    func testAnOldCLIFASTAOfAFeatureAcrossTheOriginShowsTheRow() throws {
        let folder = try TestTempDirectory.make(prefix: "affected-origin-fasta")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let source = try makeSource(in: folder)
        let fasta = folder.appendingPathComponent("geneA.fasta")
        try Data(">geneA\nACGT\n".utf8).write(to: fasta)
        let envelope = extractionRecord(source: source, fasta: fasta, region: "topo:1-10,4990-5000")
        let kind = try XCTUnwrap(
            ProvenanceInspectorViewModel.affectedResultKind(for: looseItem(fasta), envelope: envelope),
            "a loose file reads the kind of a feature across the origin"
        )
        XCTAssertEqual(AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID), [extractionRow])
    }

    func testALooseFASTAOfAnotherExtractionShowsNoRow() throws {
        let folder = try TestTempDirectory.make(prefix: "affected-origin-other")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let source = try makeSource(in: folder)
        let fasta = folder.appendingPathComponent("region.fasta")
        try Data(">topo\nACGT\n".utf8).write(to: fasta)
        for (name, envelope) in [
            ("a region with no feature", extractionRecord(source: source, fasta: fasta, region: "topo:1-5000", feature: false)),
            ("parts that go back", extractionRecord(source: source, fasta: fasta, region: "topo:4990-5000,1-10")),
        ] {
            XCTAssertNil(ProvenanceInspectorViewModel.affectedResultKind(for: looseItem(fasta), envelope: envelope), name)
        }
    }

    func testAnExtractionBundleShowsTheRowBesideItsOwnRows() throws {
        let folder = try TestTempDirectory.make(prefix: "affected-origin-bundle")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let source = try makeSource(in: folder)
        let out = folder.appendingPathComponent("Out.lungfishref", isDirectory: true)
        let envelope = extractionRecord(source: source, fasta: out, region: "topo:1-10,4990-5000")
        let item = ProvenanceInspectableItem(url: out, sidebarType: .referenceBundle, contentMode: .genomics, displayName: "Out")
        let kind = try XCTUnwrap(ProvenanceInspectorViewModel.affectedResultKind(for: item, envelope: envelope))
        XCTAssertEqual(kind, .sequenceExtractionBundle, "the bundle's kind is unchanged")
        let ids = AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
        XCTAssertTrue(ids.contains(extractionRow), "\(ids)")
        XCTAssertTrue(ids.contains("EXTRACT-SAME-SITE-DEDUP"), "\(ids)")
    }

    /// GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE. A loose GenBank file of an old bundle export reads the convert kind of its
    /// record (`ProvenanceInspectorViewModel+Affected.swift`, as GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN does).
    func testALooseGenBankFileOfAnOldBundleExportTakesTheGFF3PartialKind() throws {
        let folder = try TestTempDirectory.make(prefix: "affected-loose-gff3-partial")
        addTeardownBlock { TestTempDirectory.cleanup(folder) }
        let genBank = folder.appendingPathComponent("probe.gb")
        try Data(("LOCUS       probe1                   100 bp    DNA     linear   SYN 04-DEC-2026\n"
            + "FEATURES             Location/Qualifiers\n     CDS             1..25\n"
            + "                     /partial=\"true\"\n                     /start_range=\".,1\"\n"
            + "ORIGIN\n        1 gatgaaagct tggcgtaacg gattcacgta cgtacgtacg tacgtacgta cgtacgtacg tacgtacgta cgtacgtacg\n//\n").utf8)
            .write(to: genBank)
        var envelope = ProvenanceEnvelope.fixture(workflowName: "lungfish convert", argv: ["lungfish-cli", "convert"])
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.25 (18076)")
        envelope.options = ProvenanceOptions(explicit: [
            "inputFormat": .string("lungfishref"), "toFormat": .string("genbank"), "includeAnnotations": .boolean(true),
        ])
        envelope.files = [
            ProvenanceFileDescriptor(
                path: folder.appendingPathComponent("Source.lungfishref").path, checksumSHA256: nil, fileSize: 1, format: nil,
                role: .input
            ),
            ProvenanceFileDescriptor(path: genBank.path, checksumSHA256: nil, fileSize: 1, format: nil, role: .output),
        ]
        let kind = try XCTUnwrap(
            ProvenanceInspectorViewModel.affectedResultKind(for: looseItem(genBank), envelope: envelope),
            "a loose GenBank file reads the convert kind of its record"
        )
        XCTAssertEqual(AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID), [exportRow])
    }
}
