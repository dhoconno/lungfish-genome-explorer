// ClassifierExtractionError.swift - Errors produced by ClassifierReadResolver
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import os.log

// MARK: - ClassifierExtractionError

/// Errors produced by `ClassifierReadResolver`.
///
/// Distinct from the lower-level `ExtractionError` so callers can differentiate
/// resolver-scoped failures (BAM-not-found-for-sample, missing Kraken2 output,
/// etc.) from primitive samtools/seqkit failures.
public enum ClassifierExtractionError: Error, LocalizedError, Sendable, Equatable {

    /// The requested tool does not expose BAM-backed reads.
    case unsupportedBAMTool(ClassifierTool)

    /// No BAM file could be found for the given sample ID.
    case bamNotFound(sampleId: String)

    /// The BAM of the given sample is a link to a file outside the result folder. The resolver never reads
    /// it, so the user is told the true cause in place of "not found" (decision W4 of 2.9).
    case bamOutsideResult(sampleId: String)

    /// A TaxTriage result that records no BAM path and has neither of the two names the pipeline gives a sample's BAM
    /// holds more than one BAM file in `minimap2/` whose name fits the sample. Lungfish cannot tell which file holds
    /// the sample's reads, so it reads none, and `names` are the file names, sorted (Phase 3.4 lane EXTRACT,
    /// EXTRACT-PREFIX-SCAN-NO-DATABASE). The Extract sheet, the Extract alert and the CLI show the same words.
    case moreThanOneBAMFitsSample(sampleId: String, names: [String])

    /// The database of a TaxTriage result was built by a Lungfish before 2026.11.6, so it holds no `fitted_bam_samples`
    /// mark, and it records for `sampleId` a BAM whose name is neither `{sample}.bam` nor
    /// `{sample}.{sample}.dwnld.references.bam`. That build took such a file by a fit of its name when the sample's own
    /// BAM was gone, and the file can be another sample's, so the resolver reads none and the words give the command that
    /// builds the database anew (S1/S2 sweep, lane BUILDDB-OLDER-DB-CLI). `fileName` is the recorded BAM's name and
    /// `resultFolder` the folder that holds `taxtriage.sqlite`. The Extract sheet, the Extract alert and the CLI show the
    /// same words.
    case taxTriageBAMBeforeFitMark(sampleId: String, fileName: String, resultFolder: URL)

    /// The NAO-MGS BAM of the given sample was made before the strand fix, so it stores the reads that map to the
    /// reverse strand the wrong way round, or it holds no marker that says otherwise. The resolver never reads it,
    /// and the words say to import the same NAO-MGS results file again (Phase 3.1 lane NAO-BAM-STALE, ruling
    /// UX-NAO-BAM-STALE 4a). The Extract sheet, the Extract alert and both CLI commands show them.
    case naoMgsBAMBeforeStrandFix(sampleId: String)

    /// The Kraken2 per-read classified output file was missing or unreadable.
    case kraken2OutputMissing(URL)

    /// The Kraken2 taxonomy tree could not be loaded from disk.
    case kraken2TreeMissing(URL)

    /// The Kraken2 source FASTQ is in neither the project that holds the result nor where the run recorded it.
    /// The words say to put the read bundle back into the project or classify again there, and the Extract
    /// alert, the BLAST alert and the CLI all show them (W4-COPY-SOURCE).
    case kraken2SourceMissing

    /// A Kraken2 result made in another project names a read that the open project does not hold, so nothing was
    /// read from any other folder (walk WF-3, the UX ruling of 2026-10-26). `place` is the read's place inside the
    /// project, as `Imports/SRR12486983.lungfishfastq`, and `action` the menu item to choose once it is back.
    case sourceNotInProject(place: String, action: SourceRefusalAction)

    /// The menu item that the words of ``sourceNotInProject(place:action:)`` name as the next step.
    public enum SourceRefusalAction: String, Sendable {
        case extract = "Extract"
        case blast = "Verify with BLAST"
    }

    /// The reads at `place` are not the reads a Kraken2 result was made from: of the `named` reads the selection
    /// names, `missing` are not there and `otherLength` are there with another length than kraken2 recorded, so
    /// Extract wrote nothing (BIO-READ-IDENTITY 4.1 and 4.3, lane READ-IDENTITY). A pair counts once.
    case kraken2ReadsChanged(place: String, missing: Int, otherLength: Int, named: Int)

    /// The same refusal for Verify with BLAST and `lungfish-cli blast verify`, which sent nothing to BLAST.
    case kraken2ReadsChangedForBLAST(place: String, missing: Int, otherLength: Int, named: Int)

    /// The selection names `reads` of `taxon`, which the extraction would hold at about `neededBytes`, more than half of
    /// the `physicalMemoryBytes` of this Mac, so Extract opened none of the reads (READ-IDENTITY-EXTRACT-MEMORY, ruling
    /// BIOQA-ROWS-MEMORY item 5). The words are the ruling's proposal, and the UX review sets them.
    case extractionTooLargeForMemory(reads: Int, taxon: String, neededBytes: UInt64, physicalMemoryBytes: UInt64)

    /// A per-sample samtools invocation failed.
    case samtoolsFailed(sampleId: String, stderr: String)

    /// An extracted clipboard payload exceeded the requested cap.
    case clipboardCapExceeded(requested: Int, cap: Int)

    /// Destination directory not writable.
    case destinationNotWritable(URL)

    /// FASTQ → FASTA conversion failed while reading an input record.
    case fastaConversionFailed(String)

    /// A single invocation mixed selectors for a direct result with batch-sample selectors.
    case mixedSampleSelectionModes

    /// Zero reads were extracted despite a non-empty pre-flight estimate.
    case zeroReadsExtracted

    /// Every selected sample was skipped because its classification sidecar or
    /// source FASTQ could not be resolved.
    case allSamplesSkipped([String])

    /// Every selected sample was skipped because the reads at its place are not the reads the result was made
    /// from (BIO-READ-IDENTITY 4.1, Phase 3.0 lane READ-IDENTITY).
    case allSamplesReadsChanged([String])

    /// The underlying extraction was cancelled.
    case cancelled

    /// A clipboard or share destination reached the resolver, which writes only a file or a bundle. Those
    /// rows run `lungfish-cli extract reads --by-classifier` and copy the file it writes (Phase 2.12 lane
    /// 12.11). The words are the ones the command prints for the same refusal.
    case unsupportedCopyDestination

    // MARK: - The words for a BAM that a build before 2026.11.6 may have fitted

    /// The first sentence of the words of ``taxTriageBAMBeforeFitMark(sampleId:fileName:resultFolder:)``. The Extract sheet,
    /// the Extract alert and the CLI show it in the refusal, and the TaxTriage view, the Inspector and BLAST Verify show it in
    /// ``taxTriageBAMBeforeFitMarkNotice(sampleId:fileName:resultFolder:)`` (BIO-WALK-T2-VIEW), so the four read one source.
    public static func taxTriageBAMBeforeFitMarkSentence(sampleId: String, fileName: String) -> String {
        "This result's database was built by a version of Lungfish before 2026.11.6, so the BAM it records for "
            + "sample '\(sampleId)', \(fileName), may be another sample's."
    }

    /// The words that the TaxTriage view, the Inspector and BLAST Verify show for a sample whose recorded BAM, `fileName`,
    /// a database with no `fitted_bam_samples` key holds under neither of the sample's own two names. They open with the
    /// sentence of the refusal. Nothing is extracted there, so they end with the command that builds the database anew and
    /// not with the refusal's sentence about extracted reads. Nothing is refused and no number changes.
    public static func taxTriageBAMBeforeFitMarkNotice(sampleId: String, fileName: String, resultFolder: URL) -> String {
        taxTriageBAMBeforeFitMarkSentence(sampleId: sampleId, fileName: fileName)
            + " \(taxTriageRenameSentence(sampleId: sampleId))"
            + " Run \(taxTriageBuildDbCommand(resultFolder: resultFolder)), then open the result again."
    }

    /// The sentence before the command. The rebuild gives a BAM only to the sample whose name the file starts with, then a
    /// dot, underscore or hyphen, so a sample whose own file holds its name in another case or in the middle has no BAM
    /// after it, and Extract meets ``bamNotFound(sampleId:)`` (TAXTRIAGE-REBUILD-SECOND-REFUSAL).
    private static func taxTriageRenameSentence(sampleId: String) -> String {
        "If sample '\(sampleId)' has its own BAM in the minimap2 folder under a name that holds '\(sampleId)' in another "
            + "case or in the middle, first rename that file to begin with '\(sampleId)' and then a dot, underscore or hyphen."
    }

    /// The command that builds the database of `resultFolder` anew, in the quoting that the words above use. It runs with
    /// `--no-cleanup`, since the default run removes intermediate files and records no step for them
    /// (TAXTRIAGE-REBUILD-CLEANUP-UNRECORDED).
    private static func taxTriageBuildDbCommand(resultFolder: URL) -> String {
        "`lungfish-cli build-db taxtriage \"\(doubleQuoted(resultFolder.path))\" --force --no-cleanup`"
    }

    // MARK: - LocalizedError

    public var errorDescription: String? {
        switch self {
        case .unsupportedBAMTool(let tool):
            return "\(tool.displayName) does not expose BAM-backed reads. Use the classifier extraction path for \(tool.displayName) instead."
        case .bamNotFound(let sampleId):
            return "No BAM file found for sample '\(sampleId)'. The classifier result may be corrupted or imported without the underlying alignment data."
        case .bamOutsideResult(let sampleId):
            return "The BAM file of sample '\(sampleId)' is a link to a file outside this result folder, and LGE extracts reads only from BAM files inside it. Replace the link with a copy of the file and try again."
        case .moreThanOneBAMFitsSample(let sampleId, let names):
            return "More than one BAM file fits sample '\(sampleId)' in minimap2: \(names.joined(separator: ", ")). "
                + "LGE takes a sample's reads from one BAM. Keep only that sample's file in minimap2 and try again."
        case .taxTriageBAMBeforeFitMark(let sampleId, let fileName, let resultFolder):
            return Self.taxTriageBAMBeforeFitMarkSentence(sampleId: sampleId, fileName: fileName)
                + " No reads were extracted. \(Self.taxTriageRenameSentence(sampleId: sampleId))"
                + " Run \(Self.taxTriageBuildDbCommand(resultFolder: resultFolder)), then extract again."
        case .naoMgsBAMBeforeStrandFix(let sampleId):
            return "The alignment file of sample '\(sampleId)' comes from an earlier NAO-MGS import, which stored reads that map to the reverse strand the wrong way round, so Lungfish does not extract reads from it. "
                + "Import the same NAO-MGS results file again in the Import Center (NAO-MGS Results), then extract from the new result. "
                + "The counts and read IDs shown for this result are right."
        case .kraken2OutputMissing(let url):
            return "Kraken2 per-read classification output not found: \(url.lastPathComponent)"
        case .kraken2TreeMissing(let url):
            return "Kraken2 taxonomy tree not found: \(url.lastPathComponent)"
        case .kraken2SourceMissing:
            return "The FASTQ reads this Kraken2 result was made from could not be found or read. "
                + "Put their files or bundle back in the same place in this project, "
                + "or where the run recorded them, then open this result again and try again. "
                + "Or run the classification again in this project."
        case .sourceNotInProject(let place, let action):
            let last = URL(fileURLWithPath: place).lastPathComponent
            let name = URL(fileURLWithPath: last).pathExtension == FASTQBundle.directoryExtension
                ? URL(fileURLWithPath: last).deletingPathExtension().lastPathComponent : last
            return "The reads this result came from, \(place), are not in this project, "
                + "so Lungfish did not look for them anywhere else. "
                + "Import \(name) into this project again, then choose \(action.rawValue)."
        case .kraken2ReadsChanged(let place, let missing, let otherLength, let named):
            return Self.readsChangedWords(
                place: place, missing: missing, otherLength: otherLength, named: named, outcome: nil
            )
        case .kraken2ReadsChangedForBLAST(let place, let missing, let otherLength, let named):
            return Self.readsChangedWords(
                place: place, missing: missing, otherLength: otherLength, named: named,
                outcome: "Lungfish sent nothing to BLAST."
            )
        case .extractionTooLargeForMemory(let reads, let taxon, let neededBytes, let physicalMemoryBytes):
            return "Extracting \(Self.grouped(reads)) reads of \(taxon) needs about \(MemoryWords.bytes(Self.roundedUpForWords(neededBytes))) of memory, "
                + "more than half of this Mac's \(MemoryWords.bytes(physicalMemoryBytes)). "
                + "Choose a smaller taxon, or extract these reads on a Mac with more memory."
        case .samtoolsFailed(let sampleId, let stderr):
            return "samtools view failed for sample '\(sampleId)': \(stderr)"
        case .clipboardCapExceeded(let requested, let cap):
            return "Selection contains \(Self.grouped(requested)) reads, which exceeds the clipboard cap of \(Self.grouped(cap)). Choose Save to File, Save as Bundle, or Share instead."
        case .destinationNotWritable(let url):
            return "Destination is not writable: \(url.path)"
        case .fastaConversionFailed(let reason):
            return "FASTQ → FASTA conversion failed: \(reason)"
        case .mixedSampleSelectionModes:
            return "Cannot combine single-sample and batch-sample selections in one extraction."
        case .zeroReadsExtracted:
            return "The selection produced zero reads. Try adjusting the flag filter or selecting different rows."
        case .allSamplesSkipped(let samples):
            return "No reads could be extracted: \(samples.count) sample(s) were skipped because their classification output "
                + "or FASTQ reads could not be found or read (\(samples.joined(separator: ", "))). "
                + "Put their files or bundle back in the same place in this project, "
                + "or where the run recorded them, and try again. "
                + "Or run the classification again in this project."
        case .allSamplesReadsChanged(let samples):
            return "No reads could be extracted: the reads of \(samples.count) sample(s) (\(samples.joined(separator: ", "))) "
                + "are not the reads this result was made from. They were probably trimmed, filtered or basecalled "
                + "again after the classification. Run the classification again on these reads, or put the reads "
                + "each sample was made from back in the same place in this project, or where the run recorded them."
        case .cancelled:
            return "Extraction was cancelled"
        case .unsupportedCopyDestination:
            return "Clipboard / share destinations are not supported from the CLI"
        }
    }

    /// `bytes` rounded up to the precision `MemoryWords` shows, tenths of a GB below 10 GB and whole GB from there, so a need just
    /// over half of the Mac's memory never reads as exactly that half (READID-MEM-REFUSAL-DIGITS).
    private static func roundedUpForWords(_ bytes: UInt64) -> UInt64 {
        let gigabyte: UInt64 = 1 << 30
        guard bytes >= gigabyte else { return bytes }
        if bytes >= 10 * gigabyte { return (bytes + gigabyte - 1) / gigabyte * gigabyte }
        return (bytes * 10 + gigabyte - 1) / gigabyte * gigabyte / 10
    }

    /// The refusal for `check` of the reads at `place`, Extract's or, when `forBLAST`, BLAST's.
    public static func readsChanged(place: String, check: KrakenReadCheck, forBLAST: Bool = false) -> Self {
        forBLAST
            ? .kraken2ReadsChangedForBLAST(place: place, missing: check.missing, otherLength: check.otherLength, named: check.named)
            : .kraken2ReadsChanged(place: place, missing: check.missing, otherLength: check.otherLength, named: check.named)
    }

    /// The words of the two refusals (the BIO ruling's 4.3). When none of the reads is there and none has another
    /// length, the place may hold other reads under the same name, and the words say so (4.5, case (c)). `outcome` is
    /// what BLAST did, and nil gives Extract's. Both forms end with what Lungfish did and what to try (UX SF-1).
    private static func readsChangedWords(place: String, missing: Int, otherLength: Int, named: Int, outcome: String?) -> String {
        let nothing = outcome ?? "Lungfish extracted nothing."
        let next = "Run the classification again on these reads, or put the reads it was made from back at \(place)."
        if missing == named, otherLength == 0 {
            return "None of the reads this result names are in \(place). It may hold other reads under the same name. \(nothing) \(next)"
        }
        return "The reads at \(place) are not the reads this result was made from. Of the \(named) \(named == 1 ? "read" : "reads") it names, "
            + "\(missing) \(missing == 1 ? "is" : "are") missing and \(otherLength) \(otherLength == 1 ? "has" : "have") another length. "
            + "They were probably trimmed, filtered or basecalled again after the classification. \(nothing) \(next)"
    }

    /// `count` with its digits grouped as a person reads them, 60,000,000, in the en_US form the rest of the words use
    /// (READID-MEM-REFUSAL-DIGITS).
    private static func grouped(_ count: Int) -> String {
        count.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    /// `text` made safe to paste between double quotes in a shell, with a backslash before each `\`, `"`, `$` and backtick.
    private static func doubleQuoted(_ text: String) -> String {
        var quoted = ""
        for character in text {
            if "\\\"$`".contains(character) { quoted.append("\\") }
            quoted.append(character)
        }
        return quoted
    }

    /// Whether the error is a refusal that the extraction itself would hit again, so a pre-flight estimate that
    /// ends in it leaves nothing to run. True for exactly the five BAM refusals (Phase 2.12 lane 12.26, U-W2,
    /// Phase 3.1 lane NAO-BAM-STALE, Phase 3.4 lane EXTRACT, and S1/S2 sweep lane BUILDDB-OLDER-DB-CLI).
    public var blocksExtraction: Bool {
        switch self {
        case .bamNotFound, .bamOutsideResult, .moreThanOneBAMFitsSample, .naoMgsBAMBeforeStrandFix,
             .taxTriageBAMBeforeFitMark:
            return true
        default:
            return false
        }
    }
}
