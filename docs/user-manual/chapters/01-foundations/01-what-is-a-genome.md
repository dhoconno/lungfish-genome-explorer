---
title: What Is a Genome
chapter_id: 01-foundations/01-what-is-a-genome
audience: bench-scientist
prereqs: []
estimated_reading_min: 9
task: Understand what a genome and a reference genome are, how a reference is stored, how a position on a reference is named, and why the same base gets different numbers on different references.
tags: [foundations, genome, reference, coordinates, annotation, hbb, sars-cov-2]
tools: []
parameters_refs: []
entry_points: []
shots:
  - id: hbb-record-in-sequence-viewport
    caption: "The imported HBB gene record open in the sequence viewport, with its annotation features drawn below the bases."
illustrations:
  - id: linear-vs-circular-genomes
    brief: "Side-by-side schematic showing a linear chromosome (with two ends labelled 5' and 3') above a circular genome (closed loop, position 1 marked at the top). Use Lungfish Creamsicle for the genome backbone, Deep Ink labels."
  - id: position-coordinates
    brief: "Draw a horizontal coordinate scale for the SARS-CoV-2 reference NC_045512.2. Mark positions 1, 10,000, 20,000, and 29,903. Use a Creamsicle backbone and Deep Ink labels on a white background."
    caption: "Coordinates on this SARS-CoV-2 reference start at 1."
glossary_refs: [genome, reference-genome, assembly, de-novo-assembly, coordinate, contig-reference, accession, refseqgene, codon, cds, exon, fasta, genbank, gff, bed, zero-based, demo-project, mitochondrial-genome]
features_refs: []
fixtures_refs: [hbb-gene]
brand_reviewed: false
lead_approved: false
---

## What it is

A [genome](../../GLOSSARY.md#genome) is all the genetic material of an organism. In humans, that material is DNA. We write a DNA sequence with four letters, A, C, G, and T, one for each base. One set of 23 human chromosomes adds up to about 3 billion bases. Most cells with a nucleus have two sets, one from each parent. Some viruses use RNA as their genetic material. The [SARS-CoV-2 reference sequence](https://www.nature.com/articles/s41588-020-0700-8) is 29,903 nucleotides long, all on one RNA molecule. We’ll use a human reference and the SARS-CoV-2 reference in this chapter. Lungfish Genome Explorer (LGE) displays both as sequences you can read on a Mac.

Human genomes vary from person to person. To describe a difference in a sample, choose a [reference genome](../../GLOSSARY.md#reference-genome) and report where the sample differs from it. GRCh38 is a human genome [assembly](../../GLOSSARY.md#assembly), a named, versioned build from the <a href="https://www.ncbi.nlm.nih.gov/grc/human" target="_blank" rel="noopener noreferrer">Genome Reference Consortium</a>.

A reference lists sequences by name. A human assembly, for example, has a separate sequence for each chromosome. In many file formats these sequence names are called [contig](../../GLOSSARY.md#contig-reference) names. A file uses the contig name to say which reference sequence a gene or variant is on.

A [coordinate](../../GLOSSARY.md#coordinate) tells you which sequence to use and where to count along it. Read `chr11:5227002` as position 5227002 on chromosome 11. Here, the first base is at position 1. The range `NG_000007.3:70613-70615` includes both endpoints. Subtract 70613 from 70615 and add 1 to get three bases. Read the viral example `NC_045512.2:100` the same way. It means position 100 on that SARS-CoV-2 reference sequence.

[BED](../../GLOSSARY.md#bed) files list regions of a reference and count start positions from 0. If a BED start is one lower than the start you see on screen, check how each one counts. See [Counting from one and from zero](../02-sequences/03-extracting-and-comparing.md#counting-from-one-and-from-zero).

### The two senses of assembly

Here, an assembly is a named reference such as GRCh38. In [When to Assemble](../07-assembly/01-when-to-assemble.md), you’ll meet [de novo assembly](../../GLOSSARY.md#de-novo-assembly), which builds longer sequences from overlapping reads without a reference. The sequences it produces are also called an assembly.

## Why you would do this

We’ll follow one base in HBB, the gene on chromosome 11 that encodes beta-globin. Beta-globin is one of the protein chains in hemoglobin, which carries oxygen in red blood cells. A change at that base can cause sickle cell disease. We’ll find the same base on several reference sequences and see why its position number changes.

We’ll start with the NCBI [RefSeqGene](../../GLOSSARY.md#refseqgene) record `NG_000007.3`. Its [accession](../../GLOSSARY.md#accession) is `NG_000007`, and the `3` after the dot is the sequence version. The reference sequence spans an 81,706-base region of chromosome 11 and numbers its first base 1. NCBI annotates eight genes in that region, including HBE1, HBG2, HBG1, HBD, and HBB. The HBB gene is annotated at positions 70545 through 72152 in this record.

The SARS-CoV-2 reference has its own accession and version, `NC_045512.2`. The `.2` identifies the version, just as `.3` does for the HBB record.

<!-- ILLUSTRATION: position-coordinates -->

<!-- SHOT: hbb-record-in-sequence-viewport -->

In the screenshot, LGE displays the DNA sequence above the gene annotations.

## Before you start

The examples show the bases and coordinates used in this chapter. To see the record in LGE, open the Genes and Sequences [demo project](../../GLOSSARY.md#demo-project) as described in [The Lungfish Genome Explorer Project](06-the-lungfish-project.md#demo-projects), then click `NG_000007.3` under **Reference Sequences**. [Importing and Viewing a Sequence](../02-sequences/01-importing-and-viewing.md) shows how to import the record yourself and jump to a position. The same sequence viewer displays the sequence and any annotations for a viral reference.

## Finding the sickle cell codon in the HBB record {#finding-the-sickle-cell-codon-on-paper}

The [coding sequence](../../GLOSSARY.md#cds), or CDS, is the part of a gene translated into protein. In HBB it spans three [exons](../../GLOSSARY.md#exon). The cell removes the stretches between them, called introns, from the RNA before translation. In the GenBank record, `join(70595..70686,70817..71039,71890..72018)` lists the three ranges that make up the coding sequence, in order.

A [codon](../../GLOSSARY.md#codon) is a group of three bases. The first HBB codon starts at 70595. To find codon *n* in this part of the coding sequence, add three times (*n* minus 1) to 70595. You can count the first 30 whole codons before you reach an intron.

| Codon | Positions in the record | Bases | Amino acid | Number in the mature protein |
|---|---|---|---|---|
| 1 | `70595-70597` | ATG | methionine | removed |
| 2 | `70598-70600` | GTG | valine | 1 |
| 3 | `70601-70603` | CAT | histidine | 2 |
| 4 | `70604-70606` | CTG | leucine | 3 |
| 5 | `70607-70609` | ACT | threonine | 4 |
| 6 | `70610-70612` | CCT | proline | 5 |
| 7 | `70613-70615` | GAG | glutamate | 6 |

Codon 7 specifies amino acid 6 of the mature protein. The numbers differ because the cell removes the first amino acid, methionine. To find codon 7 on the reference sequence, add 18 to 70595. That brings you to 70613. The sickle cell variant changes the middle base, at 70614, from A to T. `GAG` becomes `GTG`, and the beta-globin chain of hemoglobin S has valine at that position in place of glutamate.

People who inherit two copies of the hemoglobin S variant have a form of sickle cell disease. Those who inherit one copy of the variant and one copy that makes hemoglobin A have sickle cell trait and usually have no symptoms of the disease. Keep 70614 handy. [Why reference choice matters](#why-reference-choice-matters) shows how to find that same base on other references.

The distinction applies to viral genes too. A CDS annotation gives the coordinates of the coding sequence on the viral reference. An amino acid number counts positions in the protein.

## How a reference is stored

Open a FASTA file and you’ll see a header with the sequence name, followed by lines of DNA letters. A GenBank record includes the sequence and annotations that mark where features such as genes and exons start and end. In GFF3, each annotation is a row that names a reference sequence and gives the feature’s coordinates.

| Format | What you see | Usual file endings |
|---|---|---|
| [FASTA](../../GLOSSARY.md#fasta) | A `>` header and lines of sequence letters for each record | `.fa`, `.fasta`, `.fna` |
| [GenBank](../../GLOSSARY.md#genbank) | Sequence letters, feature locations, and curator notes in one record | `.gb`, `.gbk`, `.genbank`, `.gbff` |
| [GFF3](../../GLOSSARY.md#gff) | One row per feature, with a sequence name and coordinates | `.gff`, `.gff3` |

In FASTA, the first word after `>` names the sequence. You might see `>NG_000007.3` for the HBB reference or `>NC_045512.2` for the SARS-CoV-2 reference. In either case, look for that same sequence name in the annotation file. One FASTA file can list a single sequence or thousands of separate entries.

In GenBank, the feature type tells you what was annotated, such as a gene, an exon, or a coding sequence. The `join(...)` above gives the location of the HBB coding sequence. The demo project’s `NG_000007.3` came from GenBank, so its annotations appear beneath the sequence in LGE.

Each GFF3 feature row has nine tab-separated columns, including the sequence name, feature type, start, end, and strand. Start and end are 1-based and inclusive, so both endpoints are part of the feature. The sequences usually come from a separate FASTA file, though GFF3 can include FASTA records after the annotation rows. LGE imports GenBank as FASTA with an annotation track and can attach GFF3 annotations to an existing reference, as [Importing and Viewing a Sequence](../02-sequences/01-importing-and-viewing.md) shows.

## Linear, circular, and segmented genomes

Human chromosomes and the SARS-CoV-2 RNA genome are linear, with two ends. The human mitochondrial genome is a circular DNA molecule, so the reference curators chose where to assign position 1. That reference, `NC_012920.1`, is 16,569 bases long. Many bacterial chromosomes are circular too. Some viruses have segmented genomes, with each segment on a separate molecule. When you give a coordinate on a segmented genome, include the segment name.

![Side-by-side schematic contrasting a linear chromosome and a circular genome](../../assets/illustrations-imagegen/01-foundations/01-what-is-a-genome/linear-vs-circular-genomes.png)

LGE displays a circular reference as a line from the first base to the last. A read can cross the junction between those two bases. If the mapper reports both parts, you’ll see one alignment at each end of the displayed sequence. When you assemble reads from a circular genome, the ends of the assembled sequence can overlap, as [When to Assemble](../07-assembly/01-when-to-assemble.md#circular-genomes-trimmed-overlapped-or-walked-twice) explains.

In a sequence file, the SARS-CoV-2 reference can use T where the RNA molecule has U. The letters you see in the viewer come from the file.

## Why reference choice matters

When you look up a variant from another file, start with the reference name and version. The sickle cell variant affects one base pair, but its position depends on which reference sequence you count along. The letter you see depends on which DNA strand that sequence represents.

| Counted along | Coordinate of the sickle cell base | Base read there |
|---|---|---|
| RefSeqGene record `NG_000007.3` | `NG_000007.3:70614` | A |
| The HBB coding sequence, from its first base | `c.20` | A |
| GRCh38 chromosome 11 | `chr11:5227002` | T |
| GRCh37 chromosome 11 | `chr11:5248232` | T |

To get the coding position, count base 70595 as 1. The sickle cell base is 70614 minus 70595 plus 1, or 20. Clinical reports write the change as `c.20A>T`. In the mature protein it’s Glu6Val, as the codon table shows. Clinical notation writes `p.Glu7Val` because it counts the starting methionine that the cell removes.

The two chromosome assemblies show the strand with T at this position. The RefSeqGene record shows the opposite strand, in the direction HBB is read. On that strand, A pairs with the chromosome reference’s T. That A is the middle base of `GAG`. Both chromosome coordinates are listed under <a href="https://www.ncbi.nlm.nih.gov/snp/rs334" target="_blank" rel="noopener noreferrer">rs334</a> in dbSNP, NCBI’s catalogue of known variants.

The two chromosome coordinates differ by 21,230 because the assemblies differ in sequence and gaps earlier on chromosome 11. An extra base near the beginning of a sequence would increase every later coordinate by one. A revision to a record can shift coordinates the same way. Keep the `.3` when you write down `NG_000007.3` so someone else can use the same reference sequence. If a viral report gives you a position without naming the reference, ask which sequence the author counted along.

Many older clinical and research files use GRCh37. Keep the files in an analysis on the same assembly. If you need to convert positions between assemblies, use a liftover tool.

## What good looks like

Match the sequence names after you’ve checked the assembly. GRCh38 chromosome 11 can appear as `chr11`, `11`, or `NC_000011.10`, its NCBI accession. A program can treat `chr11` and `11` as different sequences and find no matches. [Variants and VCF Files](05-variants-and-vcf.md) shows where to find the name on each row.

In LGE, select `NG_000007.3` and read the sequence length in the Inspector. The reference sequence is 81,706 bases long, displayed as 81.7 Kb. Then go to `NG_000007.3:70613-70615`. You should see `GAG`. If either the length or the sequence differs, compare the record, version, and assembly in your files before using the coordinate.

Use the same checks for the SARS-CoV-2 reference. If the record is `NC_045512.2`, expect 29,903 nucleotides. The sequence name and version in the report should agree with the reference you’re viewing.

## Next

Continue to [Sequencing Reads](02-sequencing-reads.md) to see how FASTQ reads relate to a reference, whether they came from a human or a virus. To open the HBB record and find the sickle cell codon yourself, see [Importing and Viewing a Sequence](../02-sequences/01-importing-and-viewing.md).
