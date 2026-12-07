---
title: Reference Files for GATK
chapter_id: 06-human-germline-variants/04-reference-packs
audience: power-user
prereqs: [01-foundations/05-variants-and-vcf, 01-foundations/07-plugin-packs, 04-alignments/01-mapping-reads-to-a-reference]
estimated_reading_min: 13
task: Map the GIAB trio for the GATK part, build the companion files GATK germline commands need beside a reference FASTA, and run base quality score recalibration.
tags: [gatk, reference, known-sites, bqsr, sequence-dictionary, plugin-pack]
tools: [gatk, samtools, bcftools]
parameters_refs: []
entry_points:
  - "GUI: Plugin Manager > GATK Core (needs Show Experimental Features)"
  - "CLI: lungfish-cli gatk bqsr --reference <fasta> --bam <bam> --known-sites <vcf> --recal-table <table> --output <bam>"
shots:
  - id: plugin-manager-gatk-packs
    caption: "The Plugin Manager Packs tab with experimental features shown, listing the GATK Core and Variant Phasing cards under Variant Calling with their size estimates and install buttons."
illustrations:
  - id: gatk-pipeline-and-gvcf
    brief: "Two panels. Top, the GATK germline pipeline as a left-to-right chain of boxes: reads, map (minimap2 in LGE), mark duplicates, base quality score recalibration (BQSR), HaplotypeCaller in GVCF mode (one box per sample, three stacked for HG002, HG003, HG004), joint genotyping (the three joining into one), hard filter, metrics. Under each box the chapter that covers it: Reference Files for GATK under BQSR, HaplotypeCaller, Joint Genotyping, Filtering, Selecting, and Metrics. Mark duplicates and BQSR drawn with a dashed outline labelled 'optional on this slice'. Bottom, a VCF beside a GVCF for the same 12 positions of one sample: the VCF shows only two rows (the variant positions), the GVCF shows the same two variant rows plus reference blocks drawn as long bars covering the matching stretches, each labelled with its minimum genotype quality. Deep Ink boxes and text, Creamsicle for the variant rows, Warm Grey for the reference blocks."
glossary_refs: [bai, bam, bgzip, bqsr, checksum, dbsnp, fai, fasta, germline, gvcf, indel, interval-list, known-sites, phred-score, picard, plugin-pack, provenance, provenance-sidecar, read-group, recalibration-table, reference-genome, sequence-dictionary, snv, tabix, vcf, joint-genotyping, experimental-features, terminal]
features_refs: [variants.gatk-germline]
fixtures_refs: [hg002-chr20, giab-trio-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

GATK, the Broad Institute's <a href="https://gatk.broadinstitute.org/hc/en-us" target="_blank" rel="noopener noreferrer">Genome Analysis Toolkit</a>, is a collection of programs for calling and refining [germline](../../GLOSSARY.md#germline) variants. These are variants that can be passed from parent to child. This part of the manual uses GATK on human samples. A [reference genome](../../GLOSSARY.md#reference-genome) supplies the sequence and coordinates used to report variants. GATK needs companion files alongside the reference [FASTA](../../GLOSSARY.md#fasta), and some steps also use a catalogue of known human variants. This chapter calls that collection a reference pack. You’ll prepare the files and use them to recalibrate base quality scores in an alignment.

Lungfish Genome Explorer (LGE) indexes the FASTA when it builds a reference bundle. For this GATK workflow, you prepare the companion files, including the sequence dictionary, once per reference. GATK finds the index and dictionary by their filenames when you give it the reference FASTA. Each `gatk` command takes the paths for the files it uses. Write the download address and date of each file into a plain text note beside the reference, so you can say later where it came from.

The FASTA index and the sequence dictionary both list the names and lengths of the reference sequences. These sequences are called contigs. A contig can be a whole chromosome or a shorter sequence. The index tells software where to find each contig’s bases in the FASTA. The dictionary records which sequences belong to the reference and in what order.

| File | What it is | Needed by |
|---|---|---|
| `<fasta>.fai` | The FASTA index | Most GATK steps that read the reference FASTA |
| `<stem>.dict` | The sequence dictionary | Most GATK steps that read the reference FASTA |
| `<known>.vcf.gz` and `.tbi` | Compressed VCFs of known variants and their tabix indexes | Base quality score recalibration, and the metrics step |
| `<regions>.bed` | A BED file that lists intervals by reference sequence, start, and end | Any step you want confined to part of the genome |

### The GATK germline workflow {#the-gatk-pipeline}

This part follows the GATK workflow for human germline short reads, one chapter at a time. Reads are mapped to the reference and duplicate reads are marked. Base quality score recalibration corrects the per-base quality scores, as this chapter shows. HaplotypeCaller then calls each sample on its own, writing either an ordinary [VCF](../../GLOSSARY.md#vcf) or a [GVCF](../../GLOSSARY.md#gvcf), a VCF that also records confidence at positions where the caller reports no variant. [Joint genotyping](../../GLOSSARY.md#joint-genotyping) uses the GVCFs to call genotypes across the samples, and a hard filter and a set of summary metrics finish the call set.

<!-- ILLUSTRATION: gatk-pipeline-and-gvcf -->

| Step | Where this manual covers it |
|---|---|
| Map the reads | [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md), and the mapping commands below |
| Mark duplicates | [Alignment Quality](../04-alignments/04-alignment-quality.md) |
| Recalibrate base qualities | This chapter |
| Call each sample | [HaplotypeCaller](01-haplotype-caller.md) |
| Genotype the samples together | [Joint Genotyping](02-joint-genotyping.md) |
| Filter and summarise | [Filtering, Selecting, and Summarising Variant Calls](03-filtering-selecting-and-metrics.md) |

The running example skips duplicate marking and recalibration before calling. It uses a small region of chromosome 20 and reads from a PCR-free library, prepared without a PCR step to copy the fragments. As [Reading the results](#reading-the-results) shows, recalibration changed the total by one row in roughly a thousand calls. The full workflow above includes both steps.

The whole part is experimental, meaning the GATK packs are still being tested and may change between releases, as [Experimental packs and features](../01-foundations/07-plugin-packs.md#experimental-packs-and-features) explains.

## Why you would do this

The step that shows why the reference files matter is [BQSR](../../GLOSSARY.md#bqsr), base quality score recalibration. A [Phred score](../../GLOSSARY.md#phred-score) expresses the estimated probability that a base call is wrong. A score of 20 corresponds to a 1-in-100 chance of error, and 30 corresponds to 1 in 1,000. The instrument can report scores that run high or low depending on the machine, the run, the position along the read, and the neighbouring bases. BQSR estimates those differences and adjusts the scores.

A read can differ from the reference because of a sequencing error or because the sample really carries a different base. A human genome differs from the reference at millions of positions. The known-sites catalogue tells GATK which positions to set aside when it estimates the error rate from the remaining mismatches.

The reference FASTA, known-sites VCFs, and [BAM](../../GLOSSARY.md#bam) need to use the same reference coordinates. The same base can have different coordinates in GRCh37 and GRCh38. GATK checks contig names and lengths and can stop when they disagree. This chapter uses reads from HG002 mapped to a 500-kilobase region of chromosome 20. One run deliberately uses an incompatible file so you can see what that error looks like.

## Before you start

You’ll use Terminal, the macOS app for typing commands. [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block) explains how to read the examples below. LGE includes `lungfish-cli`. [Finding the program](../appendices/cli-reference.md#finding-the-program) shows where it is and how to run it.

Open **Human Mapping and Variants** from **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. The demo already has three read bundles from the <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> Ashkenazi trio. The son and his parents were sequenced many times with different methods, giving the project an independent benchmark for each person. Under `Imports/`, look for `HG002.chr20.10.0-10.5Mb` for the son, `HG003.chr20.10.0-10.5Mb` for the father, and `HG004.chr20.10.0-10.5Mb` for the mother. The reads all come from the same 500,001-base region of chromosome 20. The demo includes the reference bundle under `Reference Sequences/`. The FASTA and its index, along with the HG002 benchmark VCF and its index, are in `Practice Data/hg002-chr20/`. The parents’ benchmark VCFs and indexes are in `Practice Data/giab-trio-chr20/`. The [hg002-chr20](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20) and [giab-trio-chr20](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/giab-trio-chr20) fixture folders describe where the files came from, as [Fixture files](../01-foundations/06-the-lungfish-project.md#fixture-files) explains.

The **GATK Core** pack is experimental, so turn experimental features on first, as [Experimental packs and features](../01-foundations/07-plugin-packs.md#experimental-packs-and-features) shows. Then install the `gatk-core` [plugin pack](../../GLOSSARY.md#plugin-pack), a themed group of tools LGE installs on request, from the Plugin Manager, as [Plugin Packs](../01-foundations/07-plugin-packs.md#procedure) shows. Its card sits under Variant Calling, beside the Variant Phasing card, which only [HaplotypeCaller](01-haplotype-caller.md) needs. Install from the Plugin Manager rather than the command line, whose installer does not list experimental packs. The `lungfish-cli` inside the app uses the same tool folder as the app, so one install serves both.

<!-- SHOT: plugin-manager-gatk-packs -->

You’ll also need the **Read Mapping** pack for minimap2. The GATK Core pack puts GATK 4.6.2.0 under `conda/envs/gatk-core` in the storage folder [Where LGE keeps its tools](../01-foundations/06-the-lungfish-project.md#where-lge-keeps-its-tools) describes. `samtools` and `bcftools` sit beside it, installed with the Required Setup pack. The shell is the program in Terminal that reads your commands. It looks up program names along its search path. A full path tells it to run the copy in LGE’s storage folder. The first lines below save the paths as shell variables, which let you refer to them by shorter names while the window stays open.

Map the three samples from the command line, so each alignment carries the short sample name GATK will write into every VCF. The window's mapping dialog gives the same result, as [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) shows, except that its read group sample defaults to the read bundle's full name, `HG002.chr20.10.0-10.5Mb`, unless you change **Sample (--rg-sm)** under **Read Group**. A BAM header uses a [read group](../../GLOSSARY.md#read-group), labeled `@RG`, to identify the sample and library. The last commands gather the exercise files in one working folder.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants.lungfish"
TOOLS="$HOME/.lungfish-stable/conda/envs"   # a Preview copy uses $HOME/.lungfish/conda/envs
GATK="$TOOLS/gatk-core/bin/gatk"
SAMTOOLS="$TOOLS/samtools/bin/samtools"
BCFTOOLS="$TOOLS/bcftools/bin/bcftools"

# Map the son, the father, and the mother, one result folder each
for SAMPLE in HG002 HG003 HG004; do
  lungfish-cli map "$PROJECT/Imports/$SAMPLE.chr20.10.0-10.5Mb.lungfishfastq/$SAMPLE.chr20.10.0-10.5Mb.fastq.gz" \
    --reference "$PROJECT/Reference Sequences/GRCh38.chr20.10.0-10.5Mb.lungfishref/genome/sequence.fa.gz" \
    --mapper minimap2 --preset sr --project "$PROJECT" \
    --sample-name "$SAMPLE" --track-name "$SAMPLE minimap2"
done

# One working folder for the whole part
mkdir -p "$HOME/Documents/LGE GATK"
cd "$HOME/Documents/LGE GATK"
cp "$PROJECT/Practice Data/hg002-chr20/"* "$PROJECT/Practice Data/giab-trio-chr20/"* .
cp "$PROJECT"/Analyses/minimap2-*/HG00?.sorted.bam* .
```

The `for` loop runs the indented command once for each family member, substituting that sample’s name for `$SAMPLE`. Each run lands in its own `Analyses/minimap2-<timestamp>` folder, with the alignment attached as a track named `HG002 minimap2`, `HG003 minimap2`, or `HG004 minimap2` to the reference bundle inside the mapping result, as [Where results land](../01-foundations/06-the-lungfish-project.md#where-results-land) describes. The same BAM also sits at the top of each result folder, named after its sample, `HG002.sorted.bam` and so on, which is what the last line copies. On the recorded run the three mappings placed 90,935 of HG002's 91,148 reads, 81,369 of HG003's 81,594, and 89,489 of HG004's 89,712, each above 99.7 percent, in five to eight seconds each.

Run every later command in this part from `LGE GATK`, and in a new Terminal window set the five variables again first.

## Procedure

Prepare the reference index, sequence dictionary, and known-sites VCF before recalibrating. Use the BED file only if you want to restrict the run to an interval.

### Index the reference with samtools

The [FAI](../../GLOSSARY.md#fai) is a small text index named `<fasta>.fai`. It records where each sequence begins in the FASTA so GATK can read a region directly.

Build it with `samtools faidx`. The demo project already ships one, and rebuilding it gives an identical file.

```bash
"$SAMTOOLS" faidx GRCh38.chr20.10.0-10.5Mb.fasta
```

The command prints nothing when it succeeds, so confirm it with `cat GRCh38.chr20.10.0-10.5Mb.fasta.fai`, which prints the index's one line.

For this FASTA, the index has one line with five fields separated by tabs.

| Field | Value on the fixture | What it is |
|---|---|---|
| 1 | `chr20_10.0-10.5Mb` | The sequence name |
| 2 | `500001` | Its length in bases |
| 3 | `19` | The byte offset where its bases begin |
| 4 | `50` | Bases per line |
| 5 | `51` | Bytes per line, counting the line ending |

The reference FASTA contains only the chromosome 20 region used in this exercise. The slice covers GRCh38 chromosome 20 positions 10,000,000 through 10,500,000, including both endpoints. It starts at position 1 in the exercise FASTA and has 500,001 bases. GATK checks against that length. Without the index, GATK stops before reading any data, with a message naming the missing file.

```text
A USER ERROR has occurred: Fasta index file file:///.../GRCh38.chr20.10.0-10.5Mb.fasta.fai
for reference file:///.../GRCh38.chr20.10.0-10.5Mb.fasta does not exist.
```

### Build the sequence dictionary {#the-sequence-dictionary}

A [sequence dictionary](../../GLOSSARY.md#sequence-dictionary), named `<stem>.dict`, lists each contig, its length, and a [checksum](../../GLOSSARY.md#checksum) computed from its bases. The checksum changes if the bases change. GATK checks the reference information in the BAM and VCF against the dictionary before it starts.

The two companions are named differently. The index appends `.fai` to the whole file name, and the dictionary replaces the `.fasta` ending. So `GRCh38.chr20.10.0-10.5Mb.fasta` needs `GRCh38.chr20.10.0-10.5Mb.fasta.fai` and `GRCh38.chr20.10.0-10.5Mb.dict` beside it. A dictionary named the other way sits in the folder and is never found.

Build it once with `CreateSequenceDictionary`, from [Picard](../../GLOSSARY.md#picard), a toolkit that ships inside GATK, and read the result with `cat GRCh38.chr20.10.0-10.5Mb.dict`.

```bash
"$GATK" CreateSequenceDictionary -R GRCh38.chr20.10.0-10.5Mb.fasta
```

For the exercise reference, expect two lines. The `@HD` line gives the version, and the `@SQ` line describes the single contig. On the `@SQ` line, look for the name `SN:chr20_10.0-10.5Mb` and the length `LN:500001`. The `M5` checksum, `0bffe5f36c15cdb7069b96a1d4e4a0ef`, is computed from the bases and matches on any machine. The `UR` field holds the path the FASTA had when you built the dictionary, so it differs between machines, and so does the file's size by a few bytes. A first GATK run without a dictionary fails.

```text
A USER ERROR has occurred: Fasta dict file file:///.../GRCh38.chr20.10.0-10.5Mb.dict
for reference file:///.../GRCh38.chr20.10.0-10.5Mb.fasta does not exist.
```

LGE never creates this file, from the command line or from the Call Variants dialog. The dialog reads its reference from a bundle, which carries no `.dict`, so [HaplotypeCaller](01-haplotype-caller.md#before-you-start) shows how to build one inside the bundle for that route.

### Prepare the HG002 benchmark as a known-sites VCF {#known-sites}

[Known sites](../../GLOSSARY.md#known-sites) reach GATK as [bgzip](../../GLOSSARY.md#bgzip)-compressed VCF files, one per resource, each with a [tabix](../../GLOSSARY.md#tabix) index named `<file>.vcf.gz.tbi` beside it. Bgzip writes the file in independently compressed blocks, so an indexed reader can jump straight to a position. A file compressed with ordinary gzip has the same `.gz` ending and will not work.

In real human work the two standard resources are [dbSNP](../../GLOSSARY.md#dbsnp), NCBI's catalogue of known human variants, and the Mills and 1000 Genomes indel set, a curated list of common insertions and deletions, which exists because dbSNP covers single-base changes far better than indels. The Broad Institute publishes both in its public GATK resource bundle. dbSNP is large, so plan the download. LGE does not fetch either.

This exercise uses the HG002 benchmark VCF as a stand-in for a known-sites catalogue. It contains 961 benchmark calls in the regions the benchmark covers. Those positions play the same role as a catalogue of known sites during recalibration, marking places with evidence of a difference from the reference. This exercise shows how to prepare the files and run recalibration with a benchmark from the same sample. Results for other projects will depend on the known-sites catalogue they use.

1. Point `--known-sites` at the benchmark as it ships and run the recalibration once. The run fails, and the failure is worth meeting once.

    ```bash
    lungfish-cli gatk bqsr \
      --reference GRCh38.chr20.10.0-10.5Mb.fasta \
      --bam HG002.sorted.bam \
      --known-sites HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz \
      --recal-table fails.recal.table \
      --output fails.bam \
      --execute
    ```

    ```text
    A USER ERROR has occurred: Input files reference and features have incompatible contigs:
    Found contigs with the same name but different lengths:
      contig reference = chr20_10.0-10.5Mb / 500001
      contig features = chr20_10.0-10.5Mb / 64444167.
    ```

    GATK calls the VCF the "features" file. GATK found the same contig name with two lengths. The benchmark VCF header still gives the full chromosome 20 length of 64,444,167 bases. The reference FASTA for the exercise gives 500,001 bases. This is the most common reason a known-sites file is rejected.

2. Rewrite the VCF's header from the reference index with `bcftools reheader --fai`, which leaves the records alone, then rebuild the index, which `-f` overwrites in place.

    ```bash
    "$BCFTOOLS" reheader --fai GRCh38.chr20.10.0-10.5Mb.fasta.fai \
      -o known-sites.vcf.gz HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz
    "$BCFTOOLS" index --tbi -f known-sites.vcf.gz
    ```

That leaves `known-sites.vcf.gz` with one contig line of the right length and all 961 records, 809 [SNVs](../../GLOSSARY.md#snv), single-base changes, and 152 [indels](../../GLOSSARY.md#indel), insertions or deletions. Real work passes dbSNP and the Mills set as two separate `--known-sites` options on one command, since the option may be repeated.

Drop the `.tbi` and GATK stops again, naming its own remedy. Either the `bcftools index` line above or `"$GATK" IndexFeatureFile -I known-sites.vcf.gz` writes it.

```text
A USER ERROR has occurred: An index is required but was not found for file
/.../known-sites.vcf.gz. Support for unindexed block-compressed files has been
temporarily disabled. Try running IndexFeatureFile on the input.
```

### Write a BED interval file (optional) {#write-an-interval-list-if-you-need-one}

The BED file is optional. The `--intervals` option accepts an [interval list](../../GLOSSARY.md#interval-list) that limits the run to the regions you name. Here we use BED, with one tab-separated line per region giving the contig, start, and end. The example below picks the first 100 kilobases within the 500,001-base exercise reference.

```text
chr20_10.0-10.5Mb	0	100000
```

BED counts from zero and excludes the end coordinate. This line starts at the first base of the slice and spans 100,000 bases. In LGE’s one-based coordinates, that’s positions 1 through 100,000 of `chr20_10.0-10.5Mb`. Make the file in a plain text editor. In TextEdit, choose **Format > Make Plain Text** first, and when saving, name it with the `.bed` ending and untick the option to add `.txt`. A word processor turns tabs into layout and gives a file GATK cannot read.

An interval list earns its place in two cases. Exome and targeted-panel experiments sequence only part of the genome, the protein-coding portion or a chosen list of genes, so working outside the captured regions wastes time on positions with no data. And restricting any run to one region turns a long job into a quick one while you check that a command is right. `bqsr` passes `--intervals` to both of its GATK programs, so the measuring step and the applying step see the same region.

### Recalibrate base qualities with BQSR

`bqsr` is two GATK programs in order. `BaseRecalibrator` reads the BAM and the known sites and writes a [recalibration table](../../GLOSSARY.md#recalibration-table), and `ApplyBQSR` reads the BAM and that table and writes a corrected BAM.

1. Preview the two commands. Without `--execute` the command prints them and changes nothing on disk.

    ```bash
    lungfish-cli gatk bqsr \
      --reference GRCh38.chr20.10.0-10.5Mb.fasta \
      --bam HG002.sorted.bam \
      --known-sites known-sites.vcf.gz \
      --recal-table HG002.recal.table \
      --output HG002.bqsr.bam
    ```

2. Run the same command with `--execute` added as its last line. It writes the table, the recalibrated BAM, its index, and a [provenance sidecar](../../GLOSSARY.md#provenance-sidecar), a hidden file beside the results that records exactly what ran.
3. List the outputs with `ls -l HG002.recal.table HG002.bqsr.bam HG002.bqsr.bai`.

## Settings

`bqsr` has no window, so its flags are its settings. Every flag is listed under [Calling variants](../appendices/cli-reference.md#calling-variants) in the CLI Reference.

**Known sites.** Names a bgzip-compressed, indexed VCF of known variant positions for GATK to set aside before counting errors. There is no default, and the flag may be repeated, once per resource. Pass dbSNP and the Mills indel set in real human work. On the command line this is `--known-sites`.

**Recalibration table.** Names the table the first program writes and the second reads. There is no default. Give each sample its own. On the command line this is `--recal-table`.

**Create output BAM index.** Writes a `.bai` index beside the recalibrated BAM. The default is `true`, which LGE passes to `ApplyBQSR` for you. Set it to `false` only when you will index the result yourself. On the command line this is `--create-output-bam-index`.

**Intervals.** Confines both GATK programs to the regions in an interval list. The default is empty, so the whole reference is used. Set it for exome or panel data, or to test a command quickly. On the command line this is `--intervals`.

**Extra args.** Passes text straight to both GATK programs without LGE checking it. The default is empty, which is right for almost every run. Use it for a GATK option LGE does not offer, such as `--extra-args "--verbosity DEBUG"`, and read the preview to see where it landed. On the command line this is `--extra-args`.

## Reading the results

On success, the command prints "GATK execution completed with exit code 0." The next line begins with **Provenance** and gives the path to the run’s sidecar. The recorded HG002 run took about 25 seconds. The recalibration table was about 1.2 MB, and the recalibrated BAM was about 17 MB.

The recalibrated BAM’s companion index is `HG002.bqsr.bai`. For this output, GATK replaces the `.bam` extension rather than appending to it. [The index, and why it travels with the BAM](../01-foundations/04-alignment-files.md#the-index-and-why-it-travels-with-the-bam) shows the other naming convention in `HG002.sorted.bam.bai`, where `.bam` stays in the index name.

Open the table in a plain text editor. The first block, headed "Recalibration argument collection values used in this run", lists the settings. Its `run_without_dbsnp false` entry gives the recorded value of that option. The provenance record identifies the known-sites files used by this run.

In the recorded HaplotypeCaller comparison on this reference region, the original BAM produced 1,026 rows and the recalibrated BAM produced 1,025. The two call sets shared 1,024 positions. The original calls matched 950 positions in the HG002 benchmark, and the recalibrated calls matched 949. This comparison used the HG002 benchmark as its known-sites input. The two call sets were nearly the same in this reference region. That is why the chapters that follow call the unrecalibrated alignment, the track the Call Variants dialog sees. On a real project, with a different instrument run and a public catalogue as known sites, check the effect rather than assume it.

LGE writes a [provenance](../../GLOSSARY.md#provenance) record beside every result. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows how to read it. When GATK returns a failure exit code, the record reports a failed status and the exit code. The step’s `stderr` field contains the messages captured from GATK’s error stream. The error messages quoted in this chapter came from there, and reading it is faster than rerunning the command.

The same reference files serve the metrics step, which counts a call set against a known-sites file, as [Cohort and per-sample metrics](03-filtering-selecting-and-metrics.md#the-metrics-files) explains.

## What good looks like

Before you trust a reference folder, check four things.

1. The `.fai` index and `.dict` sequence dictionary both sit beside the FASTA. They should agree on the contig length. In the fixture it is 500,001 bases.
2. Every known-sites VCF has its `.tbi` index beside it.
3. Every known-sites VCF declares that same contig length in its header.
4. Every BAM carries a read group.

These commands cover all four.

```bash
ls -l GRCh38.chr20.10.0-10.5Mb.fasta.fai GRCh38.chr20.10.0-10.5Mb.dict known-sites.vcf.gz.tbi
"$BCFTOOLS" view -h known-sites.vcf.gz | grep '##contig'
"$SAMTOOLS" view -H HG002.sorted.bam | grep '@RG'
```

The last prints one `@RG` line, and the part that matters is `SM:HG002`, the sample name GATK writes into the VCF. If it prints nothing, the BAM has no read group and GATK will refuse it. Remap the reads in LGE, whose mapper writes one, rather than adding it by hand.

## On the command line

The whole chapter after the mapping, from a FASTA with no companions to a recalibrated BAM, is one block. Run it from `LGE GATK` with the variables from [Before you start](#before-you-start) set. Every flag of the `gatk` commands is listed under [Calling variants](../appendices/cli-reference.md#calling-variants) in the CLI Reference.

```bash
"$SAMTOOLS" faidx GRCh38.chr20.10.0-10.5Mb.fasta
"$GATK" CreateSequenceDictionary -R GRCh38.chr20.10.0-10.5Mb.fasta
"$BCFTOOLS" reheader --fai GRCh38.chr20.10.0-10.5Mb.fasta.fai \
  -o known-sites.vcf.gz HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz
"$BCFTOOLS" index --tbi -f known-sites.vcf.gz

lungfish-cli gatk bqsr \
  --reference GRCh38.chr20.10.0-10.5Mb.fasta \
  --bam HG002.sorted.bam \
  --known-sites known-sites.vcf.gz \
  --recal-table HG002.recal.table \
  --output HG002.bqsr.bam \
  --execute
```

## Next

Continue to [HaplotypeCaller](01-haplotype-caller.md), which calls HG002's variants from the Call Variants dialog and from the command line, using the `.fai` and `.dict` this chapter built. [Joint Genotyping](02-joint-genotyping.md) then brings in the parents.
