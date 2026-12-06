// DemultiplexError.swift - Errors thrown by the demultiplexing pipeline
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import os.log

// MARK: - Demultiplex Error

public enum DemultiplexError: Error, LocalizedError, Sendable {
    case inputFileNotFound(URL)
    case cutadaptFailed(exitCode: Int32, stderr: String)
    case noBarcodes
    case combinatorialRequiresSampleAssignments
    case outputParsingFailed(String)
    case bundleCreationFailed(barcode: String, underlying: String)
    case noOutputResults
    case emptyAdapterSequences(kitName: String)
    case ambiguousAdapterSequences(kitName: String)
    case kitSequencesUnderCheck(kitName: String)
    /// A custom definition names a built-in kit whose sequences are being checked in its `# kit:` line and holds a pair
    /// of that kit's table, as the Demux tab's Demultiplex button wrote it in builds 2026.11.3 to 2026.11.7.
    case definitionHoldsKitSequencesUnderCheck(kitName: String)
    /// A search of the read bases at 5' End or 3' End with a dual kit and no sample sheet, or with a dual Illumina-family
    /// kit, which leaves one barcode of each pair free (BIO-BARE-REVERSE item 1). The words of a kit that is not built in,
    /// a custom definition, also name the 5' and 3' distances. `builtIn` is whether the kit is one of the registry's, set
    /// where the refusal is thrown from the kit's id, so a definition named like a built-in kit still gets the words of a
    /// definition (DEMUX-DUAL-WORDS-BY-NAME).
    case dualKitNeedsBothEnds(kitName: String, builtIn: Bool)
    case binCountExceeded(count: Int, limit: Int)
    case exactBareBarcodeUnsupported
    case fileSetNeedsInterleaving(bundleName: String, fileNames: [String])
    /// ``DemultiplexSearchRouteOwner`` refused the run, for the reason the words give.
    case searchRouteRefused(String)
    /// No barcode of a search of the read bases beat BIO's chance floor (L5, 3.3 tally).
    /// On the route that reads a custom dual-index definition's secondary sequence both ways, the words say the way the
    /// column is written is not the cause (DEMUX-DUAL-FORM, UX-WORDS-2 section 3 (b)). `engine` is the engine the run's
    /// record names. A run that searched the read sequences is told to set the Distance of each end `location` reads, and
    /// a Read Names run or an error with no engine names no distance (DEMUX-DISTANCE-WORDS). `pairedReadsSearchedApart` is
    /// whether the run searched pairs of reads one read at a time with a dual-index kit, so a row whose two barcodes sit in
    /// different mates matches no read, and the words say so (DETECT-INLINE-DUAL).
    case noBarcodeAboveChance(
        kitName: String, readsSecondaryBothWays: Bool = false, engine: DemultiplexEngine? = nil,
        location: BarcodeLocation = .bothEnds, pairedReadsSearchedApart: Bool = false
    )
    /// A search of the read bases with a kit whose barcodes are so short that half of all reads or more match one by
    /// chance, which the floor cannot tell from reads with no barcode, and no opt-in (DEMUX-FLOOR-SATURATED-KIT).
    case chanceCheckCannotJudgeKit(kitName: String)
    /// The same refusal for a kit whose cutadapt lines have no side anchored with `^` or `$`, such as the built-in Fluidigm
    /// Access Array kit. Cutadapt searches its barcodes anywhere in the read, so nearly every read matches one, and the words
    /// name the routes made for such a kit (BIO-SATKIT-FLUIDIGM item 4).
    case chanceCheckCannotJudgeKitSearchedAnywhere(kitName: String)
    /// The same refusal for a kit searched as linked pairs with neither side anchored, the lines of a dual kit with a sample
    /// sheet in the bare context (BIO-DUAL-ANCHOR item 8). A custom dual-index definition at Both Ends with no sample sheet
    /// wrote such lines until BIO-DUAL-ANCHOR anchored them. Cutadapt searches each side anywhere in the read and also
    /// counts 3 bases of a side at a read end, so reads that carry no barcode match a pair by chance (BIO-SATKIT-ANYWHERE
    /// items 3 and 4). The words name no Fluidigm route, and no sample-sheet route, which BIO did not check.
    case chanceCheckCannotJudgeKitPairsSearchedAnywhere(kitName: String)
    /// A dual-index run at Both Ends with no sample sheet, a custom definition or a built-in dual kit, whose pairs, strands
    /// and 5' and 3' distances give cutadapt more than ``DemultiplexingPipeline/observedPairLineCap`` lines. Cutadapt spends a
    /// fixed time a run that grows with its lines before it reads the first read, about 29 ms a line, so such a run is
    /// refused before it starts (BIO-DUAL-ANCHOR item 5, DEMUX-BUILTIN-DUAL-LINES). `lines` is counted without the clamp the
    /// decision uses and is `Int.max` when that count overflows, which the words print as "more than" (DEMUX-CAP-CLAMPED-LINES-WORDS).
    case tooManySearchLines(kitName: String, pairs: Int, maxDistanceFrom5Prime: Int, maxDistanceFrom3Prime: Int, lines: Int)
    /// A run at one end whose barcodes and typed distance give cutadapt more than ``DemultiplexingPipeline/observedPairLineCap``
    /// lines: a single-index kit, a dual kit with 5' End or 3' End, or a sample sheet with one of them. `lines` is one for each
    /// strand of each of `barcodes` barcodes and each distance of the end searched, `Int.max` when the count overflows, as it
    /// does for a typed distance of `Int.max` (DEMUX-ONEEND-INTMAX-CRASH).
    case tooManyOneEndSearchLines(kitName: String, barcodes: Int, fromThreePrime: Bool, distance: Int, lines: Int)
    /// An Exact Bare Barcode run whose first read names carry `present` of the kit's barcodes, two or more, so the barcodes
    /// were read as an index and the search of the read sequences finds them there only by chance (DEMUX-EXACT-BARE-NO-FLOOR,
    /// BIO-DEMUX-THREE item 7). The words name the split by the read names and the opt-in.
    case exactBareBarcodesInReadNames(kitName: String, present: Int)
    /// An Exact Bare Barcode run whose first `read` reads hold `tagged` that carry the Fluidigm CS1 or CS2 tag, 5% or more
    /// (FLD-BIO section 2c). The words name the ONT Fluidigm route and the split by the read names.
    case exactBareFluidigmTags(tagged: Int, read: Int)
    /// The split by the read names read reads and found an index of the kit in none of their names (UX SF3).
    case noReadNameIndex(kitName: String)
    /// Detect Barcodes read the first read names of a file for an Illumina or Element kit and found no index (L9).
    case readNamesCarryNoIndex(kitName: String, namesRead: Int)
    /// A custom dual-index definition at Both Ends with no sample sheet whose first reads fit its rows both with the
    /// secondary sequence as written and reverse complemented, in different rows, while no row carries a form
    /// (DEMUX-DUAL-FORM, BIO-DUAL-FORM item 2). `rows` are the rows of those reads in the definition's order.
    case dualFormUndecided(kitName: String, rows: [String])
    /// The same definition whose rows carry the secondary sequence in both forms. The rows of the form fewer rows carry are
    /// named in the list of that form and the other list is empty, and both lists are named on a tie (UX-WORDS-2 section 3).
    case dualFormMixed(kitName: String, asWritten: [String], reverseComplemented: [String])
    /// Two samples of a run, barcodes of the kit or samples of the sheet, whose names differ only in capital letters. Each
    /// output is named after its sample and a Mac disk does not tell such names apart, so the run kept one sample's reads
    /// under the other's name with exit 0 (DEMUX-SHARED-NAME-CASE-FOLD).
    case sampleNamesDifferOnlyInCase(first: String, second: String)
    /// Two samples whose outputs a Mac disk takes for one name although the names differ beyond capital letters: sheet ids
    /// the writers make into one file name, such as "S 1" and "S/1" into "S_1", or names the disk folds together, such as
    /// sigma and final sigma. `outputName` is the one name both make, or nil when the two are different strings.
    case sampleNamesShareOutputName(first: String, second: String, outputName: String?)
    /// A barcode or a sample whose output is `unassigned` in some case, the output of the reads with no barcode.
    case sampleNameIsTheUnassignedOutput(name: String)
    /// Two rows of a custom dual-index definition with no sample sheet that hold one pair of barcodes, in any letter case,
    /// so no read can be told to belong to one and not the other (DEMUX-DUPLICATE-PAIR-ROWS). `i7` and `i5` are the pair.
    case repeatedBarcodePair(kitName: String, first: String, second: String, i7: String, i5: String)
    /// ``exactBareFluidigmTags(tagged:read:)`` for a kit whose barcode `barcodeID`, which is not named FLD0018, has the ten bases of
    /// FLD0018 or their reverse complement, which sit in CS1 itself on one strand. The words name that barcode and make no
    /// claim about Fluidigm barcodes in the tags and the insert, which do not fit the person's kit
    /// (EXACT-BARE-FLUIDIGM-CLAUSE-OTHER-KIT).
    case exactBareFluidigmTagsOtherKit(tagged: Int, read: Int, barcodeID: String)

    /// The sentences of ``noBarcodeAboveChance(kitName:readsSecondaryBothWays:engine:location:pairedReadsSearchedApart:)``
    /// for pairs searched one read at a time: why no row matched, and the search that splits such a library (R-DUAL item 9,
    /// section B). A Custom Definition at Both Ends with no sample sheet and Distance 0 searches the pairs as pairs.
    static let pairedApartWords = " The reads are in pairs, and each read is searched on its own, so a row with two barcodes "
        + "matches only a read that holds both. This search cannot split a library whose second barcode sits at the start of "
        + "the second read of each pair. To split it, use a Custom Definition at Both Ends with no sample sheet and Distance "
        + "0, or split the pairs with Cutadapt outside Lungfish (-g, -G and --pair-adapters) and import each sample."

    public var errorDescription: String? {
        switch self {
        case .exactBareFluidigmTagsOtherKit(let tagged, let read, let barcodeID):
            return "\(Self.grouped(tagged)) of the first \(Self.grouped(read)) reads carry the Fluidigm CS1 or CS2 tag, so nothing was run. Exact Bare Barcode searches the whole read, and the sequence of your barcode \(barcodeID) sits in the CS1 tag itself, on one strand, so every read that starts with CS1 would go to \(barcodeID)'s sample. For Fluidigm barcodes in ONT reads, use ONT Fluidigm Sample Split (on the command line, lungfish-cli fastq ont-fluidigm-samples). For MiSeq reads whose index is in the read names, choose the engine Read Names (on the command line, --engine header-index)."
        case .repeatedBarcodePair(let kitName, let first, let second, let i7, let i5):
            return "The rows \"\(first)\" and \"\(second)\" of \"\(kitName)\" hold the same pair of barcodes, \(i7) and \(i5), so no read can be told to belong to one of them and not the other, and nothing was run. Correct the barcodes of one of the two rows, or delete the repeated row from the definition, and run again."
        case .sampleNamesDifferOnlyInCase(let first, let second):
            return "The sample names \"\(first)\" and \"\(second)\" differ only in capital letters. A Mac disk cannot tell such names apart, so the two samples would share one file and one sample's reads would be lost. Nothing was run. Rename one of the two samples and run again."
        case .sampleNamesShareOutputName(let first, let second, let outputName):
            let make = outputName.map { "both make the output name \"\($0)\"" } ?? "make output names that a Mac disk cannot tell apart"
            return "The sample names \"\(first)\" and \"\(second)\" \(make), so the two samples would share one file and one sample's reads would be lost. Nothing was run. Rename one of the two samples and run again."
        case .sampleNameIsTheUnassignedOutput(let name):
            return "The sample name \"\(name)\" is also the name of the output that holds reads with no barcode, so the two would share one file and reads would be lost. Nothing was run. Rename the sample and run again."
        case .dualFormUndecided(let kitName, let rows):
            let named = "The rows \(Self.list(rows)) of \"\(kitName)\""
            let match = "first barcodes that match and secondary sequences that are reverse complements of each other, each "
                + "within the error rate."
            let fit = " The first reads fit these rows both ways, with the secondary sequence as it appears at the end of the "
                + "read and as the i5 primer's barcode, so Demultiplex Barcodes cannot tell which sample each read belongs to, "
                + "and nothing was run."
            guard rows.count > 2 else {
                return named + " have " + match + fit
                    + " If one of these rows is not in this pool, remove it from the definition and run again."
                    + " If both are in this pool, this version cannot tell their reads apart."
            }
            // The closing sentence says what holds when every row is in the pool (DEMUX-READS-ALIKE-NO-NEXT-STEP).
            return named + " come in pairs, and the two rows of each pair have " + match + fit
                + " If one row of a pair is not in this pool, remove it from the definition and run again."
                + " If both rows of a pair are in this pool, this version cannot tell their reads apart."
        case .dualFormMixed(let kitName, let asWritten, let reverseComplemented):
            func rows(_ names: [String]) -> String { names.count == 1 ? "the row \(names[0])" : "the rows \(Self.list(names))" }
            func carry(_ names: [String]) -> String { names.count == 1 ? "carries" : "carry" }
            let advice = " Write the secondary sequence of every row the same way, either as it appears at the end of the "
                + "read or as the i5 primer's barcode, and run again."
            if asWritten.isEmpty {
                return "In the first reads, most rows of \"\(kitName)\" carry the secondary sequence as written, but "
                    + "\(rows(reverseComplemented)) \(carry(reverseComplemented)) it reverse complemented, so nothing was run."
                    + advice
            }
            if reverseComplemented.isEmpty {
                return "In the first reads, most rows of \"\(kitName)\" carry the secondary sequence reverse complemented, "
                    + "but \(rows(asWritten)) \(carry(asWritten)) it as written, so nothing was run." + advice
            }
            // The rows that carry it reverse complemented come first, so a run of the same file gives the same words.
            return "In the first reads, \(rows(reverseComplemented)) of \"\(kitName)\" \(carry(reverseComplemented)) the "
                + "secondary sequence reverse complemented and \(rows(asWritten)) \(carry(asWritten)) it as written, so "
                + "nothing was run." + advice
        case .readNamesCarryNoIndex(let kitName, let namesRead):
            return "Detect Barcodes read the first \(namesRead) read names and found no index in them, so it counted no barcode of \(kitName). It counts Illumina and Element kits from the index that bcl2fastq or BCL Convert writes in each read name, and names such as those SRA gives by default carry none. For barcodes inside the reads, run Demultiplex Barcodes with a Custom Definition of their sequences (on the command line, fastq demultiplex --kit with your barcode file)."
        case .noReadNameIndex(let kitName):
            return "No read name carried an index of \(kitName), so Demultiplex Barcodes made no sample files. The reads may carry no index in their names, the index may belong to another kit, or the reads may already be split into one file per sample. Choose the kit the library was made with, search the read sequences with Cutadapt, or import this file as one sample."
        case .noBarcodeAboveChance(let kitName, let readsSecondaryBothWays, let engine, let location, let pairedReadsSearchedApart):
            // A run that searched pairs one read at a time is told the one search that splits such a library, and no
            // Distance, since a Distance above 0 keeps the pairs apart (R-DUAL item 9).
            let apart = pairedReadsSearchedApart ? Self.pairedApartWords : ""
            let form = readsSecondaryBothWays
                ? " The run looked for the secondary sequence of each row both as written and reverse complemented, so the way the secondary sequences are written is not the cause." : ""
            var distance = ""
            if let engine, engine != .headerIndex, !pairedReadsSearchedApart {
                switch location {
                case .fivePrime:
                    distance = " If your barcodes sit some bases in from the start of the read, set 5' Distance to that many bases (on the command line, --max-distance-5prime)."
                case .threePrime:
                    distance = " If your barcodes sit some bases in from the end of the read, set 3' Distance to that many bases (on the command line, --max-distance-3prime)."
                default:
                    distance = " If your barcodes sit some bases in from the read ends, set 5' Distance and 3' Distance to that many bases (on the command line, --max-distance-5prime and --max-distance-3prime)."
                }
            }
            return "No barcode of \(kitName) matched more reads than chance alone gives, so Demultiplex Barcodes made no sample files. The index in the read names may match no barcode of this kit, the index may sit in index reads that are not in this file, the reads may already be split into one file per sample, or a barcode may be on too few reads to stand above chance.\(apart)\(form)\(distance) Choose the kit the library was made with, check the barcode sequences and the end of the read you chose for a Custom Definition, or import this file as one sample."
        case .chanceCheckCannotJudgeKit(let kitName):
            return "The barcodes of the kit \"\(kitName)\" are so short that about half of all reads or more match one of them by chance, so the check for chance matches cannot tell this pool from reads that carry no barcode, and nothing was run. If the reads carry these barcodes, run it again with Keep Unchecked Samples (on the command line, --keep-unchecked-samples), then check each sample against your sample sheet."
        case .chanceCheckCannotJudgeKitSearchedAnywhere(let kitName):
            return "Cutadapt searches each barcode of the kit \"\(kitName)\" anywhere in the read, so about half of all reads or more match one of them by chance. The check for chance matches cannot tell this pool from reads that carry no barcode, and nothing was run. For Fluidigm barcodes in ONT reads, use ONT Fluidigm Sample Split (on the command line, fastq ont-fluidigm-samples). For reads whose index is in the read names, choose the engine Read Names (on the command line, --engine header-index). To run this search anyway, run it again with Keep Unchecked Samples (on the command line, --keep-unchecked-samples), then check each sample against your sample sheet."
        case .chanceCheckCannotJudgeKitPairsSearchedAnywhere(let kitName):
            return "Cutadapt searches each pair of barcodes of the kit \"\(kitName)\" anywhere in the read. A few bases of a barcode at the start or end of a read also count as a match, so many reads that carry no barcode match a pair by chance. The check for chance matches cannot tell these reads from reads that carry the barcodes, and nothing was run. If the indexes are in the read names, choose the engine Read Names (on the command line, --engine header-index). To run this search anyway, run it again with Keep Unchecked Samples (on the command line, --keep-unchecked-samples), then check that each sample holds the reads you expect."
        case .tooManySearchLines(let kitName, let pairs, let fivePrime, let threePrime, let lines):
            let searched = pairs == 1
                ? "the barcode pair of \"\(kitName)\"" : "the \(Self.grouped(pairs)) barcode pairs of \"\(kitName)\""
            return "Searching \(searched) up to \(fivePrime) bases from the start of the read and up to \(threePrime) bases from the end takes \(lines == Int.max ? "more than " : "")\(Self.grouped(lines)) Cutadapt search lines, one for each pair, strand and combination of start and end distance. That is more than the \(Self.grouped(DemultiplexingPipeline.observedPairLineCap)) a run can take, since Cutadapt spends time on every line before it reads the first read, so nothing was run. \(Self.capStep(fivePrime: fivePrime, threePrime: threePrime, lines: lines))"
        case .tooManyOneEndSearchLines(let kitName, let barcodes, let fromThreePrime, let distance, let lines):
            let side = fromThreePrime ? "end" : "start"
            let name = fromThreePrime ? "3' Distance" : "5' Distance"
            let flag = fromThreePrime ? "--max-distance-3prime" : "--max-distance-5prime"
            // A single-index kit gives one line for each barcode and distance. A sample sheet or a dual kit gives a line for each
            // strand of each pair, more than that product, so the words then name the pairs and their strands.
            let (steps, stepsOverflowed) = max(0, distance).addingReportingOverflow(1)
            let (product, productOverflowed) = barcodes.multipliedReportingOverflow(by: steps)
            let pairs = !stepsOverflowed && !productOverflowed && lines != Int.max && lines != product
            let searched: String
            let each: String
            if pairs {
                searched = barcodes == 1
                    ? "the barcode pair of \"\(kitName)\"" : "the \(Self.grouped(barcodes)) barcode pairs of \"\(kitName)\""
                each = barcodes == 1 ? "one for each strand and \(side) distance" : "one for each strand of each pair and \(side) distance"
            } else {
                searched = barcodes == 1
                    ? "the barcode of \"\(kitName)\"" : "the \(Self.grouped(barcodes)) barcodes of \"\(kitName)\""
                each = barcodes == 1 ? "one for each \(side) distance" : "one for each barcode and \(side) distance"
            }
            let sits = barcodes == 1 && !pairs ? "If the barcode sits" : "If the barcodes sit"
            let cap = DemultiplexingPipeline.observedPairLineCap
            // At distance 0, or with barcodes whose lines pass the cap at 0, no distance makes the lines fit
            // (DEMUX-DISTANCE-WORDS).
            let alone = distance <= 0 || (!stepsOverflowed && lines != Int.max && lines / steps > cap)
            let step = alone
                ? "A run at one end takes at most \(Self.grouped(cap)) search lines, even with the \(name) at 0. List only this pool's \(pairs ? "pairs" : "barcodes") in a sample sheet and run again."
                : "\(sits) inside a known adapter sequence, trim that sequence from the reads first with Adapter Removal or Trim Fixed Bases, and run again with the \(name) at 0, or lower the \(name) until the lines fit (on the command line, \(flag))."
            return "Searching \(searched) up to \(Self.grouped(distance)) bases from the \(side) of the read takes \(Self.grouped(lines)) Cutadapt search lines, \(each). That is more than the \(Self.grouped(cap)) lines Lungfish lets one run search, since Cutadapt spends time on every line before it reads the first read, so nothing was run. \(step)"
        case .exactBareBarcodesInReadNames(let kitName, let present):
            return "The read names carry \(present) of the barcodes of the kit \"\(kitName)\", so these barcodes were read as an index. Exact Bare Barcode searches the read sequences, where it would find them only by chance, so nothing was run. To split the reads by the barcodes in their names, choose the engine Read Names (on the command line, --engine header-index). If the read sequences carry these barcodes too, run it again with Keep Unchecked Samples (on the command line, --keep-unchecked-samples), then check each sample against your sample sheet."
        case .exactBareFluidigmTags(let tagged, let read):
            return "\(Self.grouped(tagged)) of the first \(Self.grouped(read)) reads carry the Fluidigm CS1 or CS2 tag, so nothing was run. Exact Bare Barcode searches the whole read, and the tags and the insert hold Fluidigm barcodes by chance: this kit holds FLD0018, whose reverse complement sits in CS1 itself, so every read that starts with CS1 would go to FLD0018's sample. For Fluidigm barcodes in ONT reads, use ONT Fluidigm Sample Split (on the command line, lungfish-cli fastq ont-fluidigm-samples). For MiSeq reads whose index is in the read names, choose the engine Read Names (on the command line, --engine header-index)."
        case .searchRouteRefused(let words):
            return words
        case .inputFileNotFound(let url):
            return "Input FASTQ not found: \(url.lastPathComponent)"
        case .cutadaptFailed(let code, let stderr):
            return "cutadapt failed (exit \(code)): \(String(stderr.suffix(500)))"
        case .noBarcodes:
            return "Barcode kit has no barcodes defined"
        case .combinatorialRequiresSampleAssignments:
            return "Combinatorial kits require explicit sample barcode assignments."
        case .outputParsingFailed(let msg):
            return "Failed to parse cutadapt output: \(msg)"
        case .bundleCreationFailed(let barcode, let error):
            return "Failed to create bundle for \(barcode): \(error)"
        case .noOutputResults:
            return "Multi-step demultiplexing produced no output results."
        case .emptyAdapterSequences(let kitName):
            return "No barcode sequences could be built for the kit \"\(kitName)\", so nothing was run and no files changed. Choose Custom Definition (on the command line, pass --kit with your own barcode file) and enter the barcode sequences from your index sheet, or choose the kit named in your library preparation record."
        case .ambiguousAdapterSequences(let kitName):
            return "Two barcodes in the kit \"\(kitName)\" give the same search sequence, so their reads could not be told apart and nothing was run. Choose Custom Definition and enter the barcodes from your index sheet."
        case .kitSequencesUnderCheck(let kitName):
            return "LGE no longer offers the kit \"\(kitName)\", because its built-in sequences were never checked against Illumina's index sheet, so nothing was run. Choose Custom Definition (on the command line, pass --kit with your own barcode file) and enter the i7 and i5 sequences from your index sheet."
        case .definitionHoldsKitSequencesUnderCheck(let kitName):
            return "This definition holds LGE's built-in sequences for \"\(kitName)\", which were never checked against Illumina's index sheet, so nothing was run. Delete its \"# kit:\" line and type the i7 and i5 sequences from your index sheet."
        case .dualKitNeedsBothEnds(let kitName, let builtIn):
            let words = "The kit \"\(kitName)\" has its first index at the start of a read and its second at the end, so it can be searched only at Both Ends, and nothing was run. Choose Both Ends (on the command line, --location bothends) and run it again."
            // A built-in kit's indexes sit at the read ends. The barcodes of a definition the person wrote can sit some
            // bases in, which the two distances name at Both Ends (BIO-BARE-REVERSE item 1, UX).
            guard !builtIn else { return words }
            return words + " If your barcodes sit some bases in from the read ends, also set 5' Distance and 3' Distance to that many bases (on the command line, --max-distance-5prime and --max-distance-3prime)."
        case .binCountExceeded(let count, let limit):
            return "Bin count (\(count)) exceeds maximum (\(limit)). Reduce the number of barcode combinations or use fewer demux steps."
        case .exactBareBarcodeUnsupported:
            return "Nothing was run. Exact Bare Barcode accepts only the built-in Fluidigm Access Array kit or a Custom Definition with one barcode of 1 to 31 A, C, G or T letters per row and either no kit line or a kit line naming the Fluidigm Access Array kit. Choose Cutadapt (on the command line, --engine cutadapt)."
        case .fileSetNeedsInterleaving(let bundleName, let fileNames):
            return "The bundle \"\(bundleName)\" holds \(fileNames.count) FASTQ files (\(fileNames.joined(separator: ", "))) and no source-files.json, so they are the R1 and R2 of one sample. Exact-barcode demultiplexing calls every read on its own, so the two mates of a pair would not follow one call, and nothing was run. Make one interleaved FASTQ file of the pair (lungfish-cli fastq interleave), then demultiplex that file."
        }
    }

    /// The last sentence of ``tooManySearchLines(kitName:pairs:maxDistanceFrom5Prime:maxDistanceFrom3Prime:lines:)``. At
    /// 0/0, or with pairs whose lines pass the cap at 0/0, no distance makes the lines fit, so the words name the most a
    /// run takes and the sample sheet (DEMUX-DISTANCE-WORDS).
    static func capStep(fivePrime: Int, threePrime: Int, lines: Int) -> String {
        let cap = DemultiplexingPipeline.observedPairLineCap
        var alone = max(0, fivePrime) == 0 && max(0, threePrime) == 0
        if !alone, lines != Int.max, fivePrime < Int.max, threePrime < Int.max {
            let (cells, overflow) = (max(0, fivePrime) + 1).multipliedReportingOverflow(by: max(0, threePrime) + 1)
            alone = !overflow && lines / cells > cap
        }
        if alone {
            return "A run at Both Ends takes at most \(grouped(cap / 2)) barcode pairs, even with both distances at 0. List only this pool's pairs in a sample sheet and run again."
        }
        return "If the barcodes sit inside a known adapter sequence, trim that sequence from the reads first with Adapter Removal or Trim Fixed Bases, and run again with both distances at 0, or lower the 5' Distance and 3' Distance until the lines fit (on the command line, --max-distance-5prime and --max-distance-3prime)."
    }

    /// `value` with a comma between each group of three digits, as the words write counts.
    /// `items` joined as the words list rows, "X and Y" for two and "A, B, C and D" for more.
    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }

    static func grouped(_ value: Int) -> String {
        let digits = Array(String(value))
        var text = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, digit.isNumber, (digits.count - index) % 3 == 0 { text.append(",") }
            text.append(digit)
        }
        return text
    }
}
