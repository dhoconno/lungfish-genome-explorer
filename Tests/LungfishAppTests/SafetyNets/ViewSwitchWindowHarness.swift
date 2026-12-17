// ViewSwitchWindowHarness.swift - A main window on screen for the view-switch tests
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The routing table selects each row on a split controller with no window,
// so it sees no window frame and no toolbar. The view-switch tests open a real
// MainWindowController window inside the main screen's visible frame instead,
// select each kind's sidebar row through the same `displayContent(for:)` call
// the sidebar's debounced selection makes, and read the routing observation,
// the toolbar and the window frame after each switch.
//
// The window keeps no frame and no toolbar layout in the test runner's
// defaults. A file Quick Look would draw is recorded rather than drawn, as in
// the routing table. Only the pangenome fixture needs its own open project.
//
// Every result table the window shows keeps its column layouts in a suite of
// the window's own (`MetadataLayoutDefaults`), never the runner's defaults. A
// 12S viewer the window shows saves its column layouts to that suite, and `close()` takes its tables' identity away, so a viewer that
// outlives the window saves nothing in the runner's defaults on a later test's
// text-size change (FULL1-12S-LEAK).
//
// The window does not animate its open or its close, so a test that closes it
// and waits for its split controller to go reads what Lungfish holds and not
// what AppKit's close animation holds (CLOSEHOLD).

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishKit
@testable import LungfishNaoMgsUI
@testable import LungfishNvdUI
import LungfishTestSupport
@testable import LungfishTwelveSUI

@MainActor
final class ViewSwitchWindowHarness {
    let controller: MainWindowController
    let window: NSWindow
    let split: MainSplitViewController
    let recorder = LoadedDocumentRecorder()
    /// Where the 12S viewers this window shows save their column layouts, never the runner's defaults.
    private let twelveSLayouts = TestDefaultsSuite(prefix: "ViewSwitchWindowHarness")
    /// The 12S viewers this window showed, whose tables `close()` takes the identity from.
    private var twelveSViewers: [TwelveSAmpliconResultViewController] = []

    init() throws {
        controller = MainWindowController()
        window = try XCTUnwrap(controller.window)
        // MainWindowController names a frame autosave and a toolbar that saves
        // its layout. A test leaves nothing in the runner's defaults.
        window.setFrameAutosaveName("")
        window.toolbar?.autosavesConfiguration = false
        window.isReleasedWhenClosed = false
        // A window that animates its close is held by AppKit's close animation while it runs, and with many test
        // processes on screen at once that animation can stall for good, so the window and its split controller would
        // outlive a test's release wait (CLOSEHOLD). This window opens and closes at once.
        window.animationBehavior = .none
        split = try XCTUnwrap(controller.mainSplitViewController)
        // Every result table this window shows keeps its column layouts in the window's suite, from its first key on.
        MetadataLayoutDefaults.redirect(to: twelveSLayouts.defaults)
        // The App's 12S factory with its BLAST wiring, plus the suite, given
        // before `configure(result:)` keys the tables' layouts by the result.
        let viewer: ViewerViewController = split.viewerController
        let layouts = twelveSLayouts
        viewer.surfaceHost.registry.register(
            .bundle(.twelveSResult),
            factory: TwelveSSurface.factory { [weak self, weak viewer] shown in
                viewer?.wireTwelveSUnresolvedBlast(shown)
                shown.targetTable.metadataColumns.userDefaults = layouts.defaults
                shown.unresolvedTable.metadataColumns.userDefaults = layouts.defaults
                self?.twelveSViewers.append(shown)
            }
        )
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first, "the view-switch tests need a screen")
        let visible = screen.visibleFrame
        let size = NSSize(width: min(1280, visible.width - 40), height: min(820, visible.height - 40))
        window.setFrame(
            NSRect(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2,
                width: size.width,
                height: size.height
            ),
            display: false
        )
        window.orderFront(nil)
        RecordingFilePreviewRenderer.install(on: split.viewerController)
        let recorder = recorder
        let loader = split.externalDocumentLoader
        split.externalDocumentLoader = { url in
            recorder.urls.append(url)
            return try await loader(url)
        }
    }

    /// Selects a sidebar row the way the sidebar does once its debounce ends.
    func select(_ item: SidebarItem) {
        do {
            try PangenomeRoutingFixture.bindProject(for: item, on: split)
        } catch {
            return XCTFail("Could not open the fixture project: \(error)")
        }
        split.displayContent(for: item)
    }

    /// The settled reading of the window, with the paths of `kindRoot` written
    /// relative to it and the paths of other kinds as `../<folder>/...`.
    func read(kindRoot: URL, matrixRoot: URL) -> ViewSwitchReading {
        let paths = SafetyNetPathRenderer(root: kindRoot, fallback: matrixRoot)
        var observation = RoutingObserver.observe(split, paths: paths, loaded: [])
        observation.loaded = []
        return ViewSwitchReading(observation: observation, frame: frameReading)
    }

    /// Whether the window lies inside the visible frame of its screen.
    var frameReading: String {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let frame = window.frame
        if visible.contains(frame) { return "inside the screen" }
        return "\(Int(frame.width))x\(Int(frame.height)) at \(Int(frame.minX)),\(Int(frame.minY)) "
            + "outside the visible \(Int(visible.width))x\(Int(visible.height)) at \(Int(visible.minX)),\(Int(visible.minY))"
    }

    /// Ends every load the window started and closes it.
    func close() {
        split.invalidateDisplayRequest()
        split.cancelFASTQLoadIfNeeded(hideProgress: true, reason: "view-switch window closed")
        split.viewerController.clearViewport()
        split.inspectorController.clearSelection()
        controller.close()
        MetadataLayoutDefaults.restore(from: twelveSLayouts.defaults)
        releaseTwelveSLayouts()
    }

    /// A test that drops the window without `close()` still leaves no 12S layout behind.
    isolated deinit {
        MetadataLayoutDefaults.restore(from: twelveSLayouts.defaults)
        releaseTwelveSLayouts()
    }

    /// Takes the identity from each 12S table this window showed, so a viewer
    /// that outlives the window saves nothing, then removes the suite. It may
    /// run twice.
    private func releaseTwelveSLayouts() {
        for shown in twelveSViewers {
            shown.targetTable.resultIdentity = nil
            shown.unresolvedTable.resultIdentity = nil
        }
        twelveSViewers = []
        twelveSLayouts.tearDown()
    }
}

/// The result tables' column layouts and the runner's defaults (QA 6). No table a test window or a routing row shows
/// writes a layout key to `UserDefaults.standard` at any point of a run, where every other xctest process on the Mac
/// would see it.
@MainActor
enum MetadataLayoutDefaults {
    static let layoutPrefix = "org.lungfish.metadata-column-layout."

    /// Points the Kit default of every column controller made from now on, and the NAO-MGS and NVD overrides, at
    /// `defaults`. The Kraken2, EsViritu, NAO-MGS and NVD viewers take their `layoutDefaults` from the same default when
    /// they are made, so a window builds its panes from the window's suite and never from the account's (VS-LEAK). The tables that do not adopt view memory yet (TaxTriage, NAO-MGS, NVD, the mapping contig table)
    /// write their layouts there and not to the runner's defaults.
    static func redirect(to defaults: UserDefaults) {
        MetadataColumnController.defaultUserDefaults = defaults
        NaoMgsResultViewController.testMetadataUserDefaultsOverride = defaults
        NvdResultViewController.testMetadataUserDefaultsOverride = defaults
    }

    /// Points them back at the app's defaults, when they still name `defaults`, so a later window's redirect stays.
    static func restore(from defaults: UserDefaults) {
        guard MetadataColumnController.defaultUserDefaults === defaults else { return }
        MetadataColumnController.defaultUserDefaults = .standard
        NaoMgsResultViewController.testMetadataUserDefaultsOverride = nil
        NvdResultViewController.testMetadataUserDefaultsOverride = nil
    }

    /// The layout keys in the runner's defaults that name `folder`.
    static func hostKeys(naming folder: String) -> [String] {
        UserDefaults.standard.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(layoutPrefix) && $0.contains(folder) }
            .sorted()
    }
}

/// What a person sees after a switch, as lines that compare one by one.
struct ViewSwitchReading: Equatable {
    var observation: RoutingObservation
    var frame: String

    var lines: [String] {
        observation.fullDescription.components(separatedBy: "\n") + ["frame: \(frame)"]
    }

    /// The lines a kind shows when it is selected alone: its routing row's
    /// outcome with no loader list, the Provenance target the kind records
    /// only in a window, the toolbar its mode shows and a frame inside the
    /// screen.
    static func alone(_ expected: RoutingObservation, kind: ViewSwitchKind) -> ViewSwitchReading {
        var observation = expected
        observation.loaded = []
        if let provenance = kind.windowProvenance { observation.provenance = provenance }
        observation.toolbar = ViewSwitchToolbar.items(for: expected.mode)
        return ViewSwitchReading(observation: observation, frame: "inside the screen")
    }

    /// The lines that differ from `expected`, "+ line" for a line only this
    /// reading has and "- line" for one only `expected` has, in reading order.
    func faults(against expected: ViewSwitchReading) -> [String] {
        var missing = expected.lines
        var added: [String] = []
        for line in lines {
            if let index = missing.firstIndex(of: line) {
                missing.remove(at: index)
            } else {
                added.append("+ \(line)")
            }
        }
        return added + missing.map { "- \($0)" }
    }
}

/// The window toolbar items each content mode shows, as the window
/// controller sets them when the viewer posts its mode
/// (`MainWindowController.swift:269-300`).
enum ViewSwitchToolbar {
    static let sidebar = "ToggleSidebar"
    static let chromosomes = "ToggleChromosomeDrawer"
    static let translate = "TranslateTool"
    static let operations = "Operations"
    static let drawer = "ToggleAnnotationDrawer"
    static let inspector = "ToggleInspector"

    static func items(for mode: ViewportContentMode) -> [String] {
        switch mode {
        case .genomics: return [sidebar, chromosomes, translate, operations, drawer, inspector]
        case .empty: return [sidebar, chromosomes, translate, operations, inspector]
        case .mapping: return [sidebar, translate, operations, inspector]
        case .fastq, .metagenomics: return [sidebar, operations, drawer, inspector]
        case .assembly, .genotype, .preview: return [sidebar, operations, inspector]
        }
    }
}
