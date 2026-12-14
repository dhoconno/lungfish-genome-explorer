// AmpliconDownsampleAppRouteTests.swift - The Downsample per Amplicon tool, its argv, plan and adoption
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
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
        request.unassigned = .drop
        request.primerBEDPath = "/s/primers.bed"
        request.referencePath = "/r/ref.fasta"
        XCTAssertEqual(request.cliArguments(inputPath: "/in.lungfishfastq", outputTarget: "<derived>"), [
            "amplicon-downsample", "/in.lungfishfastq", "--output", "<derived>/amplicon-cap-n500.lungfishfastq",
            "--cap", "500", "--seed", "7", "--threads", "1", "--platform", "ont", "--min-mean-quality", "12",
            "--unassigned", "drop", "--primer-bed", "/s/primers.bed", "--reference", "/r/ref.fasta",
        ])
        // A scheme goes by --primer-scheme, with --reference only when one was chosen.
        var scheme = FASTQAmpliconDownsampleRequest(threads: 1)
        scheme.primerScheme = "ARTIC-SARS-CoV-2-V5.3.2"
        XCTAssertEqual(Array(scheme.cliArguments(inputPath: "/in.lungfishfastq", outputTarget: "<derived>").suffix(2)),
                       ["--primer-scheme", "ARTIC-SARS-CoV-2-V5.3.2"])
        scheme.referencePath = "/r/ref.fasta"
        XCTAssertEqual(Array(scheme.cliArguments(inputPath: "/in.lungfishfastq", outputTarget: "<derived>").suffix(4)),
                       ["--primer-scheme", "ARTIC-SARS-CoV-2-V5.3.2", "--reference", "/r/ref.fasta"])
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
        XCTAssertEqual(invocation.arguments.filter { $0 == "--format" }.count, 1, "the events switch appears once")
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

    /// The importer's arm adopts the child as the adopter does (review F2), and not only the adopter alone.
    func testTheImporterAdoptsTheChildAndTouchesNothing() async throws {
        let parent = try makeParentBundle(named: "S1")
        let child = try makeChild(in: parent)
        let manifestURL = child.appendingPathComponent(FASTQBundle.derivedManifestFilename)
        let before = try Data(contentsOf: manifestURL)
        let listing = try FileManager.default.contentsOfDirectory(atPath: child.path).sorted()
        let request = FASTQOperationLaunchRequest.derivative(
            request: .ampliconDownsample(FASTQAmpliconDownsampleRequest(threads: 1)), inputURLs: [parent], outputMode: .perInput
        )

        let adopted = try await BundleFASTQOperationImporter(destinationDirectory: root).importOutputs(
            at: [child], forResolvedRequest: request, originalRequest: request, outputDirectory: root, progress: nil
        )

        XCTAssertEqual(adopted, [child.standardizedFileURL])
        XCTAssertEqual(try Data(contentsOf: manifestURL), before, "the manifest stays byte for byte")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: child.path).sorted(), listing,
                       "the importer writes nothing into the child")
    }

    // MARK: - Numbers a field cannot hold (review B1)

    /// `Int(_:)` traps on infinity and on any value from 2^63 up, so the field text never goes through it for those.
    @MainActor func testANumberThatCannotBeAnIntNeverTrapsTheFieldText() {
        XCTAssertEqual(FASTQAmpliconDownsampleRequest.number(12), "12")
        XCTAssertEqual(FASTQAmpliconDownsampleRequest.number(0.9), "0.9")
        XCTAssertEqual(FASTQAmpliconDownsampleRequest.number(.infinity), "inf")
        XCTAssertEqual(FASTQAmpliconDownsampleRequest.number(1e30), "1e+30")
        var value: Double?
        let text = AmpliconDownsampleBindings.double(Binding(get: { value }, set: { value = $0 }))
        text.wrappedValue = "1e30"
        XCTAssertEqual(text.wrappedValue, "1e+30")
        text.wrappedValue = "inf"
        XCTAssertEqual(text.wrappedValue, "inf")
    }

    /// Minimum Mean Quality refuses a value that is not finite or is too large, with the field's own words, and Run
    /// stays off.
    @MainActor func testNonFiniteOrHugeNumbersAreRefusedWithTheFieldsWords() throws {
        let parent = try makeParentBundle(named: "S1")
        let state = FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
        )
        state.chooseAmpliconDownsampleBEDFile(URL(fileURLWithPath: "/s/primers.bed"))
        state.ampliconDownsampleSettings.referencePath = "/r/ref.fasta"
        XCTAssertNil(state.ampliconDownsampleValidationMessage)
        for bad in [Double.infinity, -Double.infinity, Double.nan, 1e30] {
            state.ampliconDownsampleSettings.minimumMeanQuality = bad
            XCTAssertEqual(state.ampliconDownsampleValidationMessage, "Enter a minimum mean quality from 0 to 93.", "\(bad)")
            XCTAssertNil(state.ampliconDownsampleLaunchRequest, "Run stays off")
            state.ampliconDownsampleSettings.minimumMeanQuality = nil
        }
        state.ampliconDownsampleSettings.minimumMeanQuality = 30
        XCTAssertNil(state.ampliconDownsampleValidationMessage)
        state.ampliconDownsampleSettings.dropLowQualityFirst = false
        state.ampliconDownsampleSettings.minimumMeanQuality = .infinity
        XCTAssertNil(state.ampliconDownsampleValidationMessage, "with the floor off the quality field is not used")
    }

    // MARK: - Scheme preselection (R-BIO-1 acceptance, section 4)

    func testAProjectThatHoldsABuiltInSchemePreselectsIt() throws {
        let artic = try PrimerSchemeBundle.load(from: Self.builtInScheme("ARTIC-SARS-CoV-2-V5.3.2"))
        let midnight = try PrimerSchemeBundle.load(from: Self.builtInScheme("Midnight-1200-V1"))
        XCTAssertEqual(AmpliconDownsampleSchemeSuggestion.scheme(projectSchemes: [artic], builtIn: [midnight, artic])?
            .manifest.name, artic.manifest.name)
        XCTAssertNil(AmpliconDownsampleSchemeSuggestion.scheme(projectSchemes: [], builtIn: [midnight, artic]),
                     "a project with no built-in-named scheme gets no preselection")
        XCTAssertNil(AmpliconDownsampleSchemeSuggestion.scheme(projectSchemes: [artic], builtIn: [midnight]))
    }

    // MARK: - Choose Scheme (review SF3)

    @MainActor func testAChosenSchemeFolderIsListedAndSelected() throws {
        let parent = try makeParentBundle(named: "S1")
        let state = FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
        )
        let folder = root.appendingPathComponent("Lab Scheme.lungfishprimers", isDirectory: true)
        try FileManager.default.copyItem(at: Self.builtInScheme("ARTIC-SARS-CoV-2-V5.3.2"), to: folder)
        // A lab copy without the built-in's reference.fasta, so it asks for one (F10 gives every built-in its own).
        try FileManager.default.removeItem(at: folder.appendingPathComponent("reference.fasta"))
        let name = try PrimerSchemeBundle.load(from: folder).manifest.name

        state.chooseAmpliconDownsampleSchemeFolder(folder)

        XCTAssertEqual(state.ampliconDownsampleSettings.primerSchemeName, name)
        XCTAssertTrue(state.ampliconDownsampleSchemes.project.contains { $0.manifest.name == name }, "listed with the project's")
        let selected = try XCTUnwrap(state.ampliconDownsampleSelectedScheme)
        XCTAssertTrue(selected.bedURL.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path),
                      "the chosen folder's BED runs, not the built-in one")
        XCTAssertEqual(state.ampliconDownsampleValidationMessage, "Select a reference sequence for this primer scheme.")
        XCTAssertEqual(state.ampliconDownsamplePrimerInput.scheme, folder.path, "a scheme the app does not ship goes by its folder")
    }

    /// A lab copy of a built-in scheme has the built-in's name. After Choose Scheme the pane must not say the project
    /// uses it, because the project holds no such scheme (review L3-fix, SF2).
    @MainActor func testAChosenSchemeFolderIsNotCalledTheProjectsScheme() throws {
        let parent = try makeParentBundle(named: "S1")
        let state = FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
        )
        let folder = root.appendingPathComponent("Lab Scheme.lungfishprimers", isDirectory: true)
        try FileManager.default.copyItem(at: Self.builtInScheme("ARTIC-SARS-CoV-2-V5.3.2"), to: folder)

        state.chooseAmpliconDownsampleSchemeFolder(folder)

        XCTAssertNotNil(state.ampliconDownsampleSelectedScheme, "the chosen scheme is selected")
        XCTAssertNil(state.ampliconDownsampleProjectScheme, "a scheme the person chose is not the project's")
    }

    @MainActor func testAFolderThatIsNoSchemeSaysSo() throws {
        let parent = try makeParentBundle(named: "S1")
        let state = FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
        )
        let folder = root.appendingPathComponent("Not a scheme", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        state.chooseAmpliconDownsampleSchemeFolder(folder)

        XCTAssertNil(state.ampliconDownsampleSettings.primerSchemeName)
        XCTAssertEqual(state.ampliconDownsampleValidationMessage,
                       "That folder is not a primer scheme. Choose a .lungfishprimers folder.")
        XCTAssertNil(state.ampliconDownsampleLaunchRequest)
        state.selectAmpliconDownsampleScheme(nil)
        XCTAssertEqual(state.ampliconDownsampleValidationMessage, "Choose a primer scheme.", "a pick in the picker clears the line")
    }

    // MARK: - The primer scheme is required (F9)

    /// The primer BED route is the only route, so Run stays off on every platform until a primer scheme is chosen. Every
    /// built-in scheme holds its reference sequence (F10), so picking one fills the reference and the request names the
    /// scheme with no --reference.
    @MainActor func testEveryPlatformNeedsAPrimerSchemeAndABuiltInBringsItsReference() throws {
        let parent = try makeParentBundle(named: "S1")
        for platform in AmpliconPlatformChoice.allCases {
            let state = FASTQOperationDialogState(
                initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
            )
            state.ampliconDownsampleSettings.platform = platform
            XCTAssertEqual(state.ampliconDownsampleValidationMessage, "Choose a primer scheme.", platform.rawValue)
            XCTAssertNil(state.ampliconDownsampleLaunchRequest, "\(platform.rawValue): Run stays off")
            let scheme = try XCTUnwrap(state.ampliconDownsampleSchemes.builtIn.first)
            state.selectAmpliconDownsampleScheme(scheme.manifest.name)
            XCTAssertNil(state.ampliconDownsampleValidationMessage, "\(platform.rawValue): the scheme brings its reference")
            XCTAssertFalse(state.ampliconDownsamplePrimerInput.needsReference, platform.rawValue)
            let request = try XCTUnwrap(state.ampliconDownsampleRequest, platform.rawValue)
            XCTAssertEqual(request.primerScheme, scheme.manifest.name, "\(platform.rawValue): a built-in scheme goes by its name")
            XCTAssertNil(request.primerBEDPath, platform.rawValue)
            XCTAssertNil(request.referencePath, platform.rawValue)
        }
    }

    /// Choose BED File takes the place of the picked scheme and needs a reference, and a pick in the picker takes the
    /// BED file's place again.
    @MainActor func testChooseBEDFileTakesThePlaceOfTheSchemeAndNeedsAReference() throws {
        let parent = try makeParentBundle(named: "S1")
        let state = FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
        )
        let scheme = try XCTUnwrap(state.ampliconDownsampleSchemes.builtIn.first)
        state.selectAmpliconDownsampleScheme(scheme.manifest.name)
        state.chooseAmpliconDownsampleBEDFile(URL(fileURLWithPath: "/s/lab.bed"))
        XCTAssertNil(state.ampliconDownsampleSettings.primerSchemeName)
        XCTAssertEqual(state.ampliconDownsampleValidationMessage, "Select a reference sequence for this primer scheme.")
        state.ampliconDownsampleSettings.referencePath = "/r/ref.fasta"
        let arguments = try XCTUnwrap(state.ampliconDownsampleRequest).cliArguments(inputPath: parent.path, outputTarget: "<d>")
        XCTAssertEqual(Array(arguments.suffix(4)), ["--primer-bed", "/s/lab.bed", "--reference", "/r/ref.fasta"])
        state.selectAmpliconDownsampleScheme(scheme.manifest.name)
        XCTAssertNil(state.ampliconDownsampleSettings.bedFilePath, "the picked scheme takes the BED file's place")
    }

    /// A scheme bundle that holds `reference.fasta` needs no reference chosen, and the command reads the bundle's own
    /// (coordinator scope for F10, which adds the FASTA to the bundles).
    @MainActor func testASchemeBundleThatHoldsItsReferenceNeedsNoneChosen() throws {
        let parent = try makeParentBundle(named: "S1")
        let state = FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
        )
        let folder = root.appendingPathComponent("With Reference.lungfishprimers", isDirectory: true)
        try FileManager.default.copyItem(at: Self.builtInScheme("ARTIC-SARS-CoV-2-V5.3.2"), to: folder)
        try Data(">MN908947.3\nACGT\n".utf8).write(to: folder.appendingPathComponent("reference.fasta"))
        state.chooseAmpliconDownsampleSchemeFolder(folder)
        XCTAssertNil(state.ampliconDownsampleValidationMessage, "the bundle's own reference is used")
        let request = try XCTUnwrap(state.ampliconDownsampleRequest)
        XCTAssertEqual(request.primerScheme, folder.path)
        XCTAssertNil(request.referencePath)
        XCTAssertFalse(request.cliArguments(inputPath: parent.path, outputTarget: "<d>").contains("--reference"))
    }

    /// A reference chosen earlier for a BED file is not sent with a scheme that holds its own, which the command would
    /// otherwise prefer over the bundle's.
    @MainActor func testAReferenceChosenEarlierIsNotSentWithASchemeThatHoldsItsOwn() throws {
        let parent = try makeParentBundle(named: "S1")
        let state = FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [parent], availableToolIDs: [.ampliconDownsample]
        )
        let folder = root.appendingPathComponent("With Reference.lungfishprimers", isDirectory: true)
        try FileManager.default.copyItem(at: Self.builtInScheme("ARTIC-SARS-CoV-2-V5.3.2"), to: folder)
        try Data(">MN908947.3\nACGT\n".utf8).write(to: folder.appendingPathComponent("reference.fasta"))
        state.chooseAmpliconDownsampleBEDFile(URL(fileURLWithPath: "/s/lab.bed"))
        state.ampliconDownsampleSettings.referencePath = "/r/stale.fasta"
        state.chooseAmpliconDownsampleSchemeFolder(folder)
        let request = try XCTUnwrap(state.ampliconDownsampleRequest)
        XCTAssertEqual(request.primerScheme, folder.path)
        XCTAssertNil(request.referencePath, "the earlier reference is dropped")
        XCTAssertFalse(request.cliArguments(inputPath: parent.path, outputTarget: "<d>").contains("--reference"))
    }

    // MARK: - Fixtures

    private static func builtInScheme(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LungfishWorkflow/Resources/PrimerSchemes/\(name).lungfishprimers", isDirectory: true)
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
