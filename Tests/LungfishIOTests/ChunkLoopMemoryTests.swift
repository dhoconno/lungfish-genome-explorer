// ChunkLoopMemoryTests.swift - The IO loops that read a file in chunks keep no chunk of it (lane POOL-LOOPS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// READID-POOLLESS-CHUNK-LOOPS. A plain file's read(upToCount:) and readData(ofLength:) hand back an autoreleased
// buffer, so a loop that reads a file in chunks in one synchronous stretch, with no pool around each pass, keeps every
// chunk until its job ends and holds the whole file. Each test writes an input of 48 MiB, runs the loop through the
// function its route calls, samples the footprint every 2 ms as TaxonomyExtractionOutputReadMemoryTests does, and holds
// the peak rise to 32 MB. The printed rise is the loop's measured footprint against its input size.

import Darwin
import Foundation
import Synchronization
import XCTest
import LungfishTestSupport
@testable import LungfishIO

final class ChunkLoopMemoryTests: XCTestCase {

    /// The most that the footprint may rise while a loop reads its input: the chunk in hand and the loop's own buffers.
    private static let allowedRise: UInt64 = 32_000_000

    /// The input's size in blocks of a little under 1 MiB of whole lines.
    private static let blocks = 48

    /// A derived bundle's payload checksum hashes the whole FASTQ (demultiplex, orient and the derivative writers).
    func testThePayloadChecksumKeepsNoChunkOfTheFile() throws {
        let root = try makeRoot()
        let file = root.appendingPathComponent("reads.fastq")
        let written = try Self.writeBlocks(
            of: "@A00123:45:H7KLMDSX5:1:1101:10000:0001 1:N:0:ATCACG\n" + String(repeating: "ACGT", count: 37) + "AC\n+\n"
                + String(repeating: "I", count: 150) + "\n",
            to: file
        )

        var digest = ""
        let rise = try peakRise { digest = try PayloadChecksum.sha256Hex(fileAt: file) }

        XCTAssertEqual(digest.count, 64, "the digest is a SHA-256")
        assertKeepsNoChunk("PayloadChecksum.sha256Hex (FASTQDerivedBundleManifest.swift:92)", input: written.bytes, rise: rise)
    }

    /// The Kraken2 result viewer and the extraction read the per-read output, which is as long as the reads.
    func testTheKrakenOutputParserKeepsNoChunkOfTheOutput() throws {
        let root = try makeRoot()
        let file = root.appendingPathComponent("classification.kraken")
        let written = try Self.writeBlocks(of: "C\tA00123:45:H7KLMDSX5:1:1101:10000:0001\t9606\t150\t9606:116\n", to: file)

        var parsed = 0
        let rise = try peakRise { parsed = try Kraken2OutputParser.parseRecords(url: file) { _ in } }

        XCTAssertEqual(parsed, written.lines, "every line is a record")
        assertKeepsNoChunk("Kraken2OutputParser.parseRecords (Kraken2OutputParser.swift:173)", input: written.bytes, rise: rise)
    }

    /// Import of a VCF streams its plain lines into the variant database.
    func testTheVCFLineStreamKeepsNoChunkOfTheFile() throws {
        let root = try makeRoot()
        let file = root.appendingPathComponent("calls.vcf")
        let written = try Self.writeBlocks(of: "chr1\t12345\t.\tA\tG\t50\tPASS\tDP=100;AF=0.5\tGT:DP\t0/1:100\n", to: file)

        var lines = 0
        let rise = try peakRise { _ = try VariantDatabase.streamPlainLines(url: file) { _ in lines += 1 } }

        XCTAssertEqual(lines, written.lines, "every line came through")
        assertKeepsNoChunk("VariantDatabase.streamPlainLines (VariantDatabase+RegionExtraction.swift:638)", input: written.bytes, rise: rise)
    }

    /// The NAO-MGS import names its taxa from the taxonomy's names.dmp, about 250 MB.
    func testTheTaxonomyNameScanKeepsNoChunkOfNamesDmp() throws {
        let root = try makeRoot()
        let written = try Self.writeBlocks(of: "9606\t|\tHomo sapiens\t|\t\t|\tscientific name\t|\n", to: root.appendingPathComponent("names.dmp"), blocks: 2 * Self.blocks)

        var names: [Int: String] = [:]
        // Taxon 1 is not in the file, so the scan reads all of it (TaxonomyNameResolver.swift:123 ends it once every wanted id is found).
        let rise = try peakRise { names = try TaxonomyNameResolver.resolveFromFile(root, taxIds: [9606, 1]) }

        XCTAssertEqual(names[9606], "Homo sapiens", "the scan found the name")
        XCTAssertNil(names[1], "the absent taxon stays absent")
        // One 4 MiB pass holds about 26 MB of text and lines, a bounded working set: 26.4 MB at 48 MiB and 27.7 MB at 96 MiB.
        // A loop that kept its chunks would hold 0.7 to 1.0 times the input, over 70 MB here, so 64 MB still catches it.
        print("ChunkLoopMemoryTests TaxonomyNameResolver.resolveFromFile (TaxonomyNameResolver.swift:93): held \(rise) B over an input of \(written.bytes) B")
        XCTAssertLessThanOrEqual(
            rise, 64_000_000,
            "TaxonomyNameResolver.resolveFromFile held \(rise) B (the larger of the footprint rise and the live malloc bytes) over an input of \(written.bytes) B, over the 64000000 B "
                + "that one pass of the names scan allows, so it kept its chunks"
        )
    }

    // MARK: - The loops POOL-LOOPS left unmeasured (lane POOL-LOOPS-2)

    /// Opening a reference FASTA with no .fai builds the index from the whole file.
    func testTheFASTAIndexBuildKeepsNoChunkOfTheFASTA() throws {
        let root = try makeRoot()
        let fasta = root.appendingPathComponent("genome.fasta")
        let bytes = try Self.writeFASTA(to: fasta)

        let rise = try peakRise { _ = try FASTAIndexBuilder.build(for: fasta) }

        assertKeepsNoChunk("FASTAIndexBuilder.build (FASTAIndex.swift:469)", input: bytes, rise: rise)
    }

    /// The Kraken2 read index records the hash of the per-read output it indexed.
    func testTheKrakenIndexHashKeepsNoChunkOfTheOutput() throws {
        let root = try makeRoot()
        let output = root.appendingPathComponent("classification.kraken")
        let written = try Self.writeBlocks(of: "C\tA00123:45:H7KLMDSX5:1:1101:10000:0001\t9606\t150\t9606:116\n", to: output)

        var digest = ""
        let rise = try peakRise { digest = try KrakenIndexDatabase.sha256(of: output) }

        XCTAssertEqual(digest.count, 64, "the digest is a SHA-256")
        assertKeepsNoChunk("KrakenIndexDatabase.sha256 (KrakenIndexDatabase.swift:792)", input: written.bytes, rise: rise)
    }

    /// Opening a Kraken2 result builds the read index from the per-read output, one row a read. Each line carries
    /// about 1 KB of k-mer hits, as a long read's do, so the rows SQLite holds stay few and the pin weighs the chunks.
    func testTheKrakenIndexBuildKeepsNoChunkOfTheOutput() throws {
        let root = try makeRoot()
        let output = root.appendingPathComponent("classification.kraken")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let writer = try FileHandle(forWritingTo: output)
        let hits = String(repeating: "9606:116 0:34 ", count: 68)
        var bytes = 0
        for block in 0..<Self.blocks {
            var text = ""
            var read = 0
            while text.utf8.count < (1 << 20) - 1_024 {
                text += "C\tread_\(block)_\(read)\t9606\t1500\t\(hits)\n"
                read += 1
            }
            let data = Data(text.utf8)
            try writer.write(contentsOf: data)
            bytes += data.count
        }
        try writer.close()
        let index = root.appendingPathComponent("classification.kraken.sqlite")

        let rise = try peakRise { try KrakenIndexDatabase.build(from: output, to: index) }

        assertKeepsNoChunk("KrakenIndexDatabase.build (KrakenIndexDatabase.swift:396)", input: bytes, rise: rise)
    }

    /// Import of a GTF annotation reads it line by line, about 1.5 GB for a human annotation.
    func testTheGTFLineScanKeepsNoChunkOfTheFile() throws {
        let root = try makeRoot()
        let gtf = root.appendingPathComponent("genes.gtf")
        let written = try Self.writeBlocks(
            of: "chr1\tHAVANA\texon\t11869\t12227\t.\t+\t.\tgene_id \"ENSG00000223972\"; transcript_id \"ENST00000456328\";\n", to: gtf
        )

        var lines = 0
        let rise = try peakRise { try GTFReader(url: gtf).forEachLineSync { _ in lines += 1 } }

        XCTAssertGreaterThanOrEqual(lines, written.lines, "every line came through")
        assertKeepsNoChunk("GTFReader.forEachLineSync (GTFReader.swift:290)", input: written.bytes, rise: rise)
    }

    /// FASTAReader reads a plain FASTA line by line for the import and the sequence routes.
    func testTheFASTALineScanKeepsNoChunkOfTheFile() throws {
        let root = try makeRoot()
        let fasta = root.appendingPathComponent("genome.fasta")
        let bytes = try Self.writeFASTA(to: fasta)

        var lines = 0
        let rise = try peakRise { try FASTAReader(url: fasta).forEachLineSync { _ in lines += 1 } }

        XCTAssertGreaterThan(lines, 1, "the lines came through")
        assertKeepsNoChunk("FASTAReader.forEachLineSync (FASTAReader.swift:174)", input: bytes, rise: rise)
    }

    /// An oriented derived bundle reads its per-read orientation map line by line.
    func testTheOrientMapScanKeepsNoChunkOfTheMap() throws {
        let root = try makeRoot()
        let map = root.appendingPathComponent("orient-map.tsv")
        let written = try Self.writeBlocks(of: "A00123:45:H7KLMDSX5:1:1101:10000:0001\t-\n", to: map)

        var lines = 0
        let rise = try peakRise { try FASTQOrientMapFile.forEachLine(in: map) { _ in lines += 1 } }

        XCTAssertEqual(lines, written.lines, "every line came through")
        assertKeepsNoChunk("FASTQOrientMapFile.forEachLine (FASTQDerivativeFileIO.swift:105)", input: written.bytes, rise: rise)
    }

    // MARK: - The pooled loops that had no pin (lane X11-6, POOL-UNPINNED-13)

    /// The NAO-MGS import reads each virus hits file in 4 MiB chunks and turns every line into a row.
    func testTheNaoMgsImportKeepsNoChunkOfTheHitsFile() async throws {
        let root = try makeRoot()
        let hits = root.appendingPathComponent("virus_hits_final.tsv")
        let written = try Self.writeNaoMgsHits(to: hits)
        let database = root.appendingPathComponent("hits.sqlite")

        // The database's own pages lift the footprint by about 65 MB with the pool, so this pin reads only the bytes malloc has live:
        // 20.2 MB with the pool (one 4 MiB pass of text and lines) and 66.3 MB without it, over an input of 50 MB.
        let rise = try await peakRiseAsync(liveOnly: true) { _ = try await NaoMgsDatabase.createStreaming(at: database, from: [hits]) }

        let summary = try NaoMgsDatabase(at: database).fetchTaxonSummaryRows()
        XCTAssertFalse(summary.isEmpty, "the import stored the hits")
        print("ChunkLoopMemoryTests NaoMgsDatabase.createStreaming (NaoMgsDatabase+Create.swift:506): live bytes rise \(rise) B over an input of \(written) B")
        XCTAssertLessThanOrEqual(
            rise, 40_000_000,
            "NaoMgsDatabase.createStreaming kept \(rise) B live over an input of \(written) B, over the 40000000 B that one pass of the "
                + "import allows, so it kept its chunks"
        )
    }

    /// Import of a GenBank file scans it in 64 KB chunks, record by record.
    func testTheGenBankScanKeepsNoChunkOfTheFile() async throws {
        let root = try makeRoot()
        let file = root.appendingPathComponent("records.gb")
        let written = try Self.writeBlocks(of: Self.genBankRecord, to: file)

        var records = 0
        let reader = try GenBankReader(url: file)
        let rise = try await peakRiseAsync {
            for try await _ in reader.records() { records += 1 }
        }

        XCTAssertEqual(records, written.lines, "every record came through")
        assertKeepsNoChunk("GenBankReader.records (GenBankReader.swift:250)", input: written.bytes, rise: rise)
    }

    /// Import ONT folder joins the chunk files of each barcode into the one file its bundle keeps.
    func testTheONTFolderImportKeepsNoChunkOfABarcodesReads() async throws {
        let root = try makeRoot()
        let barcode = root.appendingPathComponent("run/barcode01", isDirectory: true)
        try FileManager.default.createDirectory(at: barcode, withIntermediateDirectories: true)
        let record = "@A00123:45:H7KLMDSX5:1:1101:10000:0001 1:N:0:ATCACG\n" + String(repeating: "ACGT", count: 37) + "AC\n+\n"
            + String(repeating: "I", count: 150) + "\n"
        let written = try Self.writeBlocks(of: record, to: barcode.appendingPathComponent("chunk_0.fastq"))
        let config = ONTImportConfig(
            sourceDirectory: barcode, outputDirectory: root.appendingPathComponent("out", isDirectory: true),
            maxConcurrentBarcodes: 1, storageMode: .flattened
        )

        var bundles = 0
        let rise = try await peakRiseAsync {
            bundles = try await ONTDirectoryImporter().importDirectory(config: config) { _, _ in }.bundleURLs.count
        }

        XCTAssertEqual(bundles, 1, "the barcode became one bundle")
        assertKeepsNoChunk("ONTDirectoryImporter.importBarcode (ONTDirectoryImporter.swift:397)", input: written.bytes, rise: rise)
    }

    // MARK: - Helpers

    /// A GenBank record of 6,000 bases in 100 ORIGIN lines, about 8 KB.
    private static let genBankRecord: String = {
        var text = "LOCUS       SYN00001                6000 bp    DNA     linear   SYN 01-JAN-2020\n"
            + "DEFINITION  A synthetic record for a memory pin.\n"
            + "ACCESSION   SYN00001\n"
            + "VERSION     SYN00001.1\n"
            + "FEATURES             Location/Qualifiers\n"
            + "     source          1..6000\n"
            + "                     /organism=\"synthetic construct\"\n"
            + "ORIGIN\n"
        for line in 0..<100 {
            let start = String(line * 60 + 1)
            text += String(repeating: " ", count: 9 - start.count) + start
            text += " " + Array(repeating: "acgtacgtac", count: 6).joined(separator: " ") + "\n"
        }
        return text + "//\n"
    }()

    /// Writes a NAO-MGS virus hits file of 600-base reads, a distinct read ID a row, in blocks of about 1 MiB, and returns its size.
    private static func writeNaoMgsHits(to url: URL) throws -> Int {
        let header = "sample\tseq_id\taligner_taxid_lca\tquery_seq\tquery_qual\tprim_align_genome_id_all\tprim_align_ref_start"
            + "\tprim_align_edit_distance\tquery_len\tprim_align_query_rc\tprim_align_pair_status\n"
        let sequence = String(repeating: "ACGT", count: 150)
        let quality = String(repeating: "I", count: 600)
        FileManager.default.createFile(atPath: url.path, contents: Data(header.utf8))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var bytes = header.utf8.count
        var row = 0
        for _ in 0..<blocks {
            var text = ""
            while text.utf8.count < (1 << 20) - 1_400 {
                text += "SAMPLE_A\tread\(row)\t111\t\(sequence)\t\(quality)\tACC001\t10\t0\t600\tFalse\tUP\n"
                row += 1
            }
            let data = Data(text.utf8)
            try handle.write(contentsOf: data)
            bytes += data.count
        }
        return bytes
    }

    private func peakRiseAsync(liveOnly: Bool = false, _ pass: () async throws -> Void) async throws -> UInt64 {
        _ = malloc_zone_pressure_relief(nil, 0)
        let baseline = chunkLoopFootprint()
        let live = LiveMemoryPeakSampler()
        let sampler = ChunkLoopFootprintSampler()
        sampler.start()
        do { try await pass() } catch {
            _ = sampler.stop()
            _ = live.stop()
            throw error
        }
        let peak = sampler.stop()
        let liveRise = live.stop()
        let footprintRise = peak > baseline ? peak - baseline : 0
        print("ChunkLoopMemoryTests measure: footprint rise \(footprintRise) B, live malloc bytes rise \(liveRise) B")
        return liveOnly ? liveRise : max(footprintRise, liveRise)
    }

    /// Writes one header and `blocks` blocks of 80-base lines, and returns the file's size.
    private static func writeFASTA(to url: URL) throws -> Int {
        let line = String(repeating: "ACGTTGCA", count: 10) + "\n"
        let block = Data(String(repeating: line, count: (1 << 20) / line.utf8.count).utf8)
        let header = Data(">contig_1 synthetic\n".utf8)
        FileManager.default.createFile(atPath: url.path, contents: header)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        for _ in 0..<blocks { try handle.write(contentsOf: block) }
        return header.count + block.count * blocks
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chunk-loop-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func assertKeepsNoChunk(_ loop: String, input: Int, rise: UInt64, file: StaticString = #filePath, line: UInt = #line) {
        print("ChunkLoopMemoryTests \(loop): held \(rise) B over an input of \(input) B")
        XCTAssertLessThanOrEqual(
            rise, Self.allowedRise,
            "\(loop) held \(rise) B (the larger of the footprint rise and the live malloc bytes) over an input of \(input) B, over the \(Self.allowedRise) B "
                + "that a chunk in hand allows, so it kept its chunks",
            file: file, line: line
        )
    }

    /// Runs `pass` while a thread reads the footprint, and returns how far the largest reading rose above the
    /// footprint before the pass began.
    private func peakRise(_ pass: () throws -> Void) throws -> UInt64 {
        _ = malloc_zone_pressure_relief(nil, 0)
        let baseline = chunkLoopFootprint()
        let live = LiveMemoryPeakSampler()
        let sampler = ChunkLoopFootprintSampler()
        sampler.start()
        do { try pass() } catch {
            _ = sampler.stop()
            _ = live.stop()
            throw error
        }
        let peak = sampler.stop()
        let liveRise = live.stop()
        let footprintRise = peak > baseline ? peak - baseline : 0
        // The footprint misses a chunk kept in pages the allocator already held, so a pin that reads green there can
        // still hide a missing pool. The bytes malloc has live do not, so the larger of the two rises is the one held.
        print("ChunkLoopMemoryTests measure: footprint rise \(footprintRise) B, live malloc bytes rise \(liveRise) B")
        return max(footprintRise, liveRise)
    }

    private static func writeBlocks(of line: String, to url: URL, blocks: Int = blocks) throws -> (bytes: Int, lines: Int) {
        let perBlock = (1 << 20) / line.utf8.count
        let block = Data(String(repeating: line, count: perBlock).utf8)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        for _ in 0..<blocks { try handle.write(contentsOf: block) }
        return (block.count * blocks, perBlock * blocks)
    }
}

/// The process's physical footprint, as Activity Monitor's Memory column reads it.
private func chunkLoopFootprint() -> UInt64 {
    var information = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &information) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? UInt64(information.phys_footprint) : 0
}

/// Reads the process's footprint every 2 ms on a thread of its own and keeps the largest reading.
private final class ChunkLoopFootprintSampler: Sendable {
    private let peakBytes = Mutex<UInt64>(0)
    private let stopped = Mutex<Bool>(false)
    private let finished = DispatchSemaphore(value: 0)
    private let wake = DispatchSemaphore(value: 0)

    func start() {
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            while !stopped.withLock({ $0 }) {
                let now = chunkLoopFootprint()
                peakBytes.withLock { $0 = max($0, now) }
                // The cadence of the readings. stop() signals, so the last reading never waits out a period.
                _ = wake.wait(timeout: .now() + .milliseconds(2))
            }
            finished.signal()
        }
    }

    /// Ends the sampling and returns the largest footprint read.
    func stop() -> UInt64 {
        stopped.withLock { $0 = true }
        wake.signal()
        finished.wait()
        return peakBytes.withLock { $0 }
    }
}
