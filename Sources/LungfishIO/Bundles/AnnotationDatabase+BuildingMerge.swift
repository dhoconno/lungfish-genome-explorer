// AnnotationDatabase+BuildingMerge.swift - What a row merged from several GFF3 or GTF lines keeps
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AnnotationDatabase {
    /// The phase a CDS line's `lungfish_gff_phase` gives its first base once `lost` bases go from its 5' end,
    /// ((p - lost) mod 3), or nil for a line with no phase of 0, 1 or 2.
    static func cdsPhase(_ attributes: [String: String], losing lost: Int) -> Int? {
        guard let phase = attributes[GFF3ExportIdentifiers.phaseKey].flatMap({ Int($0) }), (0...2).contains(phase) else {
            return nil
        }
        return ((phase - lost) % 3 + 3) % 3
    }

    /// The GFF3 attributes that hold a list, whose values a merged row joins (BIO-c:57, with Parent and Derives_from as
    /// GFF3Writer's listAttributeKeys name them).
    static let mergedListAttributeKeys: Set<String> = ["Dbxref", "Note", "Alias", "Ontology_term", "Parent", "Derives_from"]

    /// The attributes of a row merged from several lines, given each line's in line order (BIO-c:57). An attribute
    /// whose value is the same on every line stays. Where the lines differ, a list attribute keeps its distinct values
    /// joined in line order, and any other attribute (exon_number, exon_id, Target and the like) is left out, since it
    /// describes one part and not the row. A line that does not hold an attribute differs from one that does. A Note is
    /// free text, so it keeps each line's whole value.
    static func mergedPartAttributes(_ lines: [[String: String]]) -> [String: String] {
        var merged: [String: String] = [:]
        for key in Set(lines.flatMap(\.keys)) {
            let values = lines.map { $0[key] }
            if let first = values.first ?? nil, values.allSatisfy({ $0 == first }) {
                merged[key] = first
            } else if mergedListAttributeKeys.contains(key) {
                var kept: [String] = []
                for value in values.compactMap({ $0 }).flatMap({ key == "Note" ? [$0] : $0.split(separator: ",").map(String.init) })
                where !kept.contains(value) {
                    kept.append(value)
                }
                merged[key] = kept.isEmpty ? nil : kept.joined(separator: ",")
            }
        }
        return merged
    }

    /// Creates a new annotation database from BED file content.
    ///
    /// Parses BED lines (tab-separated) extracting: chromosome (col 0), start (col 1),
    /// end (col 2), name (col 3), strand (col 5), feature type (col 12 if present),
    /// and GFF3 attributes (col 13 if present).
    ///
    /// - Parameters:
    ///   - bedURL: URL to the BED file
    ///   - outputURL: URL for the SQLite database to create
    /// - Returns: Number of records inserted
    @discardableResult
    public static func createFromBED(bedURL: URL, outputURL: URL) throws -> Int {
        try createFromBED(bedURL: bedURL, outputURL: outputURL, buildPlan: .default)
    }
}

struct AnnotationDatabaseBuildPlan {
    var schemaSQL: String
    var metadataSQL: String
    var indexSQLStatements: [String]

    static let `default` = AnnotationDatabaseBuildPlan(
        schemaSQL: """
        CREATE TABLE annotations (
            name TEXT NOT NULL,
            type TEXT NOT NULL,
            chromosome TEXT NOT NULL,
            start INTEGER NOT NULL,
            end INTEGER NOT NULL,
            strand TEXT NOT NULL DEFAULT '.',
            attributes TEXT,
            block_count INTEGER,
            block_sizes TEXT,
            block_starts TEXT,
            gene_name TEXT
        );
        CREATE TABLE db_metadata (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """,
        metadataSQL: "INSERT INTO db_metadata VALUES ('schema_version', '4')",
        indexSQLStatements: [
            "CREATE INDEX idx_annotations_name ON annotations(name COLLATE NOCASE)",
            "CREATE INDEX idx_annotations_type ON annotations(type)",
            "CREATE INDEX idx_annotations_chrom ON annotations(chromosome)",
            "CREATE INDEX idx_annotations_region ON annotations(chromosome, start, end)",
            "CREATE INDEX idx_annotations_gene_name ON annotations(gene_name COLLATE NOCASE)",
        ]
    )
}
