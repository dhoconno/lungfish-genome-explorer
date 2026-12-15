// FASTQStorageInspectorRows.swift - Where the reads of a derived FASTQ bundle are stored
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishIO
import LungfishKit

/// "Reads stored here" for a bundle that holds its reads, and "Uses reads from <sample>" for a virtual one, where
/// <sample> is the name of the root bundle the reads come from (bundle panel L9, Safeguard 3). A group of barcodes
/// holds no reads of its own and shows no row.
enum FASTQStorageInspectorRows {
    static let storedHere = "Reads stored here"

    /// The row's words, or nil for a bundle with no reads of its own.
    static func line(for manifest: FASTQDerivedBundleManifest) -> String? {
        switch manifest.payload {
        case .demuxGroup:
            return nil
        case .full, .fullPaired, .fullMixed, .fullFASTA:
            return storedHere
        case .subset, .trim, .demuxedVirtual, .orientMap:
            // A stale `.materializing` state reads as virtual, as the manifest's own rule says.
            return manifest.isMaterialized ? storedHere : "Uses reads from \(rootName(of: manifest))"
        }
    }

    /// The root bundle's name as the sidebar shows it: the last component of the path the manifest records for the
    /// root, without `.lungfishfastq`. It holds for the project form (`@/sample.lungfishfastq`) and the older `../`
    /// forms, and needs no resolution, so the row reads the same with the root moved.
    static func rootName(of manifest: FASTQDerivedBundleManifest) -> String {
        let last = (manifest.rootBundleRelativePath as NSString).lastPathComponent
        let name = (last as NSString).deletingPathExtension
        return name.isEmpty || name == "." ? "its source" : name
    }
}

/// The row as the Inspector's derivative section lays out its own rows.
struct FASTQStorageInspectorRowsView: View {
    let manifest: FASTQDerivedBundleManifest

    var body: some View {
        if let line = FASTQStorageInspectorRows.line(for: manifest) {
            Text(line)
                .font(LungfishInspectorStyle.controlFont)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("fastq-storage-reads-row")
        }
    }
}
