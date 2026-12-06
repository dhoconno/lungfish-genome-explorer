// DemultiplexingPipeline+ScoutPairedKey.swift - Detect Barcodes on a custom dual key whose second barcode starts read 2
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// DETECT-INLINE-DUAL (S2), ruling R-DUAL DET-1, lane C-DUAL-DETECT. The run searches such a library pair by pair
// (`DemultiplexingPipeline+PairedKey.swift`). A Detect that searched each mate on its own found almost no row where the run
// splits every pair, the S1 class of `BIO-DETECT-BASES-UNDERCOUNT.md:3`. So Detect counts the head of the file with the
// run's own gate, vote, lines, split and searches, and no copy of them.

import Foundation
import LungfishIO

extension DemultiplexingPipeline {
    /// Detect's count of a Custom Definition of dual indexes at Both Ends on reads in pairs, or nil when the run would not
    /// take the paired-key route on the head, so Detect counts as it did. It reads the first `readLimit` records of
    /// `inputFASTQ` in whole pairs and takes the run's gate and vote (``chooseSecondaryForm(of:config:readsInPairs:)``),
    /// its two FASTA files (``writePairedKeyAdapters(_:to:)``), its split of read 1 and read 2 and its two searches
    /// (``runPairedKeyPasses(firstFASTA:secondFASTA:read1:read2:directory:config:)``). Each pair a search placed counts two
    /// reads in its row, and every other record of the head counts in Unassigned, so the counts are reads as the run's
    /// are (R-DUAL item 8). A refusal of the vote is the run's to give, so Detect then counts as it did, as
    /// `scoutSecondaryReadings` does.
    func scoutPairedKey(
        inputURL: URL, inputFASTQ: URL, kit: BarcodeKitDefinition, adapterContext: (any PlatformAdapterContext)?,
        sourcePlatform: LungfishIO.SequencingPlatform?, errorRate: Double?, minimumOverlap: Int?, useNoIndels: Bool,
        readLimit: Int, workDir: URL, acceptThreshold: Int, rejectThreshold: Int, runClock: ProvenanceRunClock,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> BarcodeScoutResult? {
        let directory = workDir.appendingPathComponent("scout-paired-key", isDirectory: true)
        let head = directory.appendingPathComponent("head.fastq")
        // The run's configuration of the same choices at Detect's distances, 0 and 0, with no sample sheet.
        let config = DemultiplexConfig(
            inputURL: head, sourceBundleURL: SequenceInputResolver.enclosingFASTQBundleURL(for: inputURL), barcodeKit: kit,
            outputDirectory: directory, errorRate: errorRate, minimumOverlap: minimumOverlap, threads: 1,
            adapterContext: adapterContext, sourcePlatform: sourcePlatform, useNoIndels: useNoIndels
        )
        guard kit.pairingMode == .fixedDual, usesObservedCustomBarcodePairs(config) else { return nil }
        progress(0.0, "Extracting the first \(readLimit) reads in whole pairs for scouting...")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard (try? await Self.writeHeadInWholePairs(readLimit, of: inputFASTQ, to: head)) != nil,
              (try? demultiplexReadLayout(config: config, inputFASTQ: head))?.isPaired == true else { return nil }
        let entries = kit.barcodes.compactMap { barcode in
            barcode.i5Sequence.map { (name: barcode.id, first: barcode.i7Sequence, second: $0) }
        }
        guard let choice = try? await chooseSecondaryForm(of: entries, config: config, readsInPairs: true),
              let rows = choice.pairedKey?.rows else { return nil }

        progress(0.3, "Searching barcode 1 at the start of one read of each pair and barcode 2 at the start of the other...")
        let adapterFASTA = directory.appendingPathComponent("adapters.fasta")
        _ = try writePairedKeyAdapters(choice, to: adapterFASTA)
        let read1 = directory.appendingPathComponent("head.1.fastq")
        let read2 = directory.appendingPathComponent("head.2.fastq")
        let split = try Self.writing([read1, read2, directory.appendingPathComponent("head.single.fastq")]) { sinks in
            try FASTQPairInterleaver.partitionMixed(interleaved: head, r1: sinks[0], r2: sinks[1], unpaired: sinks[2])
        }
        let passes = try await runPairedKeyPasses(
            firstFASTA: adapterFASTA, secondFASTA: Self.pairedKeySecondFASTA(beside: adapterFASTA),
            read1: read1, read2: read2, directory: directory, config: config
        )

        progress(0.7, "Analyzing scout results...")
        let readsScanned = 2 * split.pairs + split.unpaired
        var detections: [BarcodeDetection] = []
        for row in rows {
            let reads = 2 * (try passes.placedPairs(row.name).reduce(0, +))
            guard reads > 0 else { continue }
            detections.append(BarcodeDetection(
                barcodeID: row.name, kitID: kit.id, hitCount: reads,
                hitPercentage: readsScanned > 0 ? Double(reads) / Double(readsScanned) * 100 : 0,
                disposition: reads >= acceptThreshold ? .accepted : reads <= rejectThreshold ? .rejected : .undecided
            ))
        }
        detections.sort { $0.hitCount > $1.hitCount }
        progress(1.0, "Scout complete: \(detections.count) barcodes detected")
        return BarcodeScoutResult(
            readsScanned: readsScanned, detections: detections,
            unassignedCount: readsScanned - detections.reduce(0) { $0 + $1.hitCount },
            scoutedKitIDs: [kit.id], elapsedSeconds: runClock.elapsed
        )
    }

    /// Writes the first `limit` records of `input` to `url` and leaves out a pair whose second read would pass the limit,
    /// so the head holds whole pairs. Mates are told by name, as the run's vote tells them
    /// (``choosePairedKeyForm(of:config:)``).
    static func writeHeadInWholePairs(_ limit: Int, of input: URL, to url: URL) async throws {
        func header(_ record: FASTQRecord) -> String {
            record.description.map { "\(record.identifier) \($0)" } ?? record.identifier
        }
        let writer = FASTQWriter(url: url)
        try writer.open()
        var written = 0
        var pending: FASTQRecord?
        for try await record in FASTQReader(validateSequence: false).records(from: input) {
            if let first = pending {
                pending = nil
                if FASTQReadLayoutClassifier.areMates(header(first), header(record)) {
                    guard written + 2 <= limit else { break }
                    try writer.write(first)
                    try writer.write(record)
                    written += 2
                    continue
                }
                try writer.write(first)
                written += 1
            }
            guard written < limit else { break }
            pending = record
        }
        if let first = pending, written < limit { try writer.write(first) }
        try writer.close()
    }
}
