// AffectedResults+FluidigmGenotype.swift - The affected rows of the ONT Fluidigm split and genotype fixes (lane AFF4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults.RecordName {
    /// The root of a genotype result made on the sample-bundle route, by `fastq genotype` or `fastq genotype-cohort` with
    /// `--mode ont-sample-bundles`, by an auto run that took that route, or by the app's two routes, which send the mode
    /// (`ONTBarcodeDemuxGenotypingPipeline.workflowName(for:)`, the same words since b2be7b9dd, build 2428).
    public static let ontSampleBundleGenotyping = "ONT Sample Bundle Amplicon Genotyping"
    /// The root of a genotype result made on the short-read paired route (`workflowName(for:)`).
    public static let illuminaPairedGenotyping = "Illumina Paired Amplicon Genotyping"
}

extension AffectedResults {
    /// Lane AFF4 of session bio-s1-2026-12-11: the rows of lane FLDFIX's landed fixes (reviews FLDFIX Q5 and FLDFIX-3 Q3).
    /// None repairs a saved result on open: the loader keeps every row of a CSV with no `call` column, and the inserts a
    /// split wrote stay in its sample bundles. Each fix commit is the landed hash, and its build is `git rev-list --count`.
    static let fluidigmGenotypeRows: [AffectedResultRow] = [
        // From b7a67e264d (build 15484), the oldest of the four cut commits of 2026-11-29, the split cut a read that joined
        // two amplicons and could write a part into another sample's bundle. The first published build with the cut is
        // 2026.11.24 (17377), so 15484 over-covers only unpublished candidates. 425da7ea8 (lane f17556a37, build 18304)
        // sets such reads aside. FLUIDIGM-CHIMERA-INSERT covers builds up to 15288 and stays.
        AffectedResultRow(
            backlogID: "FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE", kinds: [.ontFluidigmSampleSplit],
            firstBuild: 15484, lastBuild: 18228,
            sentence: "If a read of this run held two amplicons, the version that made it could write another sample's "
                + "amplicon into a sample bundle.",
            whatToDo: "Run ONT Fluidigm Sample Split again with this version, which sets those reads aside and says how many.",
            fixCommit: "425da7ea8"
        ),
        // From b2be7b9dd (build 2428) the sample-bundle route counted a row held by 1 read as a call, and a higher
        // `--min-support` gated only haplotype evidence (FLDFIX2:59). 48d149990 (lane de46cdeb8, build 18309, the last
        // commit of ruling 5b) needs 2 reads for a call and marks the rest not called. The record shows neither a 1-read
        // row nor its cause, so the sentence says "If". The backlog row is the split's, so this row's id names its part.
        AffectedResultRow(
            backlogID: "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL", kinds: [.ontSampleBundleGenotype],
            firstBuild: 2428, lastBuild: 18228,
            sentence: "If a sample in this result is held by a single read, the version that made it counted that read as a "
                + "call, and a read that joined two amplicons can put another sample's allele in a sample.",
            whatToDo: "Run genotyping again with this version from sample bundles made with it, which needs 2 reads for a "
                + "call and keeps single-read rows in the CSV marked not called.",
            fixCommit: "48d149990"
        ),
        // From b2be7b9dd (build 2428) an auto run on two or more inputs returned the paired route before it read anything
        // (`b2be7b9dd:...Pipeline.swift:903-905`). 997e6b9f5 (lane bedda4aa7, build 18315) reads the recorded platform. The
        // record keeps the request's mode and read type, so the row cannot tell such a run from a real short-read one.
        AffectedResultRow(
            backlogID: "FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE", kinds: [.genotypeAutoModeShortReadRoute],
            firstBuild: 2428, lastBuild: 18228,
            sentence: "If the reads were Oxford Nanopore, the version that made this result genotyped them as Illumina reads, "
                + "so it took a single read as a call, mapped the reads as short reads and labeled the run MiSeq.",
            whatToDo: "Run genotyping again with this version, and if the reads are Oxford Nanopore and the new run still says "
                + "Illumina Paired Amplicon Genotyping, choose --mode ont-sample-bundles.",
            fixCommit: "997e6b9f5"
        ),
        // Lane AFF4F (review AFF4E F1). Up to cc18a4e12 (build 14370) the app's sample metadata import wrote its record over
        // a genotype result's (`cc18a4e12^:Sources/LungfishApp/Services/SampleMetadataBundleImportService.swift:161`), so
        // such a result keeps no run name, command or build, and neither row above shows. The record names the import's
        // build, and the run came at or before it, so each row above whose builds such an import could follow has a copy
        // here, from its first build to the import's last (14223, fix cc18a4e12). Both rows above start at 2428.
        // FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE starts at 15484, after every such import, and speaks of sample bundles, so it
        // has no copy. On either route only Oxford Nanopore reads met a fault, so the words start with them.
        AffectedResultRow(
            backlogID: "FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL-RECORD-REPLACED", kinds: [.genotypeRunRecordReplaced],
            firstBuild: 2428, lastBuild: 14223,
            sentence: "If the reads were Oxford Nanopore, the version that made this result counted a sample held by a single "
                + "read as a call, and Lungfish cannot read the run, because a sample metadata import replaced its record.",
            whatToDo: "Run genotyping again with this version from sample bundles made with it, which needs 2 reads for a "
                + "call and keeps single-read rows in the CSV marked not called.",
            fixCommit: "cc18a4e12"
        ),
        AffectedResultRow(
            backlogID: "FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE-RECORD-REPLACED", kinds: [.genotypeRunRecordReplaced],
            firstBuild: 2428, lastBuild: 14223,
            sentence: "If the reads were Oxford Nanopore, the version that made this result may have genotyped them as Illumina "
                + "reads and labeled the run MiSeq, and Lungfish cannot read the run, because a sample metadata import "
                + "replaced its record.",
            whatToDo: "Run genotyping again with this version, and if the reads are Oxford Nanopore and the new run still says "
                + "Illumina Paired Amplicon Genotyping, choose --mode ont-sample-bundles.",
            fixCommit: "cc18a4e12"
        ),
    ]

    /// Whether `envelope`, the record a genotype result folder holds, is a sample metadata import's with no step of a
    /// sample-bundle or short-read run, as an import up to cc18a4e12 wrote it over the run's record. The rows of
    /// ``AffectedResultKind/genotypeRunRecordReplaced`` hold only the builds of such an import. From cc18a4e12 the import
    /// joins the run's record as a later step (`SampleMetadataImportRecordJoin.swift:17-53`), so the record keeps the run.
    public static func isAGenotypeRunRecordAnImportReplaced(_ envelope: ProvenanceEnvelope) -> Bool {
        let runs: Set<String> = [RecordName.ontSampleBundleGenotyping, RecordName.illuminaPairedGenotyping]
        return isTheRecordOfAMetadataImport(envelope)
            && !envelope.steps.contains { runs.contains($0.toolName.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Whether a ``RecordName/illuminaPairedGenotyping`` record is a `fastq genotype` run in auto mode and auto read type,
    /// with no `--barcodes` and two or more inputs, the words of `request.argv` before its first option. A missing
    /// `--mode` or `--read-type` is auto, the CLI default. `genotype-cohort` is recorded on an auto run only with
    /// `--read-type illumina` (review FLDFIX-3 Q3 item 3), and the app's dialogs send an explicit mode.
    static func tookTheShortReadRouteInAutoMode(_ envelope: ProvenanceEnvelope) -> Bool {
        let argv = envelope.argv
        guard let index = argv.indices.first(where: { argv[$0] == "genotype" && $0 > 0 && argv[$0 - 1] == "fastq" }) else {
            return false
        }
        func value(_ flag: String) -> String? {
            argv.firstIndex(of: flag).flatMap { argv.indices.contains($0 + 1) ? argv[$0 + 1].lowercased() : nil }
        }
        let inputs = argv[(index + 1)...].prefix { !$0.hasPrefix("--") }
        return (value("--mode") ?? "auto") == "auto" && (value("--read-type") ?? "auto") == "auto"
            && !argv.contains("--barcodes") && inputs.count >= 2
    }
}
