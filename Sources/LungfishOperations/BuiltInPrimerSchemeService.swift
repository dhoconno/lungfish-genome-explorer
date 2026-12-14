// BuiltInPrimerSchemeService.swift - Discover primer scheme bundles shipped with the app
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// Enumerates the built-in .lungfishprimers bundles. They are a LungfishWorkflow resource, found through
/// ``BuiltInPrimerSchemeLocator`` (which reads ``RuntimeResourceLocator``), so the app and `lungfish-cli` list the same
/// schemes from one copy.
public enum BuiltInPrimerSchemeService {
    /// Returns the built-in primer scheme bundles, sorted by name.
    public static func listBuiltInSchemes() -> [PrimerSchemeBundle] {
        AmpliconPrimerSchemeResolver.builtInSchemes()
    }

    /// Returns built-in schemes from an explicitly injected bundle.
    public static func listBuiltInSchemes(in bundle: Bundle) -> [PrimerSchemeBundle] {
        guard let resourceURL = bundle.resourceURL else { return [] }
        return BuiltInPrimerSchemeLocator.schemes(
            in: resourceURL.appendingPathComponent(BuiltInPrimerSchemeLocator.folderName, isDirectory: true)
        )
    }
}
