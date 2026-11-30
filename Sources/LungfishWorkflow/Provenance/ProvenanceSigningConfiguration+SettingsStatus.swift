// ProvenanceSigningConfiguration+SettingsStatus.swift - The words under Provenance Signing in Settings
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension ProvenanceSigningConfiguration {
    /// The status line the Provenance Signing section of Settings shows, which is all the section holds.
    ///
    /// The words say what the writers do. Every provenance writer asks ``defaultProvider(environment:)``, which
    /// finds a key only in `signingKeyEnvironmentKey` or `signingKeyFileEnvironmentKey`, so a record is signed
    /// when one of them holds a key and not otherwise. Settings offers no Provider choice, saved key or public key
    /// path, because no writer reads one (PROVSIGN-SAVED-KEY-WIRING).
    ///
    /// - Parameter environment: The environment the writers read, the process environment unless a test names one.
    public static func settingsStatus(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        defaultProvider(environment: environment) != nil
            ? "Records are signed with the key set in \(signingKeyEnvironmentKey) or \(signingKeyFileEnvironmentKey)."
            : "Records are not signed. Lungfish signs a record only when \(signingKeyEnvironmentKey) or "
                + "\(signingKeyFileEnvironmentKey) holds a key."
    }
}
