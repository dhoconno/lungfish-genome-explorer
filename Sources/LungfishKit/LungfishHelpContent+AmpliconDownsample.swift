// LungfishHelpContent+AmpliconDownsample.swift - Help items of Downsample per Amplicon
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension LungfishHelpContent {
    /// The help tag of Reads per Amplicon, in the tool and the import sheet (plan GUI, R2-UX OB1).
    public static let fastqAmpliconReadsPerAmplicon = HelpItem(
        id: "workflow.fastq.field.ampliconReadsPerAmplicon",
        summary: "Most reads to keep in each amplicon. A read pair counts as one.",
        detail: "Smaller amplicons keep every read. The number is written with command provenance.",
        audience: .benchScientist,
        provenanceRelevant: true
    )

    /// The info button beside Reads per Amplicon, VoiceOver "About per-amplicon downsampling".
    public static let fastqAmpliconDownsampleAbout = HelpItem(
        id: "workflow.fastq.info.ampliconDownsample",
        summary: "Keeps up to a set number of reads in each amplicon and every read of a smaller one.",
        detail: "In an amplicon over the number, reads under the quality floor go first, then a seeded random sample of the rest. Without a primer scheme, an amplicon is a group of similar reads. Every setting goes to provenance.",
        audience: .benchScientist,
        provenanceRelevant: true
    )

    public static let fastqAmpliconClusterIdentity = HelpItem(
        id: "workflow.fastq.field.ampliconClusterIdentity",
        summary: "Lowest identity for two reads to fall in the same amplicon. Leave blank for the platform default.",
        audience: .powerUser,
        provenanceRelevant: true
    )

    public static let fastqAmpliconClusterCoverage = HelpItem(
        id: "workflow.fastq.field.ampliconClusterCoverage",
        summary: "Share of a read that must align for it to join an amplicon.",
        audience: .powerUser,
        provenanceRelevant: true
    )

    public static let fastqAmpliconReadsToCluster = HelpItem(
        id: "workflow.fastq.field.ampliconReadsToCluster",
        summary: "Reads sampled to find amplicon centers before every read is assigned.",
        audience: .powerUser,
        provenanceRelevant: true
    )

    public static let fastqAmpliconRescueRounds = HelpItem(
        id: "workflow.fastq.field.ampliconRescueRounds",
        summary: "Extra passes that give unassigned reads another chance to join an amplicon.",
        audience: .powerUser,
        provenanceRelevant: true
    )

    public static let fastqAmpliconDropLowQuality = HelpItem(
        id: "workflow.fastq.field.ampliconDropLowQuality",
        summary: "In an amplicon over the number, drop reads under the minimum mean quality first.",
        audience: .analyst,
        provenanceRelevant: true
    )

    public static let fastqAmpliconPrimerScheme = HelpItem(
        id: "workflow.fastq.field.ampliconPrimerScheme",
        summary: "Group reads by the amplicons of a primer scheme instead of by similarity.",
        detail: "A primer scheme needs the reference sequence its primers were placed on.",
        audience: .analyst,
        provenanceRelevant: true
    )

    /// The Import FASTQ sheet's "Downsample per amplicon after import" box, on the file and SRA routes (plan GUI, Import).
    public static let fastqImportAmpliconDownsample = HelpItem(
        id: "workflow.fastq.import.ampliconDownsample",
        summary: "After the import, keep up to Reads per Amplicon reads in each amplicon of each new dataset.",
        detail: "The result is added inside each dataset, as Downsample per Amplicon in Search & Subsetting adds it.",
        audience: .benchScientist,
        provenanceRelevant: true
    )

    /// Every item of Downsample per Amplicon, which `catalogFaults(in:)` checks.
    public static let ampliconDownsampleItems: [HelpItem] = [
        fastqAmpliconReadsPerAmplicon, fastqAmpliconDownsampleAbout, fastqAmpliconClusterIdentity,
        fastqAmpliconClusterCoverage, fastqAmpliconReadsToCluster, fastqAmpliconRescueRounds,
        fastqAmpliconDropLowQuality, fastqAmpliconPrimerScheme, fastqImportAmpliconDownsample,
    ]
}
