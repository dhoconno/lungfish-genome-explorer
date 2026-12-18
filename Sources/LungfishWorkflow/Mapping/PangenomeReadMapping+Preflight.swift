// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO

extension PangenomeReadMapping {
    struct Capacity: Sendable {
        var memory = ProcessInfo.processInfo.physicalMemory
        var freeSpace: RunFitPreflight.FreeSpaceReader = RunFitPreflight.volumeFreeSpace
    }

    /// Use metadata only. In particular, never size a virtual sample by its preview file.
    private func estimatedInput(_ url: URL) throws -> (bytes: Int64, ends: Int64, scratch: Int64) {
        if let bundle = SequenceInputResolver.enclosingFASTQBundleURL(for: url),
           let manifest = FASTQBundle.loadDerivedManifest(in: bundle) {
            let stats = manifest.cachedStatistics
            let ends = max(0, Int64(stats.readCount))
            let bytes = RunFitNeed.bytes(stats.baseCount, times: 2, plus: RunFitNeed.bytes(ends, times: 32))
            if CLISequenceInputMaterialization.requiresMaterialization(url) {
                return (bytes, ends, bytes)
            }
            if bytes > 0 { return (bytes, ends, 0) }
        }
        guard let file = FASTQBundle.resolvePrimaryFASTQURL(for: url), inside(file) else {
            throw PanError("Choose FASTQ files stored inside the project.")
        }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize else {
            throw PanError("Expected a regular FASTQ file.")
        }
        let bytes = RunFitNeed.bytes(Int64(size), times: file.pathExtension.lowercased() == "gz" ? 4 : 1)
        // Approximate 150-base short reads or 1,000-base long reads, plus qualities.
        return (bytes, max(1, bytes / (preset == "short" ? 300 : 2_000)), 0)
    }

    func checkCapacity(gbz: PanGBZ, cached: Bool, destination: URL, capacity: Capacity) throws {
        let graph = gbz.graph
        if preset == "short" && !cached {
            try PanGiraffeIndex.checkShortReadBuild(bases: graph.forwardBaseCount, memory: capacity.memory)
        }
        // Each matched copy can contribute its sample and phase to every evidence
        // row. Count a copy once even when its path is split across many contigs.
        var copies = [String: Set<Int>]()
        var labels: Int64 = 0
        for (i, path) in graph.paths.enumerated() {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            if copies[path.sample, default: []].insert(path.phase).inserted {
                labels = RunFitNeed.bytes(1, times: labels, plus: Int64(path.sample.utf8.count + 12))
            }
        }
        let bases = Int64(graph.forwardBaseCount)
        var disk = cached ? 0 : RunFitNeed.bytes(bases, times: 8)
        for url in reads {
            let input = try estimatedInput(url)
            disk = RunFitNeed.bytes(input.bytes, times: 2, plus: disk)
            disk = RunFitNeed.bytes(input.ends, times: labels, plus: disk)
            disk = RunFitNeed.bytes(input.scratch, times: 1, plus: disk)
        }
        let need = RunFitNeed(
            peakMemoryBytes: RunFitNeed.bytes(bases, times: 2),
            memoryBasis: "rough allowance for both graph orientations, excluding mapper working memory",
            freeDiskBytes: disk,
            diskBasis: "twice the estimated FASTQ size, plus labels for all copies, temporary reads and any new graph index",
            diskFolder: destination)
        try RunFitPreflight.require(
            need: need, host: .init(physicalMemoryBytes: Int64(clamping: capacity.memory)),
            linuxRoute: "On Linux, use vg giraffe directly with the original GBZ and FASTQ files.",
            freeSpace: capacity.freeSpace)
    }
}
