// FASTQChildPlacementTests.swift - Where the result of each reads operation goes, and how it holds its reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// The placement and storage table over every ``FASTQDerivativeOperationKind`` (lane L10, exit check X5).
///
/// A row says where a new result of the kind is published and whether it holds its reads (full) or points at another
/// bundle's reads (virtual). The rows of every kind that the dialog imports through ``BundleFASTQOperationImporter`` are
/// measured: the real importer and bundle writer publish a stand-in output of a sample in a project, with the project's
/// `Analyses/` folder as the destination the launch passes, and the test reads where the bundle landed and what its
/// manifest records. The amplicon child's place comes from ``AmpliconDownsampleRoute/childBundleURL(for:fileManager:)``.
/// Demultiplex is L8's pipeline and `interleaveReformat` has no writer in the app, so those two rows are stated.
final class FASTQChildPlacementTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        let made = try TestTempDirectory.make(prefix: "fastq-child-placement")
        let physical = try XCTUnwrap(realpath(made.path, nil))
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    static let analysesSibling = "a sibling in Analyses/"
    static let parentDerivatives = "the parent's derivatives/"
    static let parentDemux = "the parent's demux/"
    static let noAppWriter = "no writer in the app"

    struct Row: Equatable, CustomStringConvertible {
        let placement: String
        let storage: String
        var description: String { "\(placement), \(storage)" }
    }

    /// The table. Search & Subsetting, trim and filter results of one sample nest in its `derivatives/` folder (Q1), and
    /// every other kind keeps its place.
    static let expected: [FASTQDerivativeOperationKind: Row] = [
        .subsampleProportion: Row(placement: parentDerivatives, storage: "full"),
        .subsampleCount: Row(placement: parentDerivatives, storage: "full"),
        .lengthFilter: Row(placement: parentDerivatives, storage: "full"),
        .searchText: Row(placement: parentDerivatives, storage: "full"),
        .searchMotif: Row(placement: parentDerivatives, storage: "full"),
        .deduplicate: Row(placement: parentDerivatives, storage: "full"),
        .fastpTrim: Row(placement: parentDerivatives, storage: "full"),
        .qualityTrim: Row(placement: parentDerivatives, storage: "full"),
        .adapterTrim: Row(placement: parentDerivatives, storage: "full"),
        .fixedTrim: Row(placement: parentDerivatives, storage: "full"),
        .contaminantFilter: Row(placement: analysesSibling, storage: "full"),
        .lowComplexityFilter: Row(placement: parentDerivatives, storage: "full"),
        .pairedEndMerge: Row(placement: analysesSibling, storage: "full"),
        .pairedEndRepair: Row(placement: analysesSibling, storage: "full"),
        .primerRemoval: Row(placement: parentDerivatives, storage: "full"),
        .errorCorrection: Row(placement: analysesSibling, storage: "full"),
        .interleaveReformat: Row(placement: noAppWriter, storage: "none"),
        .reverseComplement: Row(placement: analysesSibling, storage: "full"),
        .translate: Row(placement: analysesSibling, storage: "reference bundle"),
        .demultiplex: Row(placement: parentDemux, storage: "virtual"),
        .sequencePresenceFilter: Row(placement: parentDerivatives, storage: "full"),
        .orient: Row(placement: analysesSibling, storage: "full"),
        .humanReadScrub: Row(placement: analysesSibling, storage: "full"),
        .ribosomalRNAFilter: Row(placement: analysesSibling, storage: "full"),
        .ampliconDownsample: Row(placement: parentDerivatives, storage: "full"),
    ]

    /// One dialog request of each kind that the importer publishes as a bundle.
    static let importedRequests: [FASTQDerivativeRequest] = [
        .subsampleProportion(0.5),
        .subsampleCount(2),
        .lengthFilter(min: 5, max: 40),
        .searchText(query: "s1", field: .description, regex: false),
        .searchMotif(pattern: "ACGT", regex: false),
        .deduplicate(preset: .exactPCR, substitutions: 0, optical: false, opticalDistance: 40),
        .fastpTrim(threshold: 20, windowSize: 4, mode: .cutRight, adapterMode: .autoDetect, adapterSequence: nil),
        .qualityTrim(threshold: 20, windowSize: 4, mode: .cutRight),
        .adapterTrim(mode: .specified, sequence: "ACGTACGT", sequenceR2: nil, fastaFilename: nil),
        .fixedTrim(from5Prime: 1, from3Prime: 1),
        .contaminantFilter(mode: .phix, referenceFasta: nil, kmerSize: 31, hammingDistance: 1),
        .lowComplexityFilter(entropy: 0.6, window: 50, kmer: 5),
        .pairedEndMerge(strictness: .normal, minOverlap: 12),
        .pairedEndRepair,
        .primerRemoval(configuration: FASTQPrimerTrimConfiguration(source: .literal, forwardSequence: "ACGTACGT")),
        .errorCorrection(kmerSize: 31),
        .reverseComplement,
        .translate(frameOffset: 0),
        .sequencePresenceFilter(
            sequence: "ACGT", fastaPath: nil, searchEnd: .fivePrime, minOverlap: 4,
            errorRate: 0.1, keepMatched: true, searchReverseComplement: false
        ),
        .orient(referenceURL: URL(fileURLWithPath: "/tmp/reference.fasta"), wordLength: 12, dbMask: "dust",
                saveUnoriented: false, extraArguments: []),
        .humanReadScrub(databaseID: "deacon-panhuman", removeReads: true),
        .ribosomalRNAFilter(retention: .nonRRNA, ensure: .none),
    ]

    func testTheTableHasOneRowForEveryKind() {
        XCTAssertEqual(Set(Self.expected.keys), Set(FASTQDerivativeOperationKind.allCases))
        let measured = Set(Self.importedRequests.compactMap { FASTQDerivativeOperationKind(rawValue: $0.operationKindString) })
        XCTAssertEqual(measured.count, Self.importedRequests.count, "each measured request names its own kind")
        XCTAssertEqual(
            Set(FASTQDerivativeOperationKind.allCases).subtracting(measured),
            [.demultiplex, .ampliconDownsample, .interleaveReformat],
            "every kind but the stated three is measured through the importer"
        )
    }

    /// Each imported kind, published by the real importer for a sample of a project whose launch names `Analyses/`.
    func testEachImportedKindLandsAndStoresAsTheTableSays() async throws {
        let fixtures = try ReadSetFixtures(in: root.appendingPathComponent("fixtures", isDirectory: true))
        let source = fixtures.singleRoot
        let analyses = fixtures.projectURL.appendingPathComponent("Analyses", isDirectory: true)
        try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
        let importer = BundleFASTQOperationImporter(
            destinationDirectory: analyses,
            referenceBundleWrapper: PlacementReferenceWrapper(),
            fastqBundleWriter: AppFASTQOutputBundleWriter(
                ingestor: DialogRowCopyingIngestor(),
                statisticsCalculator: AppFASTQOutputBundleWriter.swiftReaderStatisticsCalculator
            )
        )
        for request in Self.importedRequests {
            let kind = try XCTUnwrap(FASTQDerivativeOperationKind(rawValue: request.operationKindString))
            let launch = FASTQOperationLaunchRequest.derivative(request: request, inputURLs: [source], outputMode: .perInput)
            let staged = try Self.stageOutput(of: request, source: source, in: root.appendingPathComponent("work-\(kind.rawValue)"))
            let published = try await importer.importOutputs(
                at: [staged.output],
                forResolvedRequest: launch,
                originalRequest: launch,
                outputDirectory: staged.folder,
                progress: nil
            )
            XCTAssertEqual(published.count, 1, "\(kind.rawValue) publishes one result")
            guard let result = published.first else { continue }
            let row = Row(
                placement: Self.placement(of: result, source: source, analyses: analyses),
                storage: Self.storage(of: result)
            )
            XCTAssertEqual(row, Self.expected[kind], "\(kind.rawValue) landed at \(result.path)")
            guard row.placement == Self.parentDerivatives else { continue }
            // A nested child's provenance (L10 BIO SF1): its own root, a checksum of its reads, a parent pointer that
            // reaches the sample, and the step that made it.
            let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: result))
            guard case .full(let file) = manifest.payload else { XCTFail("\(kind.rawValue) is not full"); continue }
            XCTAssertEqual(manifest.rootBundleRelativePath, ".", "\(kind.rawValue): a full child is its own root")
            XCTAssertEqual(manifest.rootFASTQFilename, file)
            XCTAssertEqual(manifest.payloadChecksums?.checksums[file],
                           try PayloadChecksum.sha256Hex(fileAt: result.appendingPathComponent(file)), kind.rawValue)
            XCTAssertEqual(
                FASTQBundle.resolveBundle(relativePath: manifest.parentBundleRelativePath, from: result).standardizedFileURL.path,
                source.standardizedFileURL.path, "\(kind.rawValue): the parent pointer reaches the sample"
            )
            XCTAssertEqual(manifest.operation.kind, kind)
            XCTAssertEqual(manifest.lineage.last?.kind, kind)
            XCTAssertEqual(manifest.cachedStatistics.readCount, 1, "\(kind.rawValue): the staged output holds one record")
        }
    }

    func testTheAmpliconChildRouteNamesThePlaceInItsRow() throws {
        let fixtures = try ReadSetFixtures(in: root.appendingPathComponent("fixtures", isDirectory: true))
        let launch = FASTQOperationLaunchRequest.derivative(
            request: .ampliconDownsample(FASTQAmpliconDownsampleRequest(threads: 1)),
            inputURLs: [fixtures.singleRoot],
            outputMode: .perInput
        )
        let child = try XCTUnwrap(AmpliconDownsampleRoute.childBundleURL(for: launch))
        let analyses = fixtures.projectURL.appendingPathComponent("Analyses", isDirectory: true)
        XCTAssertEqual(
            Self.placement(of: child, source: fixtures.singleRoot, analyses: analyses),
            Self.expected[.ampliconDownsample]?.placement
        )
    }

    // MARK: - Reading a result

    static func placement(of result: URL, source: URL, analyses: URL) -> String {
        let folder = result.deletingLastPathComponent().standardizedFileURL
        if folder == FASTQBundle.derivativesDirectoryURL(in: source).standardizedFileURL { return parentDerivatives }
        if folder.deletingLastPathComponent() == source.standardizedFileURL, folder.lastPathComponent.hasPrefix("demux") {
            return parentDemux
        }
        if folder == source.standardizedFileURL { return "inside the source" }
        if folder == analyses.standardizedFileURL { return analysesSibling }
        return "elsewhere: \(result.path)"
    }

    static func storage(of result: URL) -> String {
        if result.pathExtension == PlacementReferenceWrapper.bundleExtension { return "reference bundle" }
        switch FASTQBundle.loadDerivedManifest(in: result)?.payload {
        case .full, .fullFASTA, .fullPaired, .fullMixed: return "full"
        case .subset, .trim, .orientMap, .demuxedVirtual: return "virtual"
        case .demuxGroup: return "group"
        case nil: return "no manifest"
        }
    }

    /// The output a CLI run of `request` leaves in its staging folder, with the record beside it.
    static func stageOutput(of request: FASTQDerivativeRequest, source: URL, in folder: URL) throws -> (folder: URL, output: URL) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name: String = switch request {
        case .translate: "translate.fasta"
        case .ribosomalRNAFilter: "reads.norrna.fastq"
        default: "\(request.operationKindString).fastq"
        }
        let output = folder.appendingPathComponent(name)
        if case .translate = request {
            try Data(">s1\nMKV\n".utf8).write(to: output)
            return (folder, output)
        }
        try FASTQOperationTestHelper.writeFASTQ(records: [(id: "s1", sequence: "ACGTACGTAC")], to: output)
        let input = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: source))
        try DialogRowStagedProvenance.write(
            argv: ["fixture-tool", input.path, "-o", output.path], inputURL: input, outputURL: output, in: folder
        )
        return (folder, output)
    }
}

/// Stands in for the reference bundle wrapper, which a FASTA output (Translate) goes through: it makes the bundle folder
/// in the destination the importer names, as the real wrapper does.
private struct PlacementReferenceWrapper: ReferenceBundleWrapping {
    static let bundleExtension = "lungfishref"

    func importReferenceBundle(sourceURL: URL, outputDirectory: URL, preferredBundleName: String?) async throws -> URL {
        let name = preferredBundleName ?? sourceURL.deletingPathExtension().lastPathComponent
        let bundle = outputDirectory.appendingPathComponent("\(name).\(Self.bundleExtension)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        return bundle
    }
}
