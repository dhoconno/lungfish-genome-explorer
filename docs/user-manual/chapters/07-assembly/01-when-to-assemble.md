---
title: When to Assemble
chapter_id: 07-assembly/01-when-to-assemble
audience: bench-scientist
prereqs: [01-foundations/02-sequencing-reads, 03-reads/01-importing-fastq]
estimated_reading_min: 14
task: Decide whether a sample needs de novo assembly or reference mapping, and pick which of the five assemblers LGE ships fits your reads.
tags: [assembly, spades, megahit, skesa, flye, hifiasm, de-novo]
tools: []
parameters_refs: []
entry_points:
  - "Tools > Assembly > SPAdes…"
  - "Tools > Assembly > MEGAHIT…"
  - "Tools > Assembly > SKESA…"
  - "Tools > Assembly > Flye…"
  - "Tools > Assembly > Hifiasm…"
shots:
  - id: assembly-submenu
    caption: "The Tools menu open on its Assembly submenu, showing the five assemblers as separate items, SPAdes…, MEGAHIT…, SKESA…, Flye…, and Hifiasm…"
  - id: assembly-sheet-assembler-picker
    caption: "The assembly sheet's Primary settings, with the segmented Assembler picker above the Read Type row, which reads Illumina short reads with the note Locked from FASTQ header detection beneath it."
illustrations:
  - id: assembly-vs-mapping
    brief: "Side-by-side schematic. Left: reads being mapped to a known reference (read-to-genome arrows). Right: reads being assembled into contigs without a reference (overlap-then-extend cartoon producing a few long contigs). Use Lungfish Creamsicle for reads, Deep Ink for the reference and contigs."
  - id: de-bruijn-walk
    brief: "The k = 3 de Bruijn walk for the read ATGGC. Three boxes ATG, TGG, GGC joined left to right by arrows labeled with the shared two bases TG and GG, spelling ATGGC along the path. From ATG a thinner side branch runs to TGC and then GCC, labeled 'seen once (sequencing error ATGCC), pruned'. Main path in Deep Ink, the error spur in Warm Grey with a Creamsicle cut mark."
  - id: n50-stacked-bar
    brief: "The five made-up contigs of the N50 table (40, 30, 15, 10, 5 kb) drawn as one horizontal bar 100 kb long, segments sorted longest first and labeled with their lengths. A vertical Creamsicle line at 50 kb crosses the second segment, labeled 'half the assembly'. Below the bar, 'N50 = 30 kb (the segment the line crosses)' and 'L50 = 2 (segments counted to reach the line)'. Deep Ink segments on Cream."
  - id: circular-genome-three-ways
    brief: "A circular genome drawn as a closed loop with a small cut mark at the top, then three horizontal lines below it showing how an assembler can write it out. First, a line slightly shorter than the circle, labeled 'trimmed join, 16,359 bases (Flye)'. Second, a line with a short matching block drawn at both ends, labeled 'overlap written twice, 16,697 bases (SPAdes)'. Third, a line twice as long made of two identical halves, labeled 'walked twice, 33,140 bases (hifiasm)'. A dashed reference bar of 16,569 bases above the three lines for scale. Deep Ink lines, Creamsicle for the repeated sequence."
glossary_refs: [accession, assembly-bundle, assembly-graph, blast, contig, coverage, de-novo-assembly, fastq, gc-content, l50, mapper, mitochondrial-genome, n50, operations-panel, paired-end, percent-identity, plugin-pack, read, read-length, reference-bundle, shotgun, structural-variation, hg002, required-setup-pack, de-bruijn-graph, k-mer, overlap-layout-consensus, haplotype, metagenomics]
features_refs: []
fixtures_refs: [human-mito]
brand_reviewed: false
lead_approved: false
---

## What it is

This chapter explains what an assembly can tell you and how the five assemblers in Lungfish Genome Explorer (LGE) differ. The next chapters work through short-read and long-read examples.

[De novo assembly](../../GLOSSARY.md#de-novo-assembly) reconstructs sequence from a sample's [reads](../../GLOSSARY.md#read). Each read records a stretch of sequence measured by the instrument. The assembler uses the reads to work out how those stretches fit together without using an existing genome as a reference. That is what *de novo*, or anew, means here.

An [assembly graph](../../GLOSSARY.md#assembly-graph) represents connections between pieces of sequence. A path through the graph represents one possible sequence. A [contig](../../GLOSSARY.md#contig) is a continuous stretch of assembled sequence with no gaps.

[The two senses of assembly](../01-foundations/01-what-is-a-genome.md#the-two-senses-of-assembly) introduced *assembly* as a published genome build such as GRCh38. Here it also means the work of reconstructing a sequence and the set of contigs that work produces. A reference can list these contigs as named sequences. [Extracting Contigs](04-extracting-contigs.md) shows how a contig from an assembly becomes one of those named sequences in a reference bundle.

Mapping places reads along a reference sequence. Assembly uses the reads to infer a sequence that explains them. The two work well together. A common pattern is to assemble to find out what a sample holds, then map against what the assembly turned up.

![Mapping with a reference contrasted against de novo assembly from read overlaps into contigs](../../assets/illustrations-imagegen/07-assembly/01-when-to-assemble/assembly-vs-mapping.png)

An assembly can have several contigs for one chromosome. Repeats are one reason. A repeat is a stretch of sequence that occurs more than once in the genome. If the reads cannot distinguish the copies, the assembly can break into separate contigs at a repeat. A large genome can yield many contigs even in a good assembly. The human [mitochondrial genome](../../GLOSSARY.md#mitochondrial-genome) reference is 16,569 bases long. In the recorded example later in this chapter, a single contig spans it end to end.

## Why you would do this

If a good reference exists for your organism, map instead. Mapping is faster, needs far less memory, gives depth at every position, and feeds variant calling directly. Assemble only when mapping cannot answer your question, which happens in three situations.

The first is a sample with no reference that fits. A novel virus is the clearest case. So is an organism whose closest published relative is distant enough that many of its reads fail to map, or a contaminant you want to identify by assembling it and then searching its contigs against a public database.

The second is a sample where mapping would hide what you care about. Mapping forces every read into the reference's numbered positions. A short insertion, extra sequence the reference does not have, still shows inside the reads that cross it. An insertion longer than a read has no slot there. Reads crossing it are cut short or left unaligned, so mapping cannot show the inserted sequence. In an assembly the insertion appears in the contig at its real length.

The third is [structural variation](../../GLOSSARY.md#structural-variation), a rearrangement that moves, duplicates, inverts, or deletes a whole block of sequence. Against a reference it shows only indirectly, for example as [paired-end](../../GLOSSARY.md#paired-end) reads landing implausibly far apart. A paired-end run reads each fragment from both ends, so the two reads should land a known distance apart. In an assembly the rearranged sequence is simply written out.

## Choosing a tool

First check the facts in [Know your reads before you choose a tool](../01-foundations/02-sequencing-reads.md#know-your-reads-before-you-choose-a-tool). Here the choice rests on whether the reads are short or long and whether the sample holds one organism or many.

### Two ways to put reads together

A [de Bruijn graph](../../GLOSSARY.md#de-bruijn-graph) assembler, such as SPAdes, MEGAHIT, or SKESA, never compares whole reads with each other. It cuts every read into [k-mers](../../GLOSSARY.md#k-mer), overlapping words of exactly k bases, the same words a classifier looks up, as [Three ways to match a read](../06-classification/01-what-is-classification.md#three-ways-to-match-a-read) explains. It then links two words when the last k minus 1 bases of one are the first k minus 1 of the next. Take the read `ATGGC` and k of 3. Its words are `ATG`, `TGG`, and `GGC`. `ATG` ends in `TG` and `TGG` starts with it, so they link, and `TGG` links to `GGC` the same way. Walking the three words spells `ATGGC` again. A read with an error, `ATGCC`, adds the words `TGC` and `GCC`, a side branch off `ATG` seen only once, so the assembler prunes it. This handles the tens of millions of reads an Illumina run gives, but one wrong base spoils every word covering it, and the graph breaks at any repeat longer than a word that no read pair spans.

<!-- ILLUSTRATION: de-bruijn-walk -->

Long-read assemblers compare reads with each other, since there are far fewer of them and each overlap runs for thousands of bases. Hifiasm descends from the [overlap-layout-consensus](../../GLOSSARY.md#overlap-layout-consensus) approach. It finds overlaps, lays the reads out in order, and keeps the two parental copies of each chromosome, the [haplotypes](../../GLOSSARY.md#haplotype), apart where other assemblers merge them.

Flye borrows from both families. It joins rough overlaps into draft pieces, builds a repeat graph in which each repeat collapses into one piece, and uses reads spanning a repeat to find its path.

### Three questions

**Does a reference fit my sample?** Judge this on the reads from your target organism, not the whole run, which may be mostly host. Take the reads Kraken 2 assigns to your target, as [Running Kraken 2](../06-classification/02-running-kraken2.md) shows, and map them in a trial run of [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md), which reports the share that aligned. A [BLAST](../../GLOSSARY.md#blast) search of a few of them reports [percent identity](../../GLOSSARY.md#percent-identity), the share of matching positions, to the nearest genomes. If most target reads align closely, map, and otherwise assemble.

**Are my reads short or long?** This decides which assemblers suit the reads. Illumina reads, tens to a few hundred bases long, go to SPAdes, MEGAHIT, or SKESA. Oxford Nanopore reads, thousands to tens of thousands of bases, go to Flye or hifiasm, and PacBio HiFi reads, long and unusually accurate, go to hifiasm or Flye. LGE does not stop you from choosing another assembler. It shows a warning, and the assembler runs with its own read-type settings. Illumina and HiFi make well under one error per hundred bases. Nanopore reads make a few per hundred on older flow cells, the consumable chip the reads come from, and about one per hundred on current R10.4.1 flow cells. The MinKNOW run report names the flow cell, and recent basecallers write a model name such as `dna_r10.4.1` into each read's header. LGE takes one read type per run, so it offers no hybrid assembly, though outside LGE polishing a nanopore assembly with short reads of the same sample is standard practice.

**Is my sample one organism or many?** An isolate, grown from a single organism, sequences its genome to about even depth. A [metagenome](../../GLOSSARY.md#metagenomics), a sample holding many organisms, sequences some deeply and others barely. An isolate assembler discards thinly covered sequence as error, which throws away rare organisms, so use a community mode for a metagenome. A virus population inside one host counts as one organism, and the assembler writes out its majority sequence.

### The assemblers

**SPAdes** is the usual first choice for Illumina reads from a virus, bacterium, or small eukaryote such as a fungus, not a mammal-sized genome. Its Isolate profile expects one organism at even depth, Meta a community, and Plasmid pulls out plasmids, the small circular DNA molecules many bacteria carry.

**MEGAHIT** stores its graph compactly, so it needs much less memory than SPAdes on large metagenomes. On Apple silicon LGE runs it on one thread, and a crash there remains a [known limit](../appendices/troubleshooting.md#defect-megahit), though a run that finishes is correct.

**SKESA** is NCBI's isolate assembler for the genomes SPAdes suits. It stops a contig whenever the next step is uncertain, which gives more contigs and fewer wrong joins.

**Flye** is built for Nanopore reads, including older noisy ones. It scales to mammal-sized genomes, though its documentation reports hundreds of gigabytes of memory for a human genome. LGE preselects Nano Raw below a mean quality of Q10 and Nano HQ at Q10 or above. Flye also has a mode for PacBio HiFi reads, which LGE uses for HiFi reads, and one for older PacBio CLR reads, the long and noisier reads PacBio made before HiFi. Flye documents Nano HQ for reads under 5 percent error, about Q13, so reads between Q10 and Q13 may do better on Nano Raw. Flye merges the two haplotypes of a diploid genome into one sequence.

**Hifiasm** was built for PacBio HiFi reads, and recent versions, including the 0.25.0 LGE installs, also accept Nanopore reads. That mode was developed on R10.4.1 reads, so older Nanopore data probably suits Flye better. Its Diploid profile keeps the two haplotypes apart and removes duplicate copies of one stretch, and its Haploid/Viral profile expects one copy and skips that duplicate removal.

| Tool | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| SPAdes | Illumina reads, with Meta and Plasmid modes | You have short reads from a virus, bacterium, or mitochondrion | The reads are long, or memory runs out |
| MEGAHIT | Illumina reads from large metagenomes | A community is too big for SPAdes Meta | The sample is one organism, or the run stops with no contigs |
| SKESA | Illumina reads from isolates | You prefer fewer wrong joins to fewer contigs | The sample is a community |
| Flye | Nanopore reads, old or current, and PacBio HiFi reads | You have Nanopore reads from a bacterium, a virus, or a community | You need a diploid's two haplotypes kept apart |
| Hifiasm | HiFi and current Nanopore reads | You have HiFi reads, or both haplotypes matter | The reads are older Nanopore |

### Choices for some common samples

A macaque stool sample sequenced on Illumina for its viruses is a community, and many of its viruses have no close reference. The answer is SPAdes with the Meta profile, or MEGAHIT if it completes on your Mac. LGE ships no macaque host index, and its human index removes only some macaque reads, as [Decontaminating Sequencing Reads](../03-reads/05-decontamination.md) explains.

A virus grown in cell culture from a macaque sample and sequenced on a nanopore instrument is one organism with long reads. If its reads sit close to a published genome, such as the SIVmac239 clone, map instead. Otherwise choose Flye, since a virus has one copy and gains nothing from hifiasm's haplotype separation.

A bacterial isolate sequenced only on nanopore goes to Flye for the same reason.

In a macaque MHC region, the highly variable immune gene cluster, similar genes can collapse into one contig in any assembler. For allele calls, use [Full-Length ONT MHC Genotyping](../09-genotyping/01-what-is-mhc-genotyping.md#choosing-a-tool) rather than assembly.

The human-mito fixture is Illumina reads from one small circular genome, so [Short-Read Assembly (SPAdes, MEGAHIT, SKESA)](02-running-spades.md) uses the Isolate profile. [Long-Read Assembly (Flye, hifiasm)](03-running-flye-or-hifiasm.md) assembles long reads from the same person's mitochondrion, the hg002-long-reads fixture. Citations are in the [Tool Bibliography](../appendices/bibliography.md#tools-installed-by-a-plugin-pack), with the mode papers under [Assembler modes with their own papers](../appendices/bibliography.md#assembler-modes-with-their-own-papers).

## Before you start

The five assemblers arrive in one pack. Install the `assembly` [plugin pack](../../GLOSSARY.md#plugin-pack), a themed group of tools LGE installs on request, as [Plugin Packs](../01-foundations/07-plugin-packs.md#procedure) shows. Look for **Genome Assembly** in the Plugin Manager. If the pack is missing, look beside **Run** at the bottom of the assembly sheet. That line names what is missing.

The versions are pinned, so a run today and a run next year use the same code. This release ships SPAdes 4.3.0, MEGAHIT 1.2.9, SKESA 2.5.1, Flye 2.9.6, and hifiasm 0.25.0. In the menus, hifiasm appears as **Hifiasm**.

The comparison later in this chapter uses the human-mito fixture. Download `HG002.chrM_R1.fastq.gz` and `HG002.chrM_R2.fastq.gz` from [the human-mito fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/human-mito), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains. You only need it if you want to repeat the comparison. The Long Reads and Assembly demo project, which **Help > Demo Projects…** opens as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains, already holds these reads as the `HG002.chrM` bundle.

## Read type and assembler compatibility {#how-the-sheet-decides-what-you-may-run}

Under **Tools > Assembly**, look for **SPAdes…**, **MEGAHIT…**, **SKESA…**, **Flye…**, and **Hifiasm…**. Each item opens the same assembly sheet with that assembler selected. Select the FASTQ bundle in the sidebar first, because the sheet takes whatever is selected and offers no file picker. A paired-end sample is one row, since LGE keeps both mates in one bundle.

<!-- SHOT: assembly-submenu -->

The sheet works out which class of instrument produced the reads and preselects that read type. The table shows which assemblers suit each class. Choosing one that does not suit the reads shows a warning, and Run stays available. How it detects the class, and what to do when it cannot, is covered in [Short-Read Assembly (SPAdes, MEGAHIT, SKESA)](02-running-spades.md#settings).

| Read class | Assemblers that suit it |
|---|---|
| Illumina short reads | SPAdes, MEGAHIT, SKESA |
| Oxford Nanopore reads | Flye, hifiasm |
| PacBio HiFi reads | hifiasm, Flye |

<!-- SHOT: assembly-sheet-assembler-picker -->

The sheet takes one read class per run, since LGE offers no hybrid assembly. A selection that mixes short and long reads shows a warning and asks you to choose the read class that every input is assembled as. [Choosing a tool](#choosing-a-tool) explains how to pick among the assemblers it offers.

## SPAdes and SKESA on HG002 mitochondrial reads {#two-assemblers-on-the-same-human-reads}

The human-mito fixture contains Illumina reads from the mitochondrial chromosome of [HG002](../../GLOSSARY.md#hg002), a benchmark sample characterized by several independent methods. The downsampled fixture contains 9,958 read pairs, with enough sequence for about 300-fold coverage of the mitochondrial reference. The published human mitochondrial reference is NCBI [accession](../../GLOSSARY.md#accession) `NC_012920.1`, a circular sequence of 16,569 bases.

The recorded SPAdes result has one contig of 16,697 bases, so its N50 is 16,697 bases. SKESA also produced one contig, of 16,570 bases, so its N50 is 16,570 bases. Both have an L50 of 1 and 44.4% [GC content](../../GLOSSARY.md#gc-content), the share of bases that are G or C. The recorded comparison shows that each contig spans the mitochondrial genome.

The SKESA contig is one base longer than the published reference. The SPAdes contig is 128 bases longer, about 0.8 percent, and the first and last 127 bases match exactly in the saved sequence. [Circular genomes, trimmed, overlapped, or walked twice](#circular-genomes-trimmed-overlapped-or-walked-twice) describes the effect of repeated ends on the reported length.

## N50 and L50 {#what-the-numbers-mean}

N50 and L50 describe assembly contiguity, the extent to which the assembled sequence is in longer contigs.

[N50](../../GLOSSARY.md#n50) is a length. LGE adds contig lengths from longest to shortest until the running total reaches at least half of all assembled bases. The length of the contig that takes the total to that point is the N50.

[L50](../../GLOSSARY.md#l50) is the number of contigs counted to reach that same point.

In this example, five contigs add up to 100 kilobases (kb, thousands of bases).

| Contig | Length | Running total | At least half of 100 kb? |
|---|---|---|---|
| 1 | 40 kb | 40 kb | no |
| 2 | 30 kb | 70 kb | yes, stop here |
| 3 | 15 kb | 85 kb | |
| 4 | 10 kb | 95 kb | |
| 5 | 5 kb | 100 kb | |

The second contig takes the running total to 70 kb, past the halfway point of 50 kb. That contig is 30 kb long, so the N50 is 30 kb and the L50 is 2.

<!-- ILLUSTRATION: n50-stacked-bar -->

The SPAdes assembly has only one contig. Its N50 is that contig's full 16,697 bases, and its L50 is 1.

A short contig counts as much as a long one in an average contig length. In N50 and L50, what matters is how quickly the longer contigs account for half the assembled bases. Across assemblies, N50 and L50 can change independently because the total length and distribution of contig lengths can both change.

Read N50 and L50 alongside the total assembly length and the expected genome size. An N50 near the expected length of a small circular genome is consistent with one nearly full-length contig. The value alone cannot establish that the contig spans the genome correctly. An N50 of 50 kb has a different meaning for a 5 Mb bacterial chromosome than for a genome expected to be 30 kb. For the smaller genome, the value calls for checking whether the contig includes repeated sequence or comes from a different organism.

## Circular genomes, trimmed, overlapped, or walked twice

Many of the genomes people assemble are circles. The human mitochondrial genome is one, and so are most bacterial chromosomes and the plasmids beside them. [Linear, circular, and segmented genomes](../01-foundations/01-what-is-a-genome.md#linear-circular-and-segmented-genomes) showed that a reference opens a circle at the curators' chosen start and lays it out as a line. An assembler has the same problem with no curator to help. A contig is a line with two ends, and a circle has none, so the assembler must cut the circle somewhere to write it out. The human mitochondrial results below illustrate three ways contig length can differ from the reference.

<!-- ILLUSTRATION: circular-genome-three-ways -->

A contig slightly short of the known size is a trimmed join. The assembler stopped each end just before the point where the circle closes. One recorded Flye run returned a contig of 16,359 bases from the hg002-long-reads Nanopore reads, 210 bases or 1.3 percent under the 16,569-base reference, and marked it circular. The whole genome is there except a short stretch at the join.

SPAdes and MEGAHIT produced contigs of 16,697 and 16,711 bases from the human-mito reads, 128 and 142 bases longer than the reference. The saved SPAdes contig has 127 identical bases at its two ends, consistent with a repeated join. SKESA wrote 16,570 bases, one above the reference length, and used `Circ` in the contig name to mark it as circular.

A contig about twice the known size is the circle walked twice. The assembler found no end in its graph at which to stop, went round a second time, and reported both passes as one contig. Hifiasm wrote one contig of 33,140 bases from the HiFi reads, and 33,140 divided by 16,569 is 2.0001. Flye has done the same on the Nanopore reads, writing 32,690 bases. [Long-Read Assembly (Flye, hifiasm)](03-running-flye-or-hifiasm.md#from-a-doubled-contig-to-a-reference) shows how to cut one copy out.

Nothing in LGE flags any of the three. The N50 and L50 of a doubled contig look perfect. The check is to know roughly how big the genome should be and compare the contig's length with it.

## What good looks like

Four checks tell you an assembly is worth building on, whichever assembler made it. The two chapters that follow keep only what is particular to their assemblers.

1. The run finished and produced contigs. A run with none shows "Assembly completed, but no contigs were generated." in the viewport, meaning the reads held too little overlapping sequence.
2. The total assembled length is close to the genome's known length. For a circular genome, read a small overshoot or shortfall, or a doubling, as [Circular genomes, trimmed, overlapped, or walked twice](#circular-genomes-trimmed-overlapped-or-walked-twice) explains. Far short means the reads did not cover the genome.
3. The contig count and N50 fit the read type and the genome. A small circular genome sequenced deeply should come back as one contig or a few. A short-read bacterial assembly in the tens to low hundreds of contigs is ordinary. Tens of thousands of contigs from a sample you believed was one organism says it was not, or that coverage was thin.
4. The GC content, the share of bases that are G or C, sits near the organism's known value. It is nearly constant within a genome and differs between genomes, so it is a cheap identity check. The human mitochondrion sits near 44 percent. Several percentage points away from what you expected usually means a contaminant or host fragment.

When an assembly disappoints, suspect coverage before the assembler. [Coverage](../../GLOSSARY.md#coverage) here is the average number of reads over each base of the genome, the same measure as the 30x target in [How much depth is enough](../01-foundations/04-alignment-files.md#how-much-depth-is-enough), but averaged across the genome rather than read at one position. Estimate it from the reads alone by dividing the bases sequenced by the genome's length. Select the FASTQ bundle and read the **Bases** card at the top of its summary, or multiply **Read Count** in the Inspector by the read length. Count both mates, because the Inspector's Read Count for a paired bundle counts each read of a pair. The human-mito fixture holds 9,958 pairs, which is 19,916 reads of up to 250 bases, 4,947,691 bases in all. Divided by 16,569, that is about 299-fold. Counting pairs instead of reads gives half that, about 150-fold, which is the most common slip. The same reads would cover a 5-megabase bacterial chromosome about once, far too thin to assemble. Thin coverage is the most common reason an assembly comes back in many short pieces.

## Next

Continue to [Short-Read Assembly (SPAdes, MEGAHIT, SKESA)](02-running-spades.md), which runs a short-read assembly end to end and explains how to read any assembly result. [Long-Read Assembly (Flye, hifiasm)](03-running-flye-or-hifiasm.md) does the same for long reads, and [Extracting Contigs](04-extracting-contigs.md) turns chosen contigs into a reference bundle you can map against.
