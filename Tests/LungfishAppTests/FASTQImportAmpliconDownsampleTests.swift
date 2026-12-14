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

    private func expected(cap: Int, platform: AmpliconPlatformChoice? = nil) -> FASTQOperationLaunchRequest {
        var request = FASTQAmpliconDownsampleRequest(cap: cap)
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
        let chosen = configuration(platform: .illumina, chosen: true).settingAmpliconDownsample(1000)
        XCTAssertEqual(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: chosen),
                       expected(cap: 1000, platform: .illumina))
        let detected = configuration(platform: .illumina).settingAmpliconDownsample(1000)
        XCTAssertEqual(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: detected),
                       expected(cap: 1000), "the command reads the read headers")
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: try XCTUnwrap(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: chosen)),
            outputTargetPath: "<derived>", pairingMode: nil
        )
        XCTAssertEqual(Array(invocation.arguments.prefix(2)), ["amplicon-downsample", bundle.path])
        XCTAssertTrue(invocation.arguments.joined(separator: " ").contains("--cap 1000"))
        XCTAssertTrue(invocation.arguments.joined(separator: " ").contains("--platform illumina"))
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

    // MARK: - Oxford Nanopore reads (R-BIO-2 item 2)

    /// The import groups reads de novo, which is not validated for ONT reads, so an ONT import starts no follow-up.
    func testOntReadsGetNoDownsampleAfterImport() {
        for chosen in [true, false] {
            let ont = configuration(platform: .oxfordNanopore, chosen: chosen).settingAmpliconDownsample(1000)
            XCTAssertNil(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: ont), "chosen \(chosen)")
        }
    }

    func testTheSheetTurnsTheBoxOffForOntReadsAndSaysWhy() {
        let pair = FASTQFilePair(r1: URL(fileURLWithPath: "/in/S1.fastq.gz"), r2: nil)
        let ont = FASTQImportConfigSheet(pairs: [pair], detectedPlatform: .oxfordNanopore)
        _ = ont.view
        let rows = ont.ampliconDownsampleControls
        XCTAssertFalse(rows.isHidden, "the rows say why the box is off")
        XCTAssertFalse(rows.checkbox.isEnabled)
        XCTAssertEqual(rows.checkbox.state, .off)
        XCTAssertNil(rows.readsPerAmplicon)
        XCTAssertTrue(rows.isValid, "Import stays on")
        XCTAssertFalse(rows.statusLabel.isHidden)
        XCTAssertEqual(rows.statusLabel.stringValue, AmpliconDownsampleONTRule.importRefusal)
        XCTAssertEqual(AmpliconDownsampleONTRule.importRefusal,
                       "De novo amplicon bins are not validated for Oxford Nanopore reads. In tests they mixed unrelated amplicons. After import, run Downsample per Amplicon from Search & Subsetting with a primer scheme.")

        let illumina = FASTQImportConfigSheet(pairs: [pair], detectedPlatform: .illumina)
        _ = illumina.view
        XCTAssertTrue(illumina.ampliconDownsampleControls.checkbox.isEnabled)
        XCTAssertTrue(illumina.ampliconDownsampleControls.statusLabel.isHidden)
    }

    func testAPlatformTurnedToOntClearsTheBoxAndTurnedBackLetsItOnAgain() {
        let controls = FASTQImportAmpliconDownsampleControls()
        controls.checkbox.performClick(nil)
        XCTAssertEqual(controls.readsPerAmplicon, 1000)
        controls.setUnavailableReason(AmpliconDownsampleONTRule.importRefusal)
        XCTAssertNil(controls.readsPerAmplicon)
        XCTAssertTrue(controls.isValid)
        XCTAssertFalse(controls.checkbox.isEnabled)
        XCTAssertFalse(controls.readsField.isEnabled)
        controls.setUnavailableReason(nil)
        XCTAssertTrue(controls.checkbox.isEnabled)
        XCTAssertEqual(controls.checkbox.state, .off, "the person turns it on again")
        XCTAssertTrue(controls.statusLabel.isHidden)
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

        let plain = FASTQImportConfigSheet(pairs: [pair], detectedPlatform: .illumina)
        _ = plain.view
        XCTAssertFalse(plain.ampliconDownsampleControls.isHidden)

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
        let config = configuration().settingAmpliconDownsample(1000)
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
            configuration: configuration().settingAmpliconDownsample(250),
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
        let config = configuration().settingAmpliconDownsample(1000)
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
        XCTAssertTrue(controls.isValid, "a blank field does not matter while the box is off")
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

    /// The Oxford Nanopore line runs to about three lines, the tallest the rows get (review L3-fix, SF1).
    func testTheOntLineSitsAboveImportAndInsideTheSheet() throws {
        try assertRowsFit(detectedPlatform: .oxfordNanopore) { _ in }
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
        let rows = sheet.ampliconDownsampleControls
        show(rows)
        sheet.view.layoutSubtreeIfNeeded()
        XCTAssertFalse(rows.statusLabel.isHidden, "the line is counted")

        let importButton = try XCTUnwrap(sheet.view.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Import" })
        XCTAssertFalse(rows.frame.intersects(importButton.frame), "rows \(rows.frame), Import \(importButton.frame)")
        XCTAssertTrue(sheet.view.bounds.contains(rows.frame), "rows \(rows.frame) in \(sheet.view.bounds)")
        for other in sheet.view.subviews where other !== rows && !other.isHidden && !(other is NSBox) {
            XCTAssertFalse(rows.frame.intersects(other.frame), "rows \(rows.frame) cover \(type(of: other)) \(other.frame)")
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
