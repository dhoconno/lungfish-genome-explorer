// ProvenanceSigningSettingsSectionTests.swift - The Provenance Signing section of the General settings tab
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishCore
import LungfishWorkflow
import ViewInspector
import XCTest
@testable import LungfishApp

/// PROVSIGN-SAVED-KEY-WIRING. Every provenance writer signs from `LUNGFISH_PROVENANCE_SIGNING_KEY` or
/// `LUNGFISH_PROVENANCE_SIGNING_KEY_FILE` and reads nothing else, so the Provider choice, the key saved to the Keychain
/// and the public key path decided nothing. The section offers none of the three, and its status line keeps naming the
/// two variables. The inspector runs neither `task` nor `onChange`, so these tests read and write no setting or key.
@MainActor
final class ProvenanceSigningSettingsSectionTests: XCTestCase {
    func testTheSectionOffersNoProviderPickerKeyFieldPathFieldOrKeyButtons() throws {
        let tab = try GeneralSettingsTab().inspect()
        XCTAssertThrowsError(
            try tab.find(ViewType.Picker.self, where: { (try? $0.labelView().text().string()) == "Provider:" }),
            "the Provider picker is gone"
        )
        XCTAssertThrowsError(
            try tab.find(ViewType.SecureField.self, where: { (try? $0.labelView().text().string()) == "Local signing key:" }),
            "the signing key field is gone"
        )
        XCTAssertThrowsError(
            try tab.find(ViewType.TextField.self, where: { (try? $0.labelView().text().string()) == "Public key path:" }),
            "the public key path field is gone"
        )
        for title in ["Save Signing Key", "Clear Signing Key"] {
            XCTAssertThrowsError(
                try tab.find(ViewType.Button.self, where: { (try? $0.labelView().text().string()) == title }),
                "the \(title) button is gone"
            )
        }
    }

    func testTheSectionKeepsAStatusLineThatNamesBothVariablesAndPointsAtNoControl() throws {
        let tab = try GeneralSettingsTab().inspect()
        let line = try tab.find(
            ViewType.Text.self,
            where: { (try? $0.string())?.contains(ProvenanceSigningConfiguration.signingKeyFileEnvironmentKey) == true }
        ).string()
        XCTAssertTrue(line.contains(ProvenanceSigningConfiguration.signingKeyEnvironmentKey), line)
        XCTAssertFalse(line.contains("above"), "no control is left for the words to point at: \(line)")
    }
}
