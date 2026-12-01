// InspectorAppearanceKeepsSettingsColorsTests.swift - The Inspector writes the one appearance field a person changed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishApp

/// A colour picked in Settings after the Inspector was made stays through the Inspector's next change of the track
/// height or the quality overlay, since each writes the field it changed and not the whole appearance
/// (VS-INSP-APPEARANCE-STALE).
@MainActor
final class InspectorAppearanceKeepsSettingsColorsTests: XCTestCase {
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

    func testAHeightChangeAndAnOverlayToggleKeepAColourPickedInSettingsAfterTheInspectorWasMade() {
        AppSettings.shared.sequenceAppearance = .default
        let inspector = InspectorViewController()
        _ = inspector.view
        // Settings > Appearance > Nucleotide Colors, after the Inspector was made.
        AppSettings.shared.sequenceAppearance.baseColors["A"] = "#123456"
        AppSettings.shared.save()

        inspector.viewModel.appearanceSectionViewModel.trackHeight = 42
        inspector.handleAppearanceChanged()
        XCTAssertEqual(AppSettings.shared.sequenceAppearance.trackHeight, 42, "the height is written")
        XCTAssertEqual(
            AppSettings.shared.sequenceAppearance.baseColors["A"], "#123456",
            "a height change keeps the colour picked in Settings")

        inspector.handleQualityOverlayToggled(true)
        XCTAssertTrue(AppSettings.shared.sequenceAppearance.showQualityOverlay, "the overlay is written")
        XCTAssertEqual(
            AppSettings.shared.sequenceAppearance.baseColors["A"], "#123456",
            "an overlay toggle keeps the colour picked in Settings")
    }
}
