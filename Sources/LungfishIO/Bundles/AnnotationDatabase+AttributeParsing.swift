// AnnotationDatabase+AttributeParsing.swift - Reading a GFF3- or GTF-style attribute string into keys and values
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AnnotationDatabase {
    // MARK: - Attribute Parsing

    /// Parses a GFF3- or GTF-style attributes string into a dictionary.
    ///
    /// Formats: `key1=value1;key2=value2` or `key1 "value1"; key2 "value2";`
    /// Values are URL-decoded (percent-encoded spaces, commas, etc.).
    ///
    /// - Parameter attrs: Raw attributes string
    /// - Returns: Dictionary of key-value pairs
    public static func parseAttributes(_ attrs: String) -> [String: String] {
        parseFlexibleAttributes(attrs)
    }

    static func parseFlexibleAttributes(_ attributeString: String) -> [String: String] {
        var attributes: [String: String] = [:]
        for pair in attributeString.split(separator: ";") {
            let entry = pair.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }

            if let equalsIndex = entry.firstIndex(of: "=") {
                let key = String(entry[..<equalsIndex]).trimmingCharacters(in: .whitespaces)
                let rawValue = String(entry[entry.index(after: equalsIndex)...])
                    .trimmingCharacters(in: .whitespaces)
                if !key.isEmpty {
                    attributes[key] = decodeAttributeValue(rawValue)
                }
                continue
            }

            guard let spaceIndex = entry.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
                continue
            }

            let key = String(entry[..<spaceIndex]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(entry[entry.index(after: spaceIndex)...])
                .trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                attributes[key] = decodeAttributeValue(rawValue)
            }
        }
        return attributes
    }

    private static func decodeAttributeValue(_ value: String) -> String {
        let unquoted: String
        if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
            unquoted = String(value.dropFirst().dropLast())
        } else {
            unquoted = value
        }

        return unquoted.removingPercentEncoding ?? unquoted
    }

    /// Parses GFF3 or GTF-style attributes string into a dictionary.
    static func parseGFF3Attributes(_ attributeString: String) -> [String: String] {
        parseFlexibleAttributes(attributeString)
    }

    static func displayName(from attributes: [String: String], fallback: String) -> String {
        attributes["Name"]
            ?? attributes["gene_name"]
            ?? attributes["gene"]
            ?? attributes["gene_id"]
            ?? attributes["transcript_name"]
            ?? attributes["transcript_id"]
            ?? attributes["ID"]
            ?? fallback
    }

    static func geneName(from attributes: [String: String]) -> String? {
        attributes["gene"] ?? attributes["gene_name"] ?? attributes["gene_id"]
    }
}
