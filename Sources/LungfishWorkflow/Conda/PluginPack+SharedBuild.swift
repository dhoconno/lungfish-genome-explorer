// PluginPack+SharedBuild.swift - Tools that share one environment and one install build it once
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension PackToolRequirement {
    /// What this requirement's conda build is, as text, or nil when the requirement builds alone. Requirements with the same
    /// text install the same input into the same environment, as the four single-cell tools do with `sc-embed` and its one
    /// bundled lock, so one build serves them all. A requirement with a managed database, a source overlay, a Python
    /// runtime or a portable primer launcher builds alone, since the install does more for it after the build.
    var sharedBuildKey: String? {
        guard managedDatabaseID == nil, sourceOverlay == nil, pythonRuntime == nil,
              !PrimerToolPortableLauncher.supports(toolID: id) else { return nil }
        let input = explicitLock.map { "lock \($0.resource) \($0.sha256)" }
            ?? "packages \(installPackages.joined(separator: " "))"
        return "\(environment) \(input)"
    }
}

extension Sequence {
    /// The elements in order, without a later one whose key an earlier one has. An element with no key stays.
    func keepingFirstOfEach(key: (Element) -> String?) -> [Element] {
        var seen: Set<String> = []
        return filter { element in key(element).map { seen.insert($0).inserted } ?? true }
    }
}
