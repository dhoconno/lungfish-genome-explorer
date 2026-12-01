// RNASeqPseudobulk.swift - Sums a single-cell result's UMIs by sample and label (Phase 5.2 lane RS-PSEUDOBULK)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `lungfish-cli rnaseq pseudobulk` reads a single-cell `.lungfishrnaseq` result and a label table the analyst exports
// from Seurat or Scanpy, and returns the writer's request for a bulk result of one column a group of one sample and one
// label (`docs/formats/rnaseq-bundle.md`, Pseudobulk). It checks the result's sha256 values, refuses in words before it
// sums, reads each matrix under `source/` once and sums whole counts, never rounded. It writes nothing. The leaf writes
// the request through `RNASeqResultWriter`, so a refusal, an error or a cancel leaves no folder.

import Foundation
import LungfishCore
import LungfishIO

public enum RNASeqPseudobulk {
    /// A group of fewer cells is left out and said.
    public static let minimumCells = 10
    /// The route setting that names the sum, so a pseudobulk table never joins a bulk route's.
    public static let routeSetting = "pseudobulk"
    public static let routeSettingValue = "UMIs summed by sample and label, groups of 10 or more cells"
    static let geneExpression = "Gene Expression"

    /// One sample and one label. `umis` counts the `Gene Expression` features only.
    public struct Group: Equatable, Sendable {
        public var sample: String
        public var label: String
        public var column: String
        public var cells: Int
        public var umis: UInt64
    }

    /// The cells of one sample that the table gives no label.
    public struct Unlabelled: Equatable, Sendable {
        public var sample: String
        public var cells: Int
        public var umis: UInt64
    }

    /// What one run sums, with the writer's request and the record's facts.
    public struct Outcome: Sendable {
        public var request: RNASeqResultWriter.Request
        public var kept: [Group]
        public var dropped: [Group]
        public var unlabelled: [Unlabelled]
        /// The dropped and unlabelled lines that standard output and the record give.
        public var notes: [String]
        /// The notes that log at warning, in the order of `notes`. A group left out always does. The cells with no label of a sample do
        /// when they are half or more of its cells, which a table made for other barcodes leaves, and inform otherwise.
        public var warnings: [String] {
            dropped.map(RNASeqPseudobulk.droppedWords) + unlabelled.filter {
                RNASeqPseudobulk.isMostlyUnlabelled($0, kept: kept, dropped: dropped)
            }.map(RNASeqPseudobulk.unlabelledMostlyWords)
        }
        public var facts: [String: ParameterValue]
        public var resultManifestSHA256: String
        public var labelTableSHA256: String
    }

    public static func droppedWords(_ group: Group) -> String {
        "Group \(group.sample) \(group.label) holds \(group.cells) \(group.cells == 1 ? "cell" : "cells"), under \(minimumCells), and is left out."
    }

    public static func unlabelledWords(_ cells: Unlabelled) -> String {
        cells.cells == 1 ? "1 cell of sample \(cells.sample) has no label and is left out."
            : "\(cells.cells) cells of sample \(cells.sample) have no label and are left out."
    }

    /// Whether the cells with no label are half or more of their sample's cells, which a table made for other barcodes leaves.
    static func isMostlyUnlabelled(_ cells: Unlabelled, kept: [Group], dropped: [Group]) -> Bool {
        let held = (kept + dropped).filter { $0.sample == cells.sample }.reduce(0) { $0 + $1.cells }
        return cells.cells * 2 >= held + cells.cells
    }

    /// The note of cells with no label that are half or more of their sample's cells. It adds the likely reason and a step
    /// to ``unlabelledWords(_:)`` (PSEUDOBULK-UNLABELLED-NOTE-NO-STEP).
    public static func unlabelledMostlyWords(_ cells: Unlabelled) -> String {
        unlabelledWords(cells) + " That is half or more of its cells, so the table may have been made for other barcodes. "
            + "Check that it was made for this result and that its barcodes are written as the result's are, "
            + "a STARsolo barcode bare and a 10x barcode ending in -1."
    }

    /// The note of `cells`, with the reason and the step when they are half or more of their sample's cells.
    static func unlabelledNote(_ cells: Unlabelled, kept: [Group], dropped: [Group]) -> String {
        isMostlyUnlabelled(cells, kept: kept, dropped: dropped) ? unlabelledMostlyWords(cells) : unlabelledWords(cells)
    }

    /// The column id of a group.
    public static func column(sample: String, label: String) -> String { "\(sample)_\(label)" }

    /// Refuses an output that exists, that is no `.lungfishrnaseq` name or whose folder is missing.
    public static func checkOutput(_ url: URL) throws {
        guard RNASeqResultBundle.isBundleURL(url) else { throw RNASeqPseudobulkRefusal.notAResultName(name: url.lastPathComponent) }
        try RNASeqResultWriter.checkFolderName(url)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw RNASeqPseudobulkRefusal.outputExists(path: url.path) }
        var isDirectory: ObjCBool = false
        let folder = url.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw RNASeqPseudobulkRefusal.noOutputFolder(path: folder.path)
        }
    }

    /// Labels sort by code point, as a stdlib script sorts them.
    static func codePointOrder(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.map(\.value).lexicographicallyPrecedes(b.unicodeScalars.map(\.value))
    }
}
