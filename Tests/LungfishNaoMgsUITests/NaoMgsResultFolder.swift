// NaoMgsResultFolder.swift - A NAO-MGS result folder made inside a private parent, for the tests that open a result
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// A result folder made inside a parent of its own.
///
/// Opening a result looks up the display name of each of its samples by listing the result's parent folder and the
/// contents of every folder in it, on the main thread (`FASTQDisplayNameResolver.resolveDisplayName`). A result made
/// directly in the temporary folder sends that scan through everything the machine has left there. On a Mac whose
/// temporary folder held 243,573 entries each `configure` took about 25 s, and the bundle ran out of its 600 s bound in
/// the full tier. Made as `<temporary>/naomgs-<name>-<UUID>/result`, the scan lists one folder.
enum NaoMgsResultFolder {
    private static let parentPrefix = "naomgs-"
    private static let resultName = "result"

    /// `<temporary>/naomgs-<name>-<UUID>/result`, created with its parent. Hand it to `configure(...)` as the bundle
    /// URL and end the test with `remove(_:)`.
    static func make(name: String) throws -> URL {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(parentPrefix)\(name)-\(UUID().uuidString)", isDirectory: true)
        let result = parent.appendingPathComponent(resultName, isDirectory: true)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        return result
    }

    /// Removes a folder made by `make(name:)` together with its private parent. Any other folder is left alone, so a
    /// path that `make(name:)` did not make never takes its parent with it.
    static func remove(_ result: URL) {
        let parent = result.deletingLastPathComponent()
        guard result.lastPathComponent == resultName, parent.lastPathComponent.hasPrefix(parentPrefix) else { return }
        try? FileManager.default.removeItem(at: parent)
    }
}
