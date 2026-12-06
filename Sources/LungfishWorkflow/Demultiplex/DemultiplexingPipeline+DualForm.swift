// DemultiplexingPipeline+DualForm.swift - Which way the first reads carry the secondary sequence of a Custom Definition
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension DemultiplexingPipeline {
    /// The way a run reads the secondary sequence of a custom dual-index definition at Both Ends with no sample sheet
    /// (DEMUX-DUAL-FORM, BIO-DUAL-FORM item 2). The record names it as `secondaryForm`.
    public enum SecondaryForm: String, Sendable, Equatable {
        /// The bases of the column appear at the end of the read.
        case asWritten = "as-written"
        /// The column is the i5 primer's barcode, so its reverse complement appears at the end of the read.
        case reverseComplemented = "reverse-complemented"
    }

    /// The form the first reads chose and the votes that chose it, which the record keeps as `secondaryForm` and
    /// `secondaryFormVotes`.
    public struct SecondaryFormChoice: Sendable, Equatable, CustomStringConvertible {
        public let form: SecondaryForm
        /// The records read, each mate of an interleaved file one, as Cutadapt reads them.
        public let readsRead: Int
        /// The reads that only the column as written placed.
        public let asWritten: Int
        /// The reads that only the column reverse complemented placed.
        public let reverseComplemented: Int
        /// The reads that both forms placed, in different rows.
        public let disputed: Int
        /// The rows that carry the chosen form, 0 when no row carries a form and the run reads the column as written.
        public let rowsCarrying: Int
        /// The paired-key route's rows, steps and counts when the pairs were searched as pairs, barcode 2 at the start of
        /// read 2 (DETECT-INLINE-DUAL, R-DUAL RUN-1). Its votes then count pairs, and `readsRead` stays in records.
        public var pairedKey: PairedKeyRun?

        public init(
            form: SecondaryForm, readsRead: Int, asWritten: Int, reverseComplemented: Int, disputed: Int, rowsCarrying: Int
        ) {
            self.form = form
            self.readsRead = readsRead
            self.asWritten = asWritten
            self.reverseComplemented = reverseComplemented
            self.disputed = disputed
            self.rowsCarrying = rowsCarrying
        }

        /// The choice a record names by its two fields, or nil when it names none.
        public init?(recordedForm: String?, votes: [String: Int]) {
            guard let recordedForm, let form = SecondaryForm(rawValue: recordedForm) else { return nil }
            self.init(
                form: form, readsRead: votes["readsRead"] ?? 0, asWritten: votes["asWritten"] ?? 0,
                reverseComplemented: votes["reverseComplemented"] ?? 0, disputed: votes["disputed"] ?? 0,
                rowsCarrying: votes["rowsCarrying"] ?? 0
            )
            if votes["pairedKeyPairs"] != nil {
                var run = PairedKeyRun(rows: [])
                run.pairsPlaced = votes["pairedKeyPairsPlaced"] ?? 0
                run.pairsPlacedSwapped = votes["pairedKeyPairsPlacedSwapped"] ?? 0
                run.singleReads = votes["pairedKeySingleReads"] ?? 0
                pairedKey = run
            }
        }

        /// The record's `secondaryFormVotes`. A paired-key run adds the pairs its split wrote, the pairs each search placed
        /// and the single reads it sent to Unassigned (R-DUAL items 6 and 8).
        public var votes: [String: Int] {
            var votes = [
                "readsRead": readsRead, "asWritten": asWritten, "reverseComplemented": reverseComplemented,
                "disputed": disputed, "rowsCarrying": rowsCarrying,
            ]
            if let pairedKey {
                votes["pairedKeyPairs"] = pairedKey.steps.first?.pairCount ?? 0
                votes["pairedKeyPairsJoined"] = pairedKey.steps.dropFirst().first?.pairCount ?? 0
                votes["pairedKeyPairsPlaced"] = pairedKey.pairsPlaced
                votes["pairedKeyPairsPlacedSwapped"] = pairedKey.pairsPlacedSwapped
                votes["pairedKeySingleReads"] = pairedKey.singleReads
            }
            return votes
        }

        public var description: String {
            "\(form.rawValue) readsRead \(readsRead) asWritten \(asWritten) reverseComplemented \(reverseComplemented) "
                + "disputed \(disputed) rowsCarrying \(rowsCarrying)" + (pairedKey == nil ? "" : " pairedKey")
        }

        /// The line of the Operations Panel row, its Log and the command's log, a line of information and no warning
        /// (UX-WORDS-2 section 3 (c)).
        public var line: String {
            if pairedKey != nil { return pairedKeyLine }
            let first = "of the first \(DemultiplexError.grouped(readsRead)) reads"
            guard rowsCarrying > 0 else {
                return "The run read each secondary sequence as written, since too few \(first) carry a barcode pair to tell "
                    + "which way it is written."
            }
            switch form {
            case .asWritten:
                return "The run read each secondary sequence as written, since \(DemultiplexError.grouped(asWritten)) \(first) "
                    + "carry it that way."
            case .reverseComplemented:
                return "The run read each secondary sequence reverse complemented, as the i5 primer's barcode, since "
                    + "\(DemultiplexError.grouped(reverseComplemented)) \(first) carry it that way."
            }
        }

        /// The line of a paired-key run, which counts pairs (DETECT-INLINE-DUAL).
        private var pairedKeyLine: String {
            let first = "of the first \(DemultiplexError.grouped(readsRead / 2)) pairs"
            let searched = "The run searched barcode 1 at the start of one read of each pair and barcode 2 at the start of the other"
            guard rowsCarrying > 0 else {
                return searched + ", reading each secondary sequence as written, since too few \(first) carry a barcode pair "
                    + "to tell which way it is written."
            }
            switch form {
            case .asWritten:
                return searched + ", reading each secondary sequence as written, since \(DemultiplexError.grouped(asWritten)) "
                    + "\(first) carry it that way."
            case .reverseComplemented:
                return searched + ", reading each secondary sequence reverse complemented, as the i5 primer's barcode, since "
                    + "\(DemultiplexError.grouped(reverseComplemented)) \(first) carry it that way."
            }
        }

        /// `entries` with each secondary sequence as this form reads it, so the writer, unchanged, writes its lines.
        func oriented(_ entries: [(name: String, first: String, second: String)]) -> [(name: String, first: String, second: String)] {
            guard form == .reverseComplemented else { return entries }
            return entries.map { ($0.name, $0.first, PlatformAdapters.reverseComplement($0.second.uppercased())) }
        }
    }

    /// The records the choice reads, the count Detect reads (`DemultiplexingPipeline+Scout.swift:38`).
    static let secondaryFormReadLimit = 10_000
    /// A row carries a form when more than this many votes for the form land in it, Detect's reject threshold
    /// (`DemultiplexingPipeline+Scout.swift:40`). Chance votes spread over all the rows, so they make no row carry a form.
    static let secondaryFormRowThreshold = 3

    /// Chooses the way the first reads carry the secondary sequence of each row (BIO-DUAL-FORM item 2). It tests every row's
    /// anchored pair as the writer places it (`writeObservedLinkedAdapterFASTA`), the first barcode at each offset from 0 to
    /// the 5' distance and the second ending 0 to the 3' distance bases before the read end, on the strand as written and
    /// on the other strand, once with the column as written and once reverse complemented. Each barcode may hold at most
    /// floor(error rate x its length) substitutions, an N of a barcode matching any base and each other IUPAC letter the
    /// bases it stands for (``iupacBaseSets``), and no indel, which is Cutadapt's
    /// budget for each side of a linked line. No Cutadapt run starts, so the line cap counts each line once. A read that
    /// only one form places is a vote for that form in the rows it lands in, and a read that both forms place in different
    /// rows is disputed. No row carrying a form reads the column as written with no more than 3 disputed reads, and throws
    /// ``DemultiplexError/dualFormUndecided(kitName:rows:)`` with more. Rows carrying both forms throw
    /// ``DemultiplexError/dualFormMixed(kitName:asWritten:reverseComplemented:)``. It returns nil when the input gives no
    /// record as FASTQ, as at the preflight of a FASTA input, whose run reads the FASTQ made from it.
    ///
    /// With `readsInPairs`, on a file that holds mates, at 5' and 3' Distance 0 (R-DUAL item 5), a vote in which no row
    /// carries a form is followed by the vote of ``choosePairedKeyForm(of:config:)``, and the run takes the paired-key route
    /// with its choice. A library whose reads hold both barcodes keeps the route it had.
    func chooseSecondaryForm(
        of entries: [(name: String, first: String, second: String)], config: DemultiplexConfig, readsInPairs: Bool = false
    ) async throws -> SecondaryFormChoice? {
        let rows = entries.map { DualFormRow(first: $0.first, second: $0.second, errorRate: config.effectiveErrorRate) }
        let fivePrime = max(0, config.maxDistanceFrom5Prime)
        let threePrime = max(0, config.maxDistanceFrom3Prime)
        var tally = DualFormTally(rows: rows.count)
        do {
            for try await record in FASTQReader(validateSequence: false).records(from: resolveInputFASTQ(config.inputURL)) {
                tally.readsRead += 1
                let read = Array(record.sequence.uppercased().utf8)
                var written: [Int] = []
                var reversed: [Int] = []
                for (index, row) in rows.enumerated() {
                    let placed = row.places(read, fivePrime: fivePrime, threePrime: threePrime)
                    if placed.asWritten { written.append(index) }
                    if placed.reverseComplemented { reversed.append(index) }
                }
                tally.add(written: written, reversed: reversed)
                if tally.readsRead >= Self.secondaryFormReadLimit { break }
            }
        } catch {
            guard tally.readsRead > 0 else { return nil }
        }
        let single = try decideSecondaryForm(of: entries, tally: tally, config: config)
        guard readsInPairs, single.rowsCarrying == 0, fivePrime == 0, threePrime == 0 else { return single }
        return try await choosePairedKeyForm(of: entries, config: config) ?? single
    }

    /// The vote of the paired-key route on the first records of a file that holds mates (R-DUAL RUN-1). Each pair votes for
    /// the form whose barcode 2 sits at the start of one mate while barcode 1 sits at the start of the other, so a pair in
    /// either orientation votes. The votes count pairs, `readsRead` counts records, and the rules of the choice are those
    /// of ``chooseSecondaryForm(of:config:readsInPairs:)``. Detect Barcodes calls the same vote (R-DUAL DET-1).
    func choosePairedKeyForm(
        of entries: [(name: String, first: String, second: String)], config: DemultiplexConfig
    ) async throws -> SecondaryFormChoice? {
        let rows = entries.map { DualFormRow(first: $0.first, second: $0.second, errorRate: config.effectiveErrorRate) }
        var tally = DualFormTally(rows: rows.count)
        var pending: FASTQRecord?
        func header(_ record: FASTQRecord) -> String {
            record.description.map { "\(record.identifier) \($0)" } ?? record.identifier
        }
        do {
            for try await record in FASTQReader(validateSequence: false).records(from: resolveInputFASTQ(config.inputURL)) {
                tally.readsRead += 1
                if let first = pending, FASTQReadLayoutClassifier.areMates(header(first), header(record)) {
                    pending = nil
                    let mates = (Array(first.sequence.uppercased().utf8), Array(record.sequence.uppercased().utf8))
                    var written: [Int] = []
                    var reversed: [Int] = []
                    for (index, row) in rows.enumerated() {
                        let placed = row.placesPair(mates.0, mates.1)
                        if placed.asWritten { written.append(index) }
                        if placed.reverseComplemented { reversed.append(index) }
                    }
                    tally.add(written: written, reversed: reversed)
                } else {
                    pending = record
                }
                if tally.readsRead >= Self.secondaryFormReadLimit { break }
            }
        } catch {
            guard tally.readsRead > 0 else { return nil }
        }
        var choice = try decideSecondaryForm(of: entries, tally: tally, config: config)
        choice.pairedKey = PairedKeyRun(rows: choice.oriented(entries).map {
            PairedKeyRun.Row(name: $0.name, first: $0.first, second: $0.second)
        })
        return choice
    }

    /// The choice the votes of `tally` give, or the refusal of rows that carry both forms or of disputed reads with no row
    /// carrying a form.
    private func decideSecondaryForm(
        of entries: [(name: String, first: String, second: String)], tally: DualFormTally, config: DemultiplexConfig
    ) throws -> SecondaryFormChoice {
        let (readsRead, asWritten, reverseComplemented, disputed) = (
            tally.readsRead, tally.asWritten, tally.reverseComplemented, tally.disputed
        )
        let disputedRows = tally.disputedRows
        let threshold = Self.secondaryFormRowThreshold
        let carryWritten = tally.writtenVotes.indices.filter { tally.writtenVotes[$0] > threshold }
        let carryReverse = tally.reverseVotes.indices.filter { tally.reverseVotes[$0] > threshold }
        let kitName = config.barcodeKit.displayName
        func names(_ indices: [Int]) -> [String] { indices.sorted().map { entries[$0].name } }
        let form: SecondaryForm
        let carrying: Int
        switch (carryWritten.isEmpty, carryReverse.isEmpty) {
        case (true, true):
            guard disputed <= threshold else {
                throw DemultiplexError.dualFormUndecided(kitName: kitName, rows: names(Array(disputedRows)))
            }
            (form, carrying) = (.asWritten, 0)
        case (false, true):
            (form, carrying) = (.asWritten, carryWritten.count)
        case (true, false):
            (form, carrying) = (.reverseComplemented, carryReverse.count)
        case (false, false):
            // The rows of the form fewer rows carry are named, and both sets on a tie (UX-WORDS-2 section 3 (a)).
            throw DemultiplexError.dualFormMixed(
                kitName: kitName,
                asWritten: carryWritten.count > carryReverse.count ? [] : names(carryWritten),
                reverseComplemented: carryReverse.count > carryWritten.count ? [] : names(carryReverse)
            )
        }
        return SecondaryFormChoice(
            form: form, readsRead: readsRead, asWritten: asWritten, reverseComplemented: reverseComplemented,
            disputed: disputed, rowsCarrying: carrying
        )
    }

    /// ``requireBarcodesAboveChance(config:adapterFASTA:counts:readsSearched:unassigned:paired:unassignedReadsURL:)`` for a
    /// run that chose `secondaryForm`, whose refusal says the way the column is written is not the cause, since the run
    /// looked for it both ways (UX-WORDS-2 section 3 (b)). A choice that no row carried, too few reads to tell the form,
    /// gives the plain refusal (DEMUX-FORM-NOT-THE-CAUSE-NO-VOTES, BIO-a L2). The floor itself is unchanged.
    func requireBarcodesAboveChance(
        config: DemultiplexConfig, adapterFASTA: URL, counts: [String: Int], readsSearched: Int, unassigned: Int,
        paired: Bool, unassignedReadsURL: URL?, secondaryForm: SecondaryFormChoice?
    ) async throws -> DemultiplexChanceFloor.Outcome? {
        do {
            // The paired-key route searched each pair as a pair, so its floor judges a row by both of its sides
            // (R-DUAL RUN-2).
            if let pairedKey = secondaryForm?.pairedKey {
                return try await requirePairedKeyAboveChance(
                    config: config, rows: pairedKey.rows, counts: counts, readsSearched: readsSearched, unassigned: unassigned,
                    unassignedReadsURL: unassignedReadsURL
                )
            }
            return try await requireBarcodesAboveChance(
                config: config, adapterFASTA: adapterFASTA, counts: counts, readsSearched: readsSearched,
                unassigned: unassigned, paired: paired, unassignedReadsURL: unassignedReadsURL
            )
        } catch DemultiplexError.noBarcodeAboveChance(let kitName, _, let engine, let location, let pairedReadsSearchedApart)
            where (secondaryForm?.rowsCarrying ?? 0) > 0 {
            throw DemultiplexError.noBarcodeAboveChance(
                kitName: kitName, readsSecondaryBothWays: true, engine: engine, location: location,
                pairedReadsSearchedApart: pairedReadsSearchedApart
            )
        }
    }
}

extension DemultiplexingPipeline {
    /// The errors Cutadapt allows one barcode of a line, floor(error rate x its bases that are not N), the budget of the
    /// choice of form (BIO-DUAL-FORM item 2) and of the check of placed reads (BIO-OFFSET-SHIFT item 2).
    static func barcodeErrorBudget(_ bases: String, errorRate: Double) -> Int {
        Int((errorRate * Double(bases.filter { $0 != "N" }.count)).rounded(.down))
    }

    /// The bases each of the 15 IUPAC codes stands for, as the bits A 1, C 2, G 4 and T 8, at the byte of the code's
    /// uppercase letter, and 0 at every other byte. Cutadapt matches each letter of an adapter as this set
    /// (DEMUX-FORM-VOTE-IUPAC).
    static let iupacBaseSets: [UInt8] = {
        var sets = [UInt8](repeating: 0, count: 256)
        let codes: [(Unicode.Scalar, UInt8)] = [
            ("A", 1), ("C", 2), ("G", 4), ("T", 8), ("R", 5), ("Y", 10), ("S", 6), ("W", 9), ("K", 12), ("M", 3),
            ("B", 14), ("D", 13), ("H", 11), ("V", 7), ("N", 15),
        ]
        for (code, bases) in codes { sets[Int(UInt8(ascii: code))] = bases }
        return sets
    }()

    /// Whether a barcode's letter matches a read's base: the same letter, an N, or an IUPAC code whose set holds the base,
    /// A, C, G or T. A read's own ambiguity code matches no other letter, as Cutadapt reads a read by default. The one
    /// matcher of the choice of form and of the check of placed reads (DEMUX-FIT-IUPAC-LETTERS).
    static func barcodeLetter(_ letter: UInt8, matches base: UInt8) -> Bool {
        guard letter != base, letter != UInt8(ascii: "N") else { return true }
        let read = iupacBaseSets[Int(base)]
        return read.nonzeroBitCount == 1 && iupacBaseSets[Int(letter)] & read != 0
    }
}

/// One row of a custom dual-index definition as the choice of form tests it.
private struct DualFormRow {
    let first: [UInt8]
    let reverseFirst: [UInt8]
    let second: [UInt8]
    let reverseSecond: [UInt8]
    let firstErrors: Int
    let secondErrors: Int

    init(first: String, second: String, errorRate: Double) {
        let first = first.uppercased()
        let second = second.uppercased()
        self.first = Array(first.utf8)
        self.reverseFirst = Array(PlatformAdapters.reverseComplement(first).utf8)
        self.second = Array(second.utf8)
        self.reverseSecond = Array(PlatformAdapters.reverseComplement(second).utf8)
        func errors(_ bases: String) -> Int { DemultiplexingPipeline.barcodeErrorBudget(bases, errorRate: errorRate) }
        firstErrors = errors(first)
        secondErrors = errors(second)
    }

    /// Whether the lines of each form place `read`, on the strand as written (`^first...back$`) or on the other strand
    /// (`^front...rc(first)$`), at some pair of distances.
    func places(_ read: [UInt8], fivePrime: Int, threePrime: Int) -> (asWritten: Bool, reverseComplemented: Bool) {
        var asWritten = false
        var reverseComplemented = false
        if let start = Self.front(first, firstErrors, read, fivePrime) {
            asWritten = Self.pairs(start, first.count, back: second, secondErrors, read, threePrime)
            reverseComplemented = Self.pairs(start, first.count, back: reverseSecond, secondErrors, read, threePrime)
        }
        if let end = Self.back(reverseFirst, firstErrors, read, threePrime) {
            if !asWritten, let start = Self.front(reverseSecond, secondErrors, read, fivePrime) {
                asWritten = Self.fits(start, reverseSecond.count, end, reverseFirst.count, read.count)
            }
            if !reverseComplemented, let start = Self.front(second, secondErrors, read, fivePrime) {
                reverseComplemented = Self.fits(start, second.count, end, reverseFirst.count, read.count)
            }
        }
        return (asWritten, reverseComplemented)
    }

    /// Whether a pair holds this row's barcode 1 at the start of one mate and its secondary sequence, as written or reverse
    /// complemented, at the start of the other, each at offset 0 within its budget, the lines of the paired-key route.
    func placesPair(_ mate1: [UInt8], _ mate2: [UInt8]) -> (asWritten: Bool, reverseComplemented: Bool) {
        let firstAt = (Self.matches(first, firstErrors, mate1, at: 0), Self.matches(first, firstErrors, mate2, at: 0))
        guard firstAt.0 || firstAt.1 else { return (false, false) }
        func secondAt(_ barcode: [UInt8]) -> Bool {
            (firstAt.0 && Self.matches(barcode, secondErrors, mate2, at: 0))
                || (firstAt.1 && Self.matches(barcode, secondErrors, mate1, at: 0))
        }
        return (secondAt(second), secondAt(reverseSecond))
    }

    private static func pairs(
        _ start: Int, _ frontLength: Int, back: [UInt8], _ errors: Int, _ read: [UInt8], _ distance: Int
    ) -> Bool {
        guard let end = Self.back(back, errors, read, distance) else { return false }
        return fits(start, frontLength, end, back.count, read.count)
    }

    /// The front ends before the back begins, as Cutadapt searches the back of a linked line after the front.
    private static func fits(_ start: Int, _ frontLength: Int, _ end: Int, _ backLength: Int, _ readLength: Int) -> Bool {
        start + frontLength <= readLength - end - backLength
    }

    /// The least offset from the read's start, up to `distance`, at which `barcode` sits.
    private static func front(_ barcode: [UInt8], _ errors: Int, _ read: [UInt8], _ distance: Int) -> Int? {
        (0...distance).first { matches(barcode, errors, read, at: $0) }
    }

    /// The least number of bases, up to `distance`, between `barcode` and the read's end.
    private static func back(_ barcode: [UInt8], _ errors: Int, _ read: [UInt8], _ distance: Int) -> Int? {
        (0...distance).first { matches(barcode, errors, read, at: read.count - $0 - barcode.count) }
    }

    private static func matches(_ barcode: [UInt8], _ errors: Int, _ read: [UInt8], at start: Int) -> Bool {
        guard start >= 0, start + barcode.count <= read.count else { return false }
        var found = 0
        for index in barcode.indices where !DemultiplexingPipeline.barcodeLetter(barcode[index], matches: read[start + index]) {
            found += 1
            if found > errors { return false }
        }
        return true
    }
}

/// The votes of the choice of form, each read or pair one vote.
private struct DualFormTally {
    var readsRead = 0
    var asWritten = 0
    var reverseComplemented = 0
    var disputed = 0
    var writtenVotes: [Int]
    var reverseVotes: [Int]
    var disputedRows = Set<Int>()

    init(rows: Int) {
        writtenVotes = [Int](repeating: 0, count: rows)
        reverseVotes = writtenVotes
    }

    /// One vote, from the rows the secondary sequence as written places and the rows it reverse complemented places.
    mutating func add(written: [Int], reversed: [Int]) {
        if written == reversed {
            // No row, or the same rows both ways, as for a secondary sequence that is its own reverse complement.
        } else if reversed.isEmpty {
            asWritten += 1
            written.forEach { writtenVotes[$0] += 1 }
        } else if written.isEmpty {
            reverseComplemented += 1
            reversed.forEach { reverseVotes[$0] += 1 }
        } else {
            disputed += 1
            disputedRows.formUnion(written)
            disputedRows.formUnion(reversed)
        }
    }
}
