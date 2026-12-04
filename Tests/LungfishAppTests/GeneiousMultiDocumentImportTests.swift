// GeneiousMultiDocumentImportTests.swift - one Geneious XML that holds several documents, and its .partial name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-MULTI-DOC-XML-SILENT-DROP and GENEIOUS-PARTIAL-MEMBER-NAME (panel decision P5, ruling PRB5-C).
///
/// A real Geneious export keeps every document in one XML file. When one packed sequence list in that file decoded,
/// the import took the file as done and named none of the alignments, trees or other documents beside it, so the
/// import ended Completed with no warning. Many of Geneious's own exports name that file `<name>.geneious.partial`,
/// which the import skipped, so it refused with words that gave a false cause.
final class GeneiousMultiDocumentImportTests: XCTestCase {
    private static let leftOutLine = "Lungfish did not import 2 Geneious documents in this export, of these kinds: "
        + "alignment (1), tree (1). Export them from Geneious in another format, such as FASTA for an alignment or "
        + "Newick for a tree, and import that file."

    private let appOptions = GeneiousImportOptions(importStandaloneReferences: true, preserveUnsupportedArtifacts: false)

    // MARK: - (a) one XML with a packed sequence list, an alignment, a tree and an operation record

    func testADecodedXMLNamesTheAlignmentAndTreeBesideItAndNotTheOperationRecord() async throws {
        let (projectURL, archiveURL) = try makeArchive(memberName: "Example.geneious")

        let result = try await stageTestService()
            .importGeneiousExport(sourceURL: archiveURL, projectURL: projectURL, options: appOptions)

        XCTAssertEqual(result.nativeBundleURLs.count, 1, "The packed sequence is still imported.")
        XCTAssertEqual(result.warnings, [Self.leftOutLine], "The only warning counts the documents left out.")
        XCTAssertEqual(result.warningCount, 1, "One warning makes the Operations row read Completed with Warnings.")
        XCTAssertFalse(result.warnings.contains { $0.contains("OperationRecordDocument") }, "\(result.warnings)")
        let report = try String(contentsOf: result.reportURL, encoding: .utf8)
        XCTAssertTrue(report.contains(Self.leftOutLine), "The import report carries the warning too.")
    }

    // MARK: - (b) the same XML, named the way many Geneious exports name it

    func testThePartialMemberNameImportsAsTheGeneiousNameDoes() async throws {
        let (projectURL, archiveURL) = try makeArchive(memberName: "Example.geneious.partial")

        let result = try await stageTestService()
            .importGeneiousExport(sourceURL: archiveURL, projectURL: projectURL, options: appOptions)

        XCTAssertEqual(result.nativeBundleURLs.count, 1, "The packed sequence in the .partial file is imported.")
        XCTAssertEqual(result.warnings, [Self.leftOutLine])
    }

    // MARK: - (c) an all-inline .partial export is refused for its inline sequences, not for its name

    func testAnAllInlinePartialExportIsRefusedWithTheInlineWords() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("inline-source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try GeneiousRefusalFixtures.inlineSequenceXML(name: "pT7 S")
            .write(to: source.appendingPathComponent("29751.geneious.partial"), atomically: true, encoding: .utf8)
        let archiveURL = root.appendingPathComponent("29751.geneious")
        try runZip(workingDirectory: source, archiveURL: archiveURL, entries: ["29751.geneious.partial"])

        do {
            _ = try await stageTestService()
                .importGeneiousExport(sourceURL: archiveURL, projectURL: projectURL, options: appOptions)
            XCTFail("An export whose only sequences are inline imports nothing, so it must be refused.")
        } catch let error as GeneiousImportScannerError {
            XCTAssertEqual(error, .onlyInlineSequences(count: 1))
            let words = error.errorDescription ?? ""
            XCTAssertTrue(
                words.hasPrefix("Nothing was imported. Lungfish found 1 sequence stored inline in this Geneious export"),
                words
            )
            XCTAssertFalse(words.contains("found no Geneious documents"), words)
        }
    }

    // MARK: - (d) a decoded XML too large for the scanner to class says it was not checked

    /// The scanner reads document kinds only from an XML of 16 MiB or less, and the decoder has no such limit. This
    /// export's XML is just over the limit, so the import says it did not check that file for other documents.
    func testADecodedXMLTooLargeToCheckSaysSoInOneLine() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("Large", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        var xml = Data(Self.documentsXML(closing: false).utf8)
        let paddingLine = Data(("<!-- " + String(repeating: "x", count: 54) + " -->\n").utf8)
        let limit = 16 * 1024 * 1024
        while xml.count <= limit {
            xml.append(paddingLine)
        }
        xml.append(Data("</geneious>\n".utf8))
        try xml.write(to: source.appendingPathComponent("Big.geneious"))
        try writePackedSequence("ACGTACGT", to: source.appendingPathComponent("fileData.0"))

        let result = try await stageTestService()
            .importGeneiousExport(sourceURL: source, projectURL: projectURL, options: appOptions)

        XCTAssertEqual(result.nativeBundleURLs.count, 1, "The decoder still imports the packed sequence.")
        XCTAssertEqual(
            result.warnings,
            [
                "Lungfish imported the sequences in Big.geneious but did not check that file for alignments, trees or "
                    + "other documents, because it is too large to check. Open the export in Geneious to see what else "
                    + "it holds."
            ]
        )
    }

    // MARK: - An inventory.json written before the counts were kept still decodes

    func testAnInventoryWrittenBeforeTheDocumentCountsStillDecodes() throws {
        let json = """
        {
          "createdAt" : "2026-12-04T10:00:00Z",
          "documentClasses" : [
            "com.biomatters.geneious.publicapi.documents.sequence.DefaultAlignmentDocument",
            "com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument"
          ],
          "geneiousMinimumVersion" : "7.1",
          "geneiousVersion" : "2019.2.1",
          "items" : [
            {
              "geneiousDocumentClass" : "com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument",
              "geneiousDocumentName" : "corrected",
              "id" : "6F9619FF-8B86-D011-B42D-00C04FC964FF",
              "kind" : "geneiousXML",
              "lgeDestination" : "LGE Bundles/corrected.lungfishref",
              "sha256" : "0000000000000000000000000000000000000000000000000000000000000000",
              "sizeBytes" : 1200,
              "sourceRelativePath" : "Example.geneious",
              "stagedRelativePath" : "Example.geneious",
              "warnings" : [

              ]
            }
          ],
          "sourceKind" : "geneiousArchive",
          "sourceName" : "Export.geneious",
          "sourceURL" : "file:///tmp/Export.geneious",
          "unresolvedURNs" : [

          ],
          "warnings" : [

          ]
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let inventory = try decoder.decode(GeneiousImportInventory.self, from: Data(json.utf8))

        XCTAssertEqual(inventory.items.count, 1)
        XCTAssertEqual(
            inventory.items.first?.geneiousDocumentClass,
            "com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument"
        )
        XCTAssertEqual(inventory.items.first?.lgeDestination, "LGE Bundles/corrected.lungfishref")
    }

    // MARK: - Fixtures

    /// One XML of four documents, in the shape of the real 22970 export (Geneious 2019.2.1): a sequence list whose one
    /// sequence is packed in `fileData.0`, an alignment, a tree and Geneious's history record.
    private static func documentsXML(closing: Bool = true) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <geneious version="2019.2.1" minimumVersion="7.1">
          <geneiousDocument class="com.biomatters.geneious.publicapi.documents.sequence.DefaultSequenceListDocument">
            <hiddenFields><override_cache_name>corrected</override_cache_name></hiddenFields>
            <originalElement><XMLSerialisableRootElement>
              <nucleotideSequence type="DefaultNucleotideSequence">
                <name>Seq One</name>
                <charSequence xmlFileData="fileData.0" fileSize="12" length="8" />
              </nucleotideSequence>
            </XMLSerialisableRootElement></originalElement>
          </geneiousDocument>
          <geneiousDocument class="com.biomatters.geneious.publicapi.documents.sequence.DefaultAlignmentDocument">
            <hiddenFields><cache_name>Nucleotide alignment</cache_name></hiddenFields>
          </geneiousDocument>
          <geneiousDocument class="com.biomatters.geneious.publicapi.implementations.DefaultPhylogenyDocument">
            <hiddenFields><cache_name>Tree</cache_name></hiddenFields>
          </geneiousDocument>
          <geneiousDocument class="com.biomatters.geneious.publicapi.documents.OperationRecordDocument">
            <hiddenFields><cache_name>Operation record</cache_name></hiddenFields>
          </geneiousDocument>

        """ + (closing ? "</geneious>\n" : "")
    }

    /// A zip archive `Export.geneious` whose XML member is `memberName`, beside the packed sidecar `fileData.0`.
    private func makeArchive(memberName: String) throws -> (project: URL, archive: URL) {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Self.documentsXML().write(to: source.appendingPathComponent(memberName), atomically: true, encoding: .utf8)
        try writePackedSequence("ACGTACGT", to: source.appendingPathComponent("fileData.0"))
        let archiveURL = root.appendingPathComponent("Export.geneious")
        try runZip(workingDirectory: source, archiveURL: archiveURL, entries: [memberName, "fileData.0"])
        return (projectURL, archiveURL)
    }

    /// A Java stream that holds `sequence` packed two bits a base, the form the decoder reads from `fileData.N`.
    private func writePackedSequence(_ sequence: String, to url: URL) throws {
        let values: [UInt8] = sequence.map { ["A": 0, "C": 1, "G": 2, "T": 3][$0] ?? 0 }
        var packed = Data()
        for start in stride(from: 0, to: values.count, by: 4) {
            var byte: UInt8 = 0
            for offset in 0..<4 where start + offset < values.count {
                byte |= values[start + offset] << UInt8(6 - offset * 2)
            }
            packed.append(byte)
        }
        var payload = Data([0x20])
        payload.append(contentsOf: withUnsafeBytes(of: UInt32(packed.count).bigEndian, Array.init))
        payload.append(packed)
        try (Data([0xAC, 0xED, 0x00, 0x05, 0x77, UInt8(payload.count)]) + payload).write(to: url)
    }

    private func runZip(workingDirectory: URL, archiveURL: URL, entries: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = workingDirectory
        process.arguments = ["-q", archiveURL.path] + entries
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
}
