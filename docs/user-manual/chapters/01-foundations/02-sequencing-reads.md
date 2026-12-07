---
title: Sequencing Reads
chapter_id: 01-foundations/02-sequencing-reads
audience: bench-scientist
prereqs: [01-foundations/01-what-is-a-genome]
estimated_reading_min: 12
task: Understand FASTQ files, paired-end reads, and Phred quality scores.
tags: [foundations, fastq, reads, illumina, nanopore, phred]
tools: []
entry_points: []
parameters_refs: []
shots: []
illustrations:
  - id: fastq-record-anatomy
    brief: "Cartoon of one FASTQ record showing the four lines: @-prefixed header, the read sequence (ACGT in IBM Plex Mono), the + separator, and the quality string. Each line labelled with what it contains. Use Lungfish Creamsicle for the header line, Deep Ink for sequence and quality."
  - id: paired-end-reads
    brief: "Schematic showing a DNA fragment with sequencer reads coming from both ends inward, labelled 'Read 1 (forward)' and 'Read 2 (reverse complement)'. The two reads do not necessarily overlap in the middle. Use Lungfish Creamsicle for read arrows."
  - id: phred-quality-bar
    brief: "A horizontal bar showing Phred score 0-40, with an example read sequence above and a per-base quality bar below using a single-hue Creamsicle quality ramp (lighter = lower quality). Annotate that Q20 = 1% error, Q30 = 0.1% error."
  - id: platform-read-length-comparison
    brief: "A horizontal scale comparing typical read lengths across platforms: Illumina (~150 bp short bar), PacBio HiFi (~15 kb medium bar), Oxford Nanopore (1-100 kb long variable bar). Use Lungfish Creamsicle for the bars, Deep Ink labels, IBM Plex Mono for length numbers."
glossary_refs: [fastq, read, fragment, mate, read-pair, ploidy, pcr-duplicate, demo-project, paired-end, single-end, interleaved-fastq, phred-score, read-length, insert-size, circular-consensus-sequencing, coverage, depth, n50, sra, variant-caller, simplex-read, duplex-read, fixture, bundle, inspector, read-merging, amplicon, shotgun]
features_refs: []
fixtures_refs: [hg002-chr20, hg002-long-reads]
brand_reviewed: false
lead_approved: false
---

## What it is

A sequencing [read](../../GLOSSARY.md#read) is a sequence of bases inferred from the signals a sequencing instrument records. A [fragment](../../GLOSSARY.md#fragment) is a piece of DNA being sequenced. A read may cover only part of that fragment. A single run can produce millions of reads.

A [FASTQ](../../GLOSSARY.md#fastq) file lists each read’s bases and a quality score for each base. You can open an uncompressed FASTQ in a text editor. In the files we’ll use here, <a href="https://strathprints.strath.ac.uk/90565/1/Cock-etal-2010-The_Sanger-FASTQ-file-format-for-sequences-with-quality-scores.pdf" target="_blank" rel="noopener noreferrer">each read takes four lines</a>, with a name, the sequence, a separator, and one quality character per base. The same layout works for reads from a human sample or reads from SARS-CoV-2. A FASTQ file starts with the first read’s header. To identify the source genome, check the sample records.

We’ll count the reads in a FASTQ file, measure their lengths, and check the quality of the base calls. The examples come from two public [fixtures](../../GLOSSARY.md#fixture). One contains short Illumina reads from a 500,001-base region of human chromosome 20. The other contains Oxford Nanopore and PacBio HiFi reads from the same person’s mitochondrial DNA. We’ll start with one FASTQ record and then look at the reads in Lungfish Genome Explorer (LGE).

## Why you would do this

If a variant call surprises you, look at the reads aligned to that position. Do they agree on the base? How sure was the software about each call? If part of an assembly looks wrong, check how the reads overlap in that region.

Both fixtures come from HG002, a human sample the <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> project uses to benchmark variant calls. Because the same person’s DNA was sequenced on several instruments, we can compare Illumina reads of about 250 bases with long reads around 10,000 bases and see how the quality scores differ.

## Before you start

You can read the examples below without opening LGE or downloading the data. To see the reads in LGE, open the Human Reads [demo project](../../GLOSSARY.md#demo-project) as described in [The Lungfish Genome Explorer Project](06-the-lungfish-project.md#demo-projects). Look for `HG002.chr20.10.0-10.5Mb` for the short reads and `HG002.chrM.ont` for the Nanopore reads.

[Fixture files](06-the-lungfish-project.md#fixture-files) lists the raw files. In the [hg002-chr20 folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20), the short reads are `HG002.chr20.10.0-10.5Mb_R1.fastq.gz` and `HG002.chr20.10.0-10.5Mb_R2.fastq.gz`. The [hg002-long-reads folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-long-reads) lists the long reads. Check each folder’s `README.md` for the source and citation. To bring the files into LGE yourself, see [Importing Sequencing Reads](../03-reads/01-importing-fastq.md).

## The four-line FASTQ record

Here’s the second record in `HG002.chr20.10.0-10.5Mb_R1.fastq.gz`. The sequence and quality string each have 250 characters. Each occupies one line in the file, even if it wraps on your screen.

```
@D00360:94:H2YT5BCXX:1:1101:1582:14700
GTTTAGATTAACACATCTTCTTGATTTTACTTTTTCCTGCATGTACACTCTTGTGTCCAACCCAAGTTTCTGGGGAACACTATGCTGTTTGGGTCCACATTTCCCTGTTTCTCCCTTCCTAGTGGCTCCTCACACAACCCTGGACCAATTGCTCTGACATCAACCTGGTCTCCATCTTGCCTTAAAATGAACAAAGGGGTAAAGATTTAAAAATGAGAATCTTGCTGCTAACTGCTCTGAAGGTATTAAC
+
DDDDDIIIIHIIIHIIIHIHIIIIIIIIIIIIIIIIIIHIEHHHIHIGIIHIGHIIIHIIGIIIIHHIIIIIIHGHFIHHIIIGIIIIIIIIIIIHIHHHHFEHHCHHIIIIIIIHIHIIIIIEHIIGHHHFHCGH@G=HHIIHHHIHHHEHGEHFHIHCHHHH1<<FGHIIIE0<0<<GHIICHFCHEEHHC?CC@C-<</<CC?ECGEEHCHIIFF.DGFH.C@C.B6A@.8@CC@EGHEHCEHF?EA
```

![Four-line FASTQ record anatomy with header, sequence, separator, and quality rows labelled](../../assets/illustrations-imagegen/01-foundations/02-sequencing-reads/fastq-record-anatomy.png)

Line 1 is the **header**. It starts with `@` and gives the read’s name. The seven fields in this Illumina header identify the run and the spot on the instrument’s flow cell where it read the DNA.

| Field in the example | What it names |
|---|---|
| `D00360` | The instrument |
| `94` | The run on that instrument |
| `H2YT5BCXX` | The flow cell, the glass slide the DNA was sequenced on |
| `1` | The lane on that flow cell |
| `1101` | The tile, one imaged patch of the lane |
| `1582` and `14700` | The x and y position of this read’s spot on the tile |

You can use the whole header as a name. In the next section, we’ll use that name to match two reads from the same fragment.

Line 2 is the **sequence**. An N means the software couldn’t confidently assign A, C, G, or T at that position. Even when it assigns one of those four bases, the call can be wrong. The quality score estimates that risk. Count the characters on this line to get the [read length](../../GLOSSARY.md#read-length), 250 bases here.

Line 3 is the **separator**. It starts with `+` and sometimes repeats the read’s name. It marks where the sequence ends and the quality string begins.

Line 4 is the **quality string**. It has the same number of characters as line 2. The first character encodes the score for the first base, the second encodes the score for the second base, and so on. [Phred quality scores](#phred-quality-scores) shows how to read those characters.

Each short-read file in the fixture has 45,574 records. At four lines per record, that’s 182,296 lines in each file. A FASTQ from a full sequencing run can contain tens or hundreds of millions of reads.

### Compressed FASTQ files

FASTQ files often end in `.fastq.gz` or `.fq.gz`. The `.gz` suffix means gzip compressed the text. If you decompress the file, you get back the same text. The two compressed short-read files are about 8.7 MB and 9.3 MB. LGE imports both `.fastq` and `.fastq.gz` directly and compresses the reads it stores. You can import the two fixture files as they are.

## Paired-end reads

In [paired-end](../../GLOSSARY.md#paired-end) sequencing, the instrument reads each DNA fragment from both ends. The two reads make a [read pair](../../GLOSSARY.md#read-pair), and each read is the other's [mate](../../GLOSSARY.md#mate). They start on opposite strands and read toward the middle of the fragment. Depending on how far the reads extend, they can overlap, meet with no bases in common, or leave a gap. To compare the bases where they overlap, put read 2 in the same orientation as read 1. Reverse the order of its bases and swap A with T and C with G. That gives you the reverse complement.

![Paired-end DNA fragment with read 1 and read 2 pointing inward](../../assets/illustrations-imagegen/01-foundations/02-sequencing-reads/paired-end-reads.png)

Mates often come in two FASTQ files. For the chromosome 20 reads, `_R1` and `_R2` tell you which reads are in each file.

```
HG002.chr20.10.0-10.5Mb_R1.fastq.gz   (read 1 of every pair)
HG002.chr20.10.0-10.5Mb_R2.fastq.gz   (read 2 of every pair)
```

Downloads from NCBI’s [Sequence Read Archive](../../GLOSSARY.md#sra), or SRA, may use `_1` and `_2` instead. [How LGE recognizes paired reads](../03-reads/01-importing-fastq.md#how-lge-decides-two-files-are-a-pair) lists the naming patterns LGE accepts. In a matched set, the files have the same number of records, and the first read in R1 goes with the first in R2, the second with the second, and so on. Look at the headers for the second pair in the chromosome 20 files. They match because the reads came from the same fragment. One read is 250 bases long and the other is 249.

```
@D00360:94:H2YT5BCXX:1:1101:1582:14700   (in the R1 file, 250 bases)
@D00360:94:H2YT5BCXX:1:1101:1582:14700   (in the R2 file, 249 bases)
```

If one read fits two places in the genome, where its mate maps can help the mapper choose between them. If both mates show the same change where they overlap, a [variant caller](../../GLOSSARY.md#variant-caller) can count that as support from one fragment.

Keep the two files together and keep the records in order so tools can match the mates. Some tools keep pairs together, while others can leave a read without its mate. Merging combines overlapping mates into one read. [What happens to read pairs](../03-reads/01-importing-fastq.md#which-operations-keep-pairs) gives the details. In [single-end](../../GLOSSARY.md#single-end) sequencing, the instrument reads each fragment from one end. A sample may come in a single FASTQ file.

### Overlapping mates and interleaved files

The [insert size](../../GLOSSARY.md#insert-size) is the length of the DNA fragment without its sequencing adapters. If the two reads cover more bases in total than the fragment contains, the mates overlap. Two 250-base reads overlap on a fragment shorter than 500 bases. After mapping, you can estimate the insert size from where both mates align. If the mates overlap, you can use the length of the overlap to estimate the insert size before mapping, as [Read Processing](../03-reads/08-read-processing.md#merging-the-overlapping-pairs) shows.

An [interleaved FASTQ](../../GLOSSARY.md#interleaved-fastq) keeps the mates in one file. Read 1 is followed immediately by read 2 from the same fragment, then the next pair starts. LGE stores paired reads this way inside one bundle. [Importing Sequencing Reads](../03-reads/01-importing-fastq.md) covers the storage details.

## Phred quality scores

A [Phred score](../../GLOSSARY.md#phred-score) tells you how likely a base call is to be wrong. A score of 20, written Q20, means an <a href="https://pubmed.ncbi.nlm.nih.gov/9521922/" target="_blank" rel="noopener noreferrer">estimated 1 in 100 chance of error</a> for that base. Every 10-point increase divides the estimated chance by ten. At Q30, it’s 1 in 1,000.

| Phred score | Estimated chance of an incorrect base call |
|---|---|
| Q10 | 1 in 10 |
| Q20 | 1 in 100 |
| Q30 | 1 in 1,000 |
| Q40 | 1 in 10,000 |

Q20 is a common trimming threshold. For Illumina data, one measure of a run’s quality is the percentage of bases at Q30 or higher. The formula is `Q = -10 * log10(P)`, where P is the estimated probability of error. If P is 0.001, Q is 30.

![Phred quality scale from Q0 to Q40 with Q20 and Q30 error-rate annotations](../../assets/illustrations-imagegen/01-foundations/02-sequencing-reads/phred-quality-bar.png)

### Decoding the quality characters

The FASTQ record above uses Phred+33. Each printed character has a number in ASCII, a standard that assigns numbers to letters, digits, and punctuation. Subtract 33 from that number to get the Phred score. For example, the ASCII number for `A` is 65, so `A` in the quality string means Q32. The same subtraction gives you Q0 for `!` (33), Q20 for `5` (53), Q30 for `?` (63), and Q40 for `I` (73).

Go back to the chromosome 20 FASTQ record. Its quality line starts with `DDDDD`. Subtract 33 from the ASCII number for `D`, 68, and you get Q35 for each of the first five bases. That’s an estimated error rate of about 1 in 3,000 at that score. The four `I` characters that follow mark bases at Q40. Near the end of the read, `.` (Q13) and `6` (Q21) mark bases with lower scores. Quality often drops near the end of an Illumina read. Trimming can remove that low-quality tail.

LGE decodes the characters and summarizes the scores. The same Phred score represents the same estimated chance of error on any platform, though instruments can differ in the scores they report and how closely those estimates match the errors you observe.

## Read length and platform differences

A mapper built for 250-base reads may struggle with a 40,000-base read. Read length and reported quality both depend on the sequencing platform. The ranges below are approximate. For Illumina, the run sets the read length and trimming can shorten individual reads. In the table, bp stands for base pairs and 1 kb is 1,000 bp.

| Platform | Typical read length | Typical accuracy |
|---|---|---|
| Illumina (MiSeq, NextSeq, NovaSeq) | 75 to 300 bp, fixed per run | Q30 to Q40 |
| Oxford Nanopore (MinION, PromethION) | 200 bp to over 100 kb, highly variable | Q12 to Q20 simplex, Q30 and above duplex |
| PacBio HiFi | 10 to 25 kb | Q30 and above |
| Ion Torrent | 200 to 400 bp | Q20 to Q30 |

A [simplex](../../GLOSSARY.md#simplex-read) nanopore read comes from one strand of a DNA molecule. A [duplex](../../GLOSSARY.md#duplex-read) read combines signals from both strands of the same molecule. The extra information can improve the base calls.

![Log-scale comparison of Illumina, PacBio HiFi, and Oxford Nanopore read lengths](../../assets/illustrations-imagegen/01-foundations/02-sequencing-reads/platform-read-length-comparison.png)

The human mitochondrial reference is 16,569 bases long. A 250-base Illumina read is about 1.5% of that length. A 10,000-base nanopore read is about 60% as long.

### A nanopore read

The HG002 long-read data include 950 Oxford Nanopore reads. Here is the header of the third read and the first 60 characters of its sequence and quality lines.

```
@0b3c8fbc-4b82-45d9-9805-ac77b873001a
TGTTGTACTTCGTTCAGTTACGTATTGCTGTGTAGCGGTGAAAAGTGGTTGGTTTAGACG
+
('5;AO'";eD2*b5+>$S<A<J1{S=*Q4\E=sP;=U?12XD?@O(?@e"26_KSUWF2
```

The header gives the read a single identifier. In the quality line, the first character, `(`, is ASCII 40. Subtract 33 to get Q7, an estimated chance of error of about one in five for that base.

The full read is 16,303 bases long, about 98% of the length of the mitochondrial genome. The nanopore reads in this set range from 263 to 39,647 bases. If you average the estimated error probabilities for all the bases and convert that average back to a Phred score, you get Q7.9. The read length [N50](../../GLOSSARY.md#n50) is 10,615 bases. Reads that long or longer account for at least half of all the bases in the set.

This data set comes from a 2020 nanopore run. When you check a run of your own, compare it with the quality range expected for that instrument, chemistry, and basecaller, the software that turns instrument signals into bases.

### A HiFi read

The HG002 long-read data also include 363 PacBio HiFi reads. Here is the third, shortened in the same way.

```
@m64011_190830_220126/18416252/ccs
ATACCAAATGCATGGAGAGCTCCCGTGAGTGGTTAATAGGGTGATAGACCTGTGATCCAT
+
~qrT~N~~}~~~~N~~~~~~~>~~~~~~~~\~X~|~~~X~~~}~~~~~t~~~~~~~[~~~
```

The `ccs` in the header stands for [circular consensus sequencing](../../GLOSSARY.md#circular-consensus-sequencing). The instrument makes several passes around the same circular template. The software combines those passes into one consensus sequence. Many bases in this example have the quality character `~`. Its ASCII value is 126. Subtract 33 to get Q93, the highest score a printable Phred+33 character can represent.

This read is 16,565 bases long. Across the HiFi set, 97.6% of bases score Q30 or higher. Averaging the estimated error probabilities and converting back to Phred gives Q29 for the full set. Bases with low scores contribute more to that average than the string of Q93s above might suggest. The read length N50 is 13,663 bases.

## Know your reads before you choose a tool

Look for the platform, read length, and library preparation in the sequencing provider’s report or the archive record. For paired-end data, check whether you have both mates or reads that have already been merged. For variant analysis, check the ploidy of the sequence you’re studying and which reference you’ll use.

| Fact | The usual answers | Why it matters |
|---|---|---|
| Platform | Illumina, Oxford Nanopore, or PacBio HiFi | Tools may be designed for short or long reads |
| Read length | About 75 to 300 bases for short reads, thousands for long reads | Some trimmers and mappers suit one length range only |
| Single, paired, or merged | One read per fragment, two mates, or mates already joined into one read | Pair information can help place reads, and a merged read replaces its two mates |
| Amplicon or shotgun | Selected regions copied by PCR, or DNA sampled across the genome | Primer sequences and duplicate reads can mean different things in the two types of library |
| Haploid or diploid | One or two sets of chromosomes | Guides how the variant caller interprets the fraction of reads that support a variant |
| A reference for the organism | An assembly such as GRCh38 for human or Mmul_10 for rhesus macaque, or none | A suitable reference lets you map reads, and assembly is an option when no suitable reference exists |

**Platform and read length.** An Illumina header can include the flow cell, lane, and tile. Both Oxford Nanopore and PacBio can produce reads thousands of bases long. LGE looks for recognizable header patterns on import. If the reads have been renamed, check the provider’s report or archive record. See [How LGE infers the sequencing platform](../03-reads/01-importing-fastq.md#how-lge-decides-the-platform).

**Single, paired, or merged.** For a paired-end run, you may get two files or one interleaved file. See [Paired-end reads](#paired-end-reads). If your provider joined overlapping mates, you may get [merged reads](../../GLOSSARY.md#read-merging) and separate files for pairs that could not be joined.

**Amplicon or shotgun.** An [amplicon](../../GLOSSARY.md#amplicon) library uses primers to copy selected regions by PCR. A [shotgun](../../GLOSSARY.md#shotgun) library samples fragments across the genome. If PCR copies one original shotgun fragment and several of those copies are sequenced, they produce [duplicate reads](../../GLOSSARY.md#pcr-duplicate). Marking duplicates lets you count the evidence from that fragment once. In an amplicon library, separate molecules can produce reads that start at the same primer. See [Alignment Quality](../04-alignments/04-alignment-quality.md). Look up the library strategy in the archive record, where you may see AMPLICON or WGS for whole-genome sequencing. The FASTQ has no field for the library strategy. See [How to tell which prep your sample had](03-amplicon-vs-shotgun.md#how-to-tell-which-prep-your-sample-had).

**Haploid or diploid.** [Ploidy](../../GLOSSARY.md#ploidy) is the number of sets of chromosomes. Humans and macaques usually have two copies of each autosome. An autosomal variant can be on one copy or both. A human cell also carries many copies of its mitochondrial genome, and those copies can differ from one another. The fraction of reads with a mitochondrial variant can vary with the fraction of molecules that carry it. [One copy or two](05-variants-and-vcf.md#one-copy-or-two) explains how that affects the choice of variant caller.

**A reference for the organism.** To look up a reference, search NCBI in Genome mode as shown in [Downloading from NCBI](../02-sequences/02-downloading-from-ncbi.md). With a suitable reference, you can map reads and see where they align. To build a sequence from reads without a reference, see [When to Assemble](../07-assembly/01-when-to-assemble.md).

The LGE Inspector and summary cards show read counts, lengths, and quality scores. The same read display applies to human and SARS-CoV-2 FASTQ records. See [Quality Control for Reads](../03-reads/03-quality-control.md).

## What good looks like

Check the read count against the size of the region you’re studying. The chromosome 20 example has 45,574 pairs for a 500,001-base region. The same number of reads spread across the whole human genome would leave most positions without any reads. See [Coverage and the coverage track](04-alignment-files.md#coverage-and-the-coverage-track).

Compare the read lengths with the run report. In the chromosome 20 example, read 1 averages 248.6 bases and 90.8% of reads are 249 or 250 bases. A few reads are much shorter. Trimming can account for short reads, so check how the reads were processed before import.

Check the quality scores by position along the read. An Illumina read can stay near Q30 through most of its length and drop near the end. If most bases in an Illumina run score below Q20, ask the sequencing provider to check the run. For nanopore and HiFi, use the expected range for that run’s platform and chemistry.

After mapping, check [depth](../../GLOSSARY.md#depth), or [coverage](../../GLOSSARY.md#coverage) depth, at the positions you want to interpret. Depth is the number of reads that cover a reference position. It helps you judge how much evidence supports a variant call. See [Coverage and the coverage track](04-alignment-files.md#coverage-and-the-coverage-track).

If a run differs from what you expected, ask your sequencing provider how many reads passed filtering and what quality scores they expected. For paired-end reads, ask about the expected insert size too.

## Next

Continue to [Amplicons and Shotgun Sequencing](03-amplicon-vs-shotgun.md) to see how library preparation changes the reads you get. See [The order of read preparation](../03-reads/01-importing-fastq.md#the-order-of-read-preparation) for when to check quality and trim reads before mapping.
