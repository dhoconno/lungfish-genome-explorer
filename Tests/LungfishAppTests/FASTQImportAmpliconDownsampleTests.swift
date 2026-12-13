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
        let ont = configuration(platform: .oxfordNanopore, chosen: true).settingAmpliconDownsample(1000)
        XCTAssertEqual(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: ont),
                       expected(cap: 1000, platform: .ont))
        let detected = configuration(platform: .oxfordNanopore).settingAmpliconDownsample(1000)
        XCTAssertEqual(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: detected),
                       expected(cap: 1000), "the command reads the read headers")
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: try XCTUnwrap(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: ont)),
            outputTargetPath: "<derived>", pairingMode: nil
        )
        XCTAssertEqual(Array(invocation.arguments.prefix(2)), ["amplicon-downsample", bundle.path])
        XCTAssertTrue(invocation.arguments.joined(separator: " ").contains("--cap 1000"))
        XCTAssertTrue(invocation.arguments.joined(separator: " ").contains("--platform ont"))
    }

    // MARK: - The file route

    func testAGoodFileImportShowsTheBundleThenStartsOneDownsampleOnIt() {
        var events: [String] = []
        var launched: [FASTQOperationLaunchRequest] = []
        let finish = FASTQImportAmpliconDownsample.chaining(
            { result in events.append((try? result.get())?.lastPathComponent ?? "failed") },
            configuration: configuration().settingAmpliconDownsample(250),
            routeContext: nil,
            launch: { request, _ in events.append("downsample"); launched.append(request) }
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
            launch: { _, _ in launched += 1 }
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
        for run in [bundle, second] {
            XCTAssertTrue(FASTQImportAmpliconDownsample.launchAfterImport(
                bundle: run, configuration: config, routeContext: context, launch: { launched.append(($0, $1)) }
            ))
        }
        XCTAssertEqual(launched.map(\.0.inputURLs), [[bundle], [second]], "one operation for each new bundle")
        XCTAssertEqual(launched.first?.1?.projectURL, context.projectURL, "it runs in the import's window")

        let folder = URL(fileURLWithPath: "/p/Project.lungfish/ONT Demultiplexed FASTQs", isDirectory: true)
        XCTAssertFalse(FASTQImportAmpliconDownsample.launchAfterImport(
            bundle: folder, configuration: config, routeContext: context, launch: { _, _ in XCTFail("not a bundle") }
        ))
        XCTAssertFalse(FASTQImportAmpliconDownsample.launchAfterImport(
            bundle: bundle, configuration: configuration(), routeContext: context, launch: { _, _ in XCTFail("box off") }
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
}
