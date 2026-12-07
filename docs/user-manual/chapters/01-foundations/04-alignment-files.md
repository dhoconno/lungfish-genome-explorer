---
title: Alignment Files
chapter_id: 01-foundations/04-alignment-files
audience: bench-scientist
prereqs: [01-foundations/01-what-is-a-genome, 01-foundations/02-sequencing-reads]
estimated_reading_min: 13
task: Understand what BAM files are, what mapping does, and how to read coverage and pileups.
tags: [foundations, bam, bai, mapping, alignment, coverage, pileup, soft-clip, strand]
tools: [samtools, minimap2]
entry_points: []
parameters_refs: []
shots:
  - id: bam-viewport-coverage-and-pileup
    caption: "Read depth above a pileup of HG002 reads aligned to a region of chromosome 20."
illustrations:
  - id: read-mapping-cartoon
    brief: "A reference genome backbone in Deep Ink across the top. Below it, twenty short reads (Lungfish Creamsicle) placed at the positions where they map, with some reads on the forward strand (arrows pointing right) and some on the reverse strand (arrows pointing left). A few reads have soft-clipped ends shown lightened. Position ruler underneath."
  - id: coverage-histogram
    brief: "A coverage histogram across 2,000 bases of chromosome 20, x axis labelled with positions in the reference region, y axis read depth from 0 to 80, the curve wandering gently between about 30 and 60 around a dashed line at the mean depth of 44.7, with one short trough dropping below a dotted line at depth 10 and touching 0 for a few positions. Annotate the trough 'below 10 reads, too thin to call' with a Peach highlight. Use a Lungfish Creamsicle area fill on a white background, IBM Plex Mono for the numbers."
    caption: "A schematic coverage track. The dip marks a region with fewer aligned reads."
  - id: pileup-view
    brief: "Zoomed-in pileup at a single variant position. The reference base 'C' is shown at the top in Deep Ink. Below, ten reads stacked vertically, with most showing 'C' at this position and three showing 'T'. Each read base coloured by Phred quality. Annotate 'Allele frequency = 3/10 = 30%'."
  - id: cigar-anatomy
    brief: "Anatomy of a single BAM row: a 150-base Illumina read aligned at reference position 1000. Show the read sequence in IBM Plex Mono on top, the reference below, and a CIGAR string '5S140M5S' annotated with brackets indicating the soft-clipped ends and the matched middle. Position ruler with '1000' marked. Use Lungfish Creamsicle for read bases, Deep Ink for reference."
glossary_refs: [mapped-percent, minimizer, track, alignment-track, demo-project, bam, bai, csi, alignment, mapping, mapper, reference-genome, coverage, coverage-breadth, depth, pileup, soft-clip, strand, strand-bias, reverse-complement, cigar, mapq, phred-score, flag, supplementary-alignment, allele-frequency, heterozygous, homozygous, mark-duplicates, provenance, checksum, fixture, required-setup-pack, variant-caller, shotgun, amplicon, primer-scheme]
features_refs: []
fixtures_refs: [hg002-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

A sequencing read gives you a string of bases. To find where the read might belong on a [reference genome](../../GLOSSARY.md#reference-genome), you compare its sequence with the reference. This is [mapping](../../GLOSSARY.md#mapping). A [mapper](../../GLOSSARY.md#mapper) may find one good placement, several plausible placements, or none.

The mapper `minimap2` starts with [minimizers](../../GLOSSARY.md#minimizer), short stretches of sequence that it selects from the reads and the reference. Matching stretches suggest where a read might fit. The mapper can then compare the read and reference base by base. [Three ways to match a read](../06-classification/01-what-is-classification.md#three-ways-to-match-a-read) compares this approach with other ways to find a match. A [BAM](../../GLOSSARY.md#bam) file records the alignments.

SAM stands for Sequence Alignment/Map. SAM writes the alignment records as text, and BAM encodes the same information as compressed binary data. The [SAM/BAM specification](https://samtools.github.io/hts-specs/SAMv1.pdf) defines both formats. <a href="https://samtools.github.io/hts-specs/CRAMv3.pdf" target="_blank" rel="noopener noreferrer">CRAM</a> usually compresses alignments further. When a CRAM file stores differences relative to an external reference, the reader needs the same reference sequence to reconstruct the read bases. Lungfish Genome Explorer (LGE) uses `samtools` to work with alignment files. On import it converts SAM to BAM and keeps CRAM files in CRAM format.

A BAM header lists the reference sequences and their lengths. An alignment record describes one placement or flags a read as unmapped. In a coordinate-sorted BAM, records for each reference sequence appear together, in order by where their alignments start. An index lets the viewer jump straight to the records for a region.

Start with the [coverage](../../GLOSSARY.md#coverage) track to see how many reads cover each position. Zoom in to see the [pileup](../../GLOSSARY.md#pileup), which stacks the read bases at each reference position. LGE uses the same display for human and SARS-CoV-2 references.

## Why you would do this

An alignment lets you look at the reads behind a variant call or a consensus sequence and see where coverage drops out. Before interpreting any of those results, check the reference name and version. The alignment positions are counted along that sequence.

[Marking duplicates](../../GLOSSARY.md#mark-duplicates) flags reads likely to come from the same original fragment. [Alignment Quality](../04-alignments/04-alignment-quality.md#why-you-would-do-this) explains what that flag means for different libraries. Soft-clipped bases stay in the file and sit outside the aligned part of a read. [Primer Trimming an Alignment](../04-alignments/03-primer-trimming.md) explains how that distinction applies to primer-derived bases.

We’ll use the HG002 chromosome 20 [fixture](../../GLOSSARY.md#fixture), an example data set that comes with the manual. [Sequencing Reads](02-sequencing-reads.md#why-you-would-do-this) introduces HG002. We can compare the bases in our pileup with the published benchmark calls at the same positions.

The reads are Illumina 2×250 [paired-end](02-sequencing-reads.md#paired-end-reads) reads. The instrument reads both ends of a fragment, with an expected length of 250 bases per read. The reference spans positions 10,000,000 through 10,500,000 of GRCh38 chromosome 20. Count both ends and you get 500,001 bases. The figures in this chapter show the results of mapping these reads to that region with `minimap2`.

The reference region is named `chr20_10.0-10.5Mb`, and its first base is position 1. Use coordinates from this reference in **Go to Location** and in the other chapters that use this fixture. To get the corresponding GRCh38 chromosome 20 position, add 9,999,999. For instance, position 250,527 here is `chr20:10250526` in GRCh38.

## Before you start

To inspect the alignment in LGE, open the Human Mapping and Variants (with results) [demo project](../../GLOSSARY.md#demo-project) as described in [The Lungfish Genome Explorer Project](06-the-lungfish-project.md#demo-projects). Under **Analyses**, look for `minimap2-2026-09-25T00-00-00`. The copy of `GRCh38.chr20.10.0-10.5Mb` inside that result contains the alignment [track](../../GLOSSARY.md#track) named `HG002 minimap2`. [Where results land](06-the-lungfish-project.md#where-results-land) explains why the result contains its own reference bundle.

The Human Mapping and Variants project has the same reads and reference ready to map. To reproduce the track, follow [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) and enter `HG002 minimap2` for the track name under **Output Track**.

LGE opens BAM files with `samtools`, which comes with the [Required Setup pack](../../GLOSSARY.md#required-setup-pack) offered in the Welcome window. [Fixture files](06-the-lungfish-project.md#fixture-files) lists `GRCh38.chr20.10.0-10.5Mb.fasta` and the two `HG002.chr20.10.0-10.5Mb` read files. For their source, license, and citation, see the `README.md` in [the hg002-chr20 folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20).

## What one row of a BAM records

A BAM record names a read. If the read mapped, the record tells you which reference sequence it aligned to and where the alignment starts. It also has fields for a [FLAG](../../GLOSSARY.md#flag), a [MAPQ](../../GLOSSARY.md#mapq), a [CIGAR](../../GLOSSARY.md#cigar) string, the read’s bases, and their quality scores. Mappers can add optional tags with more details.

![Pileup-style mapped reads pinned to a reference with forward, reverse, and soft-clipped examples](../../assets/illustrations-imagegen/01-foundations/04-alignment-files/read-mapping-cartoon.png)

Here’s the record for one mate in the practice BAM. The fields are listed one per line, with the read sequence and qualities left out.

```
QNAME  D00360:94:H2YT5BCXX:1:1204:17390:64334
FLAG   99
RNAME  chr20_10.0-10.5Mb
POS    99675
MAPQ   60
CIGAR  240M9S
RNEXT  =
PNEXT  99795
TLEN   364
```

**POS** gives the leftmost position of the alignment on the reference, counting from 1. This record starts at position 99,675 in this reference.

The last three fields tell you about the pair. `RNEXT` names the mate’s reference sequence. The `=` means it’s the same reference sequence named in `RNAME`. `PNEXT` gives the mate’s position on that sequence. Here `TLEN` spans 364 bases, counting both endpoints from the leftmost aligned base of either mate to the rightmost.

**MAPQ** tells you how sure the mapper is about where it placed the read. It uses the same scale as a [Phred score](02-sequencing-reads.md#phred-quality-scores), so an increase of 10 points divides the estimated chance of a wrong placement by ten. A score near 0 signals little confidence, as when a read fits several copies of a repeat. Variant callers often filter out reads with low MAPQ. For `minimap2`, the highest score is 60. Other mappers use different ranges, as [Four mappers on the HG002 reads](../04-alignments/01-mapping-reads-to-a-reference.md#what-the-four-mappers-give-you-on-the-same-reads) shows.

**FLAG** adds up values for the conditions that apply to the read. In this record, 99 is 1 plus 2 plus 32 plus 64. Those values tell you, in order, that the read has a mate, the mapper judged the pair properly aligned, the mate maps to the reverse strand, and this is read 1. The mate below has FLAG 147. It’s read 2, and it maps to the reverse [strand](../../GLOSSARY.md#strand).

### The CIGAR string

Read the **CIGAR** from left to right along the reference. Each letter describes what happened in the alignment, and the number before it tells you how many bases it applies to. In `240M9S`, 240 read bases line up with the reference and the last 9 are clipped. Both parts are stored in the record, so the sequence in this record is 249 bases long.

![Annotated CIGAR string cartoon connecting soft-clipped ends, matched middle, and alignment start position](../../assets/illustrations-imagegen/01-foundations/04-alignment-files/cigar-anatomy.png)

| Letter | What it means |
|---|---|
| `M` | A base in the read lines up with a base in the reference, whether the letters agree or differ |
| `I` | The read has extra bases relative to the reference, an insertion |
| `D` | The read is missing bases present in the reference, a deletion |
| `S` | Bases at the end of the read stay in the record, outside the alignment |

A CIGAR of `250M` can include several mismatches. Look at the bases in the pileup to see which positions differ from the reference.

The `S` marks a [soft clip](../../GLOSSARY.md#soft-clip). All 9 bases and their quality scores stay in the BAM file. A mapper might soft-clip leftover adapter sequence or a read end near a deletion. With a hard clip, written `H`, the clipped bases and qualities are absent from that record.

Compare the record for the other mate.

```
QNAME  D00360:94:H2YT5BCXX:1:1204:17390:64334
FLAG   147
POS    99795
MAPQ   60
CIGAR  6S244M
```

From left to right on the reference, this alignment has 6 soft-clipped bases followed by 244 aligned bases. Both mates carry the same name because they came from the same fragment.

### One row is not one read

A mapper can split a read’s alignment into pieces. For example, a read spanning a large deletion may align in two pieces. The primary record shows one piece and a [supplementary alignment](../../GLOSSARY.md#supplementary-alignment) shows the other. A mapper can also report a secondary alignment when the same read fits at another location. A read that failed to align can still have a primary record marked unmapped.

The practice BAM has 91,203 records, including 91,148 primary records. That’s 45,574 for read 1 and 45,574 for read 2, matching the two FASTQ files. The remaining 55 records, about one in 1,700, are supplementary alignments for reads already counted. To compare the read count in this BAM with the FASTQ files, count the primary records.

## The index, and why it travels with the BAM

When you go to position 250,527, the viewer needs the records that overlap that part of the reference. The BAM index tells it which parts of the file to read. Without the index, a program can still scan the records in order. To build an index, sort the BAM by reference sequence and then by position within each sequence.

A [BAI](../../GLOSSARY.md#bai) index is usually named `<sample>.bam.bai`. Its limit is about 512 Mbp (2^29 bases) per reference sequence. Human chromosome 1, our largest chromosome, is about 249 megabases. Some reference sequences in wheat and axolotl exceed the BAI limit and need a [CSI](../../GLOSSARY.md#csi) index. CRAM files usually use indexes ending in `.crai`.

When you import an alignment, LGE sorts a copy into the bundle and builds an index. You can import a BAM that arrives without an index. Sorting and indexing take longer for larger files. If you move a BAM, move its index with it and keep their shared base name so the viewer can find the index.

## Coverage and the coverage track

[Depth](../../GLOSSARY.md#depth), also called coverage depth, is the number of reads covering one reference position. [Coverage breadth](../../GLOSSARY.md#coverage-breadth) is the percentage of positions covered by at least one read. A region can have high mean depth and still contain gaps.

<!-- ILLUSTRATION: coverage-histogram -->

The coverage track plots depth along the reference. Where the curve rises, more reads cover those positions. Where it drops to zero, none do. [The coverage curve](../04-alignments/02-reading-an-alignment.md#the-coverage-curve) shows how LGE scales the plot.

Across the 500,001-base region, mean depth is 44.7 reads per position. The deepest position has 79 reads, and 31 positions have none. Coverage breadth is 99.99 percent. [Mapped %](../../GLOSSARY.md#mapped-percent) starts with a count of reads. It gives the percentage of reads that align anywhere on the reference, counting each read once. Here it’s 99.77 percent, which the Inspector rounds to 99.8%.

### How much depth is enough

A common target for whole-genome sequencing in humans is 30 reads per position on average. For a reference of about 3.1 billion bases, that works out to about 93 billion sequenced bases, or roughly 310 million pairs of 150-base reads, if every sequenced base contributes to depth. Mean depth in the forties can give enough evidence to call small variants in a human sample. Check depth at the position of each call, where it can be much lower than the mean.

In the recorded example, with supplementary alignments included, 505 positions in the region have fewer than 10 reads, including the 31 with none. That’s about one position in a thousand. If it were one in ten, much more of the region would have weak evidence. With only a few reads at a position, a single sequencing error can account for a large share of the observations. At zero depth, a consensus sequence can show `N` for an unknown base.

<!-- SHOT: bam-viewport-coverage-and-pileup -->

LGE draws the aligned reads below the curve. For the HG002 example, LGE can show all the reads that pass the display filters. In deeper regions it can show a sample of those reads. The coverage curve still counts all reads that pass the filters. See [Displayed reads and the sampling banner](../04-alignments/02-reading-an-alignment.md#the-read-stack-and-the-sample-banner).

## Pileup, or what the variant caller sees

A pileup lines up the read bases at one reference position. Read down one column to see which base each aligned read carries there. A [variant caller](../../GLOSSARY.md#variant-caller) compares those bases with the reference and can use base quality and strand as additional evidence.

![Ten-read pileup at a variant position showing reference and alternate read counts](../../assets/illustrations-imagegen/01-foundations/04-alignment-files/pileup-view.png)

At position 250,527 in the reference region, the reference base is `C` and 63 reads overlap the position. In the bcftools result, 53 base observations contribute to the allele counts. Of those, 20 show `C` and 33 show `T`. Here [allele frequency](../../GLOSSARY.md#allele-frequency) means the fraction of counted observations that carry the alternate base. For `T`, that’s 33 divided by 53, or 0.62.

A person usually has two copies of chromosome 20. If one carries `C` and the other carries `T`, the site is [heterozygous](../../GLOSSARY.md#heterozygous). You expect roughly half the reads to show each base. Real counts rarely land at exactly 0.50. A share of 0.62 fits a heterozygous call. A range of about 0.25 to 0.75 gives a rough sense of where a heterozygous share can fall. The caller weighs depth and quality when it assigns a genotype. The Genome in a Bottle benchmark lists this site as a heterozygous change from `C` to `T`.

If the same pileup showed 52 observations of `C` and 1 of `T`, the alternate share would be about 0.02. That single `T` could come from a sequencing error. With 0 observations of `C` and 53 of `T`, the share would be 1.0, consistent with a [homozygous](../../GLOSSARY.md#homozygous) variant carried by both copies. See [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) for how callers weigh the evidence.

## Strand, and a first look at strand bias

A forward read aligns in the orientation reported by the sequencer. A reverse read aligns as its [reverse complement](../../GLOSSARY.md#reverse-complement). To get the reverse complement, reverse the order of the bases and replace each with its partner. The human [shotgun](../../GLOSSARY.md#shotgun) library includes fragments that align in both orientations.

Of the 33 observations of `T` at position 250,527, 16 come from forward reads and 17 from reverse reads. A split between about one third and two thirds gives a sense of balance for a count of this size. If 20 reads support the alternate base and all are forward, compare them with the reads carrying the reference base. If the reference reads cover both strands, the alternate reads may show [strand bias](../../GLOSSARY.md#strand-bias). Some sequencing errors show this pattern. Callers can report counts by strand, as [Variants and VCF Files](05-variants-and-vcf.md) shows.

An [amplicon](../../GLOSSARY.md#amplicon) library can have uneven strand coverage because the reads come from selected regions. A [primer scheme](../../GLOSSARY.md#primer-scheme) describes the positions of the primers, as [Amplicons and Shotgun Sequencing](03-amplicon-vs-shotgun.md#amplicon-sequencing) explains. Comparing the strand counts for the reference and alternate bases helps you see whether the imbalance affects only the alternate observations.

## Long reads and short reads in the same format

Illumina and Oxford Nanopore alignments use the same BAM fields. The human short-read example shows many short rows from a run with 250-base reads, mostly high mapping qualities, and fairly even coverage. In a long-read alignment, one row can stretch thousands or tens of thousands of bases.

The CIGAR string uses `I` for an insertion and `D` for a deletion, regardless of read length. Longer reads can have more of these operations in a single row. An alignment can also show soft clipping at a read end or split one read across multiple rows. LGE displays both kinds of data on the same tracks. [Nanopore Variant Calling](../05-variants/04-nanopore-variant-calling.md) covers how callers analyze long reads.

## What good looks like

Check that the alignment’s [provenance](../../GLOSSARY.md#provenance) names the reference and reads you expected. [Provenance and Reproducibility](08-provenance-and-reproducibility.md#reading-the-results) shows where to find the record. [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md#reading-the-results) shows the summary figures in LGE.

- Compare **Mapped %** with the fraction of reads you expect to come from the reference region. In this example, 99.77 percent of reads mapped. For a comparable library where nearly all reads should map, a value above about 95 percent is consistent with that expectation. At 80 to 95 percent, and especially below about 80 percent, check what the library sampled and what the reference includes.
- Compare **mean depth** with depth where you need evidence. The region averages 44.7 reads per position, though some positions have very few reads. See [The coverage curve](../04-alignments/02-reading-an-alignment.md#the-coverage-curve).
- Check **coverage breadth** for gaps. Reads cover 99.99 percent of the reference region, and the track shows where depth falls to zero.
- Check for the alignment **index**, a matching `.bai`, `.csi`, or `.crai` file. LGE indexes the alignments it stores. If someone copied an alignment by hand, check that the index came with it.

## Next

Continue to [Variants and VCF Files](05-variants-and-vcf.md) to see how a variant caller reports the differences it finds.
