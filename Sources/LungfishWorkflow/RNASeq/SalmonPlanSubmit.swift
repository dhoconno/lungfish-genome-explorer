// SalmonPlanSubmit.swift - The request rule of the salmon job and its batch (Phase 5.3 lane EX-PLAN-SALMON)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The memory, CPUs and disk a salmon job asks for. They are values of the submit side, set with the plan and never in a
/// plan byte (`docs/formats/executor-plan.md`, Request figures stay on the submit side, ruling ARCH-SCHEMA-SPIKE item 4).
package enum SalmonPlanSubmit {
    package struct Figures: Sendable, Equatable {
        package var memoryMiB: Int64
        package var cpus: Int
        package var diskGiB: Int
        /// Words for a figure the person gave that the measured peak says may not fit. The figure stands, so this is no refusal.
        package var warning: String?

        package init(memoryMiB: Int64, cpus: Int, diskGiB: Int, warning: String? = nil) {
            self.memoryMiB = memoryMiB
            self.cpus = cpus
            self.diskGiB = diskGiB
            self.warning = warning
        }
    }

    private static let gib: Int64 = 1_073_741_824

    /// salmon's peak resident memory at 8 threads by set id and decoys, galah's until a node measures it: 5,960,744,960 bytes
    /// for SRR23580170 (71.9 M pairs) on the Ensembl 107 set of Macaca_fascicularis_6.0 with a genome-decoy index
    /// (`SCR/lanes/SPIKE-SALMON.md:124`). A set's id names its genome, annotation and extras, so another set on the same assembly
    /// holds no peak. The two ids are the same genome and GTF bytes under derive rule 1 (a schema 1 set) and rule 2.
    package static let measuredPeakBytes: [String: [SalmonIndexDecoys: Int64]] = [
        "macaca_fascicularis-Macaca_fascicularis_6.0-ensembl107-lge-a76ad74c82e6": [.genome: 5_960_744_960],
        "macaca_fascicularis-Macaca_fascicularis_6.0-ensembl107-lge-cc438ebc517e": [.genome: 5_960_744_960],
    ]

    /// The k of the index the peak was measured on, since the spike built it with `-k 31`. An index of another k holds other
    /// k-mers, so it takes no peak (SALMON-PLAN-PEAK-KEY-NO-K).
    package static let measuredK = 31

    private static func decoyWords(_ decoys: SalmonIndexDecoys) -> String {
        decoys == .genome ? "genome decoys" : "no decoys"
    }
    /// Added to the peak for the executor and Trim Galore, which runs before salmon on one core in about 5 MB.
    package static let memoryMarginBytes: Int64 = 2 * 1_073_741_824
    /// The temporary files salmon wrote in its folder on the macaque quant, 1.08 GB (`SPIKE-SALMON.md:112,124`).
    package static let salmonTemporaryBytes: Int64 = 1_077_186_560
    /// The trimmed reads take up to twice the reads, since Trim Galore 2.3.0 writes gzip level 1 by default (its `--help`).
    package static let trimmedReadsFactor: Int64 = 2

    /// The person's value for each figure, else the rule's. CPUs are salmon's `-p` in the argv. Memory is the measured
    /// peak plus ``memoryMarginBytes``, rounded up to a whole GiB. Disk is 1.25 times the reads, the trimmed reads, the
    /// index and salmon's temporary files, rounded up to a whole GiB, plus 8 GiB for the plan and the work files, as C4's
    /// rule adds. A set with no measured peak takes all three from the person, or is refused in words. A memory request under
    /// the measured peak is taken and carries ``Figures/warning``.
    package static func figures(
        for manifest: ReferenceSetManifest, made: SalmonPlanOutcome, memoryMiB: Int64? = nil, cpus: Int? = nil, diskGiB: Int? = nil
    ) throws -> Figures {
        guard cpus == nil || cpus == made.threads else {
            throw SalmonPlanError("The job asks for \(cpus ?? 0) CPUs and its plan runs salmon with -p \(made.threads). Write the "
                + "plan with the CPUs the job asks for.")
        }
        // The peak belongs to one set and one kind of index at one k, so another set on the same assembly holds none
        // (SALMON-PLAN-PEAK-KEYED-BY-ASSEMBLY-NAME), nor does an index of another k (SALMON-PLAN-PEAK-KEY-NO-K).
        let peak = made.index.k == measuredK ? measuredPeakBytes[manifest.id]?[made.index.decoys] : nil
        guard peak != nil || (memoryMiB != nil && cpus != nil && diskGiB != nil) else {
            let missing = [("--request-memory-mib", memoryMiB == nil), ("--request-cpus", cpus == nil), ("--request-disk-gib", diskGiB == nil)]
                .filter(\.1).map(\.0)
            let measured = measuredPeakBytes.keys.sorted().flatMap { id in
                measuredPeakBytes[id, default: [:]].keys.sorted { $0.rawValue < $1.rawValue }
                    .map { "\(id) with \(decoyWords($0)) at k \(measuredK)" }
            }
            throw SalmonPlanError("LGE has no measured figures for salmon on the set \(manifest.id) with \(decoyWords(made.index.decoys)) "
                + "at k \(made.index.k). It has them for \(measured.joined(separator: ", ")) only, and another set or an index with "
                + "other decoys or another k needs its own: run one sample on a small job and read salmon's own peak memory and the "
                + "job's disk. "
                + "Give \(missing.joined(separator: ", ")).")
        }
        let plan = made.plan
        let reads = plan.entries.filter { $0.role == .input }.reduce(Int64(0)) { $0 + $1.size }
        let index = plan.entries.filter { $0.role == .reference }.reduce(Int64(0)) { $0 + $1.size }
        let trimmed = plan.steps.contains { $0.tool?.id == "trim_galore" } ? trimmedReadsFactor * reads : 0
        let bytes = Double(reads + trimmed + index + salmonTemporaryBytes) * 1.25
        let disk = Int((bytes / Double(gib)).rounded(.up)) + 8
        let memory = peak.map { (($0 + memoryMarginBytes + gib - 1) / gib) * 1024 }
        // A request under the peak is taken with words, since the figure is the person's (SALMON-PLAN-REQUEST-MEMORY-UNDER-PEAK).
        var warning: String?
        if let peak, let asked = memoryMiB {
            let peakMiB = (peak + 1_048_575) / 1_048_576
            if asked < peakMiB {
                warning = "The job asks for \(asked) MiB of memory, and salmon peaked at "
                    + "\(peakMiB.formatted(.number.locale(Locale(identifier: "en_US")))) MiB on \(manifest.assembly.name), so the "
                    + "job may be held for using more memory than it asked. LGE took your figure."
            }
        }
        return Figures(memoryMiB: memoryMiB ?? memory ?? 0, cpus: made.threads, diskGiB: diskGiB ?? disk, warning: warning)
    }

    /// The job of `made`, any chain's plan of one sample, with `figures`, its sample's staged reads read where they sit.
    package static func job(_ made: some ReadsPlanOutcome, figures: Figures) -> ExecutorPlanBatchJob {
        ExecutorPlanBatchJob(
            emission: ExecutorPlanEmission(plan: made.plan, sources: made.sources),
            submit: ExecutorPlanSubmitValues(
                sampleName: made.sample.name, requestDiskGiB: figures.diskGiB, requestMemoryMiB: figures.memoryMiB,
                requestCpus: figures.cpus),
            stagedPaths: made.sample.stagedPaths)
    }

    /// Writes the batch folder of the samples' plans through ``ExecutorPlanBatchWriter``, which returns each `home` output
    /// into `<batch>/<sample>/result/`.
    @discardableResult
    package static func write<Made: ReadsPlanOutcome>(
        _ jobs: [(made: Made, figures: Figures)], image: ExecutorPlanImageRecord, layout: ExecutorPlanStagingLayout,
        requirements: String? = nil, into folder: URL
    ) throws -> ExecutorPlanBatch {
        try ExecutorPlanBatchWriter.write(
            jobs.map { job($0.made, figures: $0.figures) }, image: image, layout: layout, requirements: requirements, into: folder)
    }
}
