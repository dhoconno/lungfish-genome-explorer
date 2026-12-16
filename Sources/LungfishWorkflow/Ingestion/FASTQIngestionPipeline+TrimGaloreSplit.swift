// FASTQIngestionPipeline+TrimGaloreSplit.swift - Trim Galore stores merged reads and read pairs as clumpify does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension FASTQIngestionPipeline {

    /// Runs Trim Galore's `--clumpify` mode for final-stage FASTQ storage optimization through the portable storage
    /// step (``PortableStorageStep/trimGalore(_:progress:)``), which runs the scan and split of an interleaved file,
    /// the per-half calls of a file that mixes pairs with unpaired reads, the `reformat.sh` interleave of Trim
    /// Galore's paired outputs, the join, the compressor and the read accounting from each call's trimming report.
    /// Trim Galore's `--memory` is `heapGB`, which ``storageHeapGB(pinned:environment:)`` sizes as it sizes the
    /// clumpify heap, and the compressor is the one this Mac has installed. A failure says Trim Galore failed
    /// (``trimGaloreIngestionError(_:heapGB:)``).
    func trimGaloreClumpify(
        config: FASTQIngestionConfig,
        heapGB: Int,
        outputFile: URL,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> FASTQProcessingRecord {
        typealias Step = PortableStorageStep<NativeToolStorageLauncher>
        let pairing: Step.TrimGalorePairing
        switch config.pairingMode {
        case .pairedEnd: pairing = .pairs
        case .interleaved where config.inputFiles.count == 1: pairing = .interleavedFile
        default: pairing = .single
        }
        let run = Step.TrimGaloreRun(
            inputs: config.inputFiles,
            pairing: pairing,
            output: outputFile,
            workingDirectory: config.outputDirectory,
            stem: Self.deriveBaseName(from: config.inputFiles[0]),
            threads: config.threads,
            compressionLevel: config.compressionLevel.zlValue,
            memoryBytes: Int64(heapGB) * 1_073_741_824,
            compressor: await resolveCompressor()
        )
        let step = storageStep
        let outcome: Step.TrimGaloreOutcome
        do {
            outcome = try await step.trimGalore(run, progress: progress)
        } catch let error as PortableStorageError {
            throw Self.trimGaloreIngestionError(error, heapGB: heapGB)
        }
        return FASTQProcessingRecord(
            url: outputFile,
            tool: "trim_galore",
            toolVersion: outcome.records[0].evidence.version,
            commandLine: outcome.records.map(Self.storageCommandLine).joined(separator: " && "),
            steps: outcome.records.map(\.step),
            readsRemovedByStorage: Self.storageReadRemoval(pairs: outcome.pairsReport, unpaired: outcome.unpairedReport)
        )
    }

    /// The heap of a storage tool in GB, BBTools clumpify's `-Xmx` and Trim Galore's `--memory` alike: the heap
    /// `--clumpify-heap-gb` pins, otherwise ``ManagedJavaHeapPolicy`` of this Mac's free memory, so an import never
    /// plans to use memory a running classifier already holds.
    static func storageHeapGB(
        pinned: Int?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Int {
        pinned ?? ManagedJavaHeapPolicy.heapGB(minimumGB: 4, environment: environment)
    }

    /// The import's error for a failure of the Trim Galore storage route. A failure says Trim Galore failed, never
    /// Clumpify, and a Trim Galore that ran out of memory names the `--memory` it ran with and the option that sets
    /// it. Every other storage failure keeps the import's words.
    static func trimGaloreIngestionError(_ error: PortableStorageError, heapGB: Int) -> FASTQIngestionError {
        guard case .storageFailed(let text) = error else { return error.ingestionError }
        guard trimGaloreRanOutOfMemory(text) else { return .trimGaloreFailed(text) }
        // The words fit every route: a run folder rolls back every barcode, and only a FASTQ file import has the heap
        // option, so the option is named with its route. At 1 GB no smaller value exists (fix round 1, SWIFT and Codex).
        let advice = heapGB > 1
            ? " For a FASTQ file import on the command line, import fastq --clumpify-heap-gb \(heapGB / 2) gives Trim Galore less memory."
            : ""
        return .outOfMemory(
            "Trim Galore ran out of memory with --memory \(heapGB)G, so these reads were not imported and the original "
                + "files were kept. Close other apps or import fewer samples at a time, then import again." + advice
        )
    }

    /// The error a Trim Galore storage run ends with. A cancel stays a cancel and the import's own errors keep their
    /// words, and any other error says Trim Galore failed (fix round 1, Codex S3).
    static func trimGaloreRunError(_ error: Error) -> Error {
        if error is CancellationError || error is FASTQIngestionError { return error }
        return FASTQIngestionError.trimGaloreFailed(error.localizedDescription)
    }

    /// Whether Trim Galore's last words say it could not get memory: Rust's allocation failure, or the system's.
    static func trimGaloreRanOutOfMemory(_ text: String) -> Bool {
        let words = text.lowercased()
        return ["memory allocation of", "out of memory", "cannot allocate memory", "failed to allocate"]
            .contains { words.contains($0) }
    }

    /// ``PortableStoragePlan/trimGaloreClumpifyArguments(inputFiles:outputDirectory:paired:threads:compressionLevel:memoryBytes:)``
    /// with `--paired` for a paired-end import.
    public static func trimGaloreClumpifyArguments(
        inputFiles: [URL],
        outputDirectory: URL,
        pairingMode: FASTQIngestionConfig.PairingMode,
        threads: Int,
        compressionLevel: CompressionLevel,
        memoryBytes: Int64
    ) -> [String] {
        PortableStoragePlan.trimGaloreClumpifyArguments(
            inputFiles: inputFiles,
            outputDirectory: outputDirectory,
            paired: pairingMode == .pairedEnd,
            threads: threads,
            compressionLevel: compressionLevel.zlValue,
            memoryBytes: memoryBytes
        )
    }
}
