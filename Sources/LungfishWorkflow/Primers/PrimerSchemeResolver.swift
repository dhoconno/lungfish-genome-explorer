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
///   iVar reads it as one primer (PRIMER-BED-CR-IVAR), or a primer line has no
///   strand, which the temp copy takes from the primer's name.
/// - Equivalent match: produces a rewritten BED in the system temporary
///   directory with column 1 replaced and the remaining tab-separated columns
///   preserved verbatim, except a strand taken from a primer's name.
/// - A primer line with no `+` or `-` in column 6 whose name gives no direction:
///   throws `ResolveError.primerWithoutDirection` (PRIMER-BED-NO-STRAND-WRONG-TRIM).
/// - No match: throws `ResolveError.unknownAccession` listing known accessions.
/// - A scheme whose reference holds several sequences, or whose BED names more than one in column 1: throws
///   `ResolveError.severalSequences`, because iVar ignores the BED's sequence names (REV-F10 B2).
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

        /// `true` when the staged copy took the strand of a primer line with none from the primer's name
        /// (PRIMER-BED-NO-STRAND-WRONG-TRIM), so the run's record says so (``strandsFromNamesNote``).
        public internal(set) var strandsFromNames = false
    }

    /// Errors thrown by `PrimerSchemeResolver.resolve`.
    public enum ResolveError: Error, LocalizedError, Sendable {
        /// The target reference name is neither the bundle's canonical
        /// accession nor any of its declared equivalents.
        case unknownAccession(bundle: String, requested: String, known: [String])

        /// Rewriting the BED to a temp file failed (e.g., disk I/O error).
        case ioFailure(underlying: Error & Sendable)

        /// A primer line of the scheme's BED file has no `+` or `-` in column 6, and its name gives no direction
        /// (PRIMER-BED-NO-STRAND-WRONG-TRIM). `line` counts from 1.
        case primerWithoutDirection(scheme: String, primer: String, line: Int)

        /// The scheme's reference or its BED names several sequences. iVar matches a primer to a read by position and
        /// never reads the BED's first column, so one trim would clip reads on each sequence with the primers of the
        /// others (REV-F10 B2). `sequences` are the reference's contigs, or the BED's column 1 names in BED order.
        case severalSequences(scheme: String, sequences: [String])

        public var errorDescription: String? {
            switch self {
            case .unknownAccession(let bundle, let requested, let known):
                return "Primer scheme \(bundle) does not declare \(requested) as a reference (known: \(known.joined(separator: ", ")))."
            case .ioFailure(let underlying):
                return "Failed to rewrite primer BED: \(underlying.localizedDescription)"
            case .primerWithoutDirection(let scheme, let primer, let line):
                return "Primer trim did not run. Primer scheme \(scheme) has no strand column, and primer \(primer) on line "
                    + "\(line) has no direction in its name. Add + or - as column 6 of its BED file, import it as a new "
                    + "primer scheme, and run the trim again."
            case .severalSequences(let scheme, let sequences):
                return "Primer trim did not run. Primer scheme \(scheme) tiles \(sequences.count) sequences. iVar matches primers to reads by position and ignores sequence names, so one trim would clip reads on each sequence with the primers of the others. "
                    + PrimerSchemeResolver.oneSequenceAtATimeAdvice
            }
        }
    }

    /// The advice that ends both refusals of a trim over several sequences, this resolver's of a scheme and
    /// `bam primer-trim`'s of a BAM. A BAM mapped to all the sequences of a scheme is refused too, so the person maps
    /// the reads to one sequence at a time and trims each BAM with that sequence's own primers (F12, KNOWN-ISSUES-BIO-2).
    public static let oneSequenceAtATimeAdvice = "Map the reads to one sequence at a time, import that sequence's primers "
        + "as their own primer scheme, and trim each BAM."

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
    ///   writing the rewritten BED fails; `ResolveError.severalSequences` if the
    ///   scheme's reference holds more than one sequence, or its BED's primer lines name more than one (REV-F10 B2).
    ///   - sameSequenceAs: Other names of the target's own sequence that the caller declares, such as NC_045512.2 for
    ///     Viral Recon's MN908947.3 (``ViralReconReferenceCatalog/equivalentAccessions``). A scheme whose one sequence
    ///     is such a name, and that declares neither the target nor an equivalent of it, gets column 1 renamed to the
    ///     target, as an equivalent it declares does (L6 SCHEME-CAPS).
    public static func resolve(
        bundle: PrimerSchemeBundle,
        targetReferenceName: String,
        sameSequenceAs aliases: [String] = []
    ) throws -> Resolved {
        let canonical = bundle.manifest.canonicalAccession
        let equivalents = bundle.manifest.equivalentAccessions
        let known = bundle.manifest.knownReferenceNames
        // A catalogue bundle may tile several sequences (influenza segments, a region panel). iVar matches a primer to
        // a read by position and never reads the BED's first column, so one trim would clip the reads of each sequence
        // with the primers of the others. Such a bundle is refused with words (REV-F10 B2). A bundle of one contig names
        // that contig in its BED, so a BAM on it takes the BED as it is (F10).
        let ownContigs = Set(bundle.manifest.referenceFasta?.contigs.map(\.name) ?? [])
        if ownContigs.count > 1 {
            throw ResolveError.severalSequences(
                scheme: bundle.manifest.displayName,
                sequences: bundle.manifest.referenceFasta?.contigs.map(\.name) ?? [])
        }
        // The reference is optional at import, and a scheme imported without it, or by v2026.11.27, holds no
        // `referenceFasta`, so the BED's own first column decides too, whatever the manifest holds (REV-F10 B2).
        let bedText = try? String(contentsOf: bundle.bedURL, encoding: .utf8)
        let bedSequences = bedText.map(primerSequenceNames(in:)) ?? []
        if bedSequences.count > 1 {
            throw ResolveError.severalSequences(scheme: bundle.manifest.displayName, sequences: bedSequences)
        }

        // iVar matches a primer at either end of a read when its line has no strand, and cut template bases off reads
        // near primer sites (PRIMER-BED-NO-STRAND-WRONG-TRIM). Such a line is staged with the strand its name gives, and
        // the scheme is refused, outside the do/catch blocks so the words stay, when a strandless name gives none.
        let strands = bedText.map(strandlessPrimerLines(in:))
        if let first = strands?.undirected.first {
            throw ResolveError.primerWithoutDirection(scheme: bundle.manifest.displayName, primer: first.name, line: first.line)
        }
        let fillStrands = (strands?.count ?? 0) > 0

        if targetReferenceName == canonical || ownContigs.contains(targetReferenceName) {
            // iVar reads a BED with lone "\r" line ends as one primer and trims only that one, with no words, so
            // such a BED is staged with "\n" ends (PRIMER-BED-CR-IVAR). Other BEDs, CRLF included, go as they are.
            guard fillStrands || hasLoneCarriageReturn(bundle.bedURL) else {
                return Resolved(bedURL: bundle.bedURL, isRewritten: false)
            }
            do {
                let staged = try rewriteBED(source: bundle.bedURL, from: canonical, to: canonical, fillStrands: fillStrands)
                return Resolved(bedURL: staged, isRewritten: true, strandsFromNames: fillStrands)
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
                    to: targetReferenceName,
                    fillStrands: fillStrands
                )
                return Resolved(bedURL: rewritten, isRewritten: true, strandsFromNames: fillStrands)
            } catch {
                throw ResolveError.ioFailure(underlying: error)
            }
        }

        // An imported scheme on NC_045512.2 alone passed the Viral Recon picker and then threw here, because
        // `accessionsMatch` strips only versions (claude/CHAIR.md Q2). The BED's own name is renamed, so a BED whose
        // column 1 differs from its manifest's canonical accession by a version is renamed too.
        let ownName = bedSequences.first ?? canonical
        if !ownName.isEmpty, aliases.contains(where: { accessionsMatch($0, ownName) }) {
            do {
                let rewritten = try rewriteBED(
                    source: bundle.bedURL, from: ownName, to: targetReferenceName, fillStrands: fillStrands)
                return Resolved(bedURL: rewritten, isRewritten: true, strandsFromNames: fillStrands)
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

    /// The distinct sequence names in column 1 of the primer lines of the BED text `text`, each once, in the order the BED
    /// first names them. A primer line has a name column and is none of the lines ``primerColumns(_:)`` skips, so a blank,
    /// `#`, `track` or `browser` line names no sequence. A line ends as in ``rewriteBED(source:from:to:fillStrands:)``.
    static func primerSequenceNames(in text: String) -> [String] {
        var names: [String] = []
        var seen = Set<String>()
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
        for line in lines {
            let columns = primerColumns(line)
            guard columns.count >= 4 else { continue }
            let name = columns[0].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, seen.insert(name).inserted { names.append(name) }
        }
        return names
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
    /// BED as one primer (PRIMER-BED-CR-IVAR). With `fillStrands`, a primer line with no strand is written as 6 columns
    /// with the strand its name gives (``lineWithStrandFromName(_:)``, PRIMER-BED-NO-STRAND-WRONG-TRIM).
    private static func rewriteBED(source: URL, from: String, to newName: String, fillStrands: Bool) throws -> URL {
        let input = try String(contentsOf: source, encoding: .utf8)
        let rewritten = rewrittenBEDText(input, renaming: (from, newName), fillStrands: fillStrands)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("primers-\(UUID().uuidString).bed")
        try rewritten.write(to: tmp, atomically: true, encoding: .utf8)
        return tmp
    }

    /// The BED file text `text` with the strand each primer line of no strand gets from its name, as ``resolve(bundle:targetReferenceName:sameSequenceAs:)``
    /// stages a scheme (PRIMER-BED-NO-STRAND-WRONG-TRIM), and no name renamed. Line ends are kept as
    /// ``rewriteBED(source:from:to:fillStrands:)`` keeps them, so a lone `\r` becomes `\n`. A line whose name gives no
    /// direction is kept as it is, so a caller refuses such a line first (``strandlessPrimerLines(in:)``).
    public static func bedTextWithStrandsFromNames(_ text: String) -> String {
        rewrittenBEDText(text, renaming: nil, fillStrands: true)
    }

    /// The text ``rewriteBED(source:from:to:fillStrands:)`` writes: column 1 renamed where it reads `renaming.from`, and
    /// with `fillStrands` the strand of each primer line that has none taken from its name.
    private static func rewrittenBEDText(_ input: String, renaming: (from: String, to: String)?, fillStrands: Bool) -> String {
        let isLineEnd: (Character) -> Bool = { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        var rewritten = ""
        for line in input.split(omittingEmptySubsequences: false, whereSeparator: isLineEnd) {
            var text = String(line)
            if let renaming, let tab = line.firstIndex(of: "\t"), line[..<tab] == renaming.from {
                text = renaming.to + line[tab...]
            }
            rewritten += fillStrands ? lineWithStrandFromName(text) : text
            if line.endIndex < input.endIndex {
                let lineEnd = input[line.endIndex]
                rewritten.append(lineEnd == "\r" ? "\n" : lineEnd)
            }
        }
        return rewritten
    }

    /// `true` when the file holds a `\r` byte that no `\n` byte follows. A file
    /// that cannot be read returns `false`, so the caller passes it on as before
    /// and the tool that reads it reports the problem. The command's staging of a caller's BED reads it too
    /// (``ViralReconPrimerStager/primerBEDWithStrandsFromNames(at:in:)``).
    static func hasLoneCarriageReturn(_ url: URL) -> Bool {
        guard let bytes = try? [UInt8](Data(contentsOf: url)) else { return false }
        return bytes.indices.contains { bytes[$0] == 0x0D && ($0 + 1 == bytes.count || bytes[$0 + 1] != 0x0A) }
    }
}
