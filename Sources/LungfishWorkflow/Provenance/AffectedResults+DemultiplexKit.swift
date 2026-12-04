// AffectedResults+DemultiplexKit.swift - Whether a demultiplexing record searched with a kit the chance floor cannot judge
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension AffectedResults {
    /// What to do about a result of DEMUX-SINGLE-OFFSET-SHIFT, DEMUX-LINKED-OFFSET-SHIFT or DEMUX-SHARED-NAME-GZIP. What was
    /// made from a sample file that held another sample's reads or lost its own stays wrong until it is made again
    /// (DEMUX-AFFECTED-NO-REDO-DOWNSTREAM, UX).
    static let demultiplexRunAgainAndRedo = "Run it again in this version, then redo what was made from its sample files, "
        + "such as mappings, assemblies and counts."

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt search whose kit, at the record's error rate, holds half
    /// of all reads or more by chance, the kit the floor cannot judge (DEMUX-FLOOR-SATURATED-KIT, BIO-DEMUX-THREE section 1).
    ///
    /// A record whose floor names its null says it: `saturated-kit` is such a run and `start-composition` a kit the floor
    /// measured. Any other record names its kit by the definition file, which the run keeps in its result folder since
    /// a2dcd689f, so the file is read. The share is the floor's (`DemultiplexChanceFloor.isSaturated`) on the lines a kit of
    /// single barcodes searches, `^barcode` at each 5' offset or `barcode$` at each 3' offset, as fragments of two mates when
    /// the record placed mates. Of the built-in kits only the Fluidigm Access Array kit is such a kit
    /// (`DemultiplexSaturatedKitTests`). Cutadapt searches its bare 10-base barcodes anywhere in the read and places nearly
    /// every read in one by chance, so its record is such a run at any error rate (BIO-SATKIT-FLUIDIGM item 5 and Q2). A
    /// definition whose `# kit:` line names that kit is searched as the kit is, so its record is such a run at any rate too
    /// (BIO-SATKIT-ANYWHERE item 5). A record that names another engine, another built-in kit, a definition built on
    /// another kit, a dual kit or a file that cannot be read is not such a run. A record of a custom dual kit at Both Ends
    /// with no sample sheet, whose pairs were searched anywhere in the read, names the narrower kind of
    /// ``searchedCustomDualPairsAnywhere(_:)``, which `kind(of:)` asks first (DEMUX-DUAL-UNANCHORED, BIO-DUAL-ANCHOR item 7).
    /// It reads a file, so the Inspector's lookup runs it off the main actor. With `recordFolder`, a definition path that
    /// cannot be read is read as the run's kept copy in that folder (``kind(of:recordFolder:)``).
    static func searchedWithAKitTheFloorCannotJudge(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        if case .dictionary(let floor)? = options["chanceFloor"], case .string(let null)? = floor["null"] {
            if null == DemultiplexChanceFloor.Null.saturatedKit.rawValue { return true }
            if null == DemultiplexChanceFloor.Null.startComposition.rawValue { return false }
        }
        let fluidigm = BarcodeKitRegistry.fluidigmAccessArray.id
        if ["kit", "resolvedKit"].contains(where: { options[$0] == .string(fluidigm) }) { return true }
        guard case .string(let named)? = options["kit"], BarcodeKitRegistry.kit(byID: named) == nil else { return false }
        let url = URL(fileURLWithPath: named)
        guard let data = (try? Data(contentsOf: url)) ?? keptCopy(of: url, options, in: recordFolder),
              let kit = try? BarcodeKitRegistry.loadCustomKit(data: data, name: url.deletingPathExtension().lastPathComponent)
        else { return false }
        if kit.sourceKitID == fluidigm { return true }
        guard kit.pairingMode == .singleEnd else { return false }
        func number(_ key: String) -> Double? {
            switch options[key] {
            case .number(let value)?: return value
            case .integer(let value)?: return Double(value)
            default: return nil
            }
        }
        var location = "bothends"
        if case .string(let named)? = options["location"] { location = named.lowercased() }
        let threePrime = ["3prime", "three-prime", "threeprime"].contains(location)
        let offsets = max(0, Int(number(threePrime ? "maxDistanceFrom3Prime" : "maxDistanceFrom5Prime") ?? 0))
        let patterns = Dictionary(kit.barcodes.map { barcode -> (String, [String]) in
            let sequence = barcode.i7Sequence.uppercased()
            return (barcode.id, (0...offsets).map { offset in
                let wildcard = String(repeating: "N", count: offset)
                return threePrime ? sequence + wildcard + "$" : "^" + wildcard + sequence
            })
        }, uniquingKeysWith: +)
        var pairs = 0
        if case .dictionary(let mates)? = options["mateCalls"], case .integer(let count)? = mates["pairs"] { pairs = count }
        return DemultiplexChanceFloor.isSaturated(
            patterns: patterns, errorRate: number("errorRate") ?? 0.15, allowsIndels: true, unit: pairs > 0 ? 2 : 1
        )
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt search of a custom dual-index definition at Both Ends with
    /// no sample sheet. Every published build up to Preview 2026.11.12 searched its pairs as `i7...i5` with no anchor, so each
    /// barcode was found anywhere in the read and reads with no barcode landed in samples by chance (DEMUX-DUAL-UNANCHORED,
    /// BIO-DUAL-ANCHOR item 7 and Q4), 2026.11.12 in a run kept with Keep Unchecked Samples (BIO-a). The record names the engine `cutadapt` or no engine, a definition that loads as dual,
    /// `.fixedDual`, `.custom` and `.unknown` with no `# kit:` line, the location Both Ends, which is the default, and a
    /// floor that measured no null. The error rate and the overlap do not matter. The copy of the definition the run kept
    /// (`customBarcodeKit`) is read before the file `kit` names, so a definition moved or replaced since the run still names
    /// the kind. The CLI has no sample sheet. It reads a file, so the Inspector's lookup runs it off the main actor.
    static func searchedCustomDualPairsAnywhere(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        if case .dictionary(let floor)? = options["chanceFloor"],
           floor["null"] == .string(DemultiplexChanceFloor.Null.startComposition.rawValue) { return false }
        var location = "bothends"
        if case .string(let named)? = options["resolvedLocation"] ?? options["location"] { location = named.lowercased() }
        guard ["bothends", "both", "both-ends", "both_ends"].contains(location),
              let kit = recordedCustomKit(options, recordFolder: recordFolder) else { return false }
        return kit.isDualIndexed && kit.pairingMode == .fixedDual && kit.kitType == .custom && kit.platform == .unknown
            && kit.sourceKitID == nil
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt search of a custom dual-index definition at Both Ends with
    /// no sample sheet that read each secondary sequence as written, in a definition with two rows A and B whose first
    /// barcodes differ by at most k substitutions and where B's secondary sequence differs from the reverse complement of
    /// A's by at most k, with k = floor(error rate x the shorter length) at the record's error rate, 0.15 when it names none.
    /// A file that lists the i5 primer's barcodes put each of those rows' reads in the other in every published build up to
    /// Preview 2026.11.12 (DEMUX-DUAL-FORM, BIO-DUAL-FORM item 5). The engine, definition and location tests are those of
    /// ``searchedCustomDualPairsAnywhere(_:)``, with no floor test. A record that names `secondaryForm` is a run that chose
    /// its form, so it is not such a run. The kept copy is read first. It reads a file, so the Inspector runs it off the main
    /// actor.
    static func searchedCustomDualPairsThatCouldSwap(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        guard options["secondaryForm"] == nil else { return false }
        var location = "bothends"
        if case .string(let named)? = options["resolvedLocation"] ?? options["location"] { location = named.lowercased() }
        guard ["bothends", "both", "both-ends", "both_ends"].contains(location),
              let kit = recordedCustomKit(options, recordFolder: recordFolder),
              kit.isDualIndexed, kit.pairingMode == .fixedDual, kit.kitType == .custom, kit.platform == .unknown,
              kit.sourceKitID == nil else { return false }
        var errorRate = 0.15
        switch options["errorRate"] {
        case .number(let value)?: errorRate = value
        case .integer(let value)?: errorRate = Double(value)
        default: break
        }
        func within(_ one: String, _ other: String) -> Bool {
            let one = Array(one.uppercased()), other = Array(other.uppercased())
            guard one.count == other.count else { return false }
            let errors = Int((errorRate * Double(one.count)).rounded(.down))
            return zip(one, other).filter { $0 != $1 }.count <= errors
        }
        let rows = kit.barcodes.compactMap { barcode in barcode.i5Sequence.map { (first: barcode.i7Sequence, second: $0) } }
        for (index, row) in rows.enumerated() {
            for other in rows[(index + 1)...]
            where within(row.first, other.first) && within(other.second, PlatformAdapters.reverseComplement(row.second.uppercased())) {
                return true
            }
        }
        return false
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt search of a custom dual-index definition at 5' End or 3'
    /// End with no sample sheet. Every published build up to Preview 2026.11.12 searched one barcode of each pair free and
    /// the other strand as the swapped pair, so reads from the reverse strand were left unassigned and chance matches
    /// could fill a sample (DEMUX-DUAL-BARE-REVERSE, BIO-BARE-REVERSE items 5 (v) and 6, Q3 and Q4). The record names the
    /// engine `cutadapt` or no engine, the resolved location, else the location, in a spelling `--location` takes for 5'
    /// End or 3' End, and a definition that loads as the one of ``searchedCustomDualPairsAnywhere(_:)``, the kept copy
    /// first. The floor does not matter, since no null finds the reads of the reverse strand. The CLI has no sample sheet.
    /// It reads a file, so the Inspector's lookup runs it off the main actor.
    static func searchedCustomDualPairsAtOneEnd(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        guard case .string(let named)? = options["resolvedLocation"] ?? options["location"],
              ["5prime", "five-prime", "fiveprime", "3prime", "three-prime", "threeprime"].contains(named.lowercased()),
              let kit = recordedCustomKit(options, recordFolder: recordFolder) else { return false }
        return kit.isDualIndexed && kit.pairingMode == .fixedDual && kit.kitType == .custom && kit.platform == .unknown
            && kit.sourceKitID == nil
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt search of single barcodes at offsets: the built-in TruSeq
    /// Single Index Set A or B, named by `kit` or `resolvedKit`, or a definition that loads one sequence a row on a platform
    /// that reads one strand, the kept copy first, with the distance of the searched end above 0. 5' End and Both Ends, the
    /// default, search the 5' Distance, and 3' End the 3' Distance. Every published build from the writer's landing in
    /// fe644e767 up to Preview 2026.11.12 ranked the lines of such a run by their N's, so a line further in could take a read
    /// into another sample (DEMUX-SINGLE-OFFSET-SHIFT, BIO-SINGLE-OFFSET item 3). The engine is `cutadapt` or none, and the
    /// error rate and the floor do not matter. The CLI has no sample sheet. It reads a file, so the Inspector's lookup runs it
    /// off the main actor.
    static func searchedSingleBarcodesAtAnOffset(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        var location = "bothends"
        if case .string(let named)? = options["resolvedLocation"] ?? options["location"] { location = named.lowercased() }
        let searched: String
        switch location {
        case "5prime", "five-prime", "fiveprime", "bothends", "both", "both-ends", "both_ends": searched = "maxDistanceFrom5Prime"
        case "3prime", "three-prime", "threeprime": searched = "maxDistanceFrom3Prime"
        default: return false
        }
        switch options[searched] {
        case .integer(let value)? where value > 0: break
        case .number(let value)? where value > 0: break
        default: return false
        }
        let builtIn = [BarcodeKitRegistry.truseqSingleA.id, BarcodeKitRegistry.truseqSingleB.id].map(ParameterValue.string)
        if ["kit", "resolvedKit"].contains(where: { name in options[name].map { builtIn.contains($0) } == true }) { return true }
        guard let kit = recordedCustomKit(options, recordFolder: recordFolder) else { return false }
        return kit.pairingMode == .singleEnd && !kit.platform.readsCanBeReverseComplemented
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt search of built-in dual pairs at offsets: the built-in
    /// TruSeq HT Dual Index or Nextera XT Index Kit v2, named by `kit` or `resolvedKit`, or a definition whose `# kit:` line
    /// names one of them or IDT for Illumina UD Indexes, the kept copy first, at Both Ends, the default, with a 5' or 3'
    /// Distance above 0. Every published build from the writer's landing in fe644e767 up to Preview 2026.11.12 ranked the
    /// lines of such a run by their N's, so a line further in could take a read into another sample
    /// (DEMUX-LINKED-OFFSET-SHIFT, BIO-LINKED-OFFSET item 3). A dual definition with no kit line is the route of
    /// DEMUX-DUAL-OFFSET-SHIFT and is not such a run, and the built-in IDT UD kit is refused before any line. The engine is
    /// `cutadapt` or none, and the error rate and the floor do not matter. The CLI has no sample sheet. It reads a file, so
    /// the Inspector's lookup runs it off the main actor.
    static func searchedBuiltInDualPairsAtAnOffset(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        let searched = ["maxDistanceFrom5Prime", "maxDistanceFrom3Prime"].contains { key in
            switch options[key] {
            case .integer(let value)?: return value > 0
            case .number(let value)?: return value > 0
            default: return false
            }
        }
        return searched && searchedBuiltInDualPairsAtBothEnds(options, recordFolder: recordFolder)
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt run of built-in dual pairs whose Cutadapt wrote gzip
    /// outputs: the kit and location of ``searchedBuiltInDualPairsAtAnOffset(_:)`` at any distance, and a step whose `-o`
    /// names `{name}.fastq.gz`. Such a run wrote each row on two lines, its forward strand and its other strand, and
    /// Cutadapt's other writer of each name broke the row's gzip output past about 202 KB, so the row lost every read and
    /// the counts showed only the reads it kept, in every published build from 2026.8.1 up to Preview 2026.11.12
    /// (DEMUX-SHARED-NAME-GZIP, BIO-SHARED-NAME-GZIP item 3). The step's argv is the run's `nativeCommand` in every such
    /// build (`FastqCommand.swift`, `stepCommand`). A run of this version writes `{name}.fastq`, and a record with no
    /// Cutadapt `-o` is not such a run. A record with a distance above 0 names the kind of
    /// ``searchedBuiltInDualPairsAtAnOffset(_:)``, which `kind(of:)` asks first. No record names a sample sheet, since the
    /// command has none. A single-index definition whose rows share a name is such a run too (``repeatsASingleIndexName(_:)``).
    /// It reads a file, so the Inspector's lookup runs it off the main actor.
    static func wroteBuiltInDualRowsToSharedGzipOutputs(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let wroteGzip = envelope.steps.contains { step in
            zip(step.argv, step.argv.dropFirst()).contains { $0 == "-o" && $1.hasSuffix("{name}.fastq.gz") }
        }
        return wroteGzip && (searchedBuiltInDualPairsAtBothEnds(envelope.options.explicit, recordFolder: recordFolder)
            || repeatsASingleIndexName(envelope, recordFolder: recordFolder))
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt run of a definition of one sequence a row on a platform
    /// that reads one strand, the kept copy first, two of whose rows give one name. The single-index writer names each line
    /// by its row's id, as Cutadapt reads the header's first word, so the two rows shared one output, as each row of a
    /// built-in dual kit does (DEMUX-SHARED-NAME-ROUTES-NOT-NAMED, BIO-a). A run at an offset or of a kit the floor cannot
    /// judge names the kind `kind(of:)` asks after this one, whose row says a sample can lose its reads or hold chance ones.
    private static func repeatsASingleIndexName(_ envelope: ProvenanceEnvelope, recordFolder: URL?) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        guard let kit = recordedCustomKit(options, recordFolder: recordFolder), kit.pairingMode == .singleEnd,
              !kit.platform.readsCanBeReverseComplemented, !searchedSingleBarcodesAtAnOffset(envelope, recordFolder: recordFolder),
              !searchedWithAKitTheFloorCannotJudge(envelope, recordFolder: recordFolder) else { return false }
        let names = kit.barcodes.map { $0.id.prefix { !$0.isWhitespace } }
        return Set(names).count < names.count
    }

    /// Whether a record's options name a Cutadapt search of the built-in TruSeq HT Dual Index or Nextera XT Index Kit v2,
    /// by `kit` or `resolvedKit`, or of a definition whose `# kit:` line names one of them or IDT for Illumina UD Indexes,
    /// the kept copy first, at Both Ends, the default. The engine is `cutadapt` or none.
    private static func searchedBuiltInDualPairsAtBothEnds(_ options: [String: ParameterValue], recordFolder: URL?) -> Bool {
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        var location = "bothends"
        if case .string(let named)? = options["resolvedLocation"] ?? options["location"] { location = named.lowercased() }
        guard ["bothends", "both", "both-ends", "both_ends"].contains(location) else { return false }
        let builtIn = [BarcodeKitRegistry.truseqHTDual.id, BarcodeKitRegistry.nexteraXTv2.id]
        if ["kit", "resolvedKit"].contains(where: { name in builtIn.contains { options[name] == .string($0) } }) { return true }
        guard let source = recordedCustomKit(options, recordFolder: recordFolder)?.sourceKitID else { return false }
        return (builtIn + [BarcodeKitRegistry.idtUDIndexes.id]).contains(source)
    }

    /// Whether a `lungfish fastq demultiplex` record's kit could have given two samples one output, or a sample the output
    /// `unassigned` (DEMUX-SHARED-NAME-CASE-FOLD, AFF-BIO ruling R1). The CLI has no sample sheet, so each output is named
    /// after a barcode id. The kept copy is read first, then the file `kit` names, then the built-in kit `resolvedKit` or
    /// `kit` names. A kit that cannot be read could have, so its record keeps the row. It reads a file, with `recordFolder`
    /// as ``recordedCustomKit(_:recordFolder:)`` does.
    static func demuxOutputNamesCouldClash(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        let builtIn = ["resolvedKit", "kit"].lazy.compactMap { name -> BarcodeKitDefinition? in
            guard case .string(let id)? = options[name] else { return nil }
            return BarcodeKitRegistry.kit(byID: id)
        }.first
        guard let kit = recordedCustomKit(options, recordFolder: recordFolder) ?? builtIn else { return true }
        // F1's own check, as preflight makes it for a kit: each barcode is a sample named after its id. The row then shows on
        // the runs this version refuses, and the two rules cannot drift (DEMUX-SHARED-NAME-CASE-FOLD).
        let outputs = kit.barcodes.enumerated().map { (sample: String($0.offset), name: $0.element.id, output: $0.element.id) }
        return (try? DemultiplexingPipeline.requireOutputNamesApart(outputs)) == nil
    }

    /// The kind `envelope` names, read with `recordFolder`, the folder that holds the record now. A plain demultiplexing
    /// kind is asked again, in the order of `kind(of:)`, for each kind that reads the definition, whose path, gone in a
    /// project moved since the run, is read as the copy beside the record (DEMUX-SATURATED-KIT-ROW-NEEDS-DEFINITION-FILE,
    /// ARCH ruling, AFFECTED-DEMUX-KIT-BY-ABSOLUTE-PATH). The Read Names kind, which `kind(of:)` asks first, is asked again
    /// too, since it reads the kit (AFFECTED-NARROWER-DEMUX-KIND-BY-ABSOLUTE-PATH). It reads a file, so the Inspector's
    /// lookup runs it off the main actor.
    public static func kind(of envelope: ProvenanceEnvelope, recordFolder: URL?) -> AffectedResultKind? {
        let plain = kind(of: envelope)
        guard plain == .fastqDemultiplex || plain == .fastqDemultiplexExactBareNames, let folder = recordFolder else {
            return plain
        }
        if searchedReadNameBarcodesWithExactBare(envelope, recordFolder: folder) { return .fastqDemultiplexExactBareNames }
        if searchedCustomDualPairsThatCouldSwap(envelope, recordFolder: folder) { return .fastqDemultiplexDualFormSwap }
        if searchedCustomDualPairsAnywhere(envelope, recordFolder: folder) { return .fastqDemultiplexDualSearchedAnywhere }
        if searchedCustomDualPairsAtOneEnd(envelope, recordFolder: folder) { return .fastqDemultiplexDualOneEnd }
        if searchedBuiltInDualPairsAtAnOffset(envelope, recordFolder: folder) { return .fastqDemultiplexBuiltInDualOffset }
        if wroteBuiltInDualRowsToSharedGzipOutputs(envelope, recordFolder: folder) { return .fastqDemultiplexSharedNameGzip }
        if searchedWithAKitTheFloorCannotJudge(envelope, recordFolder: folder) { return .fastqDemultiplexSaturatedKit }
        return searchedSingleBarcodesAtAnOffset(envelope, recordFolder: folder) ? .fastqDemultiplexSingleOffset : .fastqDemultiplex
    }

    /// The bytes of the file named as `url` in `recordFolder`, when the record names the copy a run kept. Since a2dcd689f
    /// a run keeps its definition in its result folder under its own file name and records that path as `kit`, so `url`
    /// sits in the recorded `output` folder. A record made before names the person's own file, and a file of that name
    /// beside it is not the one the run read.
    static func keptCopy(of url: URL, _ options: [String: ParameterValue], in recordFolder: URL?) -> Data? {
        let output: URL
        switch options["output"] {
        case .file(let named)?: output = named
        case .string(let path)?: output = URL(fileURLWithPath: path)
        default: return nil
        }
        guard let recordFolder,
              url.deletingLastPathComponent().standardizedFileURL.path == output.standardizedFileURL.path else { return nil }
        return try? Data(contentsOf: recordFolder.appendingPathComponent(url.lastPathComponent))
    }

    /// Whether a `lungfish fastq demultiplex` record is an Exact Bare Barcode run whose kit holds FLD0018 or its reverse
    /// complement, which the Fluidigm CS1 tag holds (EXACT-BARE-FLUIDIGM-TAGS, the kit test of `requireNoFluidigmTags`). A kit
    /// that cannot be read keeps the kind, and the row's words start with "If". It reads the kit with `recordFolder`.
    static func searchedFluidigmTagsWithExactBare(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        guard options["engine"] == .string(DemultiplexEngine.exactBareBarcode.rawValue) else { return false }
        let builtIn = ["resolvedKit", "kit"].lazy.compactMap { name -> BarcodeKitDefinition? in
            guard case .string(let id)? = options[name] else { return nil }
            return BarcodeKitRegistry.kit(byID: id)
        }.first
        guard let kit = recordedCustomKit(options, recordFolder: recordFolder) ?? builtIn else { return true }
        return kit.barcodes.contains { ["CATGTCGTCA", "TGACGACATG"].contains($0.i7Sequence.uppercased()) }
    }

    /// The custom definition a demultiplexing record names: the copy the run kept in its result folder, else the file `kit`
    /// names when it is no built-in kit id, or nil when neither can be read. With `recordFolder`, the folder that holds the
    /// record now, a path in the run's result folder is read first as the copy of that name beside the record, so a project
    /// moved since the run still names its definition (AFFECTED-DEMUX-KIT-BY-ABSOLUTE-PATH).
    static func recordedCustomKit(_ options: [String: ParameterValue], recordFolder: URL? = nil) -> BarcodeKitDefinition? {
        var urls: [URL] = []
        switch options["customBarcodeKit"] {
        case .file(let url)?: urls.append(url)
        case .string(let path)?: urls.append(URL(fileURLWithPath: path))
        default: break
        }
        if case .string(let named)? = options["kit"], BarcodeKitRegistry.kit(byID: named) == nil {
            urls.append(URL(fileURLWithPath: named))
        }
        for url in urls {
            if let data = keptCopy(of: url, options, in: recordFolder) ?? (try? Data(contentsOf: url)),
               let kit = try? BarcodeKitRegistry.loadCustomKit(data: data, name: url.deletingPathExtension().lastPathComponent) {
                return kit
            }
        }
        return nil
    }
}
