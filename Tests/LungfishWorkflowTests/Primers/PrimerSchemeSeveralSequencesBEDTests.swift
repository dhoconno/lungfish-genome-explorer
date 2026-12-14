// PrimerSchemeSeveralSequencesBEDTests.swift - A primer BED that names several sequences is refused, whatever the manifest holds
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishWorkflow

/// REV-F10 B2 on every route (KNOWN-ISSUES-BIO.md, item 2). iVar matches a primer to a read by position and never reads the
/// BED's first column, so BAM primer trim with a scheme of several sequences clips the reads of each sequence with the
/// primers of the others, with no words. The resolver refused such a scheme only when the manifest's `referenceFasta`
/// listed several contigs, and a scheme imported without the optional reference, or by v2026.11.27 (schema 1), holds no such
/// field. The resolver now also reads column 1 of the BED's primer lines and refuses with the same words.
final class PrimerSchemeSeveralSequencesBEDTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrimerSchemeSeveralSequencesBEDTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Two segments of one virus, each tiled by one amplicon.
    private static let twoSegments = [
        "segA\t100\t124\tflu_1_LEFT\t1\t+",
        "segA\t480\t504\tflu_1_RIGHT\t1\t-",
        "segB\t100\t124\tflu_2_LEFT\t1\t+",
        "segB\t480\t504\tflu_2_RIGHT\t1\t-",
    ]

    /// `resolve` of `bundle` against `target` throws `severalSequences` with B2's words and the BED's sequences.
    private func assertRefused(
        _ bundle: PrimerSchemeBundle, target: String, sequences: [String],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: target), target,
                             file: file, line: line) { error in
            guard case PrimerSchemeResolver.ResolveError.severalSequences(let scheme, let named) = error else {
                return XCTFail("expected severalSequences for \(target), got \(error)", file: file, line: line)
            }
            XCTAssertEqual(scheme, bundle.manifest.displayName, file: file, line: line)
            XCTAssertEqual(named, sequences, file: file, line: line)
            let words = error.localizedDescription
            XCTAssertTrue(words.contains(bundle.manifest.displayName), words, file: file, line: line)
            XCTAssertTrue(words.contains("\(sequences.count) sequences"), words, file: file, line: line)
            XCTAssertTrue(words.contains("ignores sequence names"), words, file: file, line: line)
        }
    }

    // MARK: - The two routes the BIO ruling names

    /// (a) A BED of two sequences imported with no reference, which the sheet marks optional, is refused when primer trim
    /// resolves it.
    func testATwoSequenceBEDImportedWithoutAReferenceIsRefused() throws {
        let bed = tempDir.appendingPathComponent("flu.bed")
        try Data((Self.twoSegments.joined(separator: "\n") + "\n").utf8).write(to: bed)
        let result = try PrimerSchemeImportService.importBundle(request: PrimerSchemeImportRequest(
            bedURL: bed, fastaURL: nil, attachments: [],
            outputURL: tempDir.appendingPathComponent("flu-two-segments.lungfishprimers"), projectURL: nil,
            displayName: "Flu Two Segments", canonicalAccession: nil, equivalentAccessions: [], argv: ["test"],
            workflowName: "test import", toolVersion: "1"))
        let bundle = try PrimerSchemeBundle.load(from: result.bundleURL)
        XCTAssertNil(bundle.manifest.referenceFasta, "the route under test holds no reference")
        XCTAssertEqual(bundle.manifest.canonicalAccession, "segA")
        for target in ["segA", "segB", "NOT_AN_ACCESSION"] {
            assertRefused(bundle, target: target, sequences: ["segA", "segB"])
        }
    }

    /// (b) A bundle as v2026.11.27 wrote it, `schema_version` 1 and no `reference_fasta`, is refused the same way.
    func testASchemaOneBundleWithATwoSequenceBEDIsRefused() throws {
        let bundle = try PrimerSchemeStrandlessBEDTests.makeBundle(
            in: tempDir, "flu-schema-one", lines: Self.twoSegments, canonical: "segA")
        XCTAssertEqual(bundle.manifest.schemaVersion, 1)
        XCTAssertNil(bundle.manifest.referenceFasta)
        assertRefused(bundle, target: "segA", sequences: ["segA", "segB"])
    }

    // MARK: - What stays accepted

    /// (c) Comment, blank, `track` and `browser` lines name no sequence, so a scheme of one sequence runs as before, with its
    /// own BED.
    func testAOneSequenceBEDWithCommentAndHeaderLinesIsStillAccepted() throws {
        let lines = [
            "# a comment that names segB\tand segC",
            "track name=\"flu primers\" description=\"one sequence\"",
            "browser position segA:1-600",
            "",
            "segA\t100\t124\tflu_1_LEFT\t1\t+",
            "segA\t480\t504\tflu_1_RIGHT\t1\t-",
            "",
        ]
        let bundle = try PrimerSchemeStrandlessBEDTests.makeBundle(in: tempDir, "flu-one", lines: lines, canonical: "segA")
        let resolved = try PrimerSchemeResolver.resolve(bundle: bundle, targetReferenceName: "segA")
        XCTAssertFalse(resolved.isRewritten)
        XCTAssertEqual(resolved.bedURL, bundle.bedURL)
    }

    /// The sequences come back once each, in the order the BED first names them, whatever the line ends are.
    func testTheSequencesAreNamedOnceInBEDOrderWhateverTheLineEnds() throws {
        let lines = [
            "segB\t100\t124\tflu_2_LEFT\t1\t+",
            "segA\t100\t124\tflu_1_LEFT\t1\t+",
            "segB\t480\t504\tflu_2_RIGHT\t1\t-",
            "segA\t480\t504\tflu_1_RIGHT\t1\t-",
        ]
        for (index, lineEnd) in ["\n", "\r\n", "\r"].enumerated() {
            let bundle = try PrimerSchemeStrandlessBEDTests.makeBundle(
                in: tempDir, "flu-order-\(index)", lines: lines, canonical: "segB")
            try Data(lines.map { $0 + lineEnd }.joined().utf8).write(to: bundle.bedURL)
            assertRefused(bundle, target: "segB", sequences: ["segB", "segA"])
        }
    }

    // MARK: - The callers of the resolver

    /// BAM primer trim resolves the scheme first, so a scheme of two sequences stops before iVar or samtools run and before
    /// the output folder is made.
    func testBAMPrimerTrimRefusesATwoSequenceSchemeBeforeAnyToolRuns() async throws {
        let bundle = try PrimerSchemeStrandlessBEDTests.makeBundle(
            in: tempDir, "flu-trim", lines: Self.twoSegments, canonical: "segA")
        let output = tempDir.appendingPathComponent("trim-output", isDirectory: true)
        let request = BAMPrimerTrimRequest(
            sourceBAMURL: tempDir.appendingPathComponent("reads.bam"),
            primerSchemeBundle: bundle,
            outputBAMURL: output.appendingPathComponent("trimmed.bam")
        )
        do {
            _ = try await BAMPrimerTrimPipeline.run(request, targetReferenceName: "segA", runner: NativeToolRunner())
            XCTFail("a scheme of two sequences must be refused")
        } catch PrimerSchemeResolver.ResolveError.severalSequences(_, let sequences) {
            XCTAssertEqual(sequences, ["segA", "segB"])
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a refused scheme writes nothing")
    }

    /// Viral Recon stages through the same resolver, and its iVar clips by position too.
    func testViralReconStagingRefusesATwoSequenceScheme() throws {
        let bundle = try PrimerSchemeStrandlessBEDTests.makeBundle(
            in: tempDir, "flu-viralrecon", lines: Self.twoSegments, canonical: "segA")
        let destination = tempDir.appendingPathComponent("run", isDirectory: true)
        XCTAssertThrowsError(try ViralReconPrimerStager.stageBEDOnly(
            primerBundleURL: bundle.url, referenceName: "segA", destinationDirectory: destination)) { error in
            guard case PrimerSchemeResolver.ResolveError.severalSequences(_, let named) = error else {
                return XCTFail("expected severalSequences, got \(error)")
            }
            XCTAssertEqual(named, ["segA", "segB"])
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path), "a refused scheme stages nothing")
    }
}
