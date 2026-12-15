import Foundation
import LungfishIO

public enum ViralReconPrimerStager {
    public enum StageError: Error, LocalizedError, Sendable, Equatable {
        case emptyReference
        case invalidBEDLine(String)
        case invalidBEDCoordinate(String)
        case referenceSequenceMissing(contig: String, available: [String])

        public var errorDescription: String? {
            switch self {
            case .emptyReference:
                return "The reference FASTA holds no sequences."
            case .invalidBEDLine(let line):
                return "The primer BED has a line with fewer than four columns: \(line)"
            case .invalidBEDCoordinate(let line):
                return "The primer BED has coordinates outside the reference: \(line)"
            case .referenceSequenceMissing(let contig, let available):
                return "The primer scheme is written against \(contig), but the reference holds \(available.joined(separator: ", ")). Remove that reference bundle from the project and run again so LGE downloads \(contig)."
            }
        }
    }

    public static func stage(
        primerBundleURL: URL,
        referenceFASTAURL: URL,
        referenceName: String,
        destinationDirectory: URL
    ) throws -> ViralReconPrimerSelection {
        let bundle = try PrimerSchemeBundle.load(from: primerBundleURL)
        // NC_045512.2 is MN908947.3 under its RefSeq name, so a scheme on it alone is staged with column 1 renamed to
        // the reference's name, as the capability function promises when the picker lists it (L6 SCHEME-CAPS).
        let resolved = try PrimerSchemeResolver.resolve(
            bundle: bundle, targetReferenceName: referenceName,
            sameSequenceAs: referenceName == ViralReconReferenceCatalog.canonicalAccession
                ? ViralReconReferenceCatalog.equivalentAccessions.sorted() : [])
        // The resolver's temp copy is ours to delete once it is copied into primers/ (PRIMER-BED-CR-IVAR).
        defer {
            if resolved.isRewritten { try? FileManager.default.removeItem(at: resolved.bedURL) }
        }

        let primersDirectory = destinationDirectory.appendingPathComponent("primers", isDirectory: true)
        try FileManager.default.createDirectory(at: primersDirectory, withIntermediateDirectories: true)

        let stagedBEDURL = primersDirectory.appendingPathComponent("primers.bed")
        try stageBED(from: resolved.bedURL, to: stagedBEDURL)

        let stagedFASTAURL = primersDirectory.appendingPathComponent("primers.fasta")
        let derivedFasta: Bool
        if let bundledFASTAURL = bundle.fastaURL {
            try replaceItem(at: stagedFASTAURL, withCopyOf: bundledFASTAURL)
            derivedFasta = false
        } else {
            try derivePrimerFASTA(
                bedURL: stagedBEDURL,
                referenceFASTAURL: referenceFASTAURL,
                outputURL: stagedFASTAURL
            )
            derivedFasta = true
        }

        let suffixes = inferSuffixes(in: stagedBEDURL)
        return ViralReconPrimerSelection(
            bundleURL: primerBundleURL,
            displayName: bundle.manifest.displayName,
            bedURL: stagedBEDURL,
            fastaURL: stagedFASTAURL,
            leftSuffix: suffixes.left,
            rightSuffix: suffixes.right,
            derivedFasta: derivedFasta
        )
    }

    /// Stages the primer BED without deriving the primer FASTA.
    ///
    /// No bundled SARS-CoV-2 scheme ships `primers.fasta`, so the sequences have
    /// to be cut out of the reference. The wizard has no reference to cut from
    /// until the launch path has acquired one, so it stages the BED here and the
    /// launch path completes the selection with `stage`.
    public static func stageBEDOnly(
        primerBundleURL: URL,
        referenceName: String,
        destinationDirectory: URL
    ) throws -> ViralReconPrimerSelection {
        let bundle = try PrimerSchemeBundle.load(from: primerBundleURL)
        // NC_045512.2 is MN908947.3 under its RefSeq name, so a scheme on it alone is staged with column 1 renamed to
        // the reference's name, as the capability function promises when the picker lists it (L6 SCHEME-CAPS).
        let resolved = try PrimerSchemeResolver.resolve(
            bundle: bundle, targetReferenceName: referenceName,
            sameSequenceAs: referenceName == ViralReconReferenceCatalog.canonicalAccession
                ? ViralReconReferenceCatalog.equivalentAccessions.sorted() : [])
        // The resolver's temp copy is ours to delete once it is copied into primers/ (PRIMER-BED-CR-IVAR).
        defer {
            if resolved.isRewritten { try? FileManager.default.removeItem(at: resolved.bedURL) }
        }

        let primersDirectory = destinationDirectory.appendingPathComponent("primers", isDirectory: true)
        try FileManager.default.createDirectory(at: primersDirectory, withIntermediateDirectories: true)

        let stagedBEDURL = primersDirectory.appendingPathComponent("primers.bed")
        try stageBED(from: resolved.bedURL, to: stagedBEDURL)

        // Returns nil rather than a path to a file it did not write: the launch
        // path completes the selection once it has a reference to cut from, and
        // a placeholder path would be indistinguishable from a real one.
        var stagedFASTAURL: URL?
        let derivedFasta: Bool
        if let bundledFASTAURL = bundle.fastaURL {
            let destination = primersDirectory.appendingPathComponent("primers.fasta")
            try replaceItem(at: destination, withCopyOf: bundledFASTAURL)
            stagedFASTAURL = destination
            derivedFasta = false
        } else {
            derivedFasta = true
        }

        let suffixes = inferSuffixes(in: stagedBEDURL)
        return ViralReconPrimerSelection(
            bundleURL: primerBundleURL,
            displayName: bundle.manifest.displayName,
            bedURL: stagedBEDURL,
            fastaURL: stagedFASTAURL,
            leftSuffix: suffixes.left,
            rightSuffix: suffixes.right,
            derivedFasta: derivedFasta
        )
    }

    /// The copy of a caller's primer BED that `workflow run nf-core/viralrecon` hands the engine in its place, written as
    /// `primers.bed` in `directory`, or nil when the caller's file goes as it is. The copy is the BED the wizard stages
    /// from a scheme of the same file (``stage(primerBundleURL:referenceFASTAURL:referenceName:destinationDirectory:)``),
    /// made by the same two steps, so the two cannot disagree:
    /// - The resolver's rewrite, on the resolver's own trigger. iVar matches a primer line of no strand at either end of a
    ///   read, and reads a BED with lone `\r` line ends as one primer, so a BED with either takes the strand each primer's
    ///   name gives and `\n` line ends (PRIMER-BED-NO-STRAND-WRONG-TRIM, PRIMER-BED-CR-IVAR, L6 reviews BIO backlog 5 and
    ///   fix BIO SF2).
    /// - ``stageBED(from:to:)``'s cut. viralrecon stops on a BED of 7 or 8 columns or with a `track`, `browser`, `#` or
    ///   blank line, so such a BED is cut to its primer lines of six columns (``primerLinesOfSixColumns(_:)``, F-BED6).
    ///
    /// So the copy is made exactly when the wizard's staging would not copy the file as it is. A file that is not text,
    /// such as a gzip BED, goes as it is. A line whose name gives no direction is refused before the run
    /// (``ViralReconPrimerSchemePolicy/runRefusal(primerBEDAt:ownReference:)``).
    public static func stagedCopy(ofPrimerBEDAt source: URL, in directory: URL) throws -> URL? {
        guard let text = try? String(contentsOf: source, encoding: .utf8) else { return nil }
        let rewritten = PrimerSchemeResolver.strandlessPrimerLines(in: text).count > 0
            || PrimerSchemeResolver.hasLoneCarriageReturn(source)
            ? PrimerSchemeResolver.bedTextWithStrandsFromNames(text) : nil
        guard let stagedText = primerLinesOfSixColumns(rewritten ?? text) ?? rewritten else { return nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent("primers.bed")
        try stagedText.write(to: staged, atomically: true, encoding: .utf8)
        return staged
    }

    private static func isLineEnd(_ character: Character) -> Bool {
        character == "\n" || character == "\r\n" || character == "\r"
    }

    private static func replaceItem(at destination: URL, withCopyOf source: URL) throws {
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    /// nf-core/viralrecon's COLLAPSE_PRIMERS step (`bin/collapse_primer_bed.py`) unpacks exactly six tab columns from
    /// every line of the file. A BED with a sequence column (7 or 8 columns, as the PrimalScheme catalogue has) stops
    /// the run with a Python ValueError (REV-F10 B1), and so does a line that is no primer line, a blank line or a `#`,
    /// `track` or `browser` line, which gives "expected 6, got 1" even in a BED of six columns. Such a BED is staged as
    /// its primer lines cut to their first six columns. A BED of primer lines of six columns or fewer is copied as it is.
    /// The command's copy of a caller's BED is cut by the same function (``stagedCopy(ofPrimerBEDAt:in:)``, F-BED6).
    private static func stageBED(from source: URL, to destination: URL) throws {
        let text = try String(contentsOf: source, encoding: .utf8)
        guard let primerLines = primerLinesOfSixColumns(text) else {
            return try replaceItem(at: destination, withCopyOf: source)
        }
        try primerLines.write(to: destination, atomically: true, encoding: .utf8)
    }

    /// The primer lines of the BED file text `text`, each cut to its first six columns and ended with `\n`, or nil when
    /// `text` holds no primer line, or holds primer lines only and none of more than six columns, so the file goes as it
    /// is. A primer line is one ``PrimerSchemeResolver/primerColumns(_:)`` reads: not blank and no `#`, `track` or
    /// `browser` line.
    static func primerLinesOfSixColumns(_ text: String) -> String? {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: isLineEnd)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        // The end of the last line leaves one empty piece, which is no blank line.
        if let last = text.last, isLineEnd(last) { lines.removeLast() }
        let primerLines = lines.filter { !PrimerSchemeResolver.primerColumns(Substring($0)).isEmpty }
        let widest = primerLines.map { $0.split(separator: "\t", omittingEmptySubsequences: false).count }.max() ?? 0
        guard !primerLines.isEmpty, primerLines.count < lines.count || widest > 6 else { return nil }
        let sixColumns = primerLines.map {
            $0.split(separator: "\t", omittingEmptySubsequences: false).prefix(6).joined(separator: "\t")
        }
        return sixColumns.joined(separator: "\n") + "\n"
    }

    private static func derivePrimerFASTA(
        bedURL: URL,
        referenceFASTAURL: URL,
        outputURL: URL
    ) throws {
        let references = try loadReferenceSequences(from: referenceFASTAURL)
        guard !references.isEmpty else { throw StageError.emptyReference }
        let bed = try String(contentsOf: bedURL, encoding: .utf8)
        var records: [String] = []

        // A line ends at "\n", at "\r\n" (one Character in Swift, which "\n" does not match) or at a lone "\r", so the
        // FASTA holds a record for every primer of a Windows or old-Mac BED (VIRALRECON-PRIMER-FASTA-CRLF).
        for rawLine in bed.split(omittingEmptySubsequences: false, whereSeparator: isLineEnd) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count >= 4 else { throw StageError.invalidBEDLine(line) }
            guard let reference = references[columns[0]] else {
                throw StageError.referenceSequenceMissing(
                    contig: columns[0], available: references.keys.sorted())
            }
            guard let start = Int(columns[1]), let end = Int(columns[2]),
                  start >= 0, end > start, end <= reference.count else {
                throw StageError.invalidBEDCoordinate(line)
            }

            let name = columns[3]
            var sequence = slice(reference, start: start, end: end)
            if columns.count >= 6, columns[5] == "-" {
                sequence = reverseComplement(sequence)
            }
            records.append(">\(name)\n\(sequence)")
        }

        try (records.joined(separator: "\n") + "\n").write(to: outputURL, atomically: true, encoding: .utf8)
    }

    /// Reads a FASTA as text, transparently decompressing gzip/bgzip input.
    ///
    /// Reference FASTAs inside downloaded `.lungfishref` genome bundles are
    /// stored bgzip-compressed (`sequence.fa.gz`). Reading those as UTF-8 text
    /// fails with `NSFileReadCorruptFileError`, so decompress by extension.
    public static func readFASTAText(at url: URL) throws -> String {
        guard isCompressedFASTA(url) else {
            return try String(contentsOf: url, encoding: .utf8)
        }
        return try GzipInputStream(url: url).readAllSync()
    }

    /// Whether `url` names a gzip-compressed FASTA.
    ///
    /// Broader than `URL.isGzipCompressed`, which only recognises `.gz`:
    /// references in the wild also arrive as `.bgz` and `.gzip`.
    public static func isCompressedFASTA(_ url: URL) -> Bool {
        ["gz", "bgz", "gzip"].contains(url.pathExtension.lowercased())
    }

    private static func loadReferenceSequences(from url: URL) throws -> [String: String] {
        let contents = try readFASTAText(at: url)
        var sequences: [String: String] = [:]
        var currentID: String?
        var currentSequence = ""

        func flushCurrentSequence() {
            guard let currentID else { return }
            sequences[currentID] = currentSequence.uppercased()
        }

        for rawLine in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix(">") {
                flushCurrentSequence()
                let header = String(line.dropFirst())
                currentID = header.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? header
                currentSequence = ""
            } else {
                currentSequence += line
            }
        }
        flushCurrentSequence()
        return sequences
    }

    private static func slice(_ sequence: String, start: Int, end: Int) -> String {
        let startIndex = sequence.index(sequence.startIndex, offsetBy: start)
        let endIndex = sequence.index(sequence.startIndex, offsetBy: end)
        return String(sequence[startIndex..<endIndex])
    }

    private static func reverseComplement(_ sequence: String) -> String {
        String(sequence.reversed().map { base in
            switch base {
            case "A": return "T"
            case "C": return "G"
            case "G": return "C"
            case "T": return "A"
            default: return "N"
            }
        })
    }

    private static func inferSuffixes(in bedURL: URL) -> (left: String, right: String) {
        guard let bed = try? String(contentsOf: bedURL, encoding: .utf8) else {
            return ("_LEFT", "_RIGHT")
        }
        let names = bed.split(whereSeparator: isLineEnd).compactMap { line -> String? in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 4 else { return nil }
            return String(columns[3])
        }

        // One rule reads a direction from a primer name, the one the resolver stages strands with, so iVar's strand and
        // Viral Recon's suffixes cannot disagree (PRIMER-BED-NO-STRAND-WRONG-TRIM). Separator first, then the words in
        // the rule's order, so `_LEFT` is not shadowed by `_L`. The suffix keeps the source casing, as iVar reads it.
        let suffixes = names.compactMap { PrimerSchemeResolver.primerDirection(ofName: $0)?.suffix }
        for separator in ["_", "-"] {
            for word in PrimerSchemeResolver.primerDirectionWords {
                if let matchedLeft = suffixes.first(where: { $0.uppercased() == separator + word.left }),
                   let matchedRight = suffixes.first(where: { $0.uppercased() == separator + word.right }) {
                    return (matchedLeft, matchedRight)
                }
            }
        }
        return ("_LEFT", "_RIGHT")
    }
}
