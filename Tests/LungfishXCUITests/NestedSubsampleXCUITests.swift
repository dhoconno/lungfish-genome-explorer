import AppKit
import XCTest

/// Lane L10, the app-driving test of the route move (SCOPE-AND-DELIVERY.md:104). A Subsample by Count of one sample
/// publishes its result in the sample's `derivatives/` folder, and the sidebar shows the result's row under the sample.
/// The project's `Analyses/` folder gets no bundle, since the old route for these operations is gone. Like
/// `DemuxDualAnchorXCUITests` the test reads the screen and the disk, finds each control by its label, and runs only on
/// the gate's candidate (`ReleaseAppSmokeRobot` skips without one). It launches with the account's tool store, because
/// the import after the run is the app's managed tools' work.
final class NestedSubsampleXCUITests: XCTestCase {
    private static let sampleName = "NEST-S1"
    private static let readTotal = 40
    private static let kept = 10

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    @MainActor
    func testASubsampleOfOneSampleShowsItsResultUnderTheSample() throws {
        let robot = try ReleaseAppSmokeRobot()
        let project = try ReleaseAppSmokeRobot.newProjectURL(named: "ReleaseNestedSubsample")
        // A teardown block and no `defer`, as `DemuxDualAnchorXCUITests` sets out: a failed test ends with an exception
        // that skips a Swift `defer`, and a copy left running keeps the gate from restoring the account's preferences.
        let app = robot.app
        addTeardownBlock {
            MainActor.assumeIsolated { app.terminate() }
            try? FileManager.default.removeItem(at: project.deletingLastPathComponent())
        }
        app.launchEnvironment["LUNGFISH_STORAGE_ROOT"] = DemuxDualAnchorFixture.accountToolRoot().path
        try robot.launch()
        guard dismissUpdateToolsSheet(robot, waiting: 15) else { return }
        try robot.openWritableProject(project) { try Self.addSample(to: $0) }
        ReleaseSmokeFixtures.openSidebarItem(containing: Self.sampleName, in: app)
        guard app.descendants(matching: .any)["fastq-dataset-view"].firstMatch.waitForExistence(timeout: 15) else {
            robot.failShowingScreen("The \(Self.sampleName) bundle shows no FASTQ dataset view")
            return
        }
        guard openSubsampleByCount(robot) else { return }
        let note = "The result appears under \(Self.sampleName) in the sidebar."
        let noteText = app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", note, note)).firstMatch
        guard noteText.waitForExistence(timeout: 10) else {
            robot.failShowingScreen("The dialog does not say \"\(note)\" in place of the output choice")
            return
        }
        guard setCount(robot, to: "\(Self.kept)"), run(robot) else { return }
        if !app.descendants(matching: .any)["operations-table"].firstMatch.waitForExistence(timeout: 3) {
            robot.menu("Operations", item: "Show Operations Panel")
        }
        let finished = NSPredicate(format: "identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
                                   "operations-detail-", "Done in", "Done in")
        guard app.staticTexts.matching(finished).firstMatch.waitForExistence(timeout: 180) else {
            robot.failShowingScreen("No Operations row finished with \"Done in\" within 180 s of Run")
            return
        }
        continueAfterFailure = true

        let sample = project.appendingPathComponent("\(Self.sampleName).lungfishfastq", isDirectory: true)
        let child = sample.appendingPathComponent("derivatives/subsampleCount.lungfishfastq", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: child.appendingPathComponent("derived.manifest.json").path),
                      "The result is published at \(child.path) with its manifest")
        let analyses = project.appendingPathComponent("Analyses", isDirectory: true)
        let analysesBundles = ((try? FileManager.default.contentsOfDirectory(atPath: analyses.path)) ?? [])
            .filter { $0.hasSuffix(".lungfishfastq") }
        XCTAssertEqual(analysesBundles, [], "Analyses/ gets no bundle from the run")

        let outline = app.outlines.firstMatch
        let sampleRow = outline.staticTexts.matching(
            NSPredicate(format: "label == %@ OR value == %@", Self.sampleName, Self.sampleName)
        ).firstMatch
        // The row states the count that ran (L10 UX B1), not the bare "Subsample by count".
        let childTitle = "Subsample \(Self.kept) reads"
        let childRow = outline.staticTexts.matching(
            NSPredicate(format: "label == %@ OR value == %@", childTitle, childTitle)
        ).firstMatch
        guard sampleRow.waitForExistence(timeout: 15), childRow.waitForExistence(timeout: 30) else {
            robot.failShowingScreen("The sidebar shows no \"\(childTitle)\" row with the \(Self.sampleName) row within 30 s of the run")
            return
        }
        XCTAssertGreaterThan(childRow.frame.minY, sampleRow.frame.minY, "The result's row sits below the sample's row")
        XCTAssertGreaterThan(childRow.frame.minX, sampleRow.frame.minX, "The result's row is indented under the sample")
    }

    /// `NEST-S1.lungfishfastq` with 40 reads of 60 bases.
    private static func addSample(to project: URL) throws {
        let bundle = project.appendingPathComponent("\(sampleName).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let bases = Array("ACGT")
        let text = (0..<readTotal).map { index -> String in
            let sequence = String((0..<60).map { bases[($0 + index) % 4] })
            return "@read\(index)\n\(sequence)\n+\n\(String(repeating: "I", count: 60))\n"
        }.joined()
        try text.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
    }

    /// The optional Update Tools sheet that a launch with the account's tool store can show, as
    /// `DemuxDualAnchorXCUITests` meets it: Later, or a failure when the update is required. On the main actor, as the
    /// robot is, like the test that calls it.
    @MainActor
    private func dismissUpdateToolsSheet(_ robot: ReleaseAppSmokeRobot, waiting seconds: TimeInterval) -> Bool {
        let app = robot.app
        let heading = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@",
                                                           "Update tools to", "Update tools to")).firstMatch
        guard heading.waitForExistence(timeout: seconds) else { return true }
        let later = app.buttons.matching(NSPredicate(format: "label == %@ OR title == %@", "Later", "Later")).firstMatch
        guard later.waitForExistence(timeout: 5) else {
            robot.failShowingScreen("The app asks for a required tool update and shows no Later button")
            return false
        }
        later.click()
        return heading.waitForNonExistence(timeout: 15)
    }

    /// Tools > Search & Subsetting > Subsample by Count… on the bundle selected in the sidebar.
    @MainActor
    private func openSubsampleByCount(_ robot: ReleaseAppSmokeRobot) -> Bool {
        let app = robot.app
        let tools = app.menuBars.menuBarItems["Tools"]
        guard tools.waitForExistence(timeout: 5) else { robot.failShowingScreen("The menu bar has no Tools menu"); return false }
        tools.click()
        let category = app.menuItems["Search & Subsetting"]
        guard category.waitForExistence(timeout: 5) else {
            robot.failShowingScreen("The Tools menu has no Search & Subsetting submenu")
            return false
        }
        category.click()
        let tool = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Subsample by Count")).firstMatch
        guard tool.waitForExistence(timeout: 5), tool.isEnabled else {
            robot.failShowingScreen("The Search & Subsetting submenu has no live Subsample by Count item")
            return false
        }
        tool.click()
        return true
    }

    /// The Count field, found to the right of its label, set and read back.
    @MainActor
    private func setCount(_ robot: ReleaseAppSmokeRobot, to text: String) -> Bool {
        let app = robot.app
        let title = app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", "Count", "Count")).firstMatch
        guard title.waitForExistence(timeout: 10) else { robot.failShowingScreen("The dialog shows no Count label"); return false }
        let anchor = title.frame
        guard let field = app.textFields.allElementsBoundByIndex
            .filter({ $0.exists && abs($0.frame.midY - anchor.midY) < max(anchor.height, 14) && $0.frame.minX >= anchor.maxX - 2 })
            .min(by: { $0.frame.minX < $1.frame.minX }) else {
            robot.failShowingScreen("The dialog shows no Count field")
            return false
        }
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
        field.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: [])
        let shown = String(describing: field.value ?? "")
        guard shown == text else { robot.failShowingScreen("The Count field reads \"\(shown)\" after \"\(text)\""); return false }
        return true
    }

    @MainActor
    private func run(_ robot: ReleaseAppSmokeRobot) -> Bool {
        let app = robot.app
        guard let run = robot.firstOf([app.sheets.buttons["Run"].firstMatch, app.dialogs.buttons["Run"].firstMatch,
                                       app.windows.buttons["Run"].firstMatch], timeout: 10, hittable: true) else {
            robot.failShowingScreen("The dialog shows no Run button")
            return false
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: run)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed, "Run is live")
        run.click()
        return true
    }
}
