// FASTQOperationDialogState+ToolSummary.swift - Summary words of each tool in the FASTQ and FASTA Operations dialog
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved out of FASTQOperationDialogState.swift with no change to a line (lane FILESPLIT), so that file falls
// back under its row in scripts/ratchets/file-size.baseline.

import Foundation
import Observation
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishWorkflow

extension FASTQOperationDialogState {

    var selectedToolSummary: String { Self.toolSummary(for: selectedToolID) }

    static func toolSummary(for toolID: FASTQOperationToolID) -> String {
        switch toolID {
        case .rnaSeqQuant:
            return "Count bulk RNA-seq reads with salmon using the reference set index and treat each FASTQ bundle as one sample."
        case .refreshQCSummary:
            return "Recompute the QC summary for the selected FASTQ datasets."
        case .demultiplexBarcodes:
            return "Split pooled reads into sample-specific outputs using a barcode definition."
        case .ontFluidigmSampleSplit:
            return "Split one bulk ONT Fluidigm amplicon bundle by selected sample-barcode definition into one counted CS1-CS2 insert FASTQ bundle per sample."
        case .fastpTrim:
            return "Run fastp adapter detection/removal and quality trimming in one pass."
        case .qualityTrim:
            return "Trim low-quality bases from read ends."
        case .adapterRemoval:
            return "Remove adapter sequences from reads, with manual trimming limited to a single literal sequence."
        case .primerTrimming:
            return "Trim PCR primer sequences using a literal or reference-backed source."
        case .trimFixedBases:
            return "Remove a fixed number of bases from either end of each read."
        case .filterByReadLength:
            return "Keep reads in the requested length range."
        case .removeHumanReads:
            return "Filter reads that match the configured human database using the managed Deacon pan-human index."
        case .removeRibosomalRNA:
            return "Use Deacon and the managed ribokmers database to keep the selected read classes."
        case .removeContaminants:
            return "Filter reads that match a contaminant reference, using the reference FASTA in Inputs for custom contaminants."
        case .removeLowComplexityReads:
            return "Discard low-complexity reads below the entropy threshold."
        case .removeDuplicates:
            return "Collapse duplicate reads from the selected datasets."
        case .mergeOverlappingPairs:
            return "Merge overlapping paired-end reads into single reads. Pairs that do not overlap stay as pairs."
        case .repairPairedEndFiles:
            return "Repair synchronization issues between paired-end mates."
        case .reverseComplement:
            return "Reverse-complement nucleotide sequences while preserving FASTQ qualities when present."
        case .translate:
            return "Translate frame 1 to protein FASTA, appending .1 (mate 1) and .2 (mate 2) only to interleaved mates’ shared IDs."
        case .orientReads:
            return "Set read orientation using the selected reference sequence, which is required, without saving a separate unoriented bundle."
        case .correctSequencingErrors:
            return "Correct likely sequencing errors before downstream analysis."
        case .subsampleByProportion:
            return "Keep a user-defined fraction of reads."
        case .subsampleByCount:
            return "Keep a fixed number of reads."
        case .ampliconDownsample:
            return "Keep up to a set number of reads in each amplicon, and every read of a smaller amplicon."
        case .extractReadsByID:
            return "Extract reads whose identifiers match the requested values."
        case .extractReadsByMotif:
            return "Extract reads containing the requested motif."
        case .selectReadsBySequence:
            return "Keep reads matching a target sequence."
        case .pbaa:
            return "Save consensus sequences that pass PacBio HiFi amplicon clustering as a reference bundle."
        case .savont:
            return "Use Savont to cluster each FASTQ dataset separately and save counted consensus sequences as FASTA."
        case .ontGenotyping:
            return "Keep full-amplicon matches allowing only indels, from one barcoded FASTQ or prepared samples, and report genotypes in Excel."
        case .mafft:
            return "Align selected FASTA records with MAFFT into a native MSA bundle."
        case .minimap2:
            return "Configure minimap2 mapping against a reference sequence."
        case .bwaMem2:
            return "Configure BWA-MEM2 short-read mapping against a reference sequence."
        case .bowtie2:
            return "Configure Bowtie2 short-read mapping against a reference sequence."
        case .bbmap:
            return "Configure BBMap reference-guided mapping against a reference sequence."
        case .giraffe:
            return "Map reads to the entire pangenome with vg Giraffe and see which chromosome copies match each alignment."
        case .viralRecon:
            return "Configure SARS-CoV-2 viral consensus and variant analysis."
        case .spades:
            return "Configure a SPAdes assembly run."
        case .megahit:
            return "Configure a MEGAHIT assembly run."
        case .skesa:
            return "Configure a SKESA assembly run."
        case .flye:
            return "Configure a Flye assembly run."
        case .hifiasm:
            return "Configure a Hifiasm assembly run."
        case .kraken2:
            return "Configure Kraken2 classification."
        case .esViritu:
            return "Configure EsViritu viral detection."
        case .taxTriage:
            return "Configure TaxTriage pathogen triage."
        }
    }

}
