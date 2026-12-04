// ClassifierCLIOverlayGateTests.swift - A classifier's overlay draws only over the item the run is about
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GitHub issue 38 (lane GH38, rows 1 and 3). The CLI route shows each progress line of a run on the viewer's
// overlay. It used to show the line over whatever the viewport showed, so a person who selected another item
// while Kraken2 ran saw the spinner and "Running Kraken2..." over that item. Each test starts a run through the
// route with a stand-in `lungfish-cli`, as ClassifierCLIRouteRowTests does, in a split view controller whose
// display request names the item the viewport shows. The stand-in holds until the test says what to print next.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishTestSupport
@testable import LungfishWorkflow

@MainActor
final class ClassifierCLIOverlayGateTests: XCTestCase {
    private var root: URL!
    private var rowIDs: [UUID] = []

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "classifier-overlay-gate")
        OperationCenter.useTemporaryFailureReportsForTesting()
    }

    override func tearDown() async throws {
        rowIDs.forEach { OperationCenter.shared.clearItem(id: $0) }
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    // MARK: - Row 1, the lines of a run

    /// While the viewport shows the run's input, a line shows on the overlay. After a person selects another
    /// item, the next lines still reach the row (its log) and never the overlay.
    func testALineAfterTheViewportLeftTheRunsInputReachesTheRowButNotTheOverlay() async throws {
        let made = try ClassifierRouteFixtures.makeProject(in: root)
        let configs = [kraken2Config(inputs: made.inputs)]
        let launch = try XCTUnwrap(ClassifierCLIRouteLaunch.kraken2(configs: configs, projectURL: made.project))
        let transcript = await ClassifierRouteFixtures.transcript(
            of: StandInClassifierTool(tool: .kraken2, units: [("reads", .complete)], layout: .singleFolder),
            project: made.project,
            inputs: made.inputs,
            arguments: launch.arguments
        )
        // The lines that make an overlay, with the words each shows.
        var rows = CLIClassifierRowEvents(tool: launch.tool, sampleIDs: launch.sampleIDs)
        let decoder = CLIEventLineDecoder()
        var collected: [(index: Int, words: String)] = []
        for (index, line) in transcript.lines.enumerated() {
            if let event = try decoder.decode(line: line), let words = rows.effects(of: event).overlay {
                collected.append((index, words))
            }
        }
        let overlays = collected
        XCTAssertGreaterThanOrEqual(overlays.count, 3, "the captured run has too few overlay lines to play")
        guard overlays.count >= 3 else { return }

        let switched = root.appendingPathComponent("switched")
        let cli = try standInCLI(
            trap: "/bin/cat \"$LAST\"; exit 125",
            body: """
            /bin/cat "$HEAD"
            while [ ! -f '\(switched.path)' ]; do /bin/sleep 0.05; done
            /bin/cat "$LATER"
            while :; do /bin/sleep 0.05; done
            """,
            files: [
                "HEAD": Array(transcript.lines[...overlays[0].index]),
                "LATER": Array(transcript.lines[(overlays[0].index + 1)...overlays[2].index]),
                "LAST": [#"{"error":"Kraken2 was cancelled.","event":"failed","schemaVersion":2}"#],
            ]
        )
        let (split, window) = makeSplit()
        defer { close(window) }
        let viewer: ViewerViewController = split.viewerController
        // The viewport shows the run's input, as it does when a person starts the run from that item.
        split.beginDisplayRequest(identity: split.contentSelectionIdentity(url: made.inputs[0], kind: "fastqBundle"))
        let delegate = makeAppDelegateWithTemporaryState()

        let existing = Set(OperationCenter.shared.items.map(\.id))
        delegate.runClassificationThroughCLI(
            configs: configs,
            viewerController: viewer,
            routeContext: OperationRouteContext(projectURL: made.project, windowStateScopeID: nil),
            cliURLOverride: cli
        )
        let row = try XCTUnwrap(OperationCenter.shared.items.first { !existing.contains($0.id) })
        rowIDs.append(row.id)

        // While the viewport shows the input, the line shows, as it always did.
        let shown = await waitUntil(timeout: .seconds(30)) {
            !viewer.progressOverlay.isHidden && viewer.progressOverlay.message == overlays[0].words
        }
        XCTAssertTrue(shown, "the first line never reached the overlay while the viewport showed the run's input")

        // A person selects a reference. The first line's overlay goes by hand here, so this test reads only the
        // lines that follow (the transition's own hide is pinned by ProgressOverlayTransitionTests).
        split.beginDisplayRequest(
            identity: split.contentSelectionIdentity(
                url: made.project.appendingPathComponent("Reference.lungfishref"),
                kind: "referenceBundle"
            )
        )
        viewer.hideProgress()
        FileManager.default.createFile(atPath: switched.path, contents: nil)

        // The row takes the later lines. The log shows the last of them only after the line before it went through
        // the overlay's gate, because one run hands its lines to the main actor in order.
        let took = await waitUntil(timeout: .seconds(30)) { self.loggedLines(of: row.id).contains("info: \(overlays[2].words)") }
        XCTAssertTrue(took, "the row never took the lines after the viewport moved")
        XCTAssertTrue(
            viewer.progressOverlay.isHidden,
            "a line after the viewport left the run's input showed the overlay with '\(viewer.progressOverlay.message)'"
        )

        OperationCenter.shared.cancel(id: row.id)
        let finished = await waitUntil(timeout: .seconds(30)) { self.item(row.id).map { !$0.state.isActive } ?? true }
        XCTAssertTrue(finished, "the cancelled run did not end")
    }

    /// GH38 review SF2, the lane's decision 1 (no latch): once the viewport is back on the run's input, the next line shows
    /// again, and nothing shows at the moment of return. A pin, since it holds at the lane head. If `ContentSelectionIdentity`
    /// stopped comparing equal on return (it includes `windowID` and `resultID`), the overlay would never come back and every
    /// other test here would stay green. The run is the one of the test above, which leaves for a reference and never returns.
    func testALineAfterTheViewportReturnedToTheRunsInputShowsTheOverlayAgain() async throws {
        let made = try ClassifierRouteFixtures.makeProject(in: root)
        let configs = [kraken2Config(inputs: made.inputs)]
        let launch = try XCTUnwrap(ClassifierCLIRouteLaunch.kraken2(configs: configs, projectURL: made.project))
        let transcript = await ClassifierRouteFixtures.transcript(
            of: StandInClassifierTool(tool: .kraken2, units: [("reads", .complete)], layout: .singleFolder),
            project: made.project,
            inputs: made.inputs,
            arguments: launch.arguments
        )
        var rows = CLIClassifierRowEvents(tool: launch.tool, sampleIDs: launch.sampleIDs)
        let decoder = CLIEventLineDecoder()
        var collected: [(index: Int, words: String)] = []
        for (index, line) in transcript.lines.enumerated() {
            if let event = try decoder.decode(line: line), let words = rows.effects(of: event).overlay {
                collected.append((index, words))
            }
        }
        let overlays = collected
        XCTAssertGreaterThanOrEqual(overlays.count, 3, "the captured run has too few overlay lines to play")
        guard overlays.count >= 3 else { return }

        let switched = root.appendingPathComponent("switched")
        let cli = try standInCLI(
            trap: "/bin/cat \"$LAST\"; exit 125",
            body: """
            /bin/cat "$HEAD"
            while [ ! -f '\(switched.path)' ]; do /bin/sleep 0.05; done
            /bin/cat "$LATER"
            while :; do /bin/sleep 0.05; done
            """,
            files: [
                "HEAD": Array(transcript.lines[...overlays[0].index]),
                "LATER": Array(transcript.lines[(overlays[0].index + 1)...overlays[2].index]),
                "LAST": [#"{"error":"Kraken2 was cancelled.","event":"failed","schemaVersion":2}"#],
            ]
        )
        let (split, window) = makeSplit()
        defer { close(window) }
        let viewer: ViewerViewController = split.viewerController
        // The viewport shows the run's input, and the same identity is the one the person returns to.
        let input = split.contentSelectionIdentity(url: made.inputs[0], kind: "fastqBundle")
        split.beginDisplayRequest(identity: input)
        let delegate = makeAppDelegateWithTemporaryState()

        let existing = Set(OperationCenter.shared.items.map(\.id))
        delegate.runClassificationThroughCLI(
            configs: configs,
            viewerController: viewer,
            routeContext: OperationRouteContext(projectURL: made.project, windowStateScopeID: nil),
            cliURLOverride: cli
        )
        let row = try XCTUnwrap(OperationCenter.shared.items.first { !existing.contains($0.id) })
        rowIDs.append(row.id)

        let shown = await waitUntil(timeout: .seconds(30)) {
            !viewer.progressOverlay.isHidden && viewer.progressOverlay.message == overlays[0].words
        }
        XCTAssertTrue(shown, "the first line never reached the overlay while the viewport showed the run's input")

        // A person selects a reference, and the first line's overlay goes by hand, as in the test above.
        split.beginDisplayRequest(
            identity: split.contentSelectionIdentity(
                url: made.project.appendingPathComponent("Reference.lungfishref"),
                kind: "referenceBundle"
            )
        )
        viewer.hideProgress()
        // Then back to the run's input. Nothing shows at the moment of return, and the next line shows again.
        split.beginDisplayRequest(identity: input)
        XCTAssertTrue(viewer.progressOverlay.isHidden, "nothing shows at the moment of return")
        FileManager.default.createFile(atPath: switched.path, contents: nil)

        let shownAgain = await waitUntil(timeout: .seconds(30)) {
            !viewer.progressOverlay.isHidden && viewer.progressOverlay.message == overlays[2].words
        }
        XCTAssertTrue(shownAgain, "the line after the return never reached the overlay")

        OperationCenter.shared.cancel(id: row.id)
        let finished = await waitUntil(timeout: .seconds(30)) { self.item(row.id).map { !$0.state.isActive } ?? true }
        XCTAssertTrue(finished, "the cancelled run did not end")
    }

    // MARK: - Row 3, the TaxTriage cancel line

    /// Pin. A TaxTriage row that is cancelling reads `Cancelling...` on the overlay while the viewport still shows
    /// the run's input.
    func testTheTaxTriageCancellingLineShowsWhileTheViewportShowsTheRunsInput() async throws {
        let words = try await overlayWordsAfterCancellingATaxTriageRun(viewportLeavesTheInput: false)
        XCTAssertEqual(words, "Cancelling...")
    }

    /// The cancel line takes the same gate as the run's own lines. After a person selects another item, the
    /// overlay stays hidden through the grace of the cancel, and the row still reads `Cancelling...`.
    func testTheTaxTriageCancellingLineDoesNotShowOverAnotherItem() async throws {
        let words = try await overlayWordsAfterCancellingATaxTriageRun(viewportLeavesTheInput: true)
        XCTAssertNil(words, "the cancel of a TaxTriage run showed '\(words ?? "")' over another item")
    }

    /// Starts a TaxTriage-shaped run that holds through the grace of a cancel, cancels it, and returns what the
    /// overlay shows once the cancel reached the command, nil when it is hidden.
    private func overlayWordsAfterCancellingATaxTriageRun(viewportLeavesTheInput: Bool) async throws -> String? {
        let made = try ClassifierRouteFixtures.makeProject(in: root)
        let launch = ClassifierCLIRouteLaunch(
            tool: .taxTriage,
            arguments: ["taxtriage", "run", "--format", "json"],
            title: "TaxTriage overlay gate",
            firstDetail: "Starting TaxTriage...",
            sampleIDs: ["sample"],
            extractsReads: false
        )
        let ready = root.appendingPathComponent("ready-\(UUID().uuidString)")
        let terminated = root.appendingPathComponent("terminated-\(UUID().uuidString)")
        let released = root.appendingPathComponent("released-\(UUID().uuidString)")
        let cli = try standInCLI(
            trap: """
            /usr/bin/touch '\(terminated.path)'
            while [ ! -f '\(released.path)' ]; do /bin/sleep 0.05; done
            /bin/cat "$LAST"; exit 125
            """,
            body: """
            /usr/bin/touch '\(ready.path)'
            while :; do /bin/sleep 0.05; done
            """,
            files: ["LAST": [#"{"error":"TaxTriage was cancelled.","event":"failed","schemaVersion":2}"#]]
        )
        let (split, window) = makeSplit()
        defer { close(window) }
        let viewer: ViewerViewController = split.viewerController
        split.beginDisplayRequest(identity: split.contentSelectionIdentity(url: made.inputs[0], kind: "fastqBundle"))
        let delegate = makeAppDelegateWithTemporaryState()

        let existing = Set(OperationCenter.shared.items.map(\.id))
        delegate.runClassifierThroughCLI(
            launch,
            viewerController: viewer,
            routeContext: OperationRouteContext(projectURL: made.project, windowStateScopeID: nil),
            cliURLOverride: cli
        )
        let row = try XCTUnwrap(OperationCenter.shared.items.first { !existing.contains($0.id) })
        rowIDs.append(row.id)
        let running = await waitUntil(timeout: .seconds(30)) { FileManager.default.fileExists(atPath: ready.path) }
        XCTAssertTrue(running, "the stand-in command never started")

        if viewportLeavesTheInput {
            split.beginDisplayRequest(
                identity: split.contentSelectionIdentity(
                    url: made.project.appendingPathComponent("Reference.lungfishref"),
                    kind: "referenceBundle"
                )
            )
            viewer.hideProgress()
        }
        OperationCenter.shared.cancel(id: row.id)
        // The cancel callback hands the overlay's line to the main actor and then signals the command, and the
        // command touches `terminated` from its handler, so every main actor job that runs after the test sees
        // the file runs after that line was handled.
        let reached = await waitUntil(timeout: .seconds(30)) { FileManager.default.fileExists(atPath: terminated.path) }
        XCTAssertTrue(reached, "the cancel never reached the stand-in command")
        let words = viewer.progressOverlay.isHidden ? nil : viewer.progressOverlay.message
        XCTAssertEqual(item(row.id)?.detail, "Cancelling...", "the row reads the cancel whatever the overlay shows")

        FileManager.default.createFile(atPath: released.path, contents: nil)
        let finished = await waitUntil(timeout: .seconds(30)) { self.item(row.id).map { !$0.state.isActive } ?? true }
        XCTAssertTrue(finished, "the cancelled run did not end")
        return words
    }

    // MARK: - RUN-END-HIDES-OTHER-ITEM-PROGRESS (lane W3B-1 of backlog zero wave 3)

    /// The end of a run leaves the overlay that the item the person moved to put up for its own load. The run here
    /// fails, and its end used to hide that overlay, as a finish and a cancel did.
    func testTheEndOfARunLeavesTheOverlayOfTheItemThePersonMovedTo() async throws {
        let made = try ClassifierRouteFixtures.makeProject(in: root)
        let launch = ClassifierCLIRouteLaunch(
            tool: .taxTriage,
            arguments: ["taxtriage", "run", "--format", "json"],
            title: "TaxTriage run end",
            firstDetail: "Starting TaxTriage...",
            sampleIDs: ["sample"],
            extractsReads: false
        )
        let ready = root.appendingPathComponent("ready-\(UUID().uuidString)")
        let released = root.appendingPathComponent("released-\(UUID().uuidString)")
        let cli = try standInCLI(
            trap: "/bin/cat \"$LAST\"; exit 125",
            body: """
            /usr/bin/touch '\(ready.path)'
            while [ ! -f '\(released.path)' ]; do /bin/sleep 0.05; done
            /bin/cat "$LAST"; exit 64
            """,
            files: ["LAST": [#"{"error":"TaxTriage failed.","event":"failed","schemaVersion":2}"#]]
        )
        let (split, window) = makeSplit()
        defer { close(window) }
        let viewer: ViewerViewController = split.viewerController
        split.beginDisplayRequest(identity: split.contentSelectionIdentity(url: made.inputs[0], kind: "fastqBundle"))
        let delegate = makeAppDelegateWithTemporaryState()

        let existing = Set(OperationCenter.shared.items.map(\.id))
        delegate.runClassifierThroughCLI(
            launch,
            viewerController: viewer,
            routeContext: OperationRouteContext(projectURL: made.project, windowStateScopeID: nil),
            cliURLOverride: cli
        )
        let row = try XCTUnwrap(OperationCenter.shared.items.first { !existing.contains($0.id) })
        rowIDs.append(row.id)
        let running = await waitUntil(timeout: .seconds(30)) { FileManager.default.fileExists(atPath: ready.path) }
        XCTAssertTrue(running, "the stand-in command never started")

        // The person selects a reference, and the reference's own load puts up its overlay.
        split.beginDisplayRequest(
            identity: split.contentSelectionIdentity(
                url: made.project.appendingPathComponent("Reference.lungfishref"),
                kind: "referenceBundle"
            )
        )
        viewer.showProgress("Loading Reference")
        FileManager.default.createFile(atPath: released.path, contents: nil)

        let ended = await waitUntil(timeout: .seconds(30)) { self.item(row.id).map { !$0.state.isActive } ?? true }
        XCTAssertTrue(ended, "the run never ended")
        XCTAssertFalse(viewer.progressOverlay.isHidden, "the end of a run that started on its input hid the reference's overlay")
        XCTAssertEqual(viewer.progressOverlay.message, "Loading Reference")
    }

    // MARK: - Helpers

    /// A shell script in place of `lungfish-cli`. `files` are written beside it and named in the script by their keys
    /// as shell variables, one line a file entry. `trap` runs on SIGTERM and `body` runs otherwise.
    private func standInCLI(trap: String, body: String, files: [String: [String]]) throws -> URL {
        let tag = UUID().uuidString
        var script = "#!/bin/sh\n"
        for (name, lines) in files.sorted(by: { $0.key < $1.key }) {
            let file = root.appendingPathComponent("\(name.lowercased())-\(tag).ndjson")
            try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            script += "\(name)='\(file.path)'\n"
        }
        script += "trap '\(trap.replacingOccurrences(of: "'", with: "'\\''"))' TERM\n\(body)\n"
        let url = root.appendingPathComponent("lungfish-cli-\(tag)")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func kraken2Config(inputs: [URL]) -> ClassificationConfig {
        ClassificationConfig(
            goal: .profile,
            inputFiles: inputs,
            isPairedEnd: false,
            databaseName: "Viral",
            databasePath: root.appendingPathComponent("Databases/Viral"),
            brackenProfileRequest: .automaticDefault,
            confidence: 0.2,
            minimumHitGroups: 2,
            threads: 1,
            memoryMapping: false,
            quickMode: false,
            outputDirectory: inputs[0].deletingLastPathComponent().appendingPathComponent("classification-overlay-gate"),
            extraArguments: []
        )
    }

    /// A split view controller in a window that is never ordered front, with its viewer and first display request.
    private func makeSplit() -> (MainSplitViewController, NSWindow) {
        let controller = MainSplitViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    private func close(_ window: NSWindow) {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.contentViewController = nil
        window.close()
    }

    private func item(_ id: UUID) -> OperationCenter.Item? {
        OperationCenter.shared.items.first { $0.id == id }
    }

    /// The log as the expanded row shows it, one `level: message` string per entry.
    private func loggedLines(of id: UUID) -> [String] {
        (item(id)?.logEntries ?? []).filter { !$0.isElisionMarker }.map { "\($0.level.rawValue): \($0.message)" }
    }
}
