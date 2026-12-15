// SidebarProjectScanner+LeftoverMarker.swift - A marker an older build left on a shared folder hides nothing
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension SidebarProjectScanner {
    /// The words of the `.processing` marker that the reference import and the reference merge wrote into the
    /// folder they publish into, before lane F-REFMARK stopped them. That folder is shared, most often a
    /// project's Reference Sequences folder, and both build their bundle in hidden staging and publish it by one
    /// rename. So a marker that holds these words covers nothing a person could see, and one that is still
    /// there was left by a crash or force-quit under an older build. No writer uses these words now.
    ///
    /// The scanner lives in a file at its size baseline, so the rule lives here and `isIncompleteOutput` calls it.
    static let retiredSharedFolderMarkerDetails: Set<String> = [
        "Importing reference bundle\u{2026}",
        "Merging reference bundles\u{2026}",
    ]

    /// Returns true when `url` holds the `.processing` marker of an operation that may still be building it.
    ///
    /// A marker whose words are one of ``retiredSharedFolderMarkerDetails`` is a leftover and hides nothing, so
    /// the references in a project that crashed mid-import under an older build are listed again. Every other
    /// marker, and one that cannot be read, still hides its folder. The scan only reads the marker and never
    /// removes it, since it cannot tell which process wrote it.
    static func holdsLiveOperationMarker(_ url: URL) -> Bool {
        guard OperationMarker.isInProgress(url) else { return false }
        let markerURL = url.appendingPathComponent(OperationMarker.filename)
        guard let data = try? Data(contentsOf: markerURL), let words = String(data: data, encoding: .utf8) else {
            return true
        }
        return !retiredSharedFolderMarkerDetails.contains(words.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
