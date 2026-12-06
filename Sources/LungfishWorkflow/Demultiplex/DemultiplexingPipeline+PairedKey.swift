// DemultiplexingPipeline+PairedKey.swift - A custom dual key whose second barcode sits at the start of read 2
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// DETECT-INLINE-DUAL (S2), ruling R-DUAL items 5 to 8, lane C-DUAL-RUN. A custom dual-index definition at Both Ends with no
// sample sheet and 5' and 3' Distance 0, on reads in pairs, was searched read by read with one linked line a row, so a
// library with barcode 1 at the start of read 1 and barcode 2 at the start of read 2 placed no read. This route searches
// the pair as a pair: barcode 1 at the start of read 1 and barcode 2 at the start of read 2 (`-g`, `-G`, `--pair-adapters`),
// then the unplaced pairs with the two swapped, so a pair is placed only when both barcodes of one row hold, and at most once.

import Foundation
import LungfishIO

extension DemultiplexingPipeline {
    /// What the paired-key route searched and wrote, which the record keeps under `secondaryFormVotes` (R-DUAL item 6).
    public struct PairedKeyRun: Sendable, Equatable {
        /// One row as the route searches it: barcode 1 at the start of one mate and barcode 2, in the voted form, at the
        /// start of the other.
        public struct Row: Sendable, Equatable {
            public let name: String
            public let first: String
            public let second: String

            public init(name: String, first: String, second: String) {
                self.name = name
                self.first = first
                self.second = second
            }
        }

        public var rows: [Row]
        /// The split of the input into read 1, read 2 and single reads, then the join of each output's mates, each with its
        /// record counts (`docs/contracts/READ-PAIRING.md`, Provenance, Steps).
        public var steps: [ReadSetStep] = []
        /// Pairs the first search placed, barcode 1 at the start of read 1.
        public var pairsPlaced = 0
        /// Pairs the second search placed, barcode 2 at the start of read 1.
        public var pairsPlacedSwapped = 0
        /// Records with no mate beside them. A single read cannot hold both barcodes of a pair key, so each went to
        /// Unassigned (R-DUAL RUN-1, BIO 4).
        public var singleReads = 0

        public init(rows: [Row]) {
            self.rows = rows
        }

        /// The line of the Operations Panel row and its Log for the single reads, or nil when there are none.
        public var singleReadsLine: String? {
            guard singleReads > 0 else { return nil }
            let reads = singleReads == 1 ? "1 read has" : "\(DemultiplexError.grouped(singleReads)) reads have"
            return "\(reads) no mate beside \(singleReads == 1 ? "it" : "them"), and a single read cannot hold both barcodes "
                + "of a row, so \(singleReads == 1 ? "it" : "they") went to Unassigned."
        }
    }

    /// The text cutadapt adds to each header through `--rename`, which the join takes off again. It carries the bases that
    /// matched at the start of each mate, the trims a virtual bundle keeps, since cutadapt 5.2 writes an info file for read 1
    /// only on paired input (measured, lane C-DUAL-RUN).
    static let pairedKeyToken = " lge-paired-key="

    /// The two FASTA files of a paired-key run, barcode 1 lines and barcode 2 lines, each `^`-anchored with one canonical
    /// name a row, in one order, as `--pair-adapters` pairs them by position.
    func writePairedKeyAdapters(
        _ choice: SecondaryFormChoice, to adapterFASTA: URL
    ) throws -> AdapterConfiguration {
        guard let run = choice.pairedKey else { throw DemultiplexError.noBarcodes }
        try run.rows.map { ">\($0.name)\n^\($0.first.uppercased())\n" }.joined()
            .write(to: adapterFASTA, atomically: true, encoding: .utf8)
        try run.rows.map { ">\($0.name)\n^\($0.second.uppercased())\n" }.joined()
            .write(to: Self.pairedKeySecondFASTA(beside: adapterFASTA), atomically: true, encoding: .utf8)
        return AdapterConfiguration(adapterFASTA: adapterFASTA, adapterFlag: "-g", secondaryForm: choice)
    }

    static func pairedKeySecondFASTA(beside adapterFASTA: URL) -> URL {
        adapterFASTA.deletingLastPathComponent().appendingPathComponent("adapters-read-2.fasta")
    }

    /// The two searches of a paired-key run over read 1 and read 2 in step: the first places each pair whose read 1 starts
    /// with barcode 1 and whose read 2 starts with barcode 2 of one row, and the second reads the first's unplaced pairs with
    /// the two swapped. Each writes `{row}.1.fastq`, `{row}.2.fastq` and `unassigned.1.fastq`, `unassigned.2.fastq` in its
    /// directory. Detect Barcodes calls the same searches on the head of a file (R-DUAL DET-1).
    public struct PairedKeyPasses: Sendable {
        public let first: NativeToolResult
        public let directories: [URL]

        /// The pairs each pass placed in `row`, counted as records of read 1.
        public func placedPairs(_ row: String) throws -> [Int] {
            try directories.map { try DemultiplexingPipeline.recordCount(of: $0.appendingPathComponent("\(row).1.fastq")) }
        }
    }

    func runPairedKeyPasses(
        firstFASTA: URL, secondFASTA: URL, read1: URL, read2: URL, directory: URL, config: DemultiplexConfig
    ) async throws -> PairedKeyPasses {
        let forward = directory.appendingPathComponent("pass-1", isDirectory: true)
        let swapped = directory.appendingPathComponent("pass-2", isDirectory: true)
        let first = try await runPairedKeyPass(
            front: firstFASTA, back: secondFASTA, read1: read1, read2: read2, into: forward, config: config
        )
        _ = try await runPairedKeyPass(
            front: secondFASTA, back: firstFASTA, read1: forward.appendingPathComponent("unassigned.1.fastq"),
            read2: forward.appendingPathComponent("unassigned.2.fastq"), into: swapped, config: config
        )
        return PairedKeyPasses(first: first, directories: [forward, swapped])
    }

    private func runPairedKeyPass(
        front: URL, back: URL, read1: URL, read2: URL, into directory: URL, config: DemultiplexConfig
    ) async throws -> NativeToolResult {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var arguments = buildCutadaptArguments(
            config: config, adapterFASTA: front, adapterFlag: "-g",
            outputPattern: directory.appendingPathComponent("{name}.1.fastq").path,
            unassignedPath: directory.appendingPathComponent("unassigned.1.fastq").path,
            jsonReportPath: directory.appendingPathComponent("cutadapt-report.json").path
        )
        arguments += [
            "-G", "file:\(back.path)", "--pair-adapters",
            "-p", directory.appendingPathComponent("{name}.2.fastq").path,
            "--untrimmed-paired-output", directory.appendingPathComponent("unassigned.2.fastq").path,
            "--rename", "{header}\(Self.pairedKeyToken){r1.match_sequence},{r2.match_sequence}",
            read1.path, read2.path,
        ]
        let result = try await runner.run(
            .cutadapt, arguments: arguments, workingDirectory: directory, timeout: AnalysisTimeLimit.launchTimeout
        )
        guard result.isSuccess else {
            throw DemultiplexError.cutadaptFailed(exitCode: result.exitCode, stderr: result.stderr)
        }
        return result
    }

    /// The run's search on the paired-key route (R-DUAL RUN-1). It splits the input into read 1, read 2 and single reads,
    /// runs both searches, and writes each row's pairs to `<row>.fastq` and `<row>__lge_reverse_complement.fastq` in
    /// `outputs`, the unplaced pairs to `unassigned.fastq` and the single reads to `unassigned__lge_forward.fastq`, every
    /// file in input order, so ``DemultiplexMatePass`` places them as it places every paired run. With `infoFile` it writes
    /// the trims of each placed mate there in cutadapt's info-file columns. `arguments` becomes the first search's command
    /// and `choice` gains the steps and counts. It returns the first search's result.
    func runPairedKeySearch(
        _ arguments: inout [String], _ choice: inout SecondaryFormChoice?, config: DemultiplexConfig, input: URL,
        outputs: URL, infoFile: String?, workDirectory: URL, progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> NativeToolResult {
        guard var run = choice?.pairedKey else { throw DemultiplexError.noBarcodes }
        let fm = FileManager.default
        let directory = workDirectory.appendingPathComponent("paired-key", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        // cutadapt 5.2 stops with `AttributeError: 'NoneType' object has no attribute 'replace'` at cutadapt/steps.py:463
        // on `--interleaved` with a `{name}` output, measured by P-DUAL and R-DUAL, so the pairs are split into two files
        // first and each sample's mates are joined again after the search (R-DUAL item 6, Q5).
        progress(0.10, "Splitting the pairs into read 1 and read 2 for the paired barcode search...")
        let read1 = directory.appendingPathComponent("input.1.fastq")
        let read2 = directory.appendingPathComponent("input.2.fastq")
        let singles = outputs.appendingPathComponent("unassigned\(Self.observedForwardOrientationSuffix).fastq")
        let splitStarted = Date()
        let split = try Self.writing([read1, read2, singles]) { sinks in
            try FASTQPairInterleaver.partitionMixed(interleaved: input, r1: sinks[0], r2: sinks[1], unpaired: sinks[2])
        }
        run.steps.append(ReadSetStep(
            kind: .splitByName, inputURLs: [input], outputURLs: [read1, read2] + (split.unpaired > 0 ? [singles] : []),
            pairCount: split.pairs, singleReadCount: split.unpaired, startedAt: splitStarted, endedAt: Date()
        ))
        run.singleReads = split.unpaired

        progress(0.15, "Searching barcode 1 at the start of read 1 and barcode 2 at the start of read 2...")
        let adapterFASTA = workDirectory.appendingPathComponent("adapters.fasta")
        let passes = try await runPairedKeyPasses(
            firstFASTA: adapterFASTA, secondFASTA: Self.pairedKeySecondFASTA(beside: adapterFASTA),
            read1: read1, read2: read2, directory: directory, config: config
        )
        arguments = passes.first.arguments

        progress(0.60, "Joining the two reads of each pair in input order...")
        let joinStarted = Date()
        var info = try infoFile.map { try PairedKeyWriter(url: URL(fileURLWithPath: $0)) }
        var joinedPairs = 0
        var joinInputs: [URL] = []
        var joinOutputs: [URL] = []
        let suffixes = ["", Self.observedReverseComplementOrientationSuffix]
        for row in run.rows {
            for (pass, directory) in passes.directories.enumerated() {
                let mates = [1, 2].map { directory.appendingPathComponent("\(row.name).\($0).fastq") }
                guard fm.fileExists(atPath: mates[0].path), Self.fileHoldsBytes(mates[0]) else { continue }
                let output = outputs.appendingPathComponent("\(row.name)\(suffixes[pass]).fastq")
                let pairs = try Self.joinMates(mates[0], mates[1], to: output, sample: row.name, info: &info, trimmed: config.trimBarcodes)
                if pass == 0 { run.pairsPlaced += pairs } else { run.pairsPlacedSwapped += pairs }
                joinedPairs += pairs
                joinInputs += mates
                joinOutputs.append(output)
            }
        }
        let unplaced = [1, 2].map { passes.directories[1].appendingPathComponent("unassigned.\($0).fastq") }
        let unassigned = outputs.appendingPathComponent("unassigned.fastq")
        var noInfo: PairedKeyWriter?
        joinedPairs += try Self.joinMates(unplaced[0], unplaced[1], to: unassigned, sample: nil, info: &noInfo, trimmed: false)
        try info?.close()
        if split.unpaired == 0 { try? fm.removeItem(at: singles) }
        run.steps.append(ReadSetStep(
            kind: .interleaveByName, inputURLs: joinInputs + unplaced, outputURLs: joinOutputs + [unassigned],
            pairCount: joinedPairs, singleReadCount: split.unpaired, startedAt: joinStarted, endedAt: Date()
        ))
        guard joinedPairs == split.pairs else {
            throw DemultiplexError.outputParsingFailed(
                "the paired barcode search joined \(joinedPairs) pairs where the input holds \(split.pairs). "
                    + "Run it again, and if it stops the same way, check that the input file is complete and that no other program is writing it."
            )
        }
        if let line = run.singleReadsLine { progress(0.62, line) }
        choice?.pairedKey = run
        return passes.first
    }

    /// Opens a new file at each URL, gives the handles to `body` and closes them.
    static func writing<Result>(_ urls: [URL], _ body: ([FileHandle]) throws -> Result) throws -> Result {
        let handles = try urls.map { url -> FileHandle in
            FileManager.default.createFile(atPath: url.path, contents: nil)
            return try FileHandle(forWritingTo: url)
        }
        defer { handles.forEach { try? $0.close() } }
        return try body(handles)
    }

    static func fileHoldsBytes(_ url: URL) -> Bool {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0) > 0
    }

    /// The records of a plain FASTQ file, 0 when it does not exist.
    static func recordCount(of url: URL) throws -> Int {
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        let reader = try FASTQRawLineReader(url: url)
        defer { reader.close() }
        var records = 0
        while try DemultiplexMatePass.readRecord(from: reader, file: url.lastPathComponent, number: records + 1) != nil {
            records += 1
        }
        return records
    }

    /// Writes the records of `read1` and `read2`, in step, as pairs to `output`, each header without the text cutadapt added
    /// (`pairedKeyToken`), and returns the pairs written. With `sample` and `info`, each mate's line of cutadapt's info-file
    /// columns goes to `info`: errors 0, the match from position 0 to the length of the bases that matched, and the bases
    /// after it, which the parser reads as a 5' trim (`parseCutadaptInfoFile`).
    static func joinMates(
        _ read1: URL, _ read2: URL, to output: URL, sample: String?, info: inout PairedKeyWriter?, trimmed: Bool
    ) throws -> Int {
        guard FileManager.default.fileExists(atPath: read1.path) else { return 0 }
        let readers = try [read1, read2].map { try FASTQRawLineReader(url: $0) }
        defer { readers.forEach { $0.close() } }
        var writer = try PairedKeyWriter(url: output)
        var pairs = 0
        while let first = try DemultiplexMatePass.readRecord(from: readers[0], file: read1.lastPathComponent, number: pairs + 1) {
            guard let second = try DemultiplexMatePass.readRecord(from: readers[1], file: read2.lastPathComponent, number: pairs + 1)
            else {
                throw DemultiplexError.outputParsingFailed("cutadapt's \(read2.lastPathComponent) holds fewer records than \(read1.lastPathComponent).")
            }
            pairs += 1
            for (mate, record) in [first, second].enumerated() {
                let (header, matches) = stripToken(record.header)
                try writer.append([UInt8(ascii: "@")] + header + [0x0A] + record.sequence + [0x0A] + record.separator + [0x0A] + record.quality + [0x0A])
                guard let sample, info != nil, mate < matches.count, !matches[mate].isEmpty else { continue }
                let match = matches[mate]
                let after = trimmed ? record.sequence : Array(record.sequence.dropFirst(match.count))
                try info?.append(
                    header + Array("\t0\t0\t\(match.count)\t\t".utf8) + match + [0x09] + after + Array("\t\(sample)\n".utf8)
                )
            }
        }
        if try DemultiplexMatePass.readRecord(from: readers[1], file: read2.lastPathComponent, number: pairs + 1) != nil {
            throw DemultiplexError.outputParsingFailed("cutadapt's \(read2.lastPathComponent) holds more records than \(read1.lastPathComponent).")
        }
        try writer.close()
        return pairs
    }

    /// A header without every `pairedKeyToken` text, and the two match fields of the last one. The second search reads the
    /// first's unplaced records, whose headers already carry the first's text.
    static func stripToken(_ header: [UInt8]) -> (header: [UInt8], matches: [[UInt8]]) {
        let token = Array(pairedKeyToken.utf8)
        guard header.count >= token.count else { return (header, []) }
        var first: Int?
        var last: Int?
        var index = 0
        while index + token.count <= header.count {
            if header[index] == token[0], Array(header[index..<(index + token.count)]) == token {
                first = first ?? index
                last = index
                index += token.count
            } else {
                index += 1
            }
        }
        guard let first, let last else { return (header, []) }
        let fields = header[(last + token.count)...].split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false)
        return (Array(header[..<first]), fields.map(Array.init))
    }
}

extension DemultiplexingPipeline {
    /// A sample sheet of dual rows on reads in pairs (DETECT-INLINE-DUAL, C-DUAL-RUN F1, BIO review B1). The exact matcher
    /// reads each record on its own and needs both barcodes of a row in one read, so on a library whose second barcode sits
    /// at the start of read 2 it places nothing. It stops with the words of pairs searched one read at a time and writes no
    /// file.
    func requireSheetPlacesPairs(_ config: DemultiplexConfig, _ inputFASTQ: URL, placed: Int) throws {
        guard placed == 0, try demultiplexReadLayout(config: config, inputFASTQ: inputFASTQ).isPaired else { return }
        throw DemultiplexError.noBarcodeAboveChance(
            kitName: config.barcodeKit.displayName, engine: config.engine ?? .cutadapt, location: config.barcodeLocation,
            pairedReadsSearchedApart: true
        )
    }
}

/// A plain file written through a buffer.
struct PairedKeyWriter {
    private let handle: FileHandle
    private var buffer: [UInt8] = []

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    mutating func append(_ bytes: [UInt8]) throws {
        buffer += bytes
        if buffer.count >= 1 << 22 { try flush() }
    }

    mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        try handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    mutating func close() throws {
        try flush()
        try handle.close()
    }
}
