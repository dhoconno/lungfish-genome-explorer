// ProvenanceSigningSettingsStatusTests.swift - The status words under Provenance Signing in Settings
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// PROVSIGN-KEYCHAIN-KEY-UNUSED and PROVSIGN-SAVED-KEY-WIRING. Every provenance writer signs from
// `LUNGFISH_PROVENANCE_SIGNING_KEY` or `LUNGFISH_PROVENANCE_SIGNING_KEY_FILE` and reads no other source. Settings holds
// no signing control, only the status line under the section title, and these tests hold the line to
// `defaultProvider(environment:)`, the question each writer asks.

import Foundation
import Testing
@testable import LungfishWorkflow

@Suite("Provenance Signing settings status")
struct ProvenanceSigningSettingsStatusTests {
    private static let keyName = ProvenanceSigningConfiguration.signingKeyEnvironmentKey
    private static let keyFileName = ProvenanceSigningConfiguration.signingKeyFileEnvironmentKey

    @Test("The words say records are signed exactly when the writers sign")
    func wordsFollowTheWritersRule() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provsign-status-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let keyFile = directory.appendingPathComponent("signing.key")
        try Data("throwaway-key".utf8).write(to: keyFile)
        let emptyFile = directory.appendingPathComponent("empty.key")
        try Data().write(to: emptyFile)
        let missingFile = directory.appendingPathComponent("missing.key")

        let environments: [(name: String, values: [String: String], writersSign: Bool)] = [
            ("no key", [:], false),
            ("blank key", [Self.keyName: "   "], false),
            ("key", [Self.keyName: "throwaway-key"], true),
            ("key file", [Self.keyFileName: keyFile.path], true),
            ("empty key file", [Self.keyFileName: emptyFile.path], false),
            ("missing key file", [Self.keyFileName: missingFile.path], false),
        ]
        for environment in environments {
            let writerSigns = ProvenanceSigningConfiguration.defaultProvider(environment: environment.values) != nil
            #expect(writerSigns == environment.writersSign, "the table row \(environment.name) is wrong")
            let text = ProvenanceSigningConfiguration.settingsStatus(environment: environment.values)
            let expected = writerSigns ? "Records are signed" : "Records are not signed"
            #expect(text.hasPrefix(expected), "\(environment.name): \(text)")
        }
    }

    @Test("A key in the environment never reads as signing being off")
    func aKeyInTheEnvironment() {
        let text = ProvenanceSigningConfiguration.settingsStatus(environment: [Self.keyName: "throwaway-key"])
        #expect(!text.contains("is off"), "\(text)")
        #expect(text.hasPrefix("Records are signed"), "\(text)")
    }

    @Test("The words name both variables and point at no control that Settings no longer has")
    func wordsNameBothVariablesAndNoControl() {
        for values in [[:], [Self.keyName: "throwaway-key"]] as [[String: String]] {
            let text = ProvenanceSigningConfiguration.settingsStatus(environment: values)
            #expect(text.contains(Self.keyName), "\(text)")
            #expect(text.contains(Self.keyFileName), "\(text)")
            for word in ["Provider", "above", "Keychain", "public key path"] {
                #expect(!text.contains(word), "\(word): \(text)")
            }
        }
    }
}
