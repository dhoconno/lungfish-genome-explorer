// FASTQImportTiledProtocolTests.swift - The Import Protocol popup and the Tiled (overlapping) amplicons protocol
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import CryptoKit
import XCTest
import os
import LungfishIO
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishWorkflow

/// Lane L4 TILED-PROTOCOL. The Import FASTQ sheet's first row under the second separator is the Import Protocol popup.
/// Standard import shows the recipe rows and no amplicon rows. Tiled (overlapping) amplicons hides the recipe rows,
/// keeps every score and puts the downsample rows one row gap under the popup. A tiled import with downsampling on asks
/// once for the free space of the import and the follow-up, and the follow-up's child equals the child of the argv a
/// script gives `fastq amplicon-downsample`, member by member.
@MainActor
final class FASTQImportTiledProtocolTests: XCTestCase {
    static let tiledTitle = "Tiled (overlapping) amplicons"
    static let set1a = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/amplicon-downsampling", isDirectory: true)
    static var bed: URL { set1a.appendingPathComponent("set1a_ill2x150/primer.bed") }
    static var reference: URL { set1a.appendingPathComponent("reference_MN908947.3.fasta") }
    static var reads: [URL] { ["R1.fastq", "R2.fastq"].map { set1a.appendingPathComponent("set1a_ill2x150/\($0)") } }

    private var folder: URL!

    override func setUpWithError() throws {
        folder = try TestTempDirectory.make(prefix: "tiled-protocol")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(folder)
    }

    /// A sheet in a window that is never shown, for one R1/R2 pair, with what Import hands on.
    private func sheet(_ onImport: FASTQImportCompletion? = nil) -> (FASTQImportConfigSheet, NSWindow) {
        let controller = FASTQImportConfigSheet(
            pairs: [FASTQFilePair(r1: Self.reads[0], r2: Self.reads[1])], detectedPlatform: .illumina, onImport: onImport
        )
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        controller.view.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    /// Picks `title` in the Import Protocol popup as a click does.
    private func choose(_ title: String, in sheet: FASTQImportConfigSheet) throws {
        let popup = sheet.protocolControls.popup
        XCTAssertNotNil(popup.item(withTitle: title), "the popup offers \(title)")
        popup.selectItem(withTitle: title)
        popup.sendAction(popup.action, to: popup.target)
        sheet.view.layoutSubtreeIfNeeded()
    }

    private func box(_ view: NSView, in sheet: FASTQImportConfigSheet) -> NSRect {
        sheet.view.convert(view.alignmentRect(forFrame: view.frame), from: view.superview)
    }

    private func button(_ title: String, in root: NSView) -> NSButton? {
        for subview in root.subviews {
            if let button = subview as? NSButton, button.title == title { return button }
            if let found = button(title, in: subview) { return found }
        }
        return nil
    }

    /// The configuration Import hands on under the tiled protocol, with the box ticked at `cap` and the set1a BED.
    private func tiledConfiguration(cap: Int) throws -> FASTQImportConfiguration {
        var captured: FASTQImportConfiguration?
        let (sheet, _) = sheet { captured = $0 }
        try choose(Self.tiledTitle, in: sheet)
        let rows = sheet.ampliconDownsampleControls
        rows.checkbox.performClick(nil)
        rows.readsField.stringValue = "\(cap)"
        rows.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        rows.chooseBEDFile(Self.bed)
        rows.chooseReference(Self.reference)
        let importButton = try XCTUnwrap(button("Import", in: sheet.view))
        XCTAssertTrue(importButton.isEnabled, "the rows are complete")
        importButton.performClick(nil)
        return try XCTUnwrap(captured, "Import handed on a configuration")
    }

    // MARK: - 1. Standard import

    func testStandardImportIsTheDefaultAndShowsNoAmpliconRows() throws {
        let (sheet, _) = sheet()
        let popup = sheet.protocolControls.popup
        XCTAssertEqual(popup.itemTitles, ["Standard import", Self.tiledTitle])
        XCTAssertEqual(popup.titleOfSelectedItem, "Standard import")
        XCTAssertFalse(sheet.protocolControls.label.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(sheet.protocolControls.label.stringValue, "Import Protocol:")
        let rows = sheet.ampliconDownsampleControls
        for view in [rows.checkbox, rows.readsField, rows.schemePopup, rows.statusLabel, sheet.protocolControls.noteLabel] as [NSView] {
            XCTAssertTrue(view.isHiddenOrHasHiddenAncestor, "Standard import hides \(view)")
        }
        let recipe = try XCTUnwrap(button("Apply processing recipe after import", in: sheet.view))
        XCTAssertFalse(recipe.isHiddenOrHasHiddenAncestor, "Standard import shows the recipe checkbox")
    }

    /// The ONT run-folder sheet, whose recipes need a barcode sheet, offers only Standard import.
    func testABarcodeRecipeSheetOffersOnlyStandardImport() {
        let controller = FASTQImportConfigSheet(
            pairs: [FASTQFilePair(r1: URL(fileURLWithPath: "/in/fastq_pass"), r2: nil)], detectedPlatform: .oxfordNanopore,
            recipeOptions: [.ontPacBioBarcodeDemux]
        )
        _ = controller.view
        XCTAssertEqual(controller.protocolControls.popup.itemTitles, ["Standard import"])
        XCTAssertFalse(controller.protocolControls.popup.isEnabled)
        XCTAssertTrue(controller.ampliconDownsampleControls.isHidden)
    }

    // MARK: - 2. Tiled hides the recipe rows

    func testTiledHidesTheRecipeRowsAndPutsTheDownsampleBoxOneRowGapUnderThePopup() throws {
        let (sheet, window) = sheet()
        let recipe = try XCTUnwrap(button("Apply processing recipe after import", in: sheet.view))
        recipe.performClick(nil)
        let standardHeight = sheet.view.fittingSize.height
        let binning = try XCTUnwrap(sheet.view.subviews.compactMap { $0 as? NSPopUpButton }
            .first { $0.accessibilityLabel() == "Quality Binning" })
        let binningBefore = binning.titleOfSelectedItem

        try choose(Self.tiledTitle, in: sheet)
        XCTAssertEqual(recipe.state, .off, "the recipe's settings clear")
        XCTAssertTrue(recipe.isHiddenOrHasHiddenAncestor, "the recipe rows hide")
        XCTAssertEqual(binning.titleOfSelectedItem, QualityBinningScheme.none.displayName, "every score is kept")
        XCTAssertFalse(binning.isEnabled)
        let rows = sheet.ampliconDownsampleControls
        XCTAssertFalse(rows.checkbox.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(rows.checkbox.state, .off, "the box starts off")
        XCTAssertEqual(rows.checkbox.title, "Downsample per amplicon after import")
        XCTAssertEqual(rows.readsField.stringValue, "1000")
        XCTAssertEqual(rows.readsLabel.stringValue, "Reads per Amplicon:")
        XCTAssertEqual(rows.schemeLabel.stringValue, "Primer Scheme:")
        let note = sheet.protocolControls.noteLabel
        XCTAssertFalse(note.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(note.stringValue, "The imported sample stays as it is, and the capped reads appear beneath it.")
        XCTAssertGreaterThan(box(note, in: sheet).maxY, 0)
        XCTAssertLessThan(box(note, in: sheet).maxY, box(rows.schemePopup, in: sheet).minY, "the note is under the rows")

        let popup = box(sheet.protocolControls.popup, in: sheet)
        let checkbox = box(rows.checkbox, in: sheet)
        XCTAssertEqual(popup.minY - checkbox.maxY, 12, accuracy: 0.5, "popup \(popup), checkbox \(checkbox)")
        let label = box(sheet.protocolControls.label, in: sheet)
        XCTAssertEqual(box(rows.readsLabel, in: sheet).minX, label.minX, accuracy: 0.5, "one label column")
        XCTAssertEqual(box(rows.readsField, in: sheet).minX, popup.minX, accuracy: 0.5, "one control column")
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).height, sheet.view.fittingSize.height, accuracy: 0.5)

        try choose("Standard import", in: sheet)
        XCTAssertTrue(rows.checkbox.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(note.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(recipe.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(binning.titleOfSelectedItem, binningBefore, "leaving the protocol gives the binning back")
        XCTAssertTrue(binning.isEnabled)
        XCTAssertLessThan(sheet.view.fittingSize.height, standardHeight, "the recipe's rows stay cleared")
    }

    /// A ticked box with a red line, then Standard import: the box turns off, so its red line clears and Import is on.
    func testStandardImportClearsTheDownsampleBoxAndItsRedLine() throws {
        let (sheet, _) = sheet()
        try choose(Self.tiledTitle, in: sheet)
        sheet.ampliconDownsampleControls.checkbox.performClick(nil)
        let importButton = try XCTUnwrap(button("Import", in: sheet.view))
        XCTAssertFalse(importButton.isEnabled, "no primer scheme yet")
        try choose("Standard import", in: sheet)
        XCTAssertEqual(sheet.ampliconDownsampleControls.checkbox.state, .off)
        XCTAssertTrue(importButton.isEnabled)
    }

    // MARK: - 3. No recipe, no dedup, no binning

    func testTheTiledConfigurationRunsNoRecipeNoDedupAndNoBinning() throws {
        let tiled = try XCTUnwrap(RecipeRegistryV2.importProtocol(id: RecipeRegistryV2.ImportProtocol.tiledAmpliconsID))
        XCTAssertEqual(tiled.name, Self.tiledTitle)
        XCTAssertFalse(tiled.allowsRecipe)
        XCTAssertEqual(tiled.removesDuplicates, false)
        XCTAssertEqual(tiled.qualityBinning, QualityBinningScheme.none)
        XCTAssertEqual(tiled.afterImport.map(\.command), [["fastq", "amplicon-downsample"]])
        XCTAssertNotNil(tiled.sourceSHA256)
        XCTAssertEqual(RecipeRegistryV2.importProtocol(id: "standard")?.afterImport, [])
        XCTAssertFalse(RecipeRegistryV2.builtinRecipes().map(\.id).contains("tiledAmplicons"), "a protocol is no recipe")
        XCTAssertFalse(RecipeRegistryV2.refusedRecipeFiles().contains { $0.fileName.hasSuffix(".protocols.json") })

        let config = try tiledConfiguration(cap: 1000)
        XCTAssertEqual(config.importProtocolID, RecipeRegistryV2.ImportProtocol.tiledAmpliconsID)
        XCTAssertNil(config.recipeName)
        XCTAssertTrue(config.recipeSwitchOptions.isEmpty)
        XCTAssertEqual(config.qualityBinning, QualityBinningScheme.none)
        XCTAssertEqual(config.ampliconDownsampleReadsPerAmplicon, 1000)

        let project = folder.appendingPathComponent("P.lungfish", isDirectory: true)
        let fileArgv = FASTQIngestionService.cliImportArguments(
            pair: FASTQFilePair(r1: Self.reads[0], r2: Self.reads[1]), projectDirectory: project, importConfig: config
        )
        let sraArgv = DatabaseBrowserViewModel.sraFetchArguments(
            accession: "SRR0000001", importConfig: config, project: project, preferNCBI: false
        )
        for (route, argv) in [("file", fileArgv), ("SRA", sraArgv)] {
            XCTAssertFalse(argv.contains("--recipe"), "\(route): \(argv)")
            XCTAssertFalse(argv.contains { $0.localizedCaseInsensitiveContains("dup") }, "\(route): \(argv)")
            let binning = try XCTUnwrap(argv.firstIndex(of: "--quality-binning"), "\(route): \(argv)")
            XCTAssertEqual(argv[binning + 1], "none", "\(route): \(argv)")
        }
    }

    // MARK: - 4. Free space up front

    func testANeedTooLargeForTheVolumeRefusesBeforeAnyFileIsWritten() async throws {
        let config = try tiledConfiguration(cap: 1000)
        let project = folder.appendingPathComponent("P", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let need = RecipeRegistryV2.ImportProtocol.tiledImportNeedBytes(inputFiles: Self.reads, optimizesStorage: true)
        XCTAssertGreaterThan(need, StagingScratchNeed.needBytes(inputFiles: Self.reads, route: .ampliconDownsample),
                             "one need for the import and the follow-up")
        XCTAssertNoThrow(try RecipeRegistryV2.ImportProtocol.requireFreeSpaceForTiledImport(
            inputFiles: Self.reads, optimizesStorage: true, destination: project, freeSpace: { _ in need }))

        let done = expectation(description: "the import ends")
        var outcome: Result<URL, Error>?
        FASTQIngestionService.ingestAndBundle(
            pair: FASTQFilePair(r1: Self.reads[0], r2: Self.reads[1]), projectDirectory: project, bundleName: "S1",
            importConfig: config, freeSpace: { _ in need - 1 }
        ) { result in
            outcome = result
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: WaitBudget.standard.seconds)
        guard case .failure(let error)? = outcome else { return XCTFail("the import was refused, got \(String(describing: outcome))") }
        let words = error.localizedDescription
        // The words name the import and the follow-up, whose need they count together, and the way out of an import
        // (L4 UX review, SF3).
        XCTAssertTrue(words.hasPrefix("Importing these reads and downsampling them per amplicon needs about"), words)
        XCTAssertTrue(words.contains("so nothing was imported"), words)
        XCTAssertTrue(words.hasSuffix("keep the project on a disk with more room, then import again."), words)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project.path), [], "nothing was written")
    }

    /// A tiled SRA download of one run whose archive states its size asks, before the download starts, for the room of
    /// the import and the follow-up together, on the run's stated size (lane L4 fix round, BIO F1). One byte short ends
    /// the row in the download's words and hands nothing to the download. The exact need hands the run on.
    func testATiledSRARunOfStatedSizeOneByteShortRefusesBeforeTheDownloadStarts() async throws {
        let statedBytes: Int64 = 2_000_000
        let need = ClumpifyDiskNeed.needBytes(inputBytes: statedBytes) + StagingScratchNeed.needBytes(
            textBytes: StagingScratchNeed.gzipExpansion * statedBytes, route: .ampliconDownsample)
        let project = folder.appendingPathComponent("P", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let handedOff = OSAllocatedUnfairLock(initialState: [UUID]())
        let savedLookUp = DatabaseBrowserViewModel.sraRunLookUp
        let savedHandOff = DatabaseBrowserViewModel.sraHandOff
        DatabaseBrowserViewModel.sraRunLookUp = { _, accession in Self.statedRun(accession, megabytes: 2) }
        DatabaseBrowserViewModel.sraHandOff = { _, _, _, id, _ in handedOff.withLock { $0.append(id) } }
        defer {
            DatabaseBrowserViewModel.sraRunLookUp = savedLookUp
            DatabaseBrowserViewModel.sraHandOff = savedHandOff
        }
        OperationCenter.useTemporaryFailureReportsForTesting()

        for (free, refuses) in [(need - 1, true), (need, false)] {
            let (parent, browser) = SRAPreparationFixtures.makeWindows()
            defer { parent.close() }
            let model = SRAPreparationFixtures.makeModel(client: SRAPreparationUnavailableClient())
            model.downloadPresentationWindow = parent
            model.onDownloadStarted = { parent.endSheet(browser) }
            let id = try SRAPreparationFixtures.startPreparation(model)
            defer { SRAPreparationFixtures.end(id) }
            await waitUntil { parent.attachedSheet?.contentViewController is FASTQImportConfigSheet }
            let sheet = try XCTUnwrap(parent.attachedSheet?.contentViewController as? FASTQImportConfigSheet)
            // The download goes to the project the browser names when Import is pressed.
            model.routeContext = OperationRouteContext(projectURL: project, windowStateScopeID: UUID())
            try choose(Self.tiledTitle, in: sheet)
            sheet.ampliconDownsampleControls.checkbox.performClick(nil)
            sheet.ampliconDownsampleControls.chooseBEDFile(Self.bed)
            sheet.ampliconDownsampleControls.chooseReference(Self.reference)
            let importButton = try XCTUnwrap(button("Import", in: sheet.view))
            XCTAssertTrue(importButton.isEnabled, "the rows are complete")
            ClumpifyDiskNeed.$freeSpaceReader.withValue({ _ in free }) { importButton.performClick(nil) }

            let row = try XCTUnwrap(SRAPreparationFixtures.row(id))
            if refuses {
                XCTAssertEqual(row.state, .failed, "one byte short refuses the run")
                XCTAssertTrue(row.detail.hasPrefix("Downloading this run, importing it and downsampling it per amplicon needs about"),
                              row.detail)
                XCTAssertTrue(row.detail.contains("so nothing was downloaded"), row.detail)
                XCTAssertTrue(row.detail.hasSuffix("keep the project on a disk with more room, then download it again."), row.detail)
                XCTAssertEqual(handedOff.withLock { $0 }, [], "nothing reaches the download")
            } else {
                XCTAssertEqual(handedOff.withLock { $0 }, [id], "the exact need hands the run to the download")
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: project.path), [], "nothing was written")
        }
    }

    /// The lookup of one paired Illumina run whose NCBI record states `megabytes` of reads.
    private static func statedRun(_ accession: String, megabytes: Int) -> SRARunMetadataLookup.Outcome {
        let run = SRARunInfo(
            accession: accession, experiment: nil, sample: nil, study: nil, bioproject: nil, biosample: nil,
            organism: nil, platform: "ILLUMINA", libraryStrategy: "AMPLICON", librarySource: "VIRAL RNA",
            libraryLayout: "PAIRED", spots: nil, bases: nil, avgLength: nil, size: megabytes, releaseDate: nil
        )
        return SRARunMetadataLookup.Outcome(
            runs: [SRARunMetadataLookup.Run(accession: accession, enaRecord: nil, ncbiRun: run)],
            enaFailure: nil, enaFailedCount: 0, enaLookupCount: 1, ncbiFailure: nil
        )
    }

    // MARK: - 5. The GUI child equals the CLI child

    /// The follow-up's argv is the argv a script gives `fastq amplicon-downsample`, and the child from each is the same
    /// byte for byte, member by member, on set1a at cap 50 (a stand-in minimap2; the real one runs in
    /// FASTQImportTiledProtocolConformanceTests).
    func testTheGUIChildEqualsTheCLIChildByteForByte() async throws {
        let parent = try Self.parentBundle(in: folder)
        let config = try tiledConfiguration(cap: 50)
        let guiFolder = folder.appendingPathComponent("gui", isDirectory: true)
        let cliFolder = folder.appendingPathComponent("cli", isDirectory: true)
        for made in [guiFolder, cliFolder] { try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true) }
        let gui = try Self.followUpArguments(parent: parent, configuration: config, output: guiFolder)
        XCTAssertEqual(gui, Self.scriptArguments(parent: parent, output: guiFolder), "the recorded follow-up is the script's command")
        let script = Self.scriptArguments(parent: parent, output: cliFolder)

        var digests: [[String: String]] = []
        for argv in [gui, script] {
            let leaf = try FastqAmpliconDownsampleSubcommand.parse(Array(argv.dropFirst(3)))
            let output = URL(fileURLWithPath: leaf.output)
            let scheme = try AmpliconPrimerScheme.load(bed: URL(fileURLWithPath: try XCTUnwrap(leaf.primerBED)),
                                                       reference: URL(fileURLWithPath: try XCTUnwrap(leaf.reference)))
            let stage = AmpliconPrimerBEDStage(scheme: scheme, reference: Self.reference, aligner: TiledStandInAligner())
            let request = AmpliconDownsampleRequest(
                input: AmpliconDownsampleInput(reads: .paired(r1: Self.parentReads(parent)[0], r2: Self.parentReads(parent)[1]),
                                               parentBundle: parent),
                output: output, options: try leaf.options()
            )
            _ = try await AmpliconDownsamplingService().run(request, binning: .primerBED(stage))
            digests.append(try Self.memberDigests(of: output))
        }
        XCTAssertEqual(Set(digests[0].keys), Set(digests[1].keys), "the two children hold the same members")
        let payload = Self.payloadMembers(digests[0])
        XCTAssertEqual(payload, ["R1.fastq", "R2.fastq", "amplicons.tsv", "kept-ids.txt"])
        for member in payload { XCTAssertEqual(digests[0][member], digests[1][member], member) }
    }

    /// The members that hold the child's data. The manifest and the provenance records also name the run's output
    /// path and time, so they differ between any two runs.
    static func payloadMembers(_ digests: [String: String]) -> [String] {
        digests.keys.filter { !$0.hasSuffix(".lungfish-provenance.json") && $0 != "derived.manifest.json" }.sorted()
    }

    // MARK: - Shared with the conformance test

    /// A parent bundle that holds set1a's reads, as the import leaves them with every score kept.
    static func parentBundle(in folder: URL) throws -> URL {
        let parent = folder.appendingPathComponent("set1a.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        for read in reads { try FileManager.default.copyItem(at: read, to: parent.appendingPathComponent(read.lastPathComponent)) }
        return parent
    }

    static func parentReads(_ parent: URL) -> [URL] { reads.map { parent.appendingPathComponent($0.lastPathComponent) } }

    /// The `lungfish-cli` argv the GUI's follow-up records for `parent`, writing its child to `output`.
    static func followUpArguments(parent: URL, configuration: FASTQImportConfiguration, output: URL) throws -> [String] {
        let launch = try XCTUnwrap(FASTQImportAmpliconDownsample.launchRequest(for: parent, configuration: configuration))
        guard case .derivative(let request, let inputs, _) = launch, case .ampliconDownsample(let settings) = request else {
            throw XCTSkip("the follow-up is no Downsample per Amplicon request: \(launch)")
        }
        XCTAssertEqual(inputs, [parent])
        return ["lungfish-cli", "fastq"] + settings.cliArguments(inputPath: parent.path, outputTarget: output.path)
    }

    /// The command a script gives for the same child, every value spelled out.
    static func scriptArguments(parent: URL, output: URL) -> [String] {
        ["lungfish-cli", "fastq", "amplicon-downsample", parent.path,
         "--output", output.appendingPathComponent("amplicon-cap-n50.lungfishfastq").path,
         "--cap", "50", "--seed", "\(AmpliconDownsamplingDefaults.seed)", "--threads", "\(AmpliconDownsamplingDefaults.threads)",
         "--primer-bed", bed.path, "--reference", reference.path]
    }

    /// The SHA-256 of each file of a child, by its path inside the child.
    static func memberDigests(of child: URL) throws -> [String: String] {
        var digests: [String: String] = [:]
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: child, includingPropertiesForKeys: [.isRegularFileKey]))
        for case let url as URL in enumerator where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let data = try Data(contentsOf: url)
            let name = String(url.standardizedFileURL.path.dropFirst(child.standardizedFileURL.path.count + 1))
            digests[name] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return digests
    }
}

/// A stand-in minimap2 that places every unit of set1a on A41_001 (25 to 431), as FastqAmpliconDownsampleChildTests does.
private struct TiledStandInAligner: AmpliconSAMAligning {
    func align(reference: URL, reads: [URL], preset: String, threads: Int, workingDirectory: URL,
               into assigner: AmpliconSAMAssigner) async throws -> (assigner: AmpliconSAMAssigner, step: AmpliconAlignerStep) {
        let text = try String(contentsOf: reads[0], encoding: .utf8)
        let units = text.split(separator: "\n", omittingEmptySubsequences: false).count / 4
        var assigner = assigner
        let lines = (0..<units).map { "\($0)\t0\tMN908947.3\t26\t60\t406M\t*\t0\t0\t*\t*" }
        assigner.consume(Data(("@HD\tVN:1.6\n" + lines.joined(separator: "\n") + "\n").utf8))
        assigner.finish()
        return (assigner, AmpliconAlignerStep(argv: ["minimap2", "-ax", preset, "--secondary=no"], exitStatus: 0,
                                              stderr: "", version: "2.28-r1209"))
    }
}
