// AmpliconDownsampleAppRouteTests.swift - The Downsample per Amplicon tool, its argv, plan and adoption
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishKit
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

final class AmpliconDownsampleAppRouteTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        let made = try TestTempDirectory.make(prefix: "amplicon-downsample-app")
        let physical = try XCTUnwrap(realpath(made.path, nil))
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    // MARK: - Tool, catalog and policy

    @MainActor func testTheToolSitsInSearchAndSubsettingWithThePlansWords() {
        let tool = FASTQOperationToolID.ampliconDownsample
        XCTAssertEqual(tool.categoryID, .searchSubsetting)
        XCTAssertTrue(FASTQOperationDialogState.toolIDs(for: .searchSubsetting).contains(tool))
        XCTAssertEqual(tool.title, "Downsample per Amplicon")
        XCTAssertEqual(tool.subtitle, "Keep up to a set number of reads in each amplicon.")
        XCTAssertTrue(tool.requiresProvenance)
        XCTAssertFalse(tool.supportsConfigurableOutput, "the output is fixed")
        XCTAssertFalse(tool.supportsFASTA)
        XCTAssertTrue(tool.hasAdvancedSettingsControls)
        XCTAssertEqual(tool.defaultOutputMode, .perInput, "runs once per bundle")
    }

    @MainActor func testTheHelpItemsPassTheCatalogRules() {
        let faults = LungfishHelpContent.catalogFaults(in: LungfishHelpContent.ampliconDownsampleItems)
        XCTAssertTrue(faults.isEmpty, "\(faults)")
        XCTAssertTrue(LungfishHelpContent.fastqAmpliconReadsPerAmplicon.summary.contains("A read pair counts as one."))
    }

    // MARK: - argv in the plan's spellings

    func testTheDefaultArgvNamesTheLeafTheChildAndTheDefaults() {
        let arguments = FASTQAmpliconDownsampleRequest().cliArguments(
            inputPath: "/p/S1.lungfishfastq", outputTarget: "/p/S1.lungfishfastq/derivatives/amplicon-cap-n1000.lungfishfastq"
        )
        XCTAssertEqual(arguments, [
            "amplicon-downsample", "/p/S1.lungfishfastq",
            "--output", "/p/S1.lungfishfastq/derivatives/amplicon-cap-n1000.lungfishfastq",
            "--cap", "1000", "--seed", "1", "--threads", "8",
        ])
    }

    func testEverySettingWritesItsFlag() {
        var request = FASTQAmpliconDownsampleRequest(cap: 500, seed: 7, threads: 1)
        request.platform = .ont
        request.minimumMeanQuality = 12
        request.identity = 0.85
        request.clusterCoverage = 0.5
        request.readsToCluster = 20_000
        request.rescueRounds = 3
        request.unassigned = .drop
        request.primerBEDPath = "/s/primers.bed"
        request.referencePath = "/r/ref.fasta"
        XCTAssertEqual(request.cliArguments(inputPath: "/in.lungfishfastq", outputTarget: "<derived>"), [
            "amplicon-downsample", "/in.lungfishfastq", "--output", "<derived>/amplicon-cap-n500.lungfishfastq",
            "--cap", "500", "--seed", "7", "--threads", "1", "--platform", "ont", "--min-mean-quality", "12",
            "--identity", "0.85", "--query-coverage", "0.5", "--discovery-sample", "20000", "--rescue-rounds", "3",
            "--unassigned", "drop", "--primer-bed", "/s/primers.bed", "--reference", "/r/ref.fasta",
        ])
        request.dropLowQualityFirst = false
        let floorOff = request.cliArguments(inputPath: "/in.lungfishfastq", outputTarget: "<derived>")
        XCTAssertTrue(floorOff.contains("--floor"))
        XCTAssertFalse(floorOff.contains("--min-mean-quality"), "no floor, no quality value")
    }

    func testTheBuilderRunsTheLeafAndTheRowBeginsWithIt() throws {
        let request = FASTQOperationLaunchRequest.derivative(
            request: .ampliconDownsample(FASTQAmpliconDownsampleRequest(threads: 1)),
            inputURLs: [URL(fileURLWithPath: "/p/S1.lungfishfastq")], outputMode: .perInput
        )
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: request, outputTargetPath: "<derived>", pairingMode: nil
        )
        XCTAssertEqual(invocation.subcommand, "fastq")
        XCTAssertEqual(invocation.arguments.first, "amplicon-downsample")
        XCTAssertFalse(invocation.arguments.contains("--interleaved"), "the command reads the bundle's layout")
        XCTAssertEqual(FASTQDerivativeRequest.ampliconDownsample(.init()).operationKindString, "ampliconDownsample")
        XCTAssertEqual(FASTQDerivativeRequest.ampliconDownsample(.init()).operationLabel, "Downsample per Amplicon")
        XCTAssertFalse(request.resolvesInputsBeforeCLI, "the command is handed the bundle")
    }

    // MARK: - Plan and adoption

    func testThePlanWritesTheChildIntoTheParentsDerivatives() throws {
        let parent = try makeParentBundle(named: "S1")
        let request = FASTQOperationLaunchRequest.derivative(
            request: .ampliconDownsample(FASTQAmpliconDownsampleRequest(threads: 1)), inputURLs: [parent], outputMode: .perInput
        )
        let planner = FASTQOperationPlanner()
        let base = planner.executionOutputDirectory(for: request, workingDirectory: root)
        let plan = try XCTUnwrap(planner.makeExecutionPlans(
            originalRequest: request, resolvedRequest: request, baseOutputDirectory: base
        ).first)
        let derivatives = FASTQBundle.derivativesDirectoryURL(in: parent)
        XCTAssertEqual(plan.outputTarget.standardizedFileURL.path,
                       derivatives.appendingPathComponent("amplicon-cap-n1000.lungfishfastq").path)
        XCTAssertTrue(planner.cliCreatesFreshOutputDirectory(for: plan), "the command makes the child")
        XCTAssertTrue(request.discoversPlannedOutputsOnly, "older children are not this run's outputs")

        try FileManager.default.createDirectory(at: plan.outputTarget, withIntermediateDirectories: true)
        let again = try XCTUnwrap(planner.makeExecutionPlans(
            originalRequest: request, resolvedRequest: request, baseOutputDirectory: base
        ).first)
        XCTAssertEqual(again.outputTarget.lastPathComponent, "amplicon-cap-n1000-2.lungfishfastq")
        XCTAssertEqual(planner.discoverOutputs(for: plan, in: derivatives), [plan.outputTarget.standardizedFileURL])
    }

    func testAdoptionKeepsTheManifestByteForByteAndWritesNoRecord() throws {
        let parent = try makeParentBundle(named: "S1")
        let child = try makeChild(in: parent)
        let manifestURL = child.appendingPathComponent(FASTQBundle.derivedManifestFilename)
        let before = try Data(contentsOf: manifestURL)
        let listing = try FileManager.default.contentsOfDirectory(atPath: child.path).sorted()

        let adopted = try AmpliconDownsampleChildAdopter().adopt([child])

        XCTAssertEqual(adopted, [child.standardizedFileURL])
        XCTAssertEqual(try Data(contentsOf: manifestURL), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: child.path).sorted(), listing,
                       "the app writes no record of its own")
        XCTAssertEqual(FASTQBundle.loadDerivedManifest(in: child)?.operation.kind, .ampliconDownsample)
    }

    func testTheParentResolvesAfterTheProjectMoves() throws {
        let project = root.appendingPathComponent("Before.lungfish", isDirectory: true)
        let parent = try makeParentBundle(named: "S1", in: project)
        _ = try makeChild(in: parent)
        let moved = root.appendingPathComponent("After.lungfish", isDirectory: true)
        try FileManager.default.moveItem(at: project, to: moved)

        let movedParent = moved.appendingPathComponent("S1.lungfishfastq", isDirectory: true)
        let movedChild = FASTQBundle.derivativesDirectoryURL(in: movedParent)
            .appendingPathComponent("amplicon-cap-n1000.lungfishfastq", isDirectory: true)
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: movedChild))
        let resolved = movedChild.appendingPathComponent(manifest.parentBundleRelativePath).standardizedFileURL
        XCTAssertEqual(resolved.path, movedParent.standardizedFileURL.path)
        XCTAssertEqual(try AmpliconDownsampleChildAdopter().adopt(movedChild), movedChild.standardizedFileURL)
    }

    func testAChildWithAFailureRecordAndNoManifestIsRefused() throws {
        let parent = try makeParentBundle(named: "S1")
        let child = FASTQBundle.derivativesDirectoryURL(in: parent)
            .appendingPathComponent("amplicon-cap-n1000.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: child.appendingPathComponent(ProvenanceWriter.provenanceFilename))

        XCTAssertThrowsError(try AmpliconDownsampleChildAdopter().adopt(child)) { error in
            XCTAssertEqual(error as? AmpliconDownsampleAdoptionError, .failedRun(child.standardizedFileURL))
        }
    }

    // MARK: - Scheme preselection (R-BIO-1 acceptance, section 4)

    func testAProjectThatHoldsABuiltInSchemePreselectsIt() throws {
        let artic = try PrimerSchemeBundle.load(from: Self.builtInScheme("ARTIC-SARS-CoV-2-V5.3.2"))
        let midnight = try PrimerSchemeBundle.load(from: Self.builtInScheme("Midnight-1200-V1"))
        XCTAssertEqual(AmpliconDownsampleSchemeSuggestion.scheme(projectSchemes: [artic], builtIn: [midnight, artic])?
            .manifest.name, artic.manifest.name)
        XCTAssertNil(AmpliconDownsampleSchemeSuggestion.scheme(projectSchemes: [], builtIn: [midnight, artic]),
                     "with no scheme the reads are grouped de novo")
        XCTAssertNil(AmpliconDownsampleSchemeSuggestion.scheme(projectSchemes: [artic], builtIn: [midnight]))
    }

    // MARK: - Fixtures

    private static func builtInScheme(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LungfishApp/Resources/PrimerSchemes/\(name).lungfishprimers", isDirectory: true)
    }

    private func makeParentBundle(named name: String, in folder: URL? = nil) throws -> URL {
        let bundle = (folder ?? root).appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: bundle.appendingPathComponent("reads.fastq"))
        return bundle
    }

    /// A child as the command leaves it: reads, its manifest naming the parent by a relative path, and a record.
    private func makeChild(in parent: URL) throws -> URL {
        let child = FASTQBundle.derivativesDirectoryURL(in: parent)
            .appendingPathComponent("amplicon-cap-n1000.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: child.appendingPathComponent("reads.fastq"))
        try Data("{}".utf8).write(to: child.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        let operation = FASTQDerivativeOperation(kind: .ampliconDownsample)
        let statistics = FASTQDatasetStatistics(
            readCount: 1, baseCount: 4, meanReadLength: 4, minReadLength: 4, maxReadLength: 4,
            medianReadLength: 0, n50ReadLength: 0, meanQuality: 0, q20Percentage: 0, q30Percentage: 0, gcContent: 0,
            readLengthHistogram: [:], qualityScoreHistogram: [:], perPositionQuality: []
        )
        let manifest = FASTQDerivedBundleManifest(
            name: "amplicon-cap-n1000", parentBundleRelativePath: "../..", rootBundleRelativePath: "../..",
            rootFASTQFilename: "reads.fastq", payload: .full(fastqFilename: "reads.fastq"),
            lineage: [operation], operation: operation, cachedStatistics: statistics,
            pairingMode: .singleEnd, sequenceFormat: .fastq
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: child)
        return child
    }
}
