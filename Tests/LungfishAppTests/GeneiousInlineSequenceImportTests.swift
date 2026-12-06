// GeneiousInlineSequenceImportTests.swift - a Geneious export whose sequences sit inline in its XML imports them
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-INLINE-SEQUENCES-REFUSED (ruling R-GENEIOUS). Every public Geneious export measured keeps its sequences
/// inline in `<charSequence>`, and the import refused them all. These exports are synthetic replicas of the layout of
/// the Ratke 2026 plasmid set (Geneious 2026.1.3): one XML of nucleotide sequence documents, each with its residues,
/// its circular flag in `fields/isCircular` and its features inline, beside Geneious's operation records. A feature
/// across the origin of a circular plasmid has a `maximumIndex` past the sequence's end, as Geneious writes it.
final class GeneiousInlineSequenceImportTests: XCTestCase {
    private static let circularBases = "ATGCCCAAAGGGTTTCCCGA"  // 20 bp
    private static let linearBases = "GGGGATGCCCTAA"  // 13 bp

    // MARK: - Items 2 and 4: the sequences, their topology and their feature coordinates

    func testAnInlineSequenceSetImportsEverySequenceWithItsFeaturesAndTopologyAndNoWarning() async throws {
        let xml = Self.export([
            Self.sequenceDocument(
                genBank: false, name: "pCirc", circular: true, bases: Self.circularBases,
                features: [("CDS", "Start codon", 1, 3, "leftToRight"), ("promoter", "Across origin", 18, 23, "leftToRight")]
            ),
            Self.operationRecord("Ligation"),
            Self.sequenceDocument(
                genBank: true, name: "pGB", circular: true, bases: Self.circularBases,
                features: [("rep_origin", "Origin", 7, 12, "none")]
            ),
        ])

        let imported = try await importRecording(xml: xml)

        XCTAssertEqual(imported.bundleCount, 1, "The sequences of one XML go into one bundle in one collection.")
        XCTAssertEqual(imported.fastaRecords.map(\.name), ["pCirc", "pGB"], "Each sequence document is one record.")
        XCTAssertEqual(imported.fastaRecords.map(\.bases), [Self.circularBases, Self.circularBases])
        XCTAssertEqual(imported.warnings, [], "Operation records are skipped, and nothing else was left out.")

        let rows = imported.gff3Rows.map { [$0[0], $0[2], $0[3], $0[4], $0[6]] }
        XCTAssertEqual(rows, [
            ["pCirc", "CDS", "1", "3", "+"],
            ["pCirc", "promoter", "18", "20", "+"],
            ["pCirc", "promoter", "1", "3", "+"],
            ["pGB", "rep_origin", "7", "12", "."],
        ], "Coordinates stay 1-based and inclusive, and a feature across the origin is cut at it into two parts.")
        let cds = try XCTUnwrap(imported.gff3Rows.first { $0[2] == "CDS" })
        XCTAssertEqual(Self.bases(Self.circularBases, Int(cds[3]) ?? 0, Int(cds[4]) ?? 0), "ATG")
        let parts = imported.gff3Rows.filter { $0[2] == "promoter" }.map { $0[8] }
        XCTAssertTrue(parts.allSatisfy { $0.contains("ID=geneious-2") }, "Both parts are one feature: \(parts)")

        XCTAssertEqual(imported.topology["pCirc"], "circular")
        XCTAssertEqual(imported.topology["pGB"], "circular")
        XCTAssertEqual(imported.recordTopology, "circular", "Every sequence is circular, so the bundle says so.")
    }

    func testALinearInlineSequenceStaysLinearAndKeepsItsFeature() async throws {
        let xml = Self.export([
            Self.sequenceDocument(
                genBank: true, name: "pLin", circular: false, bases: Self.linearBases,
                features: [("CDS", "Start codon", 5, 7, "leftToRight")]
            ),
        ])

        let imported = try await importRecording(xml: xml)

        XCTAssertEqual(imported.fastaRecords.map(\.bases), [Self.linearBases])
        XCTAssertEqual(imported.gff3Rows.map { [$0[2], $0[3], $0[4]] }, [["CDS", "5", "7"]])
        XCTAssertEqual(Self.bases(Self.linearBases, 5, 7), "ATG")
        XCTAssertEqual(imported.topology["pLin"], "linear")
        XCTAssertEqual(imported.recordTopology, "linear")
    }

    // MARK: - SF-3 of the C-GENEIOUS review: a mixed set and a missing circular flag

    func testAMixedSetListsEachTopologyAndLeavesTheRecordGroupOut() async throws {
        let xml = Self.export([
            Self.sequenceDocument(genBank: false, name: "pCirc", circular: true, bases: Self.circularBases, features: []),
            Self.sequenceDocument(genBank: false, name: "pLin", circular: false, bases: Self.circularBases, features: []),
        ])

        let imported = try await importRecording(xml: xml)

        XCTAssertEqual(imported.topology, ["pCirc": "circular", "pLin": "linear"])
        XCTAssertNil(imported.recordTopology, "The topologies differ, so the Record group is left out.")
    }

    /// GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE. A sequence with no circular flag has no known topology, so a feature past
    /// its end is written as Geneious gave it and the bundle cuts it at the end, and the import now says so.
    func testASequenceWithoutACircularFlagIsNotListedAndWarnsThatItsFeaturePastTheEndWasCut() async throws {
        let xml = Self.export([
            Self.sequenceDocument(
                genBank: false, name: "pNone", circular: true, bases: Self.circularBases,
                features: [("promoter", "Across origin", 18, 23, "leftToRight")]
            ).replacingOccurrences(of: "<isCircular>true</isCircular>", with: ""),
        ])

        let imported = try await importRecording(xml: xml)

        XCTAssertNil(imported.topology["pNone"])
        XCTAssertNil(imported.recordTopology)
        XCTAssertEqual(
            imported.gff3Rows.map { [$0[0], $0[2], $0[3], $0[4], $0[6]] }, [["pNone", "promoter", "18", "23", "+"]],
            "one row, as written"
        )
        XCTAssertEqual(imported.warnings, [
            GeneiousPackedCircularOriginTests.notMarkedCircularWords("Across origin", "promoter", "pNone", end: 23, leftOut: 3),
        ])
    }

    // MARK: - Item 3: alignment and tree documents are never turned into reference sequences

    func testInlineAlignmentAndTreeDocumentsAreRefusedByKindWithTheFormatForEach() async throws {
        let xml = Self.export([Self.alignmentDocument(rows: 3), Self.treeDocument(tips: 2), Self.operationRecord("Tree")])
        let recorder = InlineImportRecorder()

        do {
            _ = try await Self.service(recorder).importGeneiousExport(sourceURL: try writeSource(xml), projectURL: try project())
            XCTFail("An export of only an alignment and a tree makes nothing, so it must be refused.")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "Nothing was imported. Lungfish found 1 alignment and 1 tree stored inline in this Geneious export, a "
                    + "layout it cannot read yet. Export them from Geneious in another format, such as GenBank for a "
                    + "sequence, FASTA for an alignment or Newick for a tree, and import that file."
            )
        }
        let fastaCount = await recorder.fastaTexts.count
        XCTAssertEqual(fastaCount, 0, "No alignment row or tree tip may become a reference sequence.")
    }

    func testAnAlignmentBesideInlineSequencesIsNamedAsLeftOutAndNeverBecomesASequence() async throws {
        let xml = Self.export([
            Self.sequenceDocument(genBank: false, name: "pCirc", circular: true, bases: Self.circularBases, features: []),
            Self.alignmentDocument(rows: 2),
        ])

        let imported = try await importRecording(xml: xml)

        XCTAssertEqual(imported.fastaRecords.map(\.name), ["pCirc"], "The alignment rows are not sequences.")
        XCTAssertEqual(imported.warnings, [
            "Lungfish did not import 1 Geneious document in this export, of this kind: alignment (1). Export it from "
                + "Geneious in another format, such as FASTA for an alignment or Newick for a tree, and import that file.",
        ])
    }

    // MARK: - Item 6: the words

    @MainActor
    func testTheNothingReadableWordsCountTheKindsAndTheAppStepNamesAFormatForEach() async throws {
        let xml = Self.export([Self.alignmentDocument(rows: 0)])
        do {
            _ = try await Self.service(InlineImportRecorder())
                .importGeneiousExport(sourceURL: try writeSource(xml), projectURL: try project())
            XCTFail("An export of one packed alignment makes nothing, so it must be refused.")
        } catch {
            XCTAssertEqual(
                error.localizedDescription,
                "Nothing was imported. Lungfish cannot read these kinds of Geneious documents yet: alignment (1). "
                    + "Export them from Geneious in another format, such as GenBank for a sequence, FASTA for an "
                    + "alignment or Newick for a tree, and import that file."
            )
            let report = AppFailureReports.importGeneiousExport(
                CLIApplicationExportImportRunner.RunError.failedEvent(error.localizedDescription)
            )
            XCTAssertEqual(report.nextStep, Self.appStep)
        }
        let inline = AppFailureReports.importGeneiousExport(CLIApplicationExportImportRunner.RunError.failedEvent(
            "Nothing was imported. Lungfish found 2 trees stored inline in this Geneious export, a layout it cannot read yet."
        ))
        XCTAssertEqual(inline.nextStep, Self.appStep)
    }

    private static let appStep = "Export them from Geneious as GenBank for sequences, FASTA for an alignment or Newick "
        + "for a tree, and import those files."

    // MARK: - The import, with stand-ins for the two bundle steps

    private struct Imported {
        var bundleCount: Int
        var fastaRecords: [(name: String, bases: String)]
        var gff3Rows: [[String]]
        var warnings: [String]
        var topology: [String: String]
        var recordTopology: String?
    }

    private func importRecording(xml: String) async throws -> Imported {
        let recorder = InlineImportRecorder()
        let result = try await Self.service(recorder)
            .importGeneiousExport(sourceURL: try writeSource(xml), projectURL: try project())
        let fasta = await recorder.fastaTexts.joined()
        var records: [(name: String, bases: String)] = []
        for line in fasta.split(separator: "\n") {
            if line.hasPrefix(">") {
                records.append((String(line.dropFirst()), ""))
            } else if !records.isEmpty {
                records[records.count - 1].bases += line
            }
        }
        let rows = await recorder.gff3Texts.joined().split(separator: "\n").filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        let manifest = try XCTUnwrap(result.nativeBundleURLs.first.map { try BundleManifest.load(from: $0) })
        var topology: [String: String] = [:]
        for item in manifest.metadata?.first(where: { $0.name == "Sequence topology" })?.items ?? [] {
            topology[item.label] = item.value
        }
        let recordTopology = manifest.metadata?.first { $0.name == "Record" }?.items.first { $0.label == "Topology" }?.value
        return Imported(
            bundleCount: result.nativeBundleURLs.count, fastaRecords: records, gff3Rows: rows,
            warnings: result.warnings, topology: topology, recordTopology: recordTopology
        )
    }

    private static func service(_ recorder: InlineImportRecorder) -> GeneiousImportCollectionService {
        GeneiousImportCollectionService(
            toolName: LungfishAppIdentity.recordedToolName,
            toolKind: LungfishAppIdentity.recordedToolKind,
            scanner: GeneiousImportScanner(),
            referenceImporter: { sourceURL, outputDirectory, preferredName in
                await recorder.addFASTA((try? String(contentsOf: sourceURL, encoding: .utf8)) ?? "")
                return try await stageTestStandInImporter(sourceURL, outputDirectory, preferredName)
            },
            annotationImporter: { gffURL, bundleURL in
                await recorder.addGFF3((try? String(contentsOf: gffURL, encoding: .utf8)) ?? "")
                return ReferenceBundleAnnotationImportResult(
                    bundleURL: bundleURL,
                    track: AnnotationTrackInfo(
                        id: "geneious", name: "Geneious", description: nil, path: "annotations/geneious.db",
                        databasePath: "annotations/geneious.db", annotationType: .custom, featureCount: 0,
                        source: gffURL.path, version: nil
                    ),
                    featureCount: 0
                )
            }
        )
    }

    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("geneious-inline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private var root: URL?

    private func project() throws -> URL {
        let base = try root ?? scratch()
        root = base
        let url = base.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A Geneious export folder of one XML file named as the Ratke archive names its member.
    private func writeSource(_ xml: String) throws -> URL {
        let base = try root ?? scratch()
        root = base
        let source = base.appendingPathComponent("Plasmids", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try xml.write(to: source.appendingPathComponent("3 documents from Plasmids.geneious"), atomically: true, encoding: .utf8)
        return source
    }
}

private actor InlineImportRecorder {
    private(set) var fastaTexts: [String] = []
    private(set) var gff3Texts: [String] = []

    func addFASTA(_ text: String) { fastaTexts.append(text) }
    func addGFF3(_ text: String) { gff3Texts.append(text) }
}

/// The synthetic documents, in the element shape of the Geneious 2026.1.3 export they replicate.
private extension GeneiousInlineSequenceImportTests {
    typealias Feature = (type: String, name: String, minimum: Int, maximum: Int, direction: String)

    static func export(_ documents: [String]) -> String {
        #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n<geneious version=\"2026.1.3\" minimumVersion=\"2025.2\">\n"
            + documents.joined(separator: "\n") + "\n</geneious>\n"
    }

    /// A DefaultNucleotideSequence or GenBankNucleotideSequence document. The feature values are Geneious's own,
    /// 1-based and inclusive, with a `maximumIndex` past the end for a feature across the origin.
    static func sequenceDocument(genBank: Bool, name: String, circular: Bool, bases: String, features: [Feature]) -> String {
        let documentClass = genBank
            ? "com.biomatters.plugins.ncbi.documents.GenBankNucleotideSequence"
            : "com.biomatters.geneious.publicapi.implementations.sequence.DefaultNucleotideSequence"
        let annotations = features.map { feature in
            """
            <annotation><description>\(feature.name)</description><type>\(feature.type)</type>
            <intervals><interval><minimumIndex>\(feature.minimum)</minimumIndex><maximumIndex>\(feature.maximum)</maximumIndex>
            <direction>\(feature.direction)</direction></interval></intervals>
            <qualifiers><qualifier><name>modified by</name><value>lab</value></qualifier></qualifiers></annotation>
            """
        }.joined()
        return """
        <geneiousDocument class="\(documentClass)" version="1.3-11" revisionNumber="3" geneiousVersion="2026.1.3">
          <hiddenFields><cache_name>\(name)</cache_name><override_cache_name>\(name)</override_cache_name></hiddenFields>
          <fields><topology>\(circular ? "circular" : "linear")</topology><sequence_length type="int">\(bases.count)</sequence_length></fields>
          <originalElement><XMLSerialisableRootElement cachedCountGC="9" charSequenceValidated="true">
            <fields><isCircular>\(circular)</isCircular><molType>DNA</molType></fields>
            <name>\(name)</name>
            <sequenceAnnotations>\(annotations)</sequenceAnnotations>
            <charSequence>\(bases)</charSequence>
          </XMLSerialisableRootElement></originalElement>
        </geneiousDocument>
        """
    }

    /// An alignment whose rows look like sequences, each with its residues inline. With no rows its one row is packed
    /// in a `fileData` file, as the Malpighiales export keeps it.
    static func alignmentDocument(rows: Int) -> String {
        let inline = (0..<rows).map { row in
            "<nucleotideSequence type=\"DefaultNucleotideSequence\"><name>Row \(row + 1)</name>"
                + "<charSequence>ACGT-ACGT</charSequence></nucleotideSequence>"
        }.joined()
        let packed = #"<nucleotideSequence type="DefaultNucleotideSequence"><name>Row 1</name>"#
            + #"<charSequence xmlFileData="fileData.0" length="9" /></nucleotideSequence>"#
        return """
        <geneiousDocument class="com.biomatters.geneious.publicapi.implementations.DefaultAlignmentDocument" version="1.3-11">
          <hiddenFields><cache_name>COI alignment</cache_name></hiddenFields>
          <originalElement><XMLSerialisableRootElement>\(rows > 0 ? inline : packed)</XMLSerialisableRootElement></originalElement>
        </geneiousDocument>
        """
    }

    /// A tree whose tips carry their residues inline.
    static func treeDocument(tips: Int) -> String {
        let nodes = (0..<tips).map { tip in
            "<node><name>Tip \(tip + 1)</name><nucleotideSequence><charSequence>ACGTACGT</charSequence></nucleotideSequence></node>"
        }.joined()
        return """
        <geneiousDocument class="com.biomatters.geneious.publicapi.implementations.DefaultPhylogenyDocument" version="1.3-11">
          <hiddenFields><cache_name>Tree</cache_name></hiddenFields>
          <originalElement><XMLSerialisableRootElement>\(nodes)</XMLSerialisableRootElement></originalElement>
        </geneiousDocument>
        """
    }

    static func operationRecord(_ name: String) -> String {
        """
        <geneiousDocument class="com.biomatters.geneious.publicapi.documents.OperationRecordDocument" version="1.0">
          <hiddenFields><cache_name>\(name)</cache_name></hiddenFields>
        </geneiousDocument>
        """
    }

    /// The bases at the 1-based inclusive range `start...end`, or an empty string when it leaves the sequence.
    static func bases(_ sequence: String, _ start: Int, _ end: Int) -> String {
        let characters = Array(sequence)
        guard start >= 1, end <= characters.count, start <= end else { return "" }
        return String(characters[(start - 1)...(end - 1)])
    }
}
