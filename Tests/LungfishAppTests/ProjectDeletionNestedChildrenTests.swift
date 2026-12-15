// ProjectDeletionNestedChildrenTests.swift - The Trash preview lists the results stored inside a bundle
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishOperations

/// Pins the L11 rule. A derived bundle that sits inside a selected bundle, in `derivatives/` or a demultiplex run
/// folder at any depth, goes to the Trash with it. The plan lists it as a nested result, apart from the outside items
/// that point at the selection, and the confirmation shows both blocks.
final class ProjectDeletionNestedChildrenTests: XCTestCase {
    private var tempDir: URL!
    private var projectURL: URL!

    private let ampliconTitle = "Up to 1,000 read pairs per amplicon"

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProjectDeletionNestedChildrenTests-\(UUID().uuidString)", isDirectory: true)
        projectURL = tempDir.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: projectURL, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - The plan

    func testAmpliconChildOfASampleIsNestedAndNotADependent() throws {
        let sample = try makeBundle("Sample.lungfishfastq")
        let child = try makeDerivedBundle(
            in: sample.appendingPathComponent("derivatives", isDirectory: true),
            named: "amplicon-cap-n1000.lungfishfastq",
            operation: ampliconOperation()
        )

        let impact = ProjectDeletionPlanner(fileManager: .default).impact(ofDeleting: [sample], in: projectURL)

        XCTAssertEqual(impact.nestedResults.map(\.url.standardizedFileURL), [child.standardizedFileURL])
        XCTAssertEqual(impact.nestedResults.map(\.title), [ampliconTitle])
        XCTAssertEqual(impact.nestedResults.map(\.containerName), ["Sample"])
        XCTAssertTrue(impact.hasNestedResults)
        XCTAssertTrue(impact.dependentURLs.isEmpty, "A result stored inside the selection is not an outside dependent.")
        XCTAssertFalse(impact.hasDependents)
        XCTAssertEqual(impact.urlsForCascadingDeletion.map(\.standardizedFileURL), [sample.standardizedFileURL])
    }

    func testDemultiplexRunListsEveryBarcodeAsNestedAtAnyDepthAndRunOrder() throws {
        let run = try makeBundle("Run.lungfishfastq")
        let barcodes = ["barcode01", "barcode02", "barcode10"]
        for name in barcodes {
            _ = try makeDerivedBundle(
                in: run.appendingPathComponent("demux", isDirectory: true),
                named: "\(name).lungfishfastq",
                operation: FASTQDerivativeOperation(kind: .subsampleCount, count: 100),
                payload: .demuxedVirtual(barcodeID: name, readIDListFilename: "read-ids.txt", previewFilename: "preview.fastq")
            )
        }
        // A result of a barcode is one level deeper, and a later run lives in its own folder.
        let barcodeURL = run.appendingPathComponent("demux/barcode02.lungfishfastq", isDirectory: true)
        _ = try makeDerivedBundle(
            in: barcodeURL.appendingPathComponent("derivatives", isDirectory: true),
            named: "amplicon-cap-n1000.lungfishfastq",
            operation: ampliconOperation()
        )
        _ = try makeDerivedBundle(
            in: run.appendingPathComponent("demux-2", isDirectory: true),
            named: "barcode01.lungfishfastq",
            operation: FASTQDerivativeOperation(kind: .subsampleCount, count: 100)
        )

        let impact = ProjectDeletionPlanner(fileManager: .default).impact(ofDeleting: [run], in: projectURL)

        XCTAssertEqual(
            impact.nestedResults.map(\.title),
            ["barcode01", "barcode02", ampliconTitle, "barcode10", "barcode01 (demux-2)"]
        )
        XCTAssertEqual(Set(impact.nestedResults.map(\.containerName)), ["Run"])
        XCTAssertTrue(impact.dependentURLs.isEmpty)
        XCTAssertEqual(impact.urlsForCascadingDeletion.map(\.standardizedFileURL), [run.standardizedFileURL])
    }

    func testNestedResultsStayApartFromTheOutsideItemsThatPointAtTheSelection() throws {
        let sample = try makeBundle("Sample.lungfishfastq")
        _ = try makeDerivedBundle(
            in: sample.appendingPathComponent("derivatives", isDirectory: true),
            named: "amplicon-cap-n1000.lungfishfastq",
            operation: ampliconOperation()
        )
        let outsideChild = projectURL.appendingPathComponent("outside.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideChild, withIntermediateDirectories: true)
        try """
        {"parentBundleRelativePath": "../Sample.lungfishfastq", "rootBundleRelativePath": "../Sample.lungfishfastq"}
        """.write(to: outsideChild.appendingPathComponent("derived.manifest.json"), atomically: true, encoding: .utf8)
        let analysis = projectURL.appendingPathComponent("Analyses/mapping-1", isDirectory: true)
        try FileManager.default.createDirectory(at: analysis, withIntermediateDirectories: true)
        try """
        {"inputs":["\(sample.path)"],"tool":"minimap2"}
        """.write(to: analysis.appendingPathComponent("mapping-result.json"), atomically: true, encoding: .utf8)

        let impact = ProjectDeletionPlanner(fileManager: .default).impact(ofDeleting: [sample], in: projectURL)

        XCTAssertEqual(
            Set(impact.dependentURLs.map(\.standardizedFileURL)),
            Set([outsideChild, analysis].map(\.standardizedFileURL))
        )
        XCTAssertEqual(impact.nestedResults.map(\.title), [ampliconTitle])
        let dependentPaths = Set(impact.dependentURLs.map(\.standardizedFileURL.path))
        for result in impact.nestedResults {
            XCTAssertFalse(dependentPaths.contains(result.url.standardizedFileURL.path))
        }
    }

    func testAResultThatIsSelectedTooIsNotListedAgainAndAnOwnManifestIsNeverNested() throws {
        let sample = try makeBundle("Sample.lungfishfastq")
        let derivatives = sample.appendingPathComponent("derivatives", isDirectory: true)
        let first = try makeDerivedBundle(in: derivatives, named: "a.lungfishfastq", operation: ampliconOperation(cap: 500))
        _ = try makeDerivedBundle(in: derivatives, named: "b.lungfishfastq", operation: ampliconOperation())

        let planner = ProjectDeletionPlanner(fileManager: .default)
        let both = planner.impact(ofDeleting: [sample, first], in: projectURL)
        XCTAssertEqual(both.nestedResults.map(\.title), [ampliconTitle], "Only the result nobody selected is listed.")

        let alone = planner.impact(ofDeleting: [first], in: projectURL)
        XCTAssertTrue(alone.nestedResults.isEmpty, "The selected bundle's own derived.manifest.json is not a nested result.")
    }

    func testASelectedResultNamesItselfByItsSidebarTitleInTheNestedHeading() throws {
        let sample = try makeBundle("Sample.lungfishfastq")
        let trimmed = try makeDerivedBundle(
            in: sample.appendingPathComponent("derivatives", isDirectory: true),
            named: "trim.lungfishfastq",
            operation: FASTQDerivativeOperation(kind: .subsampleCount, count: 100)
        )
        _ = try makeDerivedBundle(
            in: trimmed.appendingPathComponent("derivatives", isDirectory: true),
            named: "amplicon-cap-n1000.lungfishfastq",
            operation: ampliconOperation()
        )

        let impact = ProjectDeletionPlanner(fileManager: .default).impact(ofDeleting: [trimmed], in: projectURL)

        XCTAssertEqual(impact.nestedResults.map(\.title), [ampliconTitle])
        XCTAssertEqual(
            impact.nestedResults.map(\.containerName),
            ["Subsample 100 reads"],
            "The heading names the row the person selected, as the sidebar shows it, not its folder."
        )
    }

    func testReadBundleAtTheTopOfASampleIsListedAsNested() throws {
        let sample = try makeBundle("Sample.lungfishfastq")
        let extracted = sample.appendingPathComponent("Escherichia coli reads.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)

        let impact = ProjectDeletionPlanner(fileManager: .default).impact(ofDeleting: [sample], in: projectURL)

        XCTAssertEqual(impact.nestedResults.map(\.title), ["Escherichia coli reads"])
        XCTAssertEqual(impact.nestedResults.map(\.url.standardizedFileURL), [extracted.standardizedFileURL])
        XCTAssertTrue(impact.dependentURLs.isEmpty)
    }

    func testFoldersWithoutAManifestAndBundlesWithoutResultsListNothing() throws {
        let sample = try makeBundle("Sample.lungfishfastq")
        try FileManager.default.createDirectory(
            at: sample.appendingPathComponent("derivatives/notes", isDirectory: true),
            withIntermediateDirectories: true
        )
        let plain = try makeBundle("Plain.lungfishfastq")

        let impact = ProjectDeletionPlanner(fileManager: .default).impact(ofDeleting: [sample, plain], in: projectURL)

        XCTAssertTrue(impact.nestedResults.isEmpty)
        XCTAssertFalse(impact.hasNestedResults)
    }

    // MARK: - The words

    func testConfirmationKeepsItsWordsWhenNothingIsNested() {
        let sample = projectURL.appendingPathComponent("Sample.lungfishfastq", isDirectory: true)
        let one = ProjectDeletionConfirmationText(
            selectedTitles: ["Sample"],
            impact: ProjectDeletionImpact(selectedURLs: [sample], dependentURLs: []),
            projectURL: projectURL
        )
        XCTAssertEqual(one.messageText, "Move to Trash")
        XCTAssertEqual(one.informativeText, "Are you sure you want to move \"Sample\" to the Trash?")
        XCTAssertNil(one.dependents)

        let two = ProjectDeletionConfirmationText(selectedTitles: ["A", "B"], impact: nil, projectURL: projectURL)
        XCTAssertEqual(two.messageText, "Move to Trash")
        XCTAssertEqual(two.informativeText, "Are you sure you want to move 2 items to the Trash?")
    }

    func testPlainConfirmationAddsTheNestedBlockAfterItsQuestion() {
        let confirmation = ProjectDeletionConfirmationText(
            selectedTitles: ["Sample"],
            impact: impact(nested: [nestedResult(ampliconTitle)]),
            projectURL: projectURL
        )

        XCTAssertEqual(confirmation.messageText, "Move to Trash")
        XCTAssertEqual(
            confirmation.informativeText,
            """
            Are you sure you want to move "Sample" to the Trash?

            This result is stored inside “Sample” and goes to the Trash with it:
            \(ampliconTitle)
            """
        )
    }

    func testDependentsKeepTheirOwnBlockAndTheNestedBlockFollowsIt() {
        let analysis = projectURL.appendingPathComponent("Analyses/mapping-1", isDirectory: true)
        let confirmation = ProjectDeletionConfirmationText(
            selectedTitles: ["Sample"],
            impact: impact(dependents: [analysis], nested: [nestedResult(ampliconTitle)]),
            projectURL: projectURL
        )

        XCTAssertEqual(confirmation.messageText, "Move Items With Dependencies to Trash?")
        XCTAssertEqual(
            confirmation.informativeText,
            """
            Moving "Sample" to the Trash will break provenance for 1 dependent project item.

            Dependent items:
            mapping-1

            This result is stored inside “Sample” and goes to the Trash with it:
            \(ampliconTitle)
            """
        )
        XCTAssertEqual(confirmation.dependents?.count, 1)
        XCTAssertEqual(confirmation.dependents?.isTruncated, false)
    }

    func testNestedListShowsTheFirstTenAndCountsTheRest() {
        func text(forResults count: Int) -> [String] {
            let titles = (1...count).map { "barcode\(String(format: "%02d", $0))" }
            return ProjectDeletionConfirmationText(
                selectedTitles: ["Run"],
                impact: impact(nested: titles.map { nestedResult($0, container: "Run") }),
                projectURL: projectURL
            ).informativeText.components(separatedBy: "\n")
        }

        let fourteen = text(forResults: 14)
        XCTAssertEqual(fourteen.suffix(12).first, "These results are stored inside “Run” and go to the Trash with it:")
        XCTAssertEqual(Array(fourteen.suffix(11)), (1...10).map { "barcode\(String(format: "%02d", $0))" } + ["and 4 more."])

        let ten = text(forResults: 10)
        XCTAssertEqual(ten.last, "barcode10", "Exactly ten results need no overflow line.")
        XCTAssertFalse(ten.contains { $0.hasPrefix("and ") })

        XCTAssertEqual(text(forResults: 11).last, "and 1 more.")
    }

    func testSeveralSelectedBundlesEachNameTheBundleThatHoldsTheirResults() {
        let confirmation = ProjectDeletionConfirmationText(
            selectedTitles: ["A", "B"],
            impact: impact(nested: [
                nestedResult("barcode01", container: "A"),
                nestedResult("barcode02", container: "A"),
                nestedResult(ampliconTitle, container: "B"),
            ]),
            projectURL: projectURL
        )

        XCTAssertEqual(
            confirmation.informativeText,
            """
            Are you sure you want to move 2 items to the Trash?

            These results are stored inside “A” and go to the Trash with it:
            barcode01
            barcode02
            This result is stored inside “B” and goes to the Trash with it:
            \(ampliconTitle)
            """
        )
    }

    func testABundleWhoseOtherResultsFallPastTheCapKeepsThePluralHeading() {
        let heldByA = (1...9).map { nestedResult("barcode\($0)", container: "A") }
        let heldByB = [nestedResult("barcode10", container: "B"), nestedResult("barcode11", container: "B")]
        let confirmation = ProjectDeletionConfirmationText(
            selectedTitles: ["A", "B"],
            impact: impact(nested: heldByA + heldByB),
            projectURL: projectURL
        )

        var expected = [
            "Are you sure you want to move 2 items to the Trash?",
            "",
            "These results are stored inside “A” and go to the Trash with it:",
        ]
        expected += (1...9).map { "barcode\($0)" }
        expected += [
            "These results are stored inside “B” and go to the Trash with it:",
            "barcode10",
            "and 1 more.",
        ]
        XCTAssertEqual(
            confirmation.informativeText,
            expected.joined(separator: "\n"),
            "Bundle B holds two results and only one shows, so its heading stays plural."
        )
    }

    func testNestedPresentationReportsItsCountAndOverflow() {
        let results = (1...12).map { nestedResult("barcode\($0)") }
        let presentation = ProjectDeletionNestedResultsPresentation(nestedResults: results)

        XCTAssertEqual(presentation.previewLimit, 10)
        XCTAssertEqual(presentation.count, 12)
        XCTAssertTrue(presentation.isTruncated)
        XCTAssertEqual(presentation.overflowLine, "and 2 more.")
        XCTAssertNil(ProjectDeletionNestedResultsPresentation(nestedResults: []).blockText)
    }

    // MARK: - Fixtures

    private func makeBundle(_ name: String) throws -> URL {
        let url = projectURL.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try "@r1\nACGT\n+\n!!!!\n".write(to: url.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        return url
    }

    private func makeDerivedBundle(
        in parent: URL,
        named name: String,
        operation: FASTQDerivativeOperation,
        payload: FASTQDerivativePayload = .subset(readIDListFilename: "read-ids.txt")
    ) throws -> URL {
        let bundle = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let manifest = FASTQDerivedBundleManifest(
            name: bundle.deletingPathExtension().lastPathComponent,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            parentBundleRelativePath: "../..",
            rootBundleRelativePath: "../..",
            rootFASTQFilename: "reads.fastq",
            payload: payload,
            lineage: [],
            operation: operation,
            cachedStatistics: .empty,
            pairingMode: .singleEnd
        )
        try FASTQBundle.saveDerivedManifest(manifest, in: bundle)
        return bundle
    }

    private func ampliconOperation(cap: Int = 1000) -> FASTQDerivativeOperation {
        let parameters = FASTQAmpliconDownsampleParameters(
            cap: cap, unit: .pair, platform: "illumina", route: "primer-bed", floor: "quality", minMeanQuality: 20,
            keyName: "amplicon-unit-key-v1", inputUnits: 120_000, keptUnits: 61_000, amplicons: 96, ampliconsUnderCap: 12
        )
        return FASTQDerivativeOperation.ampliconDownsample(parameters, seed: 7, toolVersion: nil, toolCommand: nil)
    }

    private func nestedResult(_ title: String, container: String = "Sample") -> ProjectDeletionNestedResult {
        let containerURL = projectURL.appendingPathComponent("\(container).lungfishfastq", isDirectory: true)
        return ProjectDeletionNestedResult(
            containerURL: containerURL,
            containerName: container,
            url: containerURL.appendingPathComponent("derivatives/\(title).lungfishfastq", isDirectory: true),
            title: title
        )
    }

    private func impact(
        dependents: [URL] = [],
        nested: [ProjectDeletionNestedResult]
    ) -> ProjectDeletionImpact {
        ProjectDeletionImpact(
            selectedURLs: [projectURL.appendingPathComponent("Sample.lungfishfastq", isDirectory: true)],
            dependentURLs: dependents,
            nestedResults: nested
        )
    }
}
