// DemultiplexingPipeline+Preflight.swift - The refusals of a demultiplex run, made before it writes anything
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension DemultiplexingPipeline {
    /// Makes every refusal ``run(config:progress:)`` makes before it writes
    /// anything, so a caller can check a run before it deletes earlier
    /// results. `lungfish-cli fastq demultiplex --replace` deleted its output
    /// folder and then met these refusals inside the run (L5 item 0).
    ///
    /// It refuses a kit without barcodes, two barcodes or two samples whose outputs a Mac disk takes for one name or one named unassigned, a missing input, a sample-assigned
    /// asymmetric kit with no barcode pair it can resolve, an exact-bare run
    /// with a kit the engine cannot match, a cutadapt run whose output is not
    /// inside a project (its work folder lives in the project), and a kit
    /// that gives cutadapt no adapter (a combinatorial kit without sample
    /// assignments, a dual kit without second barcodes, a line with no base on
    /// one side, or two barcodes that share one line), the IDT UD kit while
    /// its built-in sequences are being checked, a definition whose `# kit:` line
    /// names that kit and whose rows hold a pair of its table, and a search of the
    /// read bases at 5' End or 3' End with a dual kit and no sample sheet, or with a dual Illumina-family kit, which leaves
    /// one of its two barcodes free, and a kit the chance floor cannot judge unless the person keeps its unchecked samples.
    /// It refuses an Exact Bare Barcode run whose read names carry two or more of the kit's barcodes, unless the person
    /// keeps the unchecked samples too, and an Exact Bare Barcode run with FLD0018 on reads that carry the Fluidigm CS1 or CS2 tag.
    /// It runs no tool and writes only a scratch adapter file it removes, and returns the route the run takes.
    @discardableResult
    public func preflight(config: DemultiplexConfig) async throws -> DemultiplexSearchRoute {
        guard !config.barcodeKit.barcodes.isEmpty else {
            throw DemultiplexError.noBarcodes
        }
        // Every route names each output after a barcode id of the kit, or a sample id of the sheet made safe for a file name
        // as the writers make it, beside the output `unassigned` (DEMUX-SHARED-NAME-CASE-FOLD). Each barcode is a sample.
        try Self.requireOutputNamesApart(config.barcodeKit.barcodes.enumerated().map {
            (sample: String($0.offset), name: $0.element.id, output: $0.element.id)
        })
        try Self.requireOutputNamesApart(config.sampleAssignments.map {
            (sample: $0.sampleID, name: $0.sampleID, output: ONTPacBioBarcodeSampleNameResolver.sanitizedSampleIdentifier($0.sampleID))
        })
        try Self.requireVerifiedKitSequences(of: config.barcodeKit)
        // No read can be told to belong to one of two rows that hold one pair, at any distance or route. A sample sheet names
        // the rows it uses, so only a run with no sheet, where every row is a sample, refuses a repeat (DEMUX-DUPLICATE-PAIR-ROWS).
        // A definition made on a built-in kit keeps that kit's type, and the Demux tab writes one for a plan on a built-in dual
        // kit, so it is checked too. Cutadapt refused it in words that named no row (DEMUX-SHEET-REPEATED-PAIR-UNCHECKED).
        if config.barcodeKit.kitType == .custom || config.barcodeKit.sourceKitID != nil,
           config.barcodeKit.isDualIndexed, config.sampleAssignments.isEmpty {
            var rowOfPair: [String: String] = [:]
            for barcode in config.barcodeKit.barcodes {
                guard let i5 = barcode.i5Sequence else { continue }
                let (i7, second) = (barcode.i7Sequence.uppercased(), i5.uppercased())
                if let first = rowOfPair["\(i7)+\(second)"] {
                    throw DemultiplexError.repeatedBarcodePair(
                        kitName: config.barcodeKit.displayName, first: first, second: barcode.id, i7: i7, i5: second
                    )
                }
                rowOfPair["\(i7)+\(second)"] = barcode.id
            }
        }
        let inputFASTQ = resolveInputFASTQ(config.inputURL)
        guard FileManager.default.fileExists(atPath: inputFASTQ.path) else {
            throw DemultiplexError.inputFileNotFound(inputFASTQ)
        }
        // With no engine named, the route owner reads the first read names (L1 of the 3.3 tally). Reads whose names
        // carry the kit's indexes are split by them, which needs no adapter and no project. A root of R1 and R2
        // files with no source-files.json refuses here, since a call on each file alone could part a pair's mates.
        let route = await DemultiplexSearchRouteOwner.route(for: config, input: inputFASTQ)
        switch route {
        case .headerIndex:
            try Self.requireNoUnmanifestedFileSet(config: config)
            return route
        case .refuse(let words): throw DemultiplexError.searchRouteRefused(words)
        case .inline: break
        }
        // A search of the bases with a dual kit finds the first barcode of each pair at the start of the read and the
        // second at the end. Only Both Ends anchors both, so 5' End or 3' End leaves one barcode free and counts chance
        // matches as pairs, which put 263 of 1,000 amplicon reads in one sample of a random 96-pair kit (BIO-BARE-REVERSE
        // item 1, Q4). So a dual kit with no sample sheet, a custom definition included, runs only at Both Ends, and a
        // dual Illumina-family kit does with a sample sheet too. The split by the read names above searches no base, so the
        // location does not bind it.
        if config.barcodeKit.pairingMode == .fixedDual,
           config.barcodeKit.platform.indexesInSeparateReads || config.sampleAssignments.isEmpty,
           config.barcodeLocation != .bothEnds {
            throw DemultiplexError.dualKitNeedsBothEnds(
                kitName: config.barcodeKit.displayName,
                builtIn: BarcodeKitRegistry.builtinKits().contains { $0.id == config.barcodeKit.id }
            )
        }
        if config.symmetryMode == .asymmetric && !config.sampleAssignments.isEmpty {
            let resolvesABarcodePair = config.sampleAssignments.contains { assignment in
                resolveSequence(
                    explicitSequence: assignment.forwardSequence,
                    barcodeID: assignment.forwardBarcodeID,
                    kit: config.barcodeKit
                ) != nil && resolveSequence(
                    explicitSequence: assignment.reverseSequence,
                    barcodeID: assignment.reverseBarcodeID,
                    kit: config.barcodeKit
                ) != nil
            }
            guard resolvesABarcodePair else {
                throw DemultiplexError.combinatorialRequiresSampleAssignments
            }
            return route
        }
        if config.engine == .exactBareBarcode {
            guard supportsExactBareBarcodeDemux(config) else {
                throw DemultiplexError.exactBareBarcodeUnsupported
            }
            try await requireNoFluidigmTags(kit: config.barcodeKit, inputFASTQ: inputFASTQ)
            try await requireBarcodesOutsideReadNames(config: config, inputFASTQ: inputFASTQ)
            return route
        }
        guard ProjectTempDirectory.findProjectRoot(config.outputDirectory) != nil else {
            throw ProjectTempError.projectContextRequired(contextURL: config.outputDirectory)
        }
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("lungfish-demux-preflight-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        // The kit is judged on its lines as written, which read no read, so a kit the check for chance matches cannot judge
        // is refused as the kit. Only then do the first reads choose the form of a custom dual definition's secondary
        // sequences, which refuses a mixed or undecided form (DEMUX-FORM-BEFORE-SATURATED-KIT).
        let written = try await createAdapterConfiguration(for: config, workDirectory: scratch, readsSecondaryForm: false)
        try requireAdapterSequences(in: written.adapterFASTA, kitName: config.barcodeKit.displayName)
        try requireChanceCheckableKit(config: config, adapterFASTA: written.adapterFASTA, inputFASTQ: inputFASTQ)
        if usesObservedCustomBarcodePairs(config) {
            _ = try await createAdapterConfiguration(for: config, workDirectory: scratch)
        }
        return route
    }

    /// Refuses an Exact Bare Barcode run whose first read names carry two or more of the kit's barcodes, read and counted as
    /// the route owner reads and counts them, unless the person keeps the unchecked samples (DEMUX-EXACT-BARE-NO-FLOOR,
    /// BIO-DEMUX-THREE item 7 and section 2a). Naming the engine skips the route owner's probe, and the engine searched the
    /// read sequences for barcodes that sat in the names, so each barcode it found there by chance got a sample file. One
    /// library index in the names cannot make two barcodes present, so an inline pool whose names carry it still runs.
    func requireBarcodesOutsideReadNames(config: DemultiplexConfig, inputFASTQ: URL) async throws {
        guard !config.keepsUncheckedSamples else { return }
        let present = await DemultiplexSearchRouteOwner.presentBarcodes(of: config.barcodeKit, inReadNamesOf: inputFASTQ)
        guard present >= 2 else { return }
        throw DemultiplexError.exactBareBarcodesInReadNames(kitName: config.barcodeKit.displayName, present: present)
    }

    /// Refuses an Exact Bare Barcode run on reads that carry the Fluidigm CS1 or CS2 tag: 5% or more of the first 1,000 reads,
    /// read as the read-name check reads them, hold a 14-base core of either tag on either strand (FLD-BIO section 2c). The
    /// engine searches the whole read, and CS1 holds the reverse complement of FLD0018, so with a kit that holds FLD0018 every
    /// CS1-first read went to it, and the built-in kit put 3,000 of 3,000 real MHC reads in wrong samples (section 2b). The ONT
    /// Fluidigm route reads the barcode after CS2. A core falls on a random 350-base read about 5 times in a million. No opt-in
    /// runs the search anyway (FLD-BIO binding item 5a is UX's question). A sorted file whose Fluidigm reads come after the first
    /// 1,000, or a mixed run with fewer than 5% of them there, passes the check, and so do reads whose errors break both cores.
    /// Only a kit that holds FLD0018 or its reverse complement is checked: of the 864 barcodes of the built-in table it is the one
    /// that sits in a Fluidigm tag or adapter (review FLD-2nd).
    func requireNoFluidigmTags(kit: BarcodeKitDefinition, inputFASTQ: URL) async throws {
        guard let held = kit.barcodes.first(where: { ["CATGTCGTCA", "TGACGACATG"].contains($0.i7Sequence.uppercased()) }) else { return }
        let cores = [ONTFluidigmAmpliconMaterializer.defaultForwardPrimer, ONTFluidigmAmpliconMaterializer.defaultReversePrimer]
            .map { String($0.dropFirst(4).prefix(14)) }
        let patterns = cores + cores.map { PlatformAdapters.reverseComplement($0) }
        var read = 0
        var tagged = 0
        do {
            for try await record in FASTQReader(validateSequence: false).records(from: inputFASTQ) {
                read += 1
                let bases = record.sequence.uppercased()
                if patterns.contains(where: { bases.contains($0) }) { tagged += 1 }
                if read == 1_000 { break }
            }
        } catch {
            return
        }
        guard read > 0, tagged * 20 >= read else { return }
        // The words of a kit that holds FLD0018 explain that Fluidigm barcodes sit in the tags and the insert by chance. A kit of
        // the person's own, whose barcode only has the same ten bases, gets words that name that barcode instead
        // (EXACT-BARE-FLUIDIGM-CLAUSE-OTHER-KIT).
        guard held.id.uppercased() == "FLD0018" else {
            throw DemultiplexError.exactBareFluidigmTagsOtherKit(tagged: tagged, read: read, barcodeID: held.id)
        }
        throw DemultiplexError.exactBareFluidigmTags(tagged: tagged, read: read)
    }

    /// Whether preflight refuses an Exact Bare Barcode run of `config` because the first read names of its input carry two
    /// or more of the kit's barcodes. The dialog shows Keep Unchecked Samples with that engine exactly then, for any input
    /// it was given, so the box reaches every run there that `--keep-unchecked-samples` reaches. A kit the engine cannot
    /// match is refused for that first, so it is not one this refuses. The caller passes the config without the opt-in.
    /// An input whose names cannot be read here, such as a virtual bundle whose reads are made only at run time, counts as
    /// one it can refuse, since preflight reads the made file (DEMUX-EXACT-BARE-NAMES-BOX-UNREADABLE-INPUT). The box stays off.
    public func exactBareCanRefuseReadNames(config: DemultiplexConfig) async -> Bool {
        guard supportsExactBareBarcodeDemux(config) else { return false }
        let inputFASTQ = resolveInputFASTQ(config.inputURL)
        guard let names = await DemultiplexSearchRouteOwner.probedNames(of: inputFASTQ, kit: config.barcodeKit),
              !names.isEmpty else { return true }
        do {
            try await requireBarcodesOutsideReadNames(config: config, inputFASTQ: inputFASTQ)
            return false
        } catch {
            return true
        }
    }

    /// Refuses a search of the read bases whose kit the chance floor cannot judge, a kit whose uniform share on the lines
    /// cutadapt searches reaches `saturatedKitShare`, unless the person chose to keep the unchecked samples
    /// (DEMUX-FLOOR-SATURATED-KIT, BIO-DEMUX-THREE item 2). The unassigned reads of such a kit cannot measure a null, so
    /// the floor fell back to random bases, which real read starts pass, and the run published chance matches as samples.
    /// A run that places mates judges fragments, whose share is larger, so the file's layout is read only for a kit
    /// that reaches the share as fragments and not as single reads. Only the bare search has the floor.
    ///
    /// A kit whose lines have no side anchored with `^` or `$` is refused first, at every error rate, since cutadapt
    /// searches each side anywhere in the read and also counts 3 bases of a side at a read end, which the share does not
    /// sum (BIO-SATKIT-ANYWHERE items 1 to 3). Bare barcodes, the built-in Fluidigm kit and a definition built on it, get
    /// words that name the routes made for that kit (BIO-SATKIT-FLUIDIGM item 4). Linked pairs with no anchored side, the
    /// lines of a dual kit with a sample sheet in the bare context, get words of their own (BIO-DUAL-ANCHOR item 8). A
    /// custom dual-index definition at Both Ends with no sample sheet is searched anchored at both read ends, so the share
    /// judges it (BIO-DUAL-ANCHOR item 3).
    func requireChanceCheckableKit(config: DemultiplexConfig, adapterFASTA: URL, inputFASTQ: URL) throws {
        try requireChanceCheckableKit(config: config, adapterFASTA: adapterFASTA) {
            try demultiplexReadLayout(config: config, inputFASTQ: inputFASTQ).isPaired
        }
    }

    /// The refusal above, with the file's layout asked through `holdsMates`, which is called only for a kit that reaches
    /// the share as fragments and not as single reads. Preflight reads the input file, and the dialog answers yes
    /// (``chanceCheckCanRefuseKit(config:)``).
    func requireChanceCheckableKit(config: DemultiplexConfig, adapterFASTA: URL, holdsMates: () throws -> Bool) throws {
        guard !config.keepsUncheckedSamples, config.demuxAdapterContext is BareAdapterContext else { return }
        let patterns = try chancePatterns(in: adapterFASTA)
        let kitName = config.barcodeKit.displayName
        if DemultiplexChanceFloor.hasNoAnchoredSide(patterns: patterns) {
            if DemultiplexChanceFloor.searchesAnywhere(patterns: patterns) {
                throw DemultiplexError.chanceCheckCannotJudgeKitSearchedAnywhere(kitName: kitName)
            }
            throw DemultiplexError.chanceCheckCannotJudgeKitPairsSearchedAnywhere(kitName: kitName)
        }
        func saturated(_ unit: Int) -> Bool {
            DemultiplexChanceFloor.isSaturated(
                patterns: patterns, errorRate: config.effectiveErrorRate, allowsIndels: !config.useNoIndels, unit: unit
            )
        }
        if !saturated(1) {
            guard saturated(2), try holdsMates() else { return }
        }
        throw DemultiplexError.chanceCheckCannotJudgeKit(kitName: kitName)
    }

    /// Whether preflight can refuse a Cutadapt search of the read bases with this kit as one the chance floor cannot
    /// judge, on some input: a kit whose lines have no anchored side, which it refuses on every input, or a kit that
    /// reaches the share as fragments of a file that holds mates, whose share is the larger. The dialog shows Keep
    /// Unchecked Samples exactly then, so it reaches every run that `--keep-unchecked-samples` reaches
    /// (BIO-SATKIT-FLUIDIGM item 3). It builds the adapter lines preflight builds and calls preflight's own checks on
    /// them, so a change to the refusal reaches the dialog, and each of the three refusals of the chance check is caught
    /// here. A kit whose lines preflight refuses for another reason first is not one the chance check refuses. The caller
    /// passes the config without the opt-in, and no read is read.
    public func chanceCheckCanRefuseKit(config: DemultiplexConfig) async throws -> Bool {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("lungfish-demux-chance-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let adapters = try await createAdapterConfiguration(for: config, workDirectory: scratch, readsSecondaryForm: false)
        try requireAdapterSequences(in: adapters.adapterFASTA, kitName: config.barcodeKit.displayName)
        do {
            try requireChanceCheckableKit(config: config, adapterFASTA: adapters.adapterFASTA) { true }
            return false
        } catch DemultiplexError.chanceCheckCannotJudgeKit, DemultiplexError.chanceCheckCannotJudgeKitSearchedAnywhere,
                DemultiplexError.chanceCheckCannotJudgeKitPairsSearchedAnywhere {
            return true
        }
    }

    /// Refuses two samples of `samples` whose outputs a Mac disk takes for one name, and a sample whose output is the output
    /// `unassigned` of the reads with no barcode. Cutadapt and the bundle writers name each output after its sample, so a run
    /// of the barcodes S1 and s1 made one bundle S1 that held s1's reads, lost S1's and exited 0 (DEMUX-SHARED-NAME-CASE-FOLD,
    /// PROBE-S row 3). `sample` tells samples apart, so a sheet that gives one sample two barcodes makes one output, and
    /// `output` is the name the writers give it. The key is an approximation of APFS case and normalization folding: it
    /// precomposes the name and folds its case, so two names are one when those forms are equal (Codex F1-2nd, F1-3rd).
    static func requireOutputNamesApart(_ samples: [(sample: String, name: String, output: String)]) throws {
        var firstByFolded: [String: (sample: String, name: String, output: String)] = [:]
        for entry in samples {
            let key = entry.output.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
            if key == "unassigned" { throw DemultiplexError.sampleNameIsTheUnassignedOutput(name: entry.name) }
            guard let first = firstByFolded[key] else {
                firstByFolded[key] = entry
                continue
            }
            guard first.sample != entry.sample else { continue }
            if first.output != entry.output, first.name.lowercased() == entry.name.lowercased() {
                throw DemultiplexError.sampleNamesDifferOnlyInCase(first: first.name, second: entry.name)
            }
            throw DemultiplexError.sampleNamesShareOutputName(
                first: first.name, second: entry.name, outputName: first.output == entry.output ? first.output : nil
            )
        }
    }

    /// Refuses the kit `idt-ud-indexes`, whose table repeats each i5 every eight rows and holds 24 of 96 pairs, so a run
    /// could name samples after the wrong wells (IDT-UD-SEQUENCES, BIO-PROBES-A Q1). It refuses the id, and a
    /// definition whose `# kit:` line names the kit and whose rows hold a pair of that table, which is the file the
    /// Demux tab's Demultiplex button wrote in builds 2026.11.3 to 2026.11.7. A typed definition with pairs of its own
    /// passes. Preflight and Detect both call it, so an earlier plan file is refused in the same words. BIO may drop
    /// the refusal after checking the sequences against Illumina's Adapter Sequences document (ruling UX-DEMUX-ILLUMINA, item 5).
    static func requireVerifiedKitSequences(of kit: BarcodeKitDefinition) throws {
        let table = BarcodeKitRegistry.idtUDIndexes
        if kit.id == table.id { throw DemultiplexError.kitSequencesUnderCheck(kitName: kit.displayName) }
        guard kit.sourceKitID == table.id else { return }
        func pair(_ barcode: BarcodeEntry) -> String { "\(barcode.i7Sequence.uppercased())+\((barcode.i5Sequence ?? "").uppercased())" }
        let tablePairs = Set(table.barcodes.map(pair))
        if kit.barcodes.contains(where: { tablePairs.contains(pair($0)) }) {
            throw DemultiplexError.definitionHoldsKitSequencesUnderCheck(kitName: table.displayName)
        }
    }

    /// Refuses an adapter FASTA that cutadapt cannot use or that cannot tell its barcodes apart, and names the kit.
    /// Every side of every line needs a base, because a line that holds only `^` or `$`, or a linked adapter with an
    /// empty side, stops cutadapt with "Adapter sequence is empty". No two barcodes may share one line, because
    /// cutadapt then puts the reads of both in the first without a word. One check serves the run and the
    /// preflight (``validateAdapterFASTA(at:kitName:)`` calls it).
    func requireAdapterSequences(in adapterFASTA: URL, kitName: String) throws {
        let lines = try String(contentsOf: adapterFASTA, encoding: .utf8).split(separator: "\n").map(String.init)
        var namesBySpec: [String: Set<String>] = [:]
        var name = ""
        for line in lines where !line.isEmpty {
            if line.hasPrefix(">") {
                name = String(line.dropFirst())
                continue
            }
            let spec = String(line.split(separator: ";", maxSplits: 1).first ?? "")
            for side in spec.components(separatedBy: "...")
            where !side.uppercased().contains(where: { "ACGTU".contains($0) }) {
                throw DemultiplexError.emptyAdapterSequences(kitName: kitName)
            }
            namesBySpec[spec, default: []].insert(name)
        }
        guard !namesBySpec.isEmpty else { throw DemultiplexError.emptyAdapterSequences(kitName: kitName) }
        if namesBySpec.values.contains(where: { $0.count > 1 }) {
            throw DemultiplexError.ambiguousAdapterSequences(kitName: kitName)
        }
    }
}
