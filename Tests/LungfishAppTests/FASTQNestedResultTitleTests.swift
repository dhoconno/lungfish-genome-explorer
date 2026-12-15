// FASTQNestedResultTitleTests.swift - A nested result records the operation with the values that ran
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// Lane L10 fix round (UX B1). A Search & Subsetting, trim or filter result of one sample sits under the sample. The
/// sidebar titles its row, the Trash lists it and provenance describes it from the operation its manifest records
/// (`SidebarProjectScanner`, `ProjectDeletionPlanner`, ``FASTQDerivativeOperation/displaySummary``). The importer
/// records that operation with the values of the request that ran, so a title states what was chosen, never a
/// default, and two Subsamples of one sample read differently.
final class FASTQNestedResultTitleTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        let made = try TestTempDirectory.make(prefix: "fastq-nested-result-title")
        let physical = try XCTUnwrap(realpath(made.path, nil))
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    struct Case: Sendable {
        let request: FASTQDerivativeRequest
        /// The title the sidebar row and the Trash line show for the values of ``request``.
        let title: String
        /// A word of the recorded command that carries the same value, so the title and the command that ran agree.
        let commandWord: String
    }

    /// One request of each of the 13 nesting kinds, with values other than the defaults ``displaySummary`` falls back to.
    static let cases: [Case] = [
        Case(request: .subsampleProportion(0.25), title: "Subsample by proportion (0.2500)", commandWord: "--proportion 0.25"),
        Case(request: .subsampleCount(10), title: "Subsample 10 reads", commandWord: "--count 10"),
        Case(request: .lengthFilter(min: 100, max: nil), title: "Length filter (min: 100, max: -)", commandWord: "--min 100"),
        Case(request: .searchText(query: "s1", field: .description, regex: false),
             title: "Search description: s1", commandWord: "--field description"),
        Case(request: .searchMotif(pattern: "GATTACA", regex: false), title: "Motif search: GATTACA",
             commandWord: "--pattern GATTACA"),
        Case(request: .deduplicate(preset: .nearDuplicate1, substitutions: 1, optical: false, opticalDistance: 40),
             title: "Deduplicate (nearDuplicate1, subs: 1)", commandWord: "--subs 1"),
        Case(request: .fastpTrim(threshold: 30, windowSize: 5, mode: .cutBoth, adapterMode: .specified,
                                 adapterSequence: "AGATCGGAAGAGC"),
             title: "fastp adapter + quality trim Q30 w5 (cutBoth, specified)", commandWord: "--adapter AGATCGGAAGAGC"),
        Case(request: .qualityTrim(threshold: 30, windowSize: 5, mode: .cutFront),
             title: "Quality trim Q30 w5 (cutFront)", commandWord: "--threshold 30"),
        Case(request: .adapterTrim(mode: .specified, sequence: "CTGTCTCTTATA", sequenceR2: nil, fastaFilename: nil),
             title: "Adapter removal (CTGTCTCTTATA)", commandWord: "--adapter CTGTCTCTTATA"),
        Case(request: .fixedTrim(from5Prime: 3, from3Prime: 2), title: "Fixed trim (5': 3 bp, 3': 2 bp)",
             commandWord: "--front 3 --tail 2"),
        Case(request: .lowComplexityFilter(entropy: 0.75, window: 40, kmer: 4),
             title: "Low-complexity filter (entropy 0.75, window 40, k=4)", commandWord: "--window 40 --kmer 4"),
        Case(request: .primerRemoval(configuration: FASTQPrimerTrimConfiguration(
                source: .reference, mode: .linked, referenceFasta: "primers.fasta", minimumOverlap: 10)),
             title: "Primer trim (linked, ref: primers.fasta, ov=10) via cutadapt", commandWord: "--minimum-overlap 10"),
        Case(request: .sequencePresenceFilter(sequence: "ACGTAC", fastaPath: nil, searchEnd: .threePrime, minOverlap: 5,
                                              errorRate: 0.1, keepMatched: false, searchReverseComplement: true),
             title: "Discard reads matching 3' sequence (ACGTAC +RC)", commandWord: "--sequence ACGTAC"),
    ]

    func testTheCasesCoverEveryNestingRequest() {
        XCTAssertTrue(Self.cases.allSatisfy(\.request.nestsUnderItsInput))
        XCTAssertEqual(Set(Self.cases.map(\.request.operationKindString)).count, 13, "one case per nesting kind")
    }

    /// Each nesting kind, published under the sample by the real importer, records the values that ran.
    func testEachNestedResultIsTitledWithTheValuesThatRan() async throws {
        let fixtures = try ReadSetFixtures(in: root.appendingPathComponent("fixtures", isDirectory: true))
        let sample = fixtures.singleRoot
        let importer = Self.importer(publishingInto: fixtures.projectURL)
        for item in Self.cases {
            let kind = item.request.operationKindString
            let result = try await Self.publish(item.request, of: sample, with: importer, work: root.appendingPathComponent("work-\(kind)"))
            XCTAssertEqual(result.deletingLastPathComponent().standardizedFileURL.path,
                           FASTQBundle.derivativesDirectoryURL(in: sample).standardizedFileURL.path, "\(kind) nests")
            let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result), kind)
            XCTAssertEqual(manifest.operation.kind.rawValue, kind)
            XCTAssertEqual(manifest.operation.displaySummary, item.title, "\(kind): the title states what was chosen")
            XCTAssertEqual(manifest.lineage.last?.displaySummary, item.title, "\(kind): the lineage records the same step")
            let command = try XCTUnwrap(manifest.operation.toolCommand, "\(kind) records the command that ran")
            XCTAssertTrue(command.contains(item.commandWord), "\(kind): the command that ran carries the same value: \(command)")
        }
        let rows = FASTQBundle.scanDerivatives(in: sample).map(\.manifest.operation.displaySummary)
        XCTAssertEqual(Set(rows), Set(Self.cases.map(\.title)), "the sidebar's rows under the sample read the titles")
    }

    /// Two Subsamples of one sample are two rows, and two Trash lines, that a person can tell apart.
    func testTwoSubsamplesOfOneSampleReadDifferently() async throws {
        let fixtures = try ReadSetFixtures(in: root.appendingPathComponent("fixtures", isDirectory: true))
        let sample = fixtures.singleRoot
        let importer = Self.importer(publishingInto: fixtures.projectURL)
        let first = try await Self.publish(.subsampleCount(10), of: sample, with: importer, work: root.appendingPathComponent("work-10"))
        let second = try await Self.publish(.subsampleCount(20), of: sample, with: importer, work: root.appendingPathComponent("work-20"))
        XCTAssertEqual(first.lastPathComponent, "subsampleCount.lungfishfastq")
        XCTAssertEqual(second.lastPathComponent, "subsampleCount-2.lungfishfastq")
        let titles = FASTQBundle.scanDerivatives(in: sample).map(\.manifest.operation.displaySummary).sorted()
        XCTAssertEqual(titles, ["Subsample 10 reads", "Subsample 20 reads"])
    }

    // MARK: - Harness

    static func importer(publishingInto projectURL: URL) -> BundleFASTQOperationImporter {
        BundleFASTQOperationImporter(
            destinationDirectory: projectURL.appendingPathComponent("Analyses", isDirectory: true),
            referenceBundleWrapper: TitleTestReferenceWrapper(),
            fastqBundleWriter: AppFASTQOutputBundleWriter(
                ingestor: DialogRowCopyingIngestor(),
                statisticsCalculator: AppFASTQOutputBundleWriter.swiftReaderStatisticsCalculator
            )
        )
    }

    /// Publishes the staged output of a per-input run of `request` on `sample`, as the launch does for one sample.
    static func publish(
        _ request: FASTQDerivativeRequest,
        of sample: URL,
        with importer: BundleFASTQOperationImporter,
        work: URL
    ) async throws -> URL {
        let launch = FASTQOperationLaunchRequest.derivative(request: request, inputURLs: [sample], outputMode: .perInput)
        let staged = try FASTQChildPlacementTests.stageOutput(of: request, source: sample, in: work)
        let published = try await importer.importOutputs(
            at: [staged.output], forResolvedRequest: launch, originalRequest: launch, outputDirectory: staged.folder, progress: nil
        )
        XCTAssertEqual(published.count, 1)
        return try XCTUnwrap(published.first)
    }
}

/// A FASTQ output never reaches the reference wrapper. The importer needs one.
private struct TitleTestReferenceWrapper: ReferenceBundleWrapping {
    func importReferenceBundle(sourceURL: URL, outputDirectory: URL, preferredBundleName: String?) async throws -> URL {
        XCTFail("a FASTQ output reached the reference wrapper")
        return outputDirectory
    }
}
