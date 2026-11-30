// ReadTimeWriteTests+Classifiers.swift - A person's change in a classifier viewer writes nothing into the project (UX 6)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The read-time case makes each change with no row click, since a click starts the row's detail load. The NAO-MGS
// detail load once wrote the sample's BAM into the result, and the two classes below pin that it writes nothing. The
// kept view still holds a selected row, so the restore's own select is checked to write nothing.

import XCTest
@testable import LungfishApp
@testable import LungfishKit
@testable import LungfishNaoMgsUI
import LungfishTestSupport

extension ReadTimeWriteTests {
    /// With a person's change in each classifier kind (samples, a sort or grouping, a filter, a selected row and the
    /// divider), a switch away and back and the quit's capture and flush, every file of the project keeps its bytes and
    /// its date, and the view sits in the store outside the project (VS A4, UX 6). The restore selects the kept row
    /// and writes nothing.
    @MainActor
    func testAClassifierViewChangeASwitchAndAQuitWriteNothingIntoTheProject() async throws {
        let root = try TestTempDirectory.make(prefix: "ReadTimeWriteClassifiers")
        defer { TestTempDirectory.cleanup(root) }
        let project = try SafetyNetFiles.makeDirectory(root.appendingPathComponent("Views.lungfish", isDirectory: true))
        let drivers: [any ViewStateDriver] = ClassifierReadTimeDrivers.all
        var fixtures: [ViewSwitchFixture] = []
        for driver in drivers {
            let fixture = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: driver.kind), in: project)
            try driver.prepare(fixture)
            fixtures.append(fixture)
        }
        let other = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: "Status only"), in: project)
        let storeRoot = root.appendingPathComponent("view-memory", isDirectory: true)
        // The digest comes before the store reads the project, so a write by that read shows too.
        let before = try ProjectDigest(of: project)
        let store = ViewMemoryStore(root: storeRoot)
        store.loadProject(at: project)

        let harness = try ViewSwitchWindowHarness()
        harness.keepViews(in: store)
        for (driver, fixture) in zip(drivers, fixtures) {
            harness.select(fixture.item)
            let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { driver.isShown(in: harness) }
            XCTAssertTrue(shown, "\(driver.kind) did not show")
            try await driver.change(in: harness)
            let changed = try driver.read(in: harness)
            harness.select(other.item)
            let left = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { !driver.isShown(in: harness) }
            XCTAssertTrue(left, "\(driver.kind) stayed after the switch")
            harness.select(fixture.item)
            let back = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { driver.isShown(in: harness) }
            XCTAssertTrue(back, "\(driver.kind) did not show again")
            await driver.settle(in: harness)
            // NVD's divider is read where the overview shows it, as the open's detail is not shown again
            // (MANAGER-RULING-VS-CLASS-NVD-DIVIDER).
            let expected = try driver.readingAfterRestore(changed: changed, in: harness)
            XCTAssertEqual(try driver.read(in: harness), expected, "\(driver.kind): the view as left, its selected row too")
        }
        harness.split.viewerController.surfaceHost.captureActive()
        store.flushSynchronously()
        harness.close()

        let after = try ProjectDigest(of: project)
        XCTAssertEqual(after.entries, before.entries, "viewing, switching and the restore write nothing into the project (UX 6)")
        let kept = try FileManager.default.subpathsOfDirectory(atPath: storeRoot.path).filter { $0.hasSuffix(".json") }
        XCTAssertGreaterThanOrEqual(kept.count, drivers.count, "each view sits in the store: \(kept)")
        let layouts = UserDefaults.standard.dictionaryRepresentation().keys.filter {
            $0.hasPrefix("org.lungfish.metadata-column-layout.") && $0.contains(root.lastPathComponent)
        }
        XCTAssertEqual(layouts.sorted(), [], "a table wrote its column layout to the account's defaults")
    }
}

/// The classifier drivers of the read-time case, each making its change with no row click.
@MainActor
enum ClassifierReadTimeDrivers {
    static var all: [any ViewStateDriver] { [
        NaoMgsViewStateDriver(clicksARow: false), NvdViewStateDriver(clicksARow: false),
        TaxTriageViewStateDriver(clicksARow: false),
    ] }
}

// MARK: - The NAO-MGS detail load's write (older than view memory)

/// Shows the NAO-MGS result of the view-switch fixture in a test window and returns the viewer and the result folder.
@MainActor
private func showNaoMgsResult(
    in harness: ViewSwitchWindowHarness, project: URL
) async throws -> (viewer: NaoMgsResultViewController, result: URL) {
    let fixture = try await ViewSwitchFixtures.build(try ViewSwitchFixtures.kind(named: "NAO-MGS"), in: project)
    let result = try XCTUnwrap(fixture.item.url)
    let driver = NaoMgsViewStateDriver()
    harness.select(fixture.item)
    let shown = await waitUntil(budget: .lookup, pollInterval: .milliseconds(25)) { driver.isShown(in: harness) }
    XCTAssertTrue(shown, "NAO-MGS did not show")
    return (try XCTUnwrap(driver.viewer(in: harness)), result)
}

/// Clicks the first taxon of a NAO-MGS result whose sample BAM is missing, waits for the missing-file note and checks
/// that the click wrote nothing into the result (NAOMGS-VIEW-WRITES-BAM, ruling W2-ARCH R-2 fix (b)). At the base the
/// click fell back to `NaoMgsBamMaterializer.materializeAll`, which made `bams/` and, with samtools, the sample's BAM.
@MainActor
private func checkATaxonClickWritesNothing(prefix: String) async throws {
    let root = try TestTempDirectory.make(prefix: prefix)
    defer { TestTempDirectory.cleanup(root) }
    let project = try SafetyNetFiles.makeDirectory(root.appendingPathComponent("Views.lungfish", isDirectory: true))
    let harness = try ViewSwitchWindowHarness()
    defer { harness.close() }
    let (viewer, result) = try await showNaoMgsResult(in: harness, project: project)
    let bams = result.appendingPathComponent("bams", isDirectory: true)
    XCTAssertFalse(FileManager.default.fileExists(atPath: bams.path), "the result holds no bams folder before the click")
    let before = try ProjectDigest(of: result)

    viewer.testSelectTaxonomyRow(0)
    let noted = await waitUntil(budget: .lookup, pollInterval: .milliseconds(50)) {
        viewer.miniBAMNoteLabel?.stringValue.contains("is missing from this result") == true
    }
    let note = viewer.miniBAMNoteLabel?.stringValue ?? ""
    XCTAssertTrue(noted, "the click shows the missing-file note: \"\(note)\"")
    XCTAssertFalse(note.contains("could not rebuild"), "nothing tries to rebuild the file, so the note does not say so")
    XCTAssertFalse(FileManager.default.fileExists(atPath: bams.path), "a person's taxon click writes no bams folder")
    XCTAssertEqual(try ProjectDigest(of: result).entries, before.entries, "a display writes nothing into a result (UX 6)")
}

/// The stand-in of `NaoMgsDetailLoadWriteConformanceTests`, run with whatever tools the machine has: a person's taxon
/// click on a result with no `bams/` folder shows the missing-file note and writes nothing.
@MainActor
final class NaoMgsDetailLoadWriteTests: XCTestCase {
    func testAPersonsTaxonClickShowsTheMissingNoteAndWritesNothing() async throws {
        try await checkATaxonClickWritesNothing(prefix: "NaoMgsDetailLoadWrite")
    }
}

/// The same click with the managed samtools, which at the base let the fallback write `bams/<sample>.bam` and its
/// index into the result. Run it with `LUNGFISH_REQUIRE_TOOLS=1` so it cannot skip.
@MainActor
final class NaoMgsDetailLoadWriteConformanceTests: XCTestCase {
    func testAPersonsTaxonClickWritesNothingIntoTheResult() async throws {
        guard NaoMgsResultViewController.naomgsLocateSamtools() != nil else {
            if ProcessInfo.processInfo.environment["LUNGFISH_REQUIRE_TOOLS"] == "1" {
                XCTFail("LUNGFISH_REQUIRE_TOOLS=1 and the managed samtools is not installed")
                return
            }
            throw XCTSkip("needs the managed samtools; NaoMgsDetailLoadWriteTests is the stand-in")
        }
        try await checkATaxonClickWritesNothing(prefix: "NaoMgsDetailLoadWriteConformance")
    }

    /// The clicked sample has no BAM and another sample has one that no markdup has run on. At the base the click ran
    /// the materializer over every sample of the result, which marks duplicates in such a BAM in place and writes its
    /// index (ruling W2-ARCH R-2, the replaced-file route). Now the other sample's BAM keeps its bytes and gets no index.
    func testAClickOnAMissingBamLeavesAnotherSamplesBamAlone() async throws {
        guard NaoMgsResultViewController.naomgsLocateSamtools() != nil else {
            if ProcessInfo.processInfo.environment["LUNGFISH_REQUIRE_TOOLS"] == "1" {
                XCTFail("LUNGFISH_REQUIRE_TOOLS=1 and the managed samtools is not installed")
                return
            }
            throw XCTSkip("needs the managed samtools; NaoMgsDetailLoadWriteTests is the stand-in")
        }
        let root = try TestTempDirectory.make(prefix: "NaoMgsOtherSampleBam")
        defer { TestTempDirectory.cleanup(root) }
        let project = try SafetyNetFiles.makeDirectory(root.appendingPathComponent("Views.lungfish", isDirectory: true))
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let (viewer, result) = try await showNaoMgsResult(in: harness, project: project)
        let samples = viewer.testDisplayedTaxonOrder.compactMap { $0.split(separator: ":").first.map(String.init) }
        let clicked = try XCTUnwrap(samples.first, "the result shows a taxon row")
        let other = try XCTUnwrap(samples.first { $0 != clicked }, "the fixture result holds a second sample")
        let bams = result.appendingPathComponent("bams", isDirectory: true)
        try FileManager.default.createDirectory(at: bams, withIntermediateDirectories: true)
        let otherBAM = bams.appendingPathComponent("\(other).bam")
        try FileManager.default.copyItem(at: SafetyNetPaths.fixture("platform-headers/illumina-paired.bam"), to: otherBAM)
        let bytes = try Data(contentsOf: otherBAM)

        viewer.testSelectTaxonomyRow(0)
        let noted = await waitUntil(budget: .lookup, pollInterval: .milliseconds(50)) {
            viewer.miniBAMNoteLabel?.stringValue.contains("is missing from this result") == true
        }
        XCTAssertTrue(noted, "the click shows the missing-file note for \(clicked)")
        XCTAssertEqual(try Data(contentsOf: otherBAM), bytes, "the other sample's BAM keeps its bytes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: otherBAM.path + ".bai"), "no index is written beside it")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: bams.appendingPathComponent("\(clicked).bam").path),
            "no BAM is written for the clicked sample"
        )
    }
}
