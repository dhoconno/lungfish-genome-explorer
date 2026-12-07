// BundleManifest+Topology.swift - The one reader of a bundle's record topology, for the app and the CLI
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import SQLite3

extension BundleManifest {

    /// The name of the metadata group that keeps a downloaded GenBank record's LOCUS facts (`GenBankDownloadBundleBuilder`).
    public static let recordMetadataGroupName = "Record"

    /// The name of the metadata group that keeps the topology of each sequence of a Geneious import whose circular flag the
    /// export carries: one item to a sequence, labelled with the sequence's name in the bundle and valued `linear` or
    /// `circular` (`GeneiousImportCollectionService`). The import that writes the group and the reader below both use it.
    public static let sequenceTopologyGroupName = "Sequence topology"

    /// The label of the Record group's item that keeps the LOCUS topology, `linear` or `circular`.
    public static let topologyMetadataLabel = "Topology"

    /// The field of the GenBank record store that keeps each record's LOCUS topology (`GenBankRecordDatabase`).
    public static let recordStoreTopologyField = "record.LOCUS.TOPOLOGY"

    /// Whether the record `chromosome` of the bundle at `bundleURL` is circular, so a feature, a span or a flank may run
    /// across its origin (CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX). Every extraction route, in the app and in `lungfish-cli
    /// extract sequence --bundle`, reads it here. Keyed per record (R-BIO item 4), in this order: the Record group's
    /// Topology of a bundle of one record, as a GenBank download writes it; the record's `record.LOCUS.TOPOLOGY` in the
    /// GenBank record store the manifest names, read only, which every GenBank import keeps; and the item of the
    /// `Sequence topology` group (``sequenceTopologyGroupName``) whose label is exactly the record's name, which a Geneious
    /// import writes for each sequence whose circular flag the export carries (GENEIOUS-MULTI-RECORD-TOPOLOGY-UNREAD).
    /// Any other record is linear (`docs/formats/genbank-locations.md`), as a FASTA or GFF3 import is, and as a Geneious
    /// sequence with no flag is.
    public func isCircularRecord(named chromosome: String, inBundleAt bundleURL: URL) -> Bool {
        if (genome?.chromosomes.count ?? 0) <= 1,
           let value = metadata?.first(where: { $0.name == Self.recordMetadataGroupName })?
            .items.first(where: { $0.label == Self.topologyMetadataLabel })?.value {
            return Self.isCircularWord(value)
        }
        if let path = recordStore?.databasePath,
           let value = Self.storedTopology(of: chromosome, inStoreAt: bundleURL.appendingPathComponent(path), bundleURL: bundleURL) {
            return Self.isCircularWord(value)
        }
        if let value = metadata?.first(where: { $0.name == Self.sequenceTopologyGroupName })?
            .items.first(where: { $0.label == chromosome })?.value {
            return Self.isCircularWord(value)
        }
        return false
    }

    /// Whether the record an extraction reads is circular: the bundle's record when the viewer shows a bundle, and
    /// otherwise the open sequence's, which a GenBank file's LOCUS line sets.
    public static func isCircularRecord(
        named chromosome: String, bundleURL: URL?, manifest: BundleManifest?, openSequenceIsCircular: Bool
    ) -> Bool {
        guard let bundleURL, let manifest else { return openSequenceIsCircular }
        return manifest.isCircularRecord(named: chromosome, inBundleAt: bundleURL)
    }

    private static func isCircularWord(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespaces).lowercased() == "circular"
    }

    /// The store's topology of the record named `chromosome`, or nil when the store, the record or the field is missing.
    /// The store must lie inside the bundle, and it is opened read only, so reading never writes into the project.
    private static func storedTopology(of chromosome: String, inStoreAt storeURL: URL, bundleURL: URL) -> String? {
        let store = storeURL.standardizedFileURL.resolvingSymlinksInPath().path
        let bundle = bundleURL.standardizedFileURL.resolvingSymlinksInPath().path
        guard store.hasPrefix(bundle + "/"), FileManager.default.fileExists(atPath: store) else { return nil }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(store, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        let sql = "SELECT v.value FROM field_values v JOIN records r ON r.id = v.record_id "
            + "WHERE r.sequence_name = ? AND v.field_key = ? ORDER BY v.value_ordinal LIMIT 1"
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, chromosome, -1, transient)
        sqlite3_bind_text(statement, 2, recordStoreTopologyField, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }
}
