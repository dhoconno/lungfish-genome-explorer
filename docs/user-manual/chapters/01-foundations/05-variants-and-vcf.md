---
title: Variants and VCF Files
chapter_id: 01-foundations/05-variants-and-vcf
audience: bench-scientist
prereqs: [01-foundations/01-what-is-a-genome, 01-foundations/02-sequencing-reads, 01-foundations/04-alignment-files]
estimated_reading_min: 15
task: Understand what a variant is, read a VCF file, its columns, its FILTER flags, and its genotype notation, and choose the right variant-calling route for your data.
tags: [foundations, vcf, bcf, variants, allele-frequency, depth, filter, info, format, genotype, ploidy, snv, indel]
tools: []
entry_points: []
parameters_refs: []
shots:
  - id: variants-tab-hg002-bcftools
    caption: "The HG002 bcftools variant track as a table, one row per VCF row, with the Variant Track and Caller Settings columns LGE adds ahead of the Chrom, Position, Ref, Alt, Quality, and Filter columns taken straight from the file."
illustrations:
  - id: vcf-row-anatomy
    brief: "A fictional VCF record with all ten columns labeled. Use a white background with orange highlights for the REF and ALT fields."
  - id: allele-frequency-haploid-vs-diploid
    brief: "Side-by-side schematic. Left: human diploid sample with two copies of a chromosome, AF=0.5 means one of two alleles carries the variant. Right: viral haploid sample with one genome copy per virion but many virion copies in the sample, AF=0.5 means half the read evidence supports the variant. Use Deep Ink for chromosomes, Lungfish Creamsicle for variant alleles."
  - id: filter-flag-cartoon
    brief: "Three fictional VCF rows showing a passing row and two flagged rows. Highlight the FILTER column in orange on a white background."
  - id: variant-calling-routes
    brief: "A decision tree read top to bottom, Deep Ink boxes and connecting lines on Cream, each leaf a Lungfish Creamsicle box naming a route and the chapter title that covers it in IBM Plex Mono. First branch: 'Already have a VCF from elsewhere?' yes leads to 'Import it (Importing Existing VCFs)'. Otherwise branch on 'What is the question?': 'Which named MHC alleles does a macaque carry?' leads to 'MHC allele genotyping (What Is MHC Genotyping)', and 'Which mix of viral lineages is in the sample?' leads to 'Freyja (Running Freyja)'. The positional-variant branch splits on instrument: 'Nanopore reads' leads to 'Clair3 or Medaka (Nanopore Variant Calling)'. Short reads split on ploidy. 'Two copies (human or macaque)' splits on scale: 'one sample, a first look' leads to 'bcftools (Calling Variants)', 'publishable or a cohort' leads to 'HaplotypeCaller and joint genotyping (Reference Files for GATK)'. 'Many copies or a mixture (virus, mitochondria, tumour)' splits on library: 'SARS-CoV-2 amplicons' leads to 'Viral Recon (The Viral Recon Wizard)', 'other amplicon virus' leads to 'primer trim, then iVar (Calling Variants)', 'shotgun, deep, mixed' leads to 'LoFreq (Calling Variants)'. Nine leaves in all."
glossary_refs: [variant, snv, indel, vcf, bcf, ref-alt, qual, allele-frequency, allele, depth, filter, info, format, genotype, ploidy, genotype-based-calling, frequency-based-calling, variant-caller, variant-track, track, pileup, benchmark-vcf, csi, tabix, heterozygous, homozygous, phred-score, strand-bias, amplicon, table-drawer, demo-project, fixture, consensus-sequence, hard-filter]
features_refs: [import.vcf, viewport.variant-browser]
fixtures_refs: [hg002-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

A [variant](../../GLOSSARY.md#variant) is a difference between a sample’s sequence and a reference. If the reference has `C` and the sample has `T` at that position, that’s a single-nucleotide variant, or [SNV](../../GLOSSARY.md#snv). The sample can also have extra or missing bases relative to the reference. These insertions and deletions are [indels](../../GLOSSARY.md#indel). When you read a variant record, find the position, the reference bases, and the alternate bases the record reports.

[VCF](../../GLOSSARY.md#vcf) stands for <a href="https://samtools.github.io/hts-specs/VCFv4.5.pdf" target="_blank" rel="noopener noreferrer">Variant Call Format</a>. A VCF is a text file with tabs between columns. A row describes a site and can list several alternate alleles, or versions of the sequence at that site. A [variant caller](../../GLOSSARY.md#variant-caller) can infer variants from aligned reads in a BAM and report them in a VCF. [Alignment Files](04-alignment-files.md) describes BAM. Some callers use the [pileup](../../GLOSSARY.md#pileup), the stack of read bases at a position. Others also compare how the reads fit longer stretches of sequence.

We’ll start with the eight required columns. If the file also has sample data, a FORMAT column describes what’s in each sample column. We’ll look at how genotypes report which alleles a caller assigned to a sample, what `AF` can mean, and how to read the [FILTER](../../GLOSSARY.md#filter) field. Check the VCF header to see how the file defines a field such as `AF`. Lungfish Genome Explorer (LGE) displays the standard VCF fields the same way for a human or SARS-CoV-2 reference.

## Why you would do this

A VCF lets you review, filter, or compare reported variants across samples. It can also tell you how strongly the data support a call. A consensus is one sequence that summarizes the sample. It can come from applying the variants in a VCF to a reference or from the aligned reads. [Pileup consensus versus variants-applied consensus](../05-variants/05-consensus-and-lineage.md#pileup-consensus-versus-variants-applied-consensus) explains the two approaches.

We’ll use the chromosome 20 example from the HG002 dataset. [Sequencing Reads](02-sequencing-reads.md#why-you-would-do-this) introduces HG002, a human reference sample from <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a>. The fixture pairs a 500,001-base region of chromosome 20 with Illumina [paired-end](02-sequencing-reads.md#paired-end-reads) reads of about 250 bases per read.

We’ll compare three VCFs. The bcftools and LoFreq files come from the same fixture reads. The third is the independent Genome in a Bottle [benchmark VCF](../../GLOSSARY.md#benchmark-vcf) for HG002. The consortium that produced it is hosted by the US National Institute of Standards and Technology (NIST). At each site we discuss, we’ll compare the callers’ results with the benchmark.

## Before you start

To inspect the variant calls in LGE, open the Human Mapping and Variants (with results) [demo project](../../GLOSSARY.md#demo-project) as described in [The Lungfish Genome Explorer Project](06-the-lungfish-project.md#demo-projects).

Under **Analyses**, look for the `minimap2-2026-09-25T00-00-00` mapping result. Its reference bundle contains three [variant tracks](../../GLOSSARY.md#variant-track), named `HG002 bcftools`, `HG002 LoFreq`, and `HG002.chr20.10.0-10.5Mb.benchmark.vcf`. [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md) shows how to open them. The screenshot in this chapter shows the bcftools track.

The example rows come from `expected/variants/bcftools/HG002.bcftools.vcf.gz`, `expected/variants/lofreq/HG002.lofreq.vcf.gz`, and `HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz`. [Fixture files](06-the-lungfish-project.md#fixture-files) describes the `hg002-chr20` fixture. You can read an uncompressed VCF in a text editor.

## What a VCF file looks like

Open an uncompressed VCF in a text editor. The first line begins with `##fileformat` and gives the VCF version. The other `##` lines can name the reference, list its contigs and their lengths, record the caller’s command line, or define the fields and filters. A contig here is a named reference sequence, which can be a whole chromosome in a human assembly. The line beginning with `#CHROM` names the columns. Below it, each tab-separated row is a record and can list several alternate alleles.

In the HG002 practice data, the bcftools VCF has 29 header lines and 1,056 variant rows. The LoFreq VCF has 18 header lines and 862 rows. The benchmark VCF has 235 header lines and 961 rows.

You’ll often see a `.vcf.gz` file beside its index. The `bgzip` program compresses the VCF in blocks. To display a region, such as one gene, the viewer uses the index to find which blocks to read. A [tabix](../../GLOSSARY.md#tabix) index ending in `.tbi` can handle reference sequences up to about 512 Mbp (2^29 bases) each. All human chromosomes fit within that limit. A [CSI](../../GLOSSARY.md#csi) index supports longer sequences. When you move a compressed VCF, keep its index with it. A [BCF](../../GLOSSARY.md#bcf) stores the same kinds of records in binary form for programs to read.

In LGE, open the **Variants** tab of the [table drawer](../../GLOSSARY.md#table-drawer). Each row represents a VCF record. You can see its chromosome, position, ID, reference and alternate alleles, quality, and filter status. [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md#what-it-is) shows where to find them.

<!-- SHOT: variants-tab-hg002-bcftools -->

## The eight standard columns, and what may follow them

Every VCF record starts with the same eight columns in the same order. If the file includes data for individual samples, it adds a ninth column, `FORMAT`, followed by one column for each sample.

![Illustrated VCF row with all ten columns labeled](../../assets/illustrations-imagegen/01-foundations/05-variants-and-vcf/vcf-row-anatomy.png)

The first five columns tell you where to look on the reference and which alleles are listed there.

| Column | What it carries | Example |
|---|---|---|
| `CHROM` | The name of the sequence in the reference FASTA | `chr20_10.0-10.5Mb` |
| `POS` | The position of the first base in `REF` on that sequence, counting from 1 | `250527` |
| `ID` | An identifier such as a dbSNP number, or `.` if the record has none | `.` |
| `REF` | The [reference base](../../GLOSSARY.md#ref-alt) or sequence beginning at `POS` | `C` |
| `ALT` | The [alternate base](../../GLOSSARY.md#ref-alt) or sequence listed for the record. Multiple alleles are separated by commas | `T` |

At a variant site, [`QUAL`](../../GLOSSARY.md#qual) is the caller’s confidence that a variant is present, expressed on a [Phred scale](02-sequencing-reads.md#phred-quality-scores). A score of 20 means an estimated 1 percent chance the variant call is wrong. At 30 that chance is 0.1 percent. A `.` means the score is missing.

In `FILTER`, `PASS` means the record passed all applied filters and `.` means filters haven’t been applied. A record that failed lists the filters by name, separated by semicolons. [`INFO`](../../GLOSSARY.md#info) uses semicolons to separate annotations for the whole record. Many annotations have the form `KEY=VALUE`. A flag is present just by listing its key. Look in the header for the definitions.

For a simple insertion or deletion, look for a base shared by `REF` and `ALT` that anchors the change to the reference. This is usually the base before the change. At position 5,839 in the bcftools VCF, `REF` is `CTTTTT` and `ALT` is `CTTTTTT`. Both start with the anchor `C`. After it, there are five `T` bases in `REF` and six in `ALT`, so the alternate allele has one extra `T`.

When a record has sample columns, [`FORMAT`](../../GLOSSARY.md#format) names the values in each of those columns and tells you what order they’re in. Colons separate the keys and the values in their respective columns. In the practice data, bcftools writes `GT:PL:AD` and one sample column, with the record’s depth in `INFO`. In the LoFreq file, depth and allele frequency are in `INFO`, and the file ends at that eighth column.

[`GT`](../../GLOSSARY.md#genotype) is the genotype, which alleles the sample carries. `0` means the reference allele, `1` the first `ALT` allele, `2` the second, and a slash joins the copies. A [genotype](../../GLOSSARY.md#genotype) of `0/1` means one of the two chromosome copies carries the change and `1/1` means both do, the two states called [heterozygous](../../GLOSSARY.md#heterozygous) and [homozygous](../../GLOSSARY.md#homozygous). `1/2` means each copy carries a different alternate allele. For a virus or a bacterium, which carries one copy of its genome, a caller can write the single haploid value `1`, and LGE's iVar calls do exactly that. [One copy or two](#one-copy-or-two) explains why the number of copies matters.

## Walking through one row

Take position 250,527, the heterozygous change from `C` to `T` whose pileup [Alignment Files](04-alignment-files.md#pileup-or-what-the-variant-caller-sees) reads base by base. All three of the fixture's VCFs call it, and comparing their rows shows how much of a VCF is convention rather than content.

Here is the bcftools row, wrapped across three lines to fit the page but one line in the file.

```
chr20_10.0-10.5Mb	250527	.	C	T	222.235	.
DP=63;VDB=0.177212;SGB=-0.693127;RPBZ=1.00958;MQBZ=1.28452;MQSBZ=-0.909718;BQBZ=-1.21003;SCBZ=-0.33345;MQ0F=0;AC=1;AN=2;DP4=8,12,16,17;MQ=59
GT:PL:AD	0/1:255,0,255:20,33
```

Read it left to right. `CHROM` is the fixture's slice of chromosome 20, `POS` is `250527`, and `ID` is `.`, so no public identifier is attached. `REF` is `C` and `ALT` is `T`. `QUAL` is `222.235`, far above any doubt. `FILTER` is `.`, and the section on FILTER below explains why.

The `INFO` field packs a dozen keys, and four matter here. The rest are bcftools' own statistics, and you can ignore them. `DP=63` is the raw [depth](04-alignment-files.md#coverage-and-the-coverage-track), the number of reads over the position. `DP4=8,12,16,17` splits the high-quality bases into four counts, reference forward, reference reverse, alternate forward, and alternate reverse. The near-even split of the 16 and 17 alternate reads across the two strands is what a real difference looks like. `MQ=59` is the average mapping quality of those reads, close to the maximum of 60. `AC=1;AN=2` says one of the two chromosome copies bcftools considered carries the alternate allele, a figure [What AF means](#what-af-means) returns to.

The sample column reads `0/1:255,0,255:20,33`. The genotype `0/1` says HG002 carries one copy of `C` and one copy of `T`. `PL` holds a penalty for each of the three possible genotypes, in the order `0/0`, `0/1`, `1/1`. The smallest number marks the best explanation, so the `0` in the middle picks `0/1`, and the `255` on either side says the other two are very unlikely. `AD` gives the per-allele counts, 20 reference and 33 alternate. Those add to 53 rather than the 63 of `DP`, because `AD` counts only bases that passed the caller's base-quality check.

The `HG002 bcftools` track in the demo project was made by LGE's Call Variants dialog, which asks bcftools to record two more keys, so its row at 250,527 adds `AD=20,33` to `INFO` and a `DP` of 53 to the sample column, whose keys read `GT:PL:DP:AD`. Every other value in the row is the same.

LoFreq calls the same position, and its row has only eight columns.

```
chr20_10.0-10.5Mb	250527	.	C	T	1093	PASS	DP=63;AF=0.571429;SB=0;DP4=13,14,17,19
```

The position and alleles match. `QUAL` reads `1093`, but the two callers scale `QUAL` differently, so compare `QUAL` between rows of one file and never between two callers. `FILTER` reads `PASS`. `INFO` carries the same raw depth, an [allele frequency](../../GLOSSARY.md#allele-frequency) of `AF=0.571429`, meaning 57 percent of the reads carry `T`, and a [strand bias](../../GLOSSARY.md#strand-bias) score of `SB=0`, meaning no imbalance between strands was found. Its `DP4` counts differ from bcftools' because each caller sets its own base-quality cutoff, the minimum quality a base needs before the caller counts it, so the two callers keep slightly different sets of bases from the same 63 reads.

There is no genotype in the LoFreq row. LoFreq reports how much of the evidence backs `T` and leaves the interpretation to you, while the bcftools `0/1` says how many chromosome copies carry it. A heterozygous position should give about half its reads to each allele, and 0.57 of 63 reads sits well inside the ordinary scatter around one half.

The benchmark calls the position too, with `GT` of `0/1` and a depth of 1,247. That depth pools every sequencing run NIST used, so it will always dwarf a single sample's. Two independent callers and an independent answer key agree, which is what a confident call looks like.

## One copy or two

[Ploidy](../../GLOSSARY.md#ploidy) is the number of copies of each chromosome an organism carries. A person or a macaque is diploid, with two copies of every chromosome except the sex chromosomes in males, one inherited from each parent. At any one position a diploid sample can therefore carry the reference on both copies, the change on one, or the change on both, and nothing in between. That is why the allele frequency of a real variant in a person clusters near 0.5 or near 1, as 0.57 and 0.62 at position 250,527 do.

![Human diploid AF of 0.5 as one of two alleles beside viral AF of 0.5 as half the read evidence](../../assets/illustrations-imagegen/01-foundations/05-variants-and-vcf/allele-frequency-haploid-vs-diploid.png)

A virus has one copy of its genome in each particle, but a sample holds millions of particles, and they need not all be alike. A mixed infection, a virus population that has changed inside one patient, or a wastewater sample pooling many people can carry a change in any share of its genomes, 3 percent or 40 percent as readily as 50 or 100. The mitochondrial genome behaves the same way, since a cell carries hundreds of copies that can differ, and so does a tumour, whose cells are a mixture. In all of these the allele frequency is a continuous measurement rather than a choice between 0.5 and 1.

The two situations call for two styles of variant caller. A [genotype-based](../../GLOSSARY.md#genotype-based-calling) caller such as bcftools or GATK HaplotypeCaller takes the ploidy as given and asks which genotype, `0/0`, `0/1`, or `1/1` for two copies, best explains the reads, then writes that genotype. A [frequency-based](../../GLOSSARY.md#frequency-based-calling) caller such as LoFreq or iVar asks only whether more reads carry the change than sequencing error would explain, and reports the share of reads that do. The HG002 rows above show the difference, since bcftools writes `0/1` and LoFreq writes `AF=0.571429`.

Use the wrong style and the output misleads. A genotype-based caller told a virus has two copies forces a 12 percent minority change into `0/1`, a genotype that means nothing for a virus. A frequency-based caller on a person reports frequencies but no genotype, so it never says whether the person carries one copy or two. LGE's Call Variants dialog sets bcftools' ploidy from the bundle's organism, Diploid for this human slice, and [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) shows the setting.

## What AF means

When a VCF record has `AF` in its `INFO` column, look up the field in the header. A frequency written as a fraction, such as 0.5, is the same as 50%. To know what that percentage refers to, check what the caller or annotation source counted.

| Sense | Where you see it | What it measures | At position 250,527 |
|---|---|---|---|
| Variant allele fraction (read share) | LoFreq reports `AF`. iVar reports `ALT_FREQ`, which LGE stores in the VCF’s sample fields. LGE’s **Minimum Allele Frequency** setting uses read share. | The fraction of counted reads at the site that support the alternate allele | `AF=0.571429` in the LoFreq row |
| Allele frequency in called genotypes | GATK can report it as `AF`. In the bcftools row, divide `AC` by `AN`. | The number of copies of the alternate allele divided by the total number of alleles in called genotypes | `AC=1;AN=2`, so 0.5, in the bcftools row |
| Population allele frequency | A catalogue such as gnomAD. A VCF annotated with those data may label the field `gnomAD_AF`. | The fraction of chromosome copies in the catalogue’s group that carry the allele, among copies with a call at that position | No population annotation |

In the human example, LoFreq reports `T` in 36 of 63 counted reads, or about 57%. The bcftools genotype says `T` is on one of the sample’s two chromosome copies. The two numbers answer different questions about the same site. This manual uses “allele frequency” for the read share unless it specifies a genotype or population frequency.

## FILTER, and the flags callers actually write

The `FILTER` column is the caller's most direct verdict. `PASS` means the row cleared every filter that was applied. A named flag means it failed that filter. A bare `.` means no filter was applied at all, which is not the same as passing.

![Illustrated FILTER examples for a passing row and two flagged rows](../../assets/illustrations-imagegen/01-foundations/05-variants-and-vcf/filter-flag-cartoon.png)

The fixture makes the difference concrete. Every one of the 1,056 rows in the bcftools VCF has `.` in `FILTER`, because a default bcftools run applies no filter and leaves the column for you to judge. Every one of the 862 rows in the LoFreq VCF says `PASS`, because LoFreq applies its filters during the call and writes out only the rows that survive. Read `.` as "not judged", and look at `QUAL` and `DP` yourself. Filtering the bcftools track to `PASS` rows empties it, a lesson [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md) walks through.

Flag names belong to each caller and are declared in each file's header. The LoFreq VCF here declares four.

| Flag | What it means |
|---|---|
| `min_snvqual_73` | The substitution's `QUAL` fell below a threshold LoFreq worked out for this run, and the number in the name is that threshold |
| `min_indelqual_20` | The same test for an insertion or deletion, with a threshold of 20 |
| `min_dp_10` | Fewer than ten reads covered the position |
| `sb_fdr` | The alternate reads were lopsided across the two strands, past a threshold raised to allow for testing many positions at once |

Other callers declare flags of their own, and iVar, the caller for viral amplicon data, is covered in [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md).

A flagged row is not automatically wrong. Reads from an [amplicon](../../GLOSSARY.md#amplicon) protocol, which copies the target in PCR pieces as [Amplicon sequencing](03-amplicon-vs-shotgun.md#amplicon-sequencing) explains, pile up on one strand near every primer. A strand-bias flag on amplicon data therefore often reflects the protocol rather than an error. When a flagged row matters to your question, look at the position in the alignment before you accept or dismiss it.

## Three kinds of filter

The word "filter" names three different mechanisms in LGE, and they differ in what they do to your data. The manual names the one it means each time.

| Mechanism | What it does to the file | Can it be undone | Where it is set |
|---|---|---|---|
| A caller's `FILTER` flag | Marks the row and keeps it | Nothing is lost, the row is still there | By the caller, or afterwards by a [hard filter](../../GLOSSARY.md#hard-filter) such as GATK's |
| LGE's threshold filter | Removes rows below the Minimum Allele Frequency or Minimum Depth from the written track | Only by calling again with other values | The Call Variants dialog, or `--min-af` and `--min-depth` on the command line |
| Table chips and matrix filters | Hide rows on screen | Clear the filter and the rows return | The Variants table and the genotype matrix |

The threshold filter is the one to watch, because it runs by default. After calling with any caller except iVar, LGE keeps only the rows whose allele frequency is at least the Minimum Allele Frequency, 0.05 by default, and whose depth is at least the Minimum Depth, 10 by default, and replaces the caller's file with the result. iVar applies the same two limits while it calls. That is why the `HG002 bcftools` track holds 1,040 rows at 1,038 positions while the fixture's raw bcftools file holds 1,056. The 16 rows the threshold removed include none of the benchmark's positions, so both report the same 954 matches.

## Where a VCF comes from

A VCF is made from a BAM, never straight from the reads. At each reference position the caller builds the pileup, counts the reads backing the reference and each alternate, and applies its thresholds for depth, allele frequency, base quality, and strand bias. Positions that clear them become rows. Three consequences explain most surprises.

First, the same reads can give different VCFs from differently prepared alignments. For amplicon data, setting the primer bases aside changes which bases enter each pileup, as [Primer Trimming an Alignment](../04-alignments/03-primer-trimming.md) shows. Always know which alignment a variant track came from.

Second, the caller's thresholds shape the file directly. Lower the Minimum Allele Frequency from LGE's default of 0.05 to 0.01 and the row count grows, most of the new rows sequencing noise.

Third, two callers on the same alignment will not agree exactly, because their statistical models differ. On this fixture bcftools wrote 1,056 rows at 1,053 positions and LoFreq wrote 862 rows at 861 positions, from the same alignment. Of those positions, 954 of bcftools' and 808 of LoFreq's appear in the benchmark. A position can carry more than one row, one for each alternate allele the caller proposed there. These are matches of position only, not of genotype, and a full accuracy check needs a benchmarking program such as `hap.py`, which LGE does not include. How to run each caller is covered in [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md).

## Which variant-calling route

The right route depends on five properties of your data and question. They are how many copies of the genome the sample carries, whether the library is amplicon or shotgun, whether the reads are short or long, what you want to learn, and how many samples you are calling. The figure sets the choice out as a tree, and the table gives each leaf with the chapter that covers it.

<!-- ILLUSTRATION: variant-calling-routes -->

| Your data and question | Route | Where it is covered |
|---|---|---|
| A VCF someone else made | Import it onto a reference bundle | [Importing Existing VCFs](../05-variants/06-importing-existing-vcfs.md) |
| Which named MHC alleles a macaque carries | MHC allele genotyping, not variant calling | [What Is MHC Genotyping](../09-genotyping/01-what-is-mhc-genotyping.md) |
| The mix of viral lineages in a wastewater or mixed sample | Freyja demixing | [Running Freyja](../06-classification/07-running-freyja.md) |
| Oxford Nanopore reads | Clair3 or Medaka | [Nanopore Variant Calling](../05-variants/04-nanopore-variant-calling.md) |
| A person or macaque, one sample, a first look | bcftools | [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) |
| A person, publishable calls or a cohort | HaplotypeCaller, then joint genotyping | [Reference Files for GATK](../06-human-germline-variants/04-reference-packs.md), the first chapter of Human Germline Variants (Experimental) |
| SARS-CoV-2 amplicon reads | The Viral Recon pipeline | [The Viral Recon Wizard](../04-alignments/05-viral-recon-wizard.md) |
| Another virus sequenced as amplicons | Map, primer-trim, then iVar | [Call the trimmed amplicon track with iVar](../05-variants/01-calling-variants-from-amplicons.md#call-the-trimmed-amplicon-track-with-ivar) |
| Deep shotgun reads from a mixed sample, looking for minority changes | LoFreq | [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) |

Read the rows from the top, and take the first that fits. The MHC row comes early for a reason. The macaque MHC is so variable, and so full of related gene copies, that reads from one animal often cannot be placed on a single reference with confidence. Positional variant calls there are unreliable with any caller, and naming whole catalogued alleles is the route that works. Outside the MHC, bcftools and HaplotypeCaller serve a macaque exactly as they serve a person.

## What good looks like

Four checks settle whether a VCF is worth building on.

First, read the `FILTER` column before you filter on it. A file of all `PASS` and a file of all `.` need different treatment, and only the first has been judged by anything.

Second, check depth at any position you care about. Across this fixture the mean depth is about 45, and position 250,527 sits at 63, comfortably above the mean depth a human genome project aims for, which [Coverage and the coverage track](04-alignment-files.md#coverage-and-the-coverage-track) gives. A position under about 10 reads is too thin for a confident call, which is what LoFreq's `min_dp_10` flag says.

Third, look at the strand split in `DP4` for a call that matters. The 16 and 17 alternate reads at 250,527 are the balance a real change produces. All the alternate support on one strand and none on the other is a question to answer, not a call to accept.

Fourth, know which alignment and which caller produced the file, and which `AF` it writes. LGE keeps a [provenance](../../GLOSSARY.md#provenance) record of how each result was made, which [Provenance and Reproducibility](08-provenance-and-reproducibility.md#reading-the-results) shows how to read.

The first check fails when the `FILTER` column tells you nothing, for example when every row reads `.` as in the bcftools file. Then sort the rows by `QUAL` and look at the spread before anything else. A healthy file has most rows well above 30 and a short tail of low scores. A file that is mostly low scores says the alignment or the depth is the real problem.

## Next

Continue to [Plugin Packs](07-plugin-packs.md) to see how LGE installs the variant callers and the other tools the rest of this manual runs. When you are ready to call variants yourself, [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) makes the alignment and [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) turns it into a VCF.
