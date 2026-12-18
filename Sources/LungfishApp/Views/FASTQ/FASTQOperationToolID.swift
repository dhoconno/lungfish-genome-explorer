// FASTQOperationToolID.swift - The tools of the FASTQ operations dialog
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishWorkflow

enum FASTQOperationToolID: String, CaseIterable, Sendable {
    case refreshQCSummary
    case demultiplexBarcodes
    case ontFluidigmSampleSplit
    case fastpTrim
    case qualityTrim
    case adapterRemoval
    case primerTrimming
    case trimFixedBases
    case filterByReadLength
    case removeHumanReads
    case removeRibosomalRNA
    case removeContaminants
    case removeLowComplexityReads
    case removeDuplicates
    case mergeOverlappingPairs
    case repairPairedEndFiles
    case reverseComplement
    case translate
    case orientReads
    case correctSequencingErrors
    case subsampleByProportion
    case subsampleByCount
    case ampliconDownsample
    case extractReadsByID
    case extractReadsByMotif
    case selectReadsBySequence
    case savont
    case pbaa
    case ontGenotyping
    case mafft
    case minimap2
    case bwaMem2 = "bwa-mem2"
    case bowtie2
    case bbmap
    case giraffe
    case viralRecon
    case spades
    case megahit
    case skesa
    case flye
    case hifiasm
    case kraken2
    case esViritu
    case taxTriage
    case rnaSeqQuant

    var title: String {
        switch self {
        case .refreshQCSummary: return "Refresh QC Summary"
        case .demultiplexBarcodes: return "Demultiplex Barcodes"
        case .ontFluidigmSampleSplit: return "ONT Fluidigm Sample Split"
        case .fastpTrim: return "fastp Adapter & Quality Trim"
        case .qualityTrim: return "Quality Trim"
        case .adapterRemoval: return "Adapter Removal"
        case .primerTrimming: return "Primer Trimming"
        case .trimFixedBases: return "Trim Fixed Bases"
        case .filterByReadLength: return "Filter by Read Length"
        case .removeHumanReads: return "Remove Human Reads"
        case .removeRibosomalRNA: return "Remove Ribosomal RNA Reads"
        case .removeContaminants: return "Remove Contaminants"
        case .removeLowComplexityReads: return "Remove Low-Complexity Reads"
        case .removeDuplicates: return "Remove Duplicate Reads"
        case .mergeOverlappingPairs: return "Merge Overlapping Pairs"
        case .repairPairedEndFiles: return "Repair Paired-End Files"
        case .reverseComplement: return "Reverse Complement All Sequences"
        case .translate: return "Translate All Sequences"
        case .orientReads: return "Orient Reads"
        case .correctSequencingErrors: return "Correct Sequencing Errors"
        case .subsampleByProportion: return "Subsample by Proportion"
        case .subsampleByCount: return "Subsample by Count"
        case .ampliconDownsample: return "Downsample per Amplicon"
        case .extractReadsByID: return "Extract Reads by ID"
        case .extractReadsByMotif: return "Extract Reads by Motif"
        case .selectReadsBySequence: return "Select Reads by Sequence"
        case .savont: return "Savont Clustering"
        case .pbaa: return "pbAA Amplicon Clustering"
        case .ontGenotyping: return "MiSeq Amplicon MHC Genotyping"
        case .mafft: return "MAFFT"
        case .minimap2: return "minimap2"
        case .bwaMem2: return "BWA-MEM2"
        case .bowtie2: return "Bowtie2"
        case .bbmap: return "BBMap"
        case .giraffe: return "Map Reads to Pangenome"
        case .viralRecon: return "Viral Recon (SARS-CoV-2)"
        case .spades: return "SPAdes"
        case .megahit: return "MEGAHIT"
        case .skesa: return "SKESA"
        case .flye: return "Flye"
        case .hifiasm: return "Hifiasm"
        case .kraken2: return "Kraken2"
        case .esViritu: return "EsViritu"
        case .taxTriage: return "TaxTriage"
        case .rnaSeqQuant: return "Count Reads per Gene"
        }
    }

    var subtitle: String {
        switch self {
        case .refreshQCSummary: return "Rebuild the QC summary for the current FASTQ data."
        case .demultiplexBarcodes: return "Split pooled reads into barcode-defined samples."
        case .ontFluidigmSampleSplit: return "Split a bulk ONT Fluidigm amplicon bundle into one counted CS1-CS2 insert FASTQ bundle per sample."
        case .fastpTrim: return "Run fastp adapter detection/removal and quality trimming in one pass."
        case .qualityTrim: return "Trim low-quality bases from read ends."
        case .adapterRemoval: return "Remove adapter sequence from reads."
        case .primerTrimming: return "Trim PCR primer sequence from reads."
        case .trimFixedBases: return "Remove a fixed number of bases from either end."
        case .filterByReadLength: return "Keep reads in a requested length range."
        case .removeHumanReads: return "Remove reads against a human database."
        case .removeRibosomalRNA: return "Run Deacon against the managed ribokmers database and retain non-rRNA, rRNA, or both read classes."
        case .removeContaminants: return "Remove spike-ins or other contaminant sequences."
        case .removeLowComplexityReads: return "Remove homopolymer and tandem-repeat reads by sequence entropy."
        case .removeDuplicates: return "Collapse PCR and optical duplicate reads in shotgun libraries. Amplicon reads are identical by design, so keep them."
        case .mergeOverlappingPairs: return "Merge overlapping paired-end reads."
        case .repairPairedEndFiles: return "Restore proper pairing for FASTQ mates."
        case .reverseComplement: return "Reverse-complement nucleotide sequences."
        case .translate: return "Translate nucleotide sequences to amino-acid FASTA."
        case .orientReads: return "Orient reads to a reference strand."
        case .correctSequencingErrors: return "Correct random sequencing errors."
        case .subsampleByProportion: return "Keep a fraction of the input reads."
        case .subsampleByCount: return "Keep a fixed number of reads."
        case .ampliconDownsample: return "Keep up to a set number of reads in each amplicon."
        case .extractReadsByID: return "Select reads matching identifiers."
        case .extractReadsByMotif: return "Select reads containing a motif."
        case .selectReadsBySequence: return "Select reads matching a sequence."
        case .savont: return "Cluster FASTQ reads into counted consensus sequences with Savont."
        case .pbaa: return "Save consensus sequences that pass PacBio HiFi amplicon clustering as a reference bundle."
        case .ontGenotyping: return "Run exact+indel MiSeq amplicon MHC genotyping for ONT barcode-demux or prepared Illumina sample bundles and write one Excel genotype report."
        case .mafft: return "Align nucleotide or protein FASTA records into a native MSA bundle."
        case .minimap2: return "Map reads to a reference sequence with minimap2."
        case .bwaMem2: return "Map Illumina short reads with BWA-MEM2."
        case .bowtie2: return "Map Illumina short reads with Bowtie2."
        case .bbmap: return "Map reads to a reference sequence with BBMap."
        case .giraffe: return "Map FASTQ reads to a GBZ graph with vg Giraffe."
        case .viralRecon: return "Run SARS-CoV-2 viral consensus and variant analysis."
        case .spades: return "Assemble reads into contigs."
        case .megahit: return "Assemble short reads with a compact de Bruijn graph."
        case .skesa: return "Assemble isolate-focused short reads conservatively."
        case .flye: return "Assemble ONT long reads into contigs."
        case .hifiasm: return "Assemble ONT or PacBio HiFi/CCS long reads into phased contigs."
        case .kraken2: return "Classify reads taxonomically."
        case .esViritu: return "Detect viruses and report coverage."
        case .taxTriage: return "Run the TaxTriage pathogen workflow."
        case .rnaSeqQuant: return "Count bulk RNA-seq reads with salmon on the index of a reference set."
        }
    }

    var categoryID: FASTQOperationCategoryID {
        switch self {
        case .refreshQCSummary:
            return .qcReporting
        case .demultiplexBarcodes, .ontFluidigmSampleSplit:
            return .demultiplexing
        case .fastpTrim, .qualityTrim, .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength,
             .removeLowComplexityReads, .removeDuplicates:
            return .trimmingFiltering
        case .removeHumanReads, .removeRibosomalRNA, .removeContaminants:
            return .decontamination
        case .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads, .correctSequencingErrors:
            return .readProcessing
        case .subsampleByProportion, .subsampleByCount, .ampliconDownsample, .extractReadsByID, .extractReadsByMotif, .selectReadsBySequence:
            return .searchSubsetting
        case .mafft:
            return .alignment
        case .savont, .pbaa:
            return .clustering
        case .minimap2, .bwaMem2, .bowtie2, .bbmap, .giraffe:
            return .mapping
        case .viralRecon:
            return .variantCalling
        case .spades, .megahit, .skesa, .flye, .hifiasm:
            return .assembly
        case .kraken2, .esViritu, .taxTriage:
            return .classification
        case .ontGenotyping:
            return .genotyping
        case .rnaSeqQuant:
            return .rnaSeq
        }
    }

    var requiredInputKinds: [FASTQOperationInputKind] {
        switch self {
        case .refreshQCSummary:
            return [.fastqDataset]
        case .demultiplexBarcodes, .ontFluidigmSampleSplit:
            return [.fastqDataset, .barcodeDefinition]
        case .fastpTrim, .qualityTrim, .adapterRemoval, .trimFixedBases, .filterByReadLength,
             .removeRibosomalRNA, .removeLowComplexityReads,
             .removeDuplicates, .mergeOverlappingPairs, .repairPairedEndFiles,
             .reverseComplement, .translate, .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .ampliconDownsample,
             .extractReadsByID, .extractReadsByMotif, .selectReadsBySequence, .mafft, .giraffe, .viralRecon,
             .spades, .megahit, .skesa, .flye, .hifiasm, .rnaSeqQuant:
            return [.fastqDataset]
        case .primerTrimming:
            return [.fastqDataset, .primerSource]
        case .removeHumanReads:
            // `.database` is a generic file chooser that only
            // accepts directories/extensionless files/db/k2d/sqlite/json,
            // so the managed Deacon `.idx` index could never be selected
            // through it, and whatever was picked was discarded anyway
            // (the request only reads the file's stem as a registry id).
            // Human-read scrubbing always targets a managed database
            // resolved by id (see `removeHumanReadsDatabaseID`), so it is
            // not a required auxiliary input.
            return [.fastqDataset]
        case .kraken2, .esViritu, .taxTriage:
            return [.fastqDataset, .database]
        case .removeContaminants:
            return [.fastqDataset, .contaminantReference]
        case .orientReads, .minimap2, .bwaMem2, .bowtie2, .bbmap:
            return [.fastqDataset, .referenceSequence]
        case .ontGenotyping:
            return [.fastqDataset, .referenceSequence, .barcodeDefinition]
        case .savont:
            return [.fastqDataset]
        case .pbaa:
            return [.fastqDataset, .referenceSequence]
        }
    }

    var defaultOutputMode: FASTQOperationOutputMode {
        if self == .mafft { return .fixedBatch }
        if self == .savont || self == .pbaa { return .perInput }
        if self == .ontFluidigmSampleSplit { return .fixedBatch }
        if self == .ontGenotyping { return .fixedBatch }
        if self == .rnaSeqQuant || self == .giraffe { return .fixedBatch }
        return categoryID == .classification ? .fixedBatch : .perInput
    }

    func sidebarItem(
        availability: DatasetOperationAvailability = .available,
        help: String? = nil
    ) -> DatasetOperationToolSidebarItem {
        DatasetOperationToolSidebarItem(
            id: rawValue,
            title: title,
            subtitle: subtitle,
            availability: availability,
            help: help
        )
    }

    var usesEmbeddedConfiguration: Bool {
        switch self {
        case .minimap2, .bwaMem2, .bowtie2, .bbmap, .giraffe, .viralRecon, .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage:
            return true
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .ampliconDownsample, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .rnaSeqQuant:
            return false
        }
    }

    var supportsConfigurableOutput: Bool {
        if self == .mafft { return false }
        if self == .savont || self == .pbaa || self == .ampliconDownsample { return false }
        if self == .ontFluidigmSampleSplit { return false }
        if self == .ontGenotyping { return false }
        if self == .rnaSeqQuant || self == .giraffe { return false }
        return categoryID != .classification && self != .removeRibosomalRNA
    }

    var createsOrModifiesScientificData: Bool {
        true
    }

    var requiresProvenance: Bool {
        createsOrModifiesScientificData
    }

    var defaultEmbeddedReadiness: Bool {
        switch self {
        case .minimap2, .bwaMem2, .bowtie2, .bbmap, .giraffe, .viralRecon, .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage:
            return false
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .ampliconDownsample, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .rnaSeqQuant:
            return true
        }
    }

    var embeddedReadinessText: String {
        switch self {
        case .minimap2, .bwaMem2, .bowtie2, .bbmap, .giraffe:
            return "Complete the mapping settings to continue."
        case .viralRecon:
            return "Complete the viral recon settings to continue."
        case .kraken2, .esViritu, .taxTriage:
            return "Complete the classifier settings to continue."
        case .spades, .megahit, .skesa, .flye, .hifiasm:
            return "Complete the assembly settings to continue."
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .ampliconDownsample, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .rnaSeqQuant:
            return "Complete the required tool settings to continue."
        }
    }

    var assemblyTool: AssemblyTool? {
        switch self {
        case .spades: return .spades
        case .megahit: return .megahit
        case .skesa: return .skesa
        case .flye: return .flye
        case .hifiasm: return .hifiasm
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .ampliconDownsample, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .minimap2,
             .bwaMem2, .bowtie2, .bbmap, .giraffe, .viralRecon, .kraken2, .esViritu, .taxTriage, .rnaSeqQuant: return nil
        }
    }

    var mappingTool: MappingTool? {
        switch self {
        case .minimap2: return .minimap2
        case .bwaMem2: return .bwaMem2
        case .bowtie2: return .bowtie2
        case .bbmap: return .bbmap
        case .refreshQCSummary, .demultiplexBarcodes, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim,
             .adapterRemoval, .primerTrimming, .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads, .removeDuplicates,
             .mergeOverlappingPairs, .repairPairedEndFiles, .reverseComplement, .translate, .orientReads,
             .correctSequencingErrors, .subsampleByProportion, .subsampleByCount, .ampliconDownsample, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .savont, .pbaa, .ontGenotyping, .mafft, .giraffe, .viralRecon,
             .spades, .megahit, .skesa, .flye, .hifiasm, .kraken2, .esViritu, .taxTriage, .rnaSeqQuant: return nil
        }
    }

    var supportsFASTA: Bool {
        switch self {
        case .demultiplexBarcodes, .adapterRemoval, .primerTrimming,
             .trimFixedBases, .filterByReadLength, .removeHumanReads,
             .removeRibosomalRNA, .removeContaminants, .removeLowComplexityReads,
             .removeDuplicates, .reverseComplement, .translate, .orientReads,
             .subsampleByProportion, .subsampleByCount, .extractReadsByID,
             .extractReadsByMotif, .selectReadsBySequence, .mafft, .minimap2,
             .bwaMem2, .bowtie2, .bbmap, .spades, .megahit, .skesa,
             .flye, .hifiasm, .kraken2, .esViritu, .taxTriage:
            return true
        case .refreshQCSummary, .ontFluidigmSampleSplit, .fastpTrim, .qualityTrim, .savont, .pbaa, .ontGenotyping, .mergeOverlappingPairs,
             .repairPairedEndFiles, .correctSequencingErrors, .giraffe, .viralRecon, .rnaSeqQuant, .ampliconDownsample:
            return false
        }
    }
}

extension FASTQOperationToolID {
    /// Whether the tool has a control under Primary settings. A tool without one shows no such section.
    var hasPrimarySettingsControls: Bool {
        switch self {
        case .refreshQCSummary, .repairPairedEndFiles, .reverseComplement, .translate, .ontFluidigmSampleSplit, .removeHumanReads:
            return false
        default:
            return true
        }
    }

    /// Whether the tool has a control under Advanced settings. A tool without one shows no such section.
    var hasAdvancedSettingsControls: Bool {
        switch self {
        case .pbaa, .savont, .ontGenotyping, .mafft, .ampliconDownsample:
            return true
        default:
            return false
        }
    }
}
