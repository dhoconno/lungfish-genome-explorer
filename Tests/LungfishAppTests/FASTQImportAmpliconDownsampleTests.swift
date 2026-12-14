// FASTQImportAmpliconDownsampleTests.swift - "Downsample per amplicon after import" on the file and SRA routes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishIO
import LungfishKit
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class FASTQImportAmpliconDownsampleTests: XCTestCase {
    private let bundle = URL(fileURLWithPath: "/p/Project.lungfish/Imports/S1.lungfishfastq", isDirectory: true)

    private func configuration(
        platform: LungfishIO.SequencingPlatform = .illumina, chosen: Bool = false
    ) -> FASTQImportConfiguration {
        FASTQImportConfiguration(
            inputFiles: [URL(fileURLWithPath: "/in/S1_R1.fastq.gz")], detectedPlatform: platform,
            confirmedPlatform: platform, platformIsUserChoice: chosen, pairingMode: .pairedEnd,
            qualityBinning: .fiveStep, skipClumpify: true, deleteOriginals: false, postImportRecipe: nil,
            resolvedPlaceholders: [:], recipeName: nil, compressionLevel: nil
        )
    }

    /// A complete primer input, a built-in scheme by name with a chosen reference.
    private let primer = AmpliconDownsamplePrimerInput(scheme: "ARTIC-SARS-CoV-2-V5.3.2", referencePath: "/r/ref.fasta")

    /// The box ticked at `cap` with ``primer``.
    private func ticked(_ cap: Int, platform: LungfishIO.SequencingPlatform = .illumina, chosen: Bool = false) -> FASTQImportConfiguration {
        configuration(platform: platform, chosen: chosen).settingAmpliconDownsample(cap).settingAmpliconDownsamplePrimer(primer)
    }

    private func expected(cap: Int, platform: AmpliconPlatformChoice? = nil) -> FASTQOperationLaunchRequest {
        var request = FASTQAmpliconDownsampleRequest(cap: cap)
        primer.apply(to: &request)
        request.platform = platform
        // A platform the person chose in the sheet names the sheet as its origin (R-PLAT-1 Q3).
        request.platformOrigin = platform == nil ? nil : .importSheet
        return .derivative(request: .ampliconDownsample(request), inputURLs: [bundle], outputMode: .perInput)
    }

    // MARK: - The configuration

    func testTheBoxStartsOffAndTheConfigurationCarriesTheCap() {
        XCTAssertNil(configuration().ampliconDownsampleReadsPerAmplicon, "off unless the person turns it on")
        XCTAssertEqual(configuration().settingAmpliconDownsample(500).ampliconDownsampleReadsPerAmplicon, 500)
        XCTAssertNil(configuration().settingAmpliconDownsample(500).settingAmpliconDownsample(nil)
            .ampliconDownsampleReadsPerAmplicon)
    }

    func testAPlatformThePersonChoseReachesTheCommandAndADetectedOneDoesNot() throws {
        let chosen = ticked(1000, chosen: true)
        XCTAssertEqual(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: chosen),
                       expected(cap: 1000, platform: .illumina))
        let detected = ticked(1000)
        XCTAssertEqual(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: detected),
                       expected(cap: 1000), "the command reads the read headers")
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: try XCTUnwrap(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: chosen)),
            outputTargetPath: "<derived>", pairingMode: nil
        )
        XCTAssertEqual(Array(invocation.arguments.prefix(2)), ["amplicon-downsample", bundle.path])
        XCTAssertTrue(invocation.arguments.joined(separator: " ").contains("--cap 1000"))
        XCTAssertTrue(invocation.arguments.joined(separator: " ").contains("--platform illumina"))
        XCTAssertTrue(invocation.arguments.joined(separator: " ").contains("--primer-scheme ARTIC-SARS-CoV-2-V5.3.2 --reference /r/ref.fasta"))
    }

    // MARK: - The primer scheme is required (F9)

    /// The primer BED route is the only route, so a follow-up with no primer scheme starts nothing on any platform, and
    /// the ticked box keeps Import off until a scheme is chosen.
    func testAFollowUpWithoutAPrimerSchemeStartsNothingAndKeepsImportOff() {
        for platform in [LungfishIO.SequencingPlatform.illumina, .oxfordNanopore] {
            let ticked = configuration(platform: platform, chosen: true).settingAmpliconDownsample(1000)
            XCTAssertNil(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: ticked), "\(platform)")
        }
        let controls = FASTQImportAmpliconDownsampleControls()
        controls.checkbox.performClick(nil)
        XCTAssertFalse(controls.isValid, "the ticked box needs a primer scheme")
    }

    // MARK: - Oxford Nanopore reads

    /// ONT reads take the follow-up with a primer scheme like any other reads (F9; de novo once refused them).
    func testOntReadsGetTheFollowUpWithAPrimerScheme() {
        XCTAssertEqual(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: ticked(1000, platform: .oxfordNanopore, chosen: true)),
                       expected(cap: 1000, platform: .ont))
        let pair = FASTQFilePair(r1: URL(fileURLWithPath: "/in/S1.fastq.gz"), r2: nil)
        let ont = FASTQImportConfigSheet(pairs: [pair], detectedPlatform: .oxfordNanopore)
        _ = ont.view
        // The ONT file route offers the Tiled (overlapping) amplicons protocol, which shows the rows (lane L4).
        XCTAssertTrue(ont.protocolControls.choose(RecipeRegistryV2.ImportProtocol.tiledAmpliconsID))
        XCTAssertFalse(ont.ampliconDownsampleControls.isHidden)
        XCTAssertTrue(ont.ampliconDownsampleControls.checkbox.isEnabled, "the box can be ticked for ONT reads")
    }

    /// The popup lists the built-in schemes, then the project's, then Choose BED File. A scheme whose bundle holds no
    /// reference asks for one, and a BED file takes the place of the scheme.
    func testTheRowsTakeASchemeAndItsReferenceOrABEDFile() throws {
        let folder = try TestTempDirectory.make(prefix: "import-scheme-no-reference")
        defer { TestTempDirectory.cleanup(folder) }
        let builtIn = try PrimerSchemeBundle.load(from: Self.copyWithoutReference("ARTIC-SARS-CoV-2-V5.3.2", into: folder))
        let controls = FASTQImportAmpliconDownsampleControls(builtIn: [builtIn], project: [])
        XCTAssertEqual(controls.schemePopup.itemTitles.first, "Choose a primer scheme")
        XCTAssertEqual(controls.schemePopup.itemTitles.last, "Choose BED File…")
        XCTAssertTrue(controls.schemePopup.itemTitles.contains(PrimerSchemePresentation.title(of: builtIn)))
        controls.checkbox.performClick(nil)
        XCTAssertEqual(controls.statusLabel.stringValue, "Choose a primer scheme.")
        controls.selectScheme(at: builtIn.url)
        XCTAssertFalse(controls.isValid)
        XCTAssertEqual(controls.statusLabel.stringValue, "Select a reference sequence for this primer scheme.")
        controls.chooseReference(URL(fileURLWithPath: "/r/ref.fasta"))
        XCTAssertTrue(controls.isValid)
        XCTAssertEqual(controls.primerInput, AmpliconDownsamplePrimerInput(scheme: "ARTIC-SARS-CoV-2-V5.3.2", referencePath: "/r/ref.fasta"))

        controls.chooseBEDFile(URL(fileURLWithPath: "/s/lab.bed"))
        XCTAssertEqual(controls.primerInput, AmpliconDownsamplePrimerInput(bedPath: "/s/lab.bed", referencePath: "/r/ref.fasta"))
        XCTAssertEqual(controls.schemePopup.titleOfSelectedItem, "BED: lab.bed")
    }

    /// A custom scheme in the project (imported, or saved from primer design) is listed under In This Project. With no
    /// reference.fasta in its bundle it asks for a reference, as a built-in scheme without one does, and the command
    /// names its folder, since only a built-in goes by name.
    func testAProjectSchemeWithNoReferenceIsListedAndAsksForOne() throws {
        let folder = try TestTempDirectory.make(prefix: "import-project-no-reference")
        defer { TestTempDirectory.cleanup(folder) }
        let custom = try PrimerSchemeBundle.load(from: Self.copyWithoutReference("QIASeqDIRECT-SARS2", into: folder))
        let controls = FASTQImportAmpliconDownsampleControls(builtIn: [], project: [custom])
        let titles = controls.schemePopup.itemTitles
        let header = try XCTUnwrap(titles.firstIndex(of: "In This Project"))
        XCTAssertEqual(titles[header + 1], PrimerSchemePresentation.title(of: custom))
        controls.checkbox.performClick(nil)
        controls.selectScheme(at: custom.url)
        XCTAssertEqual(controls.statusLabel.stringValue, "Select a reference sequence for this primer scheme.")
        XCTAssertFalse(controls.referenceButton.isHidden, "Choose Reference shows")
        XCTAssertEqual(controls.referenceLabel.stringValue, "No reference sequence")
        controls.chooseReference(URL(fileURLWithPath: "/r/ref.fasta"))
        XCTAssertEqual(controls.primerInput?.scheme, custom.url.path)
        XCTAssertTrue(controls.isValid)
    }

    /// The sheet lists the project's primer schemes under In This Project when it is given the project folder, which the file
    /// and SRA routes now pass.
    func testTheSheetListsTheProjectsPrimerSchemes() throws {
        let project = try TestTempDirectory.make(prefix: "import-project-schemes")
        defer { TestTempDirectory.cleanup(project) }
        let copy = try PrimerSchemesFolder.ensureFolder(in: project)
            .appendingPathComponent("Lab-Copy.lungfishprimers", isDirectory: true)
        try FileManager.default.copyItem(at: Self.builtInScheme("QIASeqDIRECT-SARS2"), to: copy)
        let name = PrimerSchemePresentation.title(of: try PrimerSchemeBundle.load(from: copy))
        let pair = FASTQFilePair(r1: URL(fileURLWithPath: "/in/S1.fastq.gz"), r2: nil)
        let sheet = FASTQImportConfigSheet(pairs: [pair], detectedPlatform: .illumina, projectURL: project)
        _ = sheet.view
        let titles = sheet.ampliconDownsampleControls.schemePopup.itemTitles
        let header = try XCTUnwrap(titles.firstIndex(of: "In This Project"))
        XCTAssertEqual(titles[header + 1], name)
    }

    private static func builtInScheme(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LungfishWorkflow/Resources/PrimerSchemes/\(name).lungfishprimers", isDirectory: true)
    }

    /// A copy of a built-in scheme without the reference.fasta F10 gives every built-in, standing for a scheme that holds
    /// no reference.
    private static func copyWithoutReference(_ name: String, into folder: URL) throws -> URL {
        let copy = folder.appendingPathComponent("\(name).lungfishprimers", isDirectory: true)
        try FileManager.default.copyItem(at: builtInScheme(name), to: copy)
        try FileManager.default.removeItem(at: copy.appendingPathComponent("reference.fasta"))
        return copy
    }

    /// F10 brief item 4: the popup lists the built-in schemes under a heading per organism, each title with its amplicon
    /// size and status, a draft labelled "draft, not validated upstream", and the project's schemes under their own heading.
    func testThePopupGroupsBuiltInSchemesByOrganismAndLabelsDrafts() throws {
        let controls = FASTQImportAmpliconDownsampleControls()
        let titles = controls.schemePopup.itemTitles
        let sars = try XCTUnwrap(titles.firstIndex(of: "Severe acute respiratory syndrome coronavirus 2"))
        XCTAssertNotNil(titles.firstIndex(of: "Monkeypox virus"))
        XCTAssertEqual(titles[sars + 1].hasSuffix("· validated"), true, "a group opens with its validated schemes: \(titles[sars + 1])")
        XCTAssertTrue(titles.contains("artic-sars-cov-2 1200 bp v5.2.0 · draft, not validated upstream"))
        XCTAssertTrue(titles.contains("ARTIC SARS-CoV-2 V5.3.2 · 400 bp · validated"))
        XCTAssertGreaterThan(titles.count, 96, "every built-in scheme is listed")
    }

    /// The tool's picker sections follow the same grouping, and its filter keeps the chosen scheme.
    func testThePickerFilterNarrowsTheListAndKeepsTheChoice() throws {
        let builtIn = AmpliconPrimerSchemeResolver.builtInSchemes()
        let all = PrimerSchemePickerView.sections(builtIn: builtIn, projectLocal: [], filter: "", selected: nil)
        XCTAssertEqual(all.map(\.schemes.count).reduce(0, +), builtIn.count)
        let mpox = PrimerSchemePickerView.sections(builtIn: builtIn, projectLocal: [], filter: "mpox",
                                                   selected: "ARTIC-SARS-CoV-2-V5.3.2")
        XCTAssertEqual(Set(mpox.map(\.title)), ["Monkeypox virus", "Severe acute respiratory syndrome coronavirus 2"])
        XCTAssertEqual(mpox.first { $0.title.hasPrefix("Severe") }?.schemes.map(\.manifest.name), ["ARTIC-SARS-CoV-2-V5.3.2"],
                       "the chosen scheme stays")
    }

    /// Every built-in scheme holds its reference (F10), so picking one needs no Choose Reference and the rows are ready.
    func testABuiltInSchemeBringsItsReference() throws {
        let builtIn = try PrimerSchemeBundle.load(from: Self.builtInScheme("ARTIC-SARS-CoV-2-V5.3.2"))
        let controls = FASTQImportAmpliconDownsampleControls(builtIn: [builtIn], project: [])
        controls.checkbox.performClick(nil)
        controls.selectScheme(at: builtIn.url)
        XCTAssertTrue(controls.isValid)
        XCTAssertTrue(controls.referenceButton.isHidden, "no Choose Reference")
        XCTAssertEqual(controls.referenceLabel.stringValue, "Reference: from the scheme")
        XCTAssertEqual(controls.primerInput?.scheme, "ARTIC-SARS-CoV-2-V5.3.2")
        XCTAssertNil(controls.primerInput?.referencePath)
    }

    // MARK: - The ONT folder sheet (review B2)

    func testTheRowsAreOffInTheOntFolderSheet() {
        let pair = FASTQFilePair(r1: URL(fileURLWithPath: "/in/run/fastq_pass"), r2: nil)
        let folder = FASTQImportConfigSheet(
            pairs: [pair], detectedPlatform: .oxfordNanopore, recipeOptions: [.ontFluidigmSampleSplit, .ontPacBioBarcodeDemux]
        )
        _ = folder.view
        XCTAssertTrue(folder.ampliconDownsampleControls.isHidden, "that import never runs the follow-up")
        XCTAssertNil(folder.ampliconDownsampleControls.readsPerAmplicon)

        // A plain sheet shows the rows under the Tiled (overlapping) amplicons protocol only (lane L4).
        let plain = FASTQImportConfigSheet(pairs: [pair], detectedPlatform: .illumina)
        _ = plain.view
        XCTAssertTrue(plain.ampliconDownsampleControls.isHidden, "Standard import, the default, shows no rows")
        XCTAssertTrue(plain.protocolControls.choose(RecipeRegistryV2.ImportProtocol.tiledAmpliconsID))
        XCTAssertFalse(plain.ampliconDownsampleControls.isHidden)
        XCTAssertFalse(folder.protocolControls.choose(RecipeRegistryV2.ImportProtocol.tiledAmpliconsID),
                       "the folder sheet offers only Standard import")

        let controls = FASTQImportAmpliconDownsampleControls()
        controls.checkbox.performClick(nil)
        controls.setAvailable(false)
        XCTAssertTrue(controls.isHidden)
        XCTAssertNil(controls.readsPerAmplicon)
        XCTAssertTrue(controls.isValid)
    }

    // MARK: - One at a time (review SF2)

    /// A plate of samples must never start one run per sample at once, so each follow-up waits for the one before.
    func testFollowUpsStartOneAtATime() async {
        let gate = OperationEndGate()
        let queue = FASTQImportAmpliconDownsampleQueue(waitForEnd: gate.wait(for:))
        var started: [URL] = []
        var ids: [UUID] = []
        let launch: FASTQImportAmpliconDownsample.Launch = { request, _ in
            started.append(request.inputURLs[0])
            let id = UUID()
            ids.append(id)
            return id
        }
        let bundles = ["S1", "S2", "S3"].map {
            URL(fileURLWithPath: "/p/Project.lungfish/Imports/\($0).lungfishfastq", isDirectory: true)
        }
        let config = ticked(1000)
        for run in bundles {
            XCTAssertTrue(FASTQImportAmpliconDownsample.launchAfterImport(
                bundle: run, configuration: config, routeContext: nil, launch: launch, queue: queue
            ))
        }
        XCTAssertEqual(started, [bundles[0]], "only the first runs")
        XCTAssertEqual(queue.waitingCount, 2)
        for next in 1..<bundles.count {
            await waitUntil { gate.isWaiting(on: ids[next - 1]) }
            XCTAssertEqual(started.count, next, "the next waits for the one before to end")
            gate.end(ids[next - 1])
            await waitUntil { started.count == next + 1 }
            XCTAssertEqual(started, Array(bundles.prefix(next + 1)))
        }
        await waitUntil { gate.isWaiting(on: ids[2]) }
        gate.end(ids[2])
        await waitUntil { !queue.isRunning }
        XCTAssertFalse(queue.isRunning)
        XCTAssertEqual(queue.waitingCount, 0)
    }

    func testAFollowUpThatStartsNothingLetsTheNextStart() {
        let queue = FASTQImportAmpliconDownsampleQueue(waitForEnd: { _ in XCTFail("nothing started, nothing to wait on") })
        var started = 0
        for _ in 0..<2 {
            queue.enqueue(expected(cap: 1000), routeContext: nil, launch: { _, _ in started += 1; return nil })
        }
        XCTAssertEqual(started, 2, "a refused or windowless start lets the next one go")
        XCTAssertFalse(queue.isRunning)
    }

    // MARK: - The file route

    func testAGoodFileImportShowsTheBundleThenStartsOneDownsampleOnIt() {
        var events: [String] = []
        var launched: [FASTQOperationLaunchRequest] = []
        let finish = FASTQImportAmpliconDownsample.chaining(
            { result in events.append((try? result.get())?.lastPathComponent ?? "failed") },
            configuration: ticked(250),
            routeContext: nil,
            launch: { request, _ in events.append("downsample"); launched.append(request); return nil },
            queue: FASTQImportAmpliconDownsampleQueue()
        )
        finish(.success(bundle))
        XCTAssertEqual(events, ["S1.lungfishfastq", "downsample"], "the caller shows the bundle first")
        XCTAssertEqual(launched, [expected(cap: 250)])

        finish(.failure(CancellationError()))
        XCTAssertEqual(launched.count, 1, "a failed or cancelled import starts nothing")
    }

    func testWithTheBoxOffAFileImportStartsNothing() {
        var launched = 0
        var completed = 0
        let finish = FASTQImportAmpliconDownsample.chaining(
            { _ in completed += 1 }, configuration: configuration(), routeContext: nil,
            launch: { _, _ in launched += 1; return nil }, queue: FASTQImportAmpliconDownsampleQueue()
        )
        finish(.success(bundle))
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(launched, 0)
    }

    // MARK: - The SRA route

    func testEachSRARunBundleStartsOneDownsampleInItsWindow() {
        let context = OperationRouteContext(
            projectURL: URL(fileURLWithPath: "/p/Project.lungfish", isDirectory: true), windowStateScopeID: nil)
        var launched: [(FASTQOperationLaunchRequest, OperationRouteContext?)] = []
        let config = ticked(1000)
        let second = URL(fileURLWithPath: "/p/Project.lungfish/Imports/S2.lungfishfastq", isDirectory: true)
        let queue = FASTQImportAmpliconDownsampleQueue()
        for run in [bundle, second] {
            XCTAssertTrue(FASTQImportAmpliconDownsample.launchAfterImport(
                bundle: run, configuration: config, routeContext: context,
                launch: { launched.append(($0, $1)); return nil }, queue: queue
            ))
        }
        XCTAssertEqual(launched.map(\.0.inputURLs), [[bundle], [second]], "one operation for each new bundle")
        XCTAssertEqual(launched.first?.1?.projectURL, context.projectURL, "it runs in the import's window")

        let folder = URL(fileURLWithPath: "/p/Project.lungfish/ONT Demultiplexed FASTQs", isDirectory: true)
        XCTAssertFalse(FASTQImportAmpliconDownsample.launchAfterImport(
            bundle: folder, configuration: config, routeContext: context,
            launch: { _, _ in XCTFail("not a bundle"); return nil }, queue: queue
        ))
        XCTAssertFalse(FASTQImportAmpliconDownsample.launchAfterImport(
            bundle: bundle, configuration: configuration(), routeContext: context,
            launch: { _, _ in XCTFail("box off"); return nil }, queue: queue
        ))
    }

    // MARK: - The sheet's rows

    func testTheSheetRowsUseThePlansWordsAndRefuseACapThatIsNotAPositiveNumber() {
        let controls = FASTQImportAmpliconDownsampleControls()
        XCTAssertEqual(controls.checkbox.title, "Downsample per amplicon after import")
        XCTAssertEqual(controls.readsLabel.stringValue, "Reads per Amplicon:")
        XCTAssertEqual(controls.readsField.stringValue, "1000")
        XCTAssertNil(controls.readsPerAmplicon, "off at first")
        XCTAssertFalse(controls.readsField.isEnabled)
        var validity: [Bool] = []
        controls.onValidityChange = { validity.append($0) }

        controls.checkbox.performClick(nil)
        XCTAssertEqual(controls.readsPerAmplicon, 1000)
        for bad in ["", "0", "-5", "12.5", "many"] {
            controls.readsField.stringValue = bad
            controls.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            XCTAssertNil(controls.readsPerAmplicon, bad)
            XCTAssertFalse(controls.isValid, bad)
            XCTAssertEqual(controls.statusLabel.stringValue, "Enter a positive number of reads per amplicon.")
        }
        XCTAssertEqual(validity.last, false, "the sheet turns Import off")
        controls.checkbox.performClick(nil)
        XCTAssertTrue(controls.isValid, "a blank field and no scheme do not matter while the box is off")
        XCTAssertEqual(validity.last, true)
    }

    /// Every FASTQ import uses this sheet, so the rows, with the red line showing, sit inside it and clear of Import
    /// and of every other control that shows (review SF1).
    func testTheDownsampleRowsSitAboveImportAndInsideTheSheet() throws {
        try assertRowsFit(detectedPlatform: .illumina) { rows in
            rows.checkbox.performClick(nil)
            rows.readsField.stringValue = ""
            rows.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
    }

    /// With a BED file chosen the reference row shows too, the tallest the rows get.
    func testTheRowsWithAReferenceRowSitAboveImportAndInsideTheSheet() throws {
        try assertRowsFit(detectedPlatform: .oxfordNanopore) { rows in
            rows.checkbox.performClick(nil)
            rows.chooseBEDFile(URL(fileURLWithPath: "/s/lab.bed"))
        }
    }

    private func assertRowsFit(
        detectedPlatform: LungfishIO.SequencingPlatform, show: (FASTQImportAmpliconDownsampleControls) -> Void
    ) throws {
        let sheet = FASTQImportConfigSheet(
            pairs: [FASTQFilePair(r1: URL(fileURLWithPath: "/in/S1_R1.fastq.gz"), r2: nil)], detectedPlatform: detectedPlatform
        )
        let window = NSWindow(contentViewController: sheet)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        sheet.view.layoutSubtreeIfNeeded()
        // The rows show under the Tiled (overlapping) amplicons protocol (lane L4).
        XCTAssertTrue(sheet.protocolControls.choose(RecipeRegistryV2.ImportProtocol.tiledAmpliconsID))
        let rows = sheet.ampliconDownsampleControls
        show(rows)
        sheet.view.layoutSubtreeIfNeeded()
        XCTAssertFalse(rows.statusLabel.isHidden, "the line is counted")

        let importButton = try XCTUnwrap(sheet.view.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Import" })
        // The rows are a row of the sheet's stack (lane L3), so their frame is read in the sheet's coordinates, and the
        // stack that holds them is no other control.
        let rowsFrame = sheet.view.convert(rows.bounds, from: rows)
        XCTAssertFalse(rowsFrame.intersects(importButton.frame), "rows \(rowsFrame), Import \(importButton.frame)")
        XCTAssertTrue(sheet.view.bounds.contains(rowsFrame), "rows \(rowsFrame) in \(sheet.view.bounds)")
        for other in sheet.view.subviews where !rows.isDescendant(of: other) && !other.isHidden && !(other is NSBox) {
            XCTAssertFalse(rowsFrame.intersects(other.frame), "rows \(rowsFrame) cover \(type(of: other)) \(other.frame)")
        }
    }
}

/// Stands in for an operation's end: each wait holds until the test ends that operation.
@MainActor
private final class OperationEndGate {
    private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]

    func wait(for id: UUID) async {
        await withCheckedContinuation { waiting[id] = $0 }
    }

    func isWaiting(on id: UUID) -> Bool { waiting[id] != nil }

    func end(_ id: UUID) { waiting.removeValue(forKey: id)?.resume() }
}
