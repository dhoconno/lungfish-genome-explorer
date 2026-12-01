// AppearanceSettingsSwatchFollowsStoredColorsTests.swift - Settings > Appearance > Nucleotide Colors shows the stored colours
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
import LungfishTestSupport
@testable import LungfishApp

/// The Nucleotide Colors swatches show the colours the app stores, so the Inspector's Sequence Style Reset to Defaults
/// reaches an open Settings tab (VS-NUC-SWATCH-STALE).
@MainActor
final class AppearanceSettingsSwatchFollowsStoredColorsTests: XCTestCase {
    private static let changed = [
        "A": "#112233", "T": "#223344", "G": "#334455", "C": "#445566", "N": "#556677", "U": "#667788",
    ]
    private var savedAppearance = SequenceAppearance.default
    private var savedSettings: Any?

    override func setUp() async throws {
        try await super.setUp()
        savedAppearance = AppSettings.shared.sequenceAppearance
        savedSettings = LungfishAppIdentity.current.preferences.object(forKey: "com.lungfish.appSettings")
    }

    override func tearDown() async throws {
        let preferences = LungfishAppIdentity.current.preferences
        if let savedSettings { preferences.set(savedSettings, forKey: "com.lungfish.appSettings") }
        else { preferences.removeObject(forKey: "com.lungfish.appSettings") }
        AppSettings.shared.sequenceAppearance = savedAppearance
        try await super.tearDown()
    }

    func testTheSwatchesFollowTheStoredColorsAfterTheInspectorsResetToDefaults() {
        AppSettings.shared.sequenceAppearance = .default
        for (base, hex) in Self.changed { AppSettings.shared.sequenceAppearance.baseColors[base] = hex }
        AppSettings.shared.save()
        let window = AccessibilityTreeProbe.host(AppearanceSettingsTab(), size: CGSize(width: 560, height: 1_400))
        defer { window.orderOut(nil) }
        let changed = Set(Self.changed.values)
        AccessibilityTreeProbe.waitUntil { changed.isSubset(of: self.swatchHexes(in: window)) }
        XCTAssertTrue(
            changed.isSubset(of: swatchHexes(in: window)),
            "the tab shows the six stored colours, not \(swatchHexes(in: window).sorted()); \(wellDump(window))")

        let inspector = InspectorViewController()
        _ = inspector.view
        inspector.resetAllAppearanceSettings() // the Inspector's Sequence Style Reset to Defaults
        XCTAssertEqual(
            AppSettings.shared.sequenceAppearance.baseColors, SequenceAppearance.default.baseColors,
            "the stored colours are the defaults")
        AccessibilityTreeProbe.waitUntil { changed.isDisjoint(with: self.swatchHexes(in: window)) }
        XCTAssertTrue(
            changed.isDisjoint(with: swatchHexes(in: window)),
            "a swatch still shows a colour the reset removed: \(changed.intersection(swatchHexes(in: window)).sorted())")
    }

    /// The hex of the colour each colour well in the hosted tab draws.
    private func swatchHexes(in window: NSWindow) -> Set<String> {
        var wells: [NSColorWell] = []
        func collect(_ view: NSView) {
            if let well = view as? NSColorWell { wells.append(well) }
            view.subviews.forEach(collect)
        }
        if let content = window.contentView { collect(content) }
        return Set(wells.map { AppSettings.hexString(from: $0.color) })
    }

    /// The colour well nodes of the accessibility tree, for a failure that cannot read the wells.
    private func wellDump(_ window: NSWindow) -> String {
        AccessibilityTreeProbe.dump(window).split(separator: "\n").filter { $0.contains("ColorWell") }.prefix(8)
            .joined(separator: " | ")
    }
}
