// PrimerSchemeResolver.swift - Resolve a primer scheme bundle against a target reference name
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Resolves a `PrimerSchemeBundle` against the reference name encountered in a
/// user-supplied BAM header, optionally rewriting the bundle's BED to use an
/// equivalent accession.
///
/// A primer scheme is authored against one canonical reference accession
/// (e.g., `MN908947.3`), but a user's BAM may have been mapped to an
/// *equivalent* accession (e.g., `NC_045512.2`, a different versioning of the
/// same organism). The manifest declares both canonical and equivalent
/// accessions; this resolver picks the right BED for downstream tools:
///
/// - Canonical match: returns the bundle's BED unchanged, unless its lines end
///   with a lone `\r`. That BED is copied to a temp file with `\n` ends, since
///   iVar reads it as one primer (PRIMER-BED-CR-IVAR).
/// - Equivalent match: produces a rewritten BED in the system temporary
///   directory with column 1 replaced and the remaining tab-separated columns
///   preserved verbatim.
/// - No match: throws `ResolveError.unknownAccession` listing known accessions.
public enum PrimerSchemeResolver {
    /// The result of resolving a bundle against a target reference name.
    ///
    /// - `bedURL`: Either the bundle's original BED (when the canonical
    ///   accession matched) or a newly-written temp file (when an equivalent
    ///   accession matched, or the canonical BED ends lines with a lone `\r`). Callers may feed this URL directly to tools that
    ///   expect a primer BED.
    /// - `isRewritten`: `true` when `bedURL` points to a freshly-written temp
    ///   file. Callers that own temp-file cleanup can use this to decide
    ///   whether to delete the file after use.
    ///
    /// When `isRewritten` is `true`, the rewritten BED is a temp file in the
    /// system temporary directory and the caller is responsible for deleting
    /// it when no longer needed. When `isRewritten` is `false`, `bedURL` is
    /// the bundle's own BED and must not be deleted by the caller.
    public struct Resolved: Sendable {
        /// URL of the BED to use for downstream primer-aware tools.
        public let bedURL: URL

        /// `true` iff `bedURL` is a rewritten temp copy (not the bundle's own BED).
        ///
        /// When `true`, the caller owns cleanup of `bedURL`.
        public let isRewritten: Bool
    }

    /// Errors thrown by `PrimerSchemeResolver.resolve`.
    public enum ResolveError: Error, LocalizedError, Sendable {
        /// The target reference name is neither the bundle's canonical
        /// accession nor any of its declared equivalents.
        case unknownAccession(bundle: String, requested: String, known: [String])

        /// Rewriting the BED to a temp file failed (e.g., disk I/O error).
        case ioFailure(underlying: Error & Sendable)

        public var errorDescription: String? {
            switch self {
            case .unknownAccession(let bundle, let requested, let known):
                return "Primer scheme \(bundle) does not declare \(requested) as a reference (known: \(known.joined(separator: ", ")))."
            case .ioFailure(let underlying):
                return "Failed to rewrite primer BED: \(underlying.localizedDescription)"
            }
        }
    }

    /// Resolves `bundle` against `targetReferenceName`, returning a `Resolved`
    /// whose `bedURL` may be used by primer-aware tools.
    ///
    /// - Parameters:
    ///   - bundle: The loaded primer-scheme bundle.
    ///   - targetReferenceName: The reference name extracted from the target
    ///     BAM's `@SQ` header (or any caller-chosen reference context).
    /// - Returns: A `Resolved` pointing at either the original BED or a
    ///   rewritten temp BED.
    /// - Throws: `ResolveError.unknownAccession` if the name matches neither
    ///   canonical nor equivalent accessions; `ResolveError.ioFailure` if
    ///   writing the rewritten BED fails.
    public static func resolve(
        bundle: PrimerSchemeBundle,
        targetReferenceName: String
    ) throws -> Resolved {
        let canonical = bundle.manifest.canonicalAccession
        let equivalents = bundle.manifest.equivalentAccessions
        let known = [canonical] + equivalents

        if targetReferenceName == canonical {
            // iVar reads a BED with lone "\r" line ends as one primer and trims only that one, with no words, so
            // such a BED is staged with "\n" ends (PRIMER-BED-CR-IVAR). Other BEDs, CRLF included, go as they are.
            guard hasLoneCarriageReturn(bundle.bedURL) else {
                return Resolved(bedURL: bundle.bedURL, isRewritten: false)
            }
            do {
                let staged = try rewriteBED(source: bundle.bedURL, from: canonical, to: canonical)
                return Resolved(bedURL: staged, isRewritten: true)
            } catch {
                throw ResolveError.ioFailure(underlying: error)
            }
        }

        if equivalents.contains(targetReferenceName)
            || known.contains(where: { accessionsMatch($0, targetReferenceName) }) {
            do {
                let rewritten = try rewriteBED(
                    source: bundle.bedURL,
                    from: canonical,
                    to: targetReferenceName
                )
                return Resolved(bedURL: rewritten, isRewritten: true)
            } catch {
                throw ResolveError.ioFailure(underlying: error)
            }
        }

        throw ResolveError.unknownAccession(
            bundle: bundle.manifest.name,
            requested: targetReferenceName,
            known: known
        )
    }

    /// Compares two accessions ignoring a trailing GenBank version suffix.
    ///
    /// Downloaded genome bundles name their sequence without the version
    /// (`NC_045512`) while primer manifests declare the versioned accession
    /// (`NC_045512.2`). These denote the same reference, so treat them as equal.
    /// Matching is case-insensitive because BAM headers vary in case.
    public static func accessionsMatch(_ lhs: String, _ rhs: String) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        return stripVersion(lhs).caseInsensitiveCompare(stripVersion(rhs)) == .orderedSame
    }

    /// Drops a trailing `.<digits>` version suffix, leaving other dots intact.
    private static func stripVersion(_ accession: String) -> String {
        guard let dot = accession.lastIndex(of: "."), dot != accession.startIndex else {
            return accession
        }
        let suffix = accession[accession.index(after: dot)...]
        guard !suffix.isEmpty, suffix.allSatisfy(\.isNumber) else { return accession }
        return String(accession[..<dot])
    }

    /// Rewrites column 1 of the BED at `source` from `from` to `newName`,
    /// writing the result to a unique temp file. Column structure, tab
    /// separators, and line endings are preserved verbatim; only the first
    /// column is touched.
    ///
    /// Lines whose first column does not match `from` (including empty lines
    /// and lines without a tab) are copied through unchanged.
    ///
    /// A line ends at `\n`, at `\r\n` (one Character in Swift, which `\n` does
    /// not match) or at a lone `\r`, so every primer of a Windows or old-Mac
    /// BED is renamed (PRIMER-REWRITE-CRLF-FIRST-LINE). A `\n` or `\r\n` end is
    /// kept. A lone `\r` end is written as `\n`, because iVar reads a lone-CR
    /// BED as one primer (PRIMER-BED-CR-IVAR).
    private static func rewriteBED(source: URL, from: String, to newName: String) throws -> URL {
        let input = try String(contentsOf: source, encoding: .utf8)
        let isLineEnd: (Character) -> Bool = { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        var rewritten = ""
        for line in input.split(omittingEmptySubsequences: false, whereSeparator: isLineEnd) {
            if let tab = line.firstIndex(of: "\t"), line[..<tab] == from {
                rewritten += newName + line[tab...]
            } else {
                rewritten += line
            }
            if line.endIndex < input.endIndex {
                let lineEnd = input[line.endIndex]
                rewritten.append(lineEnd == "\r" ? "\n" : lineEnd)
            }
        }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("primers-\(UUID().uuidString).bed")
        try rewritten.write(to: tmp, atomically: true, encoding: .utf8)
        return tmp
    }

    /// `true` when the file holds a `\r` byte that no `\n` byte follows. A file
    /// that cannot be read returns `false`, so the caller passes it on as before
    /// and the tool that reads it reports the problem.
    private static func hasLoneCarriageReturn(_ url: URL) -> Bool {
        guard let bytes = try? [UInt8](Data(contentsOf: url)) else { return false }
        return bytes.indices.contains { bytes[$0] == 0x0D && ($0 + 1 == bytes.count || bytes[$0 + 1] != 0x0A) }
    }
}
