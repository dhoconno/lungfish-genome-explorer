// FASTQStorageInspectorRows.swift - Where the reads of a derived FASTQ bundle are stored
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishIO
import LungfishKit

/// "Reads  Stored here" for a bundle that holds its reads, and "Reads from  <sample>" for a virtual one, where <sample>
/// is the name of the root bundle the reads come from (bundle panel L9, Safeguard 3). A group of barcodes holds no reads
/// of its own and shows no row. The row is a label and a value, as the derivative section's other rows are.
enum FASTQStorageInspectorRows {
    struct Row: Equatable {
        let label: String
        let value: String
    }

    static let storedHere = Row(label: "Reads", value: "Stored here")

    /// The row, or nil for a bundle with no reads of its own.
    static func row(for manifest: FASTQDerivedBundleManifest) -> Row? {
        switch manifest.payload {
        case .demuxGroup:
            return nil
        case .full, .fullPaired, .fullMixed, .fullFASTA:
            return storedHere
        case .subset, .trim, .demuxedVirtual, .orientMap:
            // A stale `.materializing` state reads as virtual, as the manifest's own rule says.
            return manifest.isMaterialized ? storedHere : Row(label: "Reads from", value: rootName(of: manifest))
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

/// The rows after a derived bundle's Storage row: those of a Downsample per Amplicon child, then where the reads are
/// stored. One view, so the derivative section holds one line for both (its file-size row has no room for a second).
struct FASTQDerivativeStorageRowsView: View {
    let manifest: FASTQDerivedBundleManifest

    var body: some View {
        Group {
            AmpliconDownsampleInspectorRowsView(operation: manifest.operation)
            FASTQStorageInspectorRowsView(manifest: manifest)
        }
    }
}

/// The row as the Inspector's derivative section lays out its own rows: a trailing label, then the value, read by
/// VoiceOver as one element.
struct FASTQStorageInspectorRowsView: View {
    let manifest: FASTQDerivedBundleManifest

    var body: some View {
        if let row = FASTQStorageInspectorRows.row(for: manifest) {
            HStack(alignment: .top, spacing: 8) {
                Text(row.label)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.secondary)
                    .frame(width: 100, alignment: .trailing)
                Text(row.value)
                    .font(LungfishInspectorStyle.controlFont)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("fastq-storage-reads-row")
        }
    }
}
