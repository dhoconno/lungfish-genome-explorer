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
        detail: "Reads are placed on the amplicons of a primer scheme. In an amplicon over the number, reads under the quality floor go first, then a seeded random sample of the rest. Every setting goes to provenance.",
        audience: .benchScientist,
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
        summary: "Primer scheme whose amplicons the reads go to. Choose BED File for a scheme not listed.",
        detail: "A scheme needs the reference sequence its primers sit on, unless its bundle holds one.",
        audience: .analyst,
        provenanceRelevant: true
    )

    /// The Import FASTQ sheet's "Downsample per amplicon after import" box, which the Tiled (overlapping) amplicons
    /// protocol shows on the file and SRA routes (plan GUI, Import, and lane L4).
    public static let fastqImportAmpliconDownsample = HelpItem(
        id: "workflow.fastq.import.ampliconDownsample",
        summary: "After the import, keep up to Reads per Amplicon reads in each amplicon of each new sample.",
        detail: "The imported sample stays as it is, and the capped reads appear beneath it, as Downsample per Amplicon in Search & Subsetting adds them. The box shows under the Tiled (overlapping) amplicons protocol.",
        audience: .benchScientist,
        provenanceRelevant: true
    )

    /// The Import FASTQ sheet's Import Protocol popup, the first row under its second separator (lane L4).
    public static let fastqImportProtocol = HelpItem(
        id: "workflow.fastq.import.protocol",
        summary: "Standard import offers the processing recipes. Tiled (overlapping) amplicons keeps every read and score and can downsample per amplicon.",
        detail: "Under Tiled (overlapping) amplicons the import runs no recipe, removes no duplicate reads and keeps every quality score, so Quality Binning reads None. Downsample per amplicon after import then runs on each new sample as its own command. Both commands are written with command provenance.",
        audience: .benchScientist,
        provenanceRelevant: true
    )

    /// Every item of Downsample per Amplicon and of the Import Protocol popup, which `catalogFaults(in:)` checks.
    public static let ampliconDownsampleItems: [HelpItem] = [
        fastqAmpliconReadsPerAmplicon, fastqAmpliconDownsampleAbout, fastqAmpliconDropLowQuality,
        fastqAmpliconPrimerScheme, fastqImportAmpliconDownsample, fastqImportProtocol,
    ]
}
