// VolumeFreeSpace.swift - The free bytes of the volume that holds a folder, read one way by every disk check
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The free bytes of the volume that holds a folder, read one way by every disk check of the app and the command line
/// (lane VFS).
///
/// The bytes available for important usage count the space the system can purge, so they come first. A volume where
/// the system keeps no purgeable-space accounting, such as an exFAT or HFS+ external drive, reads 0 for that value and
/// not nil, so a value counts only when it is above 0 and the plain available capacity answers next. A 4 GB sparse
/// exFAT image on galah read 0 for important usage and 4,293,132,288 bytes plain, and a user's import onto a Samsung T7
/// refused every sample with "has Zero KB free" before this rule.
package enum VolumeFreeSpace {

    /// The free bytes from the two values a volume gave: important usage when above 0, else the plain available
    /// capacity when above 0. 0 when the volume gave a value and neither is above 0, which is a full disk, and nil when
    /// it gave neither. The values are parameters, so a test feeds them.
    package static func bytes(importantUsage: Int64?, available: Int64?) -> Int64? {
        if let importantUsage, importantUsage > 0 { return importantUsage }
        if let available, available > 0 { return available }
        return importantUsage == nil && available == nil ? nil : 0
    }

    /// Reads both values of the volume that holds `url`, a path that exists, through
    /// ``bytes(importantUsage:available:)``. nil when the volume does not answer.
    package static func bytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        )
        return bytes(
            importantUsage: values?.volumeAvailableCapacityForImportantUsage,
            available: values?.volumeAvailableCapacity.map(Int64.init)
        )
    }
}
