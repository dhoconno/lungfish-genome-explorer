---
title: Joint Genotyping
chapter_id: 06-human-germline-variants/02-joint-genotyping
audience: power-user
prereqs: [06-human-germline-variants/04-reference-packs, 06-human-germline-variants/01-haplotype-caller]
estimated_reading_min: 10
task: Call a family trio as GVCFs and combine them into one cohort VCF with GATK joint genotyping from the command line.
tags: [gatk, genotypegvcfs, combinegvcfs, genomicsdb, joint-genotyping, trio, cli]
tools: [gatk, bcftools]
parameters_refs: [variants.gatk-plans]
entry_points:
  - "CLI: lungfish-cli gatk joint-genotype --reference <fasta> --gvcf <gvcf> --intermediate <path> --output <vcf>"
shots: []
illustrations: []
glossary_refs: [allele-frequency, allele-specific-annotation, checksum, cohort, combinegvcfs, genomicsdb, genotype, genotype-quality, genotypegvcfs, gvcf, heterozygous, homozygous, indel, interval-list, joint-genotyping, phred-score, provenance, provenance-sidecar, reference-genome, sequence-dictionary, tabix, vcf, germline, filter]
features_refs: [variants.gatk-germline]
fixtures_refs: [hg002-chr20, giab-trio-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

Joint genotyping takes a separate file from [HaplotypeCaller](01-haplotype-caller.md) for each sample and gives you one table for the group. Joint genotyping runs from the command line in Lungfish Genome Explorer (LGE).

Each sample starts with a [GVCF](../../GLOSSARY.md#gvcf). It records candidate variants and estimates how confidently both chromosome copies match the [reference genome](../../GLOSSARY.md#reference-genome) at other positions. A reference block is one record that covers consecutive positions with similar confidence. In a regular [VCF](../../GLOSSARY.md#vcf) that lists only variant calls, a missing row could mean the sample matched the reference or that the reads gave too little evidence to make a call.

[Joint genotyping](../../GLOSSARY.md#joint-genotyping) uses those per-sample records to evaluate the [genotype](../../GLOSSARY.md#genotype) of each sample at sites where the group has evidence of a variant. A [cohort](../../GLOSSARY.md#cohort) is the group of samples you are comparing. The cohort VCF gives each sample its own column and reports a genotype or marks it as missing. LGE builds it as two GATK commands. The first gathers the GVCFs into one combined store, and the second genotypes that store and writes the cohort VCF.

## Why you would do this

Suppose the caller finds a variant in a child. You want to see the genotype for the child and both parents on the same row. With three independently called VCFs, the row might be absent from a parent's file. Joint genotyping uses the evidence in the parent's GVCF to decide whether it can assign a genotype at that position.

The example uses [germline](../../GLOSSARY.md#germline) variants from the Human Mapping and Variants demo project, which includes data from the same 500-kilobase region of chromosome 20 for three people in the <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> Ashkenazi trio. HG002 is the son, HG003 is his father, and HG004 is his mother. In the usual inheritance pattern, the child gets one copy of chromosome 20 from each parent. With all three genotypes on one row, you can see which calls fit that pattern. A row that disagrees could reflect a calling error or a new variant in the child.

Comparing a tumor with normal tissue from the same patient uses a somatic caller such as GATK’s Mutect2. LGE’s GATK workflow covers germline variants.

## Before you start

Follow [Reference Files for GATK](04-reference-packs.md) to map the trio and prepare the `LGE GATK` working folder. Check that it has `GRCh38.chr20.10.0-10.5Mb.fasta`, its `.fai` index and `.dict` [sequence dictionary](../../GLOSSARY.md#sequence-dictionary), and `HG002.sorted.bam`, `HG003.sorted.bam`, and `HG004.sorted.bam` with their indexes. Run the commands from `LGE GATK` with the shell variables set in that chapter. [HaplotypeCaller](01-haplotype-caller.md) explains what the caller does. If you already made a plain HG002 VCF, you can use it for an optional row-count comparison after joint genotyping.

The genotyping commands use the **GATK Core** (`gatk-core`) pack from that setup. The checks at the end use `bcftools` from **Required Setup**. On the Mac used for the example, the exercise took a few minutes. Almost all of that was the time for the three HaplotypeCaller runs.

## Procedure

LGE includes `lungfish-cli`. [Finding the program](../appendices/cli-reference.md#finding-the-program) shows how to run it. A backslash at the end of a line continues the same command on the next line.

### Write one GVCF per trio member {#call-each-sample-as-a-gvcf}

`lungfish-cli gatk haplotype-caller` writes a GVCF by default. This workflow needs one GVCF per sample. The **Call Variants** dialog writes a plain VCF, so use the command below to make the GVCFs.

```bash
for SAMPLE in HG002 HG003 HG004; do
  lungfish-cli gatk haplotype-caller \
      --reference GRCh38.chr20.10.0-10.5Mb.fasta \
      --bam "$SAMPLE.sorted.bam" \
      --output "$SAMPLE.g.vcf.gz" --execute
done
```

Look for "GATK execution completed with exit code 0." at the end of each run. On the Mac used for this example, each run took between 20 seconds and two minutes. The GVCFs have 48,057 rows for HG002, 69,694 for HG003, and 50,185 for HG004. The rows cover candidate variant positions or blocks of positions that match the reference.

### Preview the joint genotyping commands

Leaving off `--execute` prints the plan and stops. Give one `--gvcf` per sample.

```bash
lungfish-cli gatk joint-genotype \
    --reference GRCh38.chr20.10.0-10.5Mb.fasta \
    --gvcf HG002.g.vcf.gz --gvcf HG003.g.vcf.gz --gvcf HG004.g.vcf.gz \
    --intermediate cohort.combined.g.vcf.gz \
    --output cohort.vcf.gz
```

The preview prints the two GATK commands that will run. Here, three dots stand in for the folder paths.

```text
gatk CombineGVCFs -R .../GRCh38.chr20.10.0-10.5Mb.fasta -O .../cohort.combined.g.vcf.gz --variant .../HG002.g.vcf.gz --variant .../HG003.g.vcf.gz --variant .../HG004.g.vcf.gz
gatk GenotypeGVCFs -R .../GRCh38.chr20.10.0-10.5Mb.fasta -V .../cohort.combined.g.vcf.gz -O .../cohort.vcf.gz --standard-min-confidence-threshold-for-calling 30.0 -G AS_StandardAnnotation
```

The first line uses `CombineGVCFs` for the trio. Check for three `--variant` entries, one for each sample. For a run that uses [`GenomicsDBImport`](../../GLOSSARY.md#genomicsdb), the input paths follow `-V`. The Settings section explains the two options LGE adds at the end of the second line.

### Run joint genotyping

Run the same command with `--execute` added as its last line. A successful run ends by printing "GATK execution completed with exit code 0." and the path of the [provenance sidecar](../../GLOSSARY.md#provenance-sidecar), a small file LGE writes beside the results recording exactly what ran. The code printed is that of the last GATK step, so when a run fails, read the sidecar to see which step went wrong. The recorded run took about seven seconds.

### Check the sample names and variant rows {#read-the-cohort}

Use `bcftools` to check the saved cohort VCF. The first command should list `HG002`, `HG003`, and `HG004`. The second shows the first five variant rows without the header.

```bash
"$BCFTOOLS" query -l cohort.vcf.gz
"$BCFTOOLS" view -H cohort.vcf.gz | head -5
```

## Settings

Joint genotyping has no window, so every setting is a command-line flag. `--reference`, `--output`, and `--intermediate` are required.

**Reference.** Names the reference FASTA both GATK steps run against, which must be the one the GVCFs were called against. There is no default, because GATK cannot read a GVCF's coordinates without their sequence. Change it for each reference, and keep its `.fai` index and `.dict` dictionary beside it. On the command line this is `--reference`.

**GVCF.** Names one input GVCF, repeated once per sample. There is no default, and LGE does not insist on at least one. Give one for every sample in the cohort, and count your `--gvcf` flags against your samples before you run, since a command with none still prints a plan. On the command line this is `--gvcf`.

**Output.** Names the cohort VCF the run writes. There is no default. Give each cohort its own path, and expect a [tabix](../../GLOSSARY.md#tabix) index, the companion file that lets a program jump to a position, to appear beside it. On the command line this is `--output`.

**Intermediate.** Names the combined store the first step writes and the second reads. There is no default. Give a path ending `.g.vcf.gz` when CombineGVCFs runs and a folder name when GenomicsDBImport runs. On the command line this is `--intermediate`.

**Combine strategy.** Chooses the combining tool, [CombineGVCFs](../../GLOSSARY.md#combinegvcfs), which merges the GVCFs into one file and grows slow as samples mount, or [GenomicsDB](../../GLOSSARY.md#genomicsdb), an on-disk store built for many samples whose setup cost is wasted on a handful. The default is `auto`, which picks CombineGVCFs for 50 samples or fewer and GenomicsDB above that. Set `combine-gvcfs` or `genomicsdb` when an automated pipeline must not change behaviour as a cohort grows, and check the preview, because an unrecognised value quietly falls back to `auto`. On the command line this is `--combine-strategy`.

**Intervals.** Restricts both GATK steps to regions named in an [interval list](../../GLOSSARY.md#interval-list), or a BED file. The default is empty, so the whole reference is genotyped. Set it for a gene panel or other defined region, which saves the time the combine step would spend on the rest of the genome. On the command line this is `--intervals`.

**Extra args.** Passes text straight to the final `GenotypeGVCFs` command without LGE checking it, never to the combine step. The default is empty, which is right for almost every run. Use it for a GATK option LGE does not offer, in one pair of straight double quotes, such as `--extra-args "--max-alternate-alleles 3"`. On the command line this is `--extra-args`.

**Execute.** Runs both GATK steps instead of only printing them. The default is off, so a command without it prints the plan and writes nothing. Add it once you have read the preview. On the command line this is `--execute`.

**Dry run.** Stops a run at the preview even when `--execute` is present. The default is off, and on its own it changes nothing. Use it in a script where `--execute` is fixed and you want one run to stop short. On the command line this is `--dry-run`.

LGE always adds two GATK options to the genotyping step. `--standard-min-confidence-threshold-for-calling 30.0` drops any candidate scoring below 30. A [Phred score](../../GLOSSARY.md#phred-score) is a per-base quality on a logarithmic scale, where 20 means one wrong base in a hundred and 30 means one in a thousand, and GATK's call confidence uses the same scale. `-G AS_StandardAnnotation` asks for [allele-specific annotations](../../GLOSSARY.md#allele-specific-annotation), extra measurements recorded separately for each alternate allele, with keys beginning `AS_`. Neither can be changed. No flag sets them, and passing a second copy through `--extra-args` makes GATK stop with an error that the option was given more than once.

## Reading the results

The recorded run using CombineGVCFs wrote five files.

| File | What it holds |
|---|---|
| `cohort.vcf.gz` | The cohort VCF, with one sample column for each person |
| `cohort.vcf.gz.tbi` | Its tabix index |
| `cohort.combined.g.vcf.gz` | The combined GVCF from the first GATK step |
| `cohort.combined.g.vcf.gz.tbi` | Its tabix index |
| `.lungfish-provenance.json` | The record of the commands that produced the files |

The sidecar's name begins with a dot, which Finder hides until you press Cmd-Shift-Period.

`bcftools query -l` lists `HG002`, `HG003`, and `HG004`, one column per person. The recorded cohort VCF has 1,433 rows, compared with 1,026 in HG002's single-sample VCF from [HaplotypeCaller](01-haplotype-caller.md#reading-the-results). The cohort can include a site where a parent carries an alternate allele and give HG002's genotype at that site too.

### Reading a trio VCF row {#reading-one-row}

Here is the first row, wrapped to fit, with INFO keys this chapter does not need replaced by three dots. Its columns are CHROM, POS, ID, REF, ALT, QUAL, FILTER, INFO, FORMAT, and one column per sample.

```text
chr20_10.0-10.5Mb	2078	.	G	A	5432.73	.
AC=6;AF=1;AN=6;AS_QD=34.61;DP=160;...;QD=34.6;SOR=0.785	GT:AD:DP:GQ:PL
1/1:0,60:60:99:2189,180,0	1/1:0,48:48:99:1484,143,0	1/1:0,49:49:99:1773,147,0
```

The last three columns contain the sample results from <a href="https://gatk.broadinstitute.org/hc/en-us/articles/360035890431-The-logic-of-joint-calling-for-germline-short-variants" target="_blank" rel="noopener noreferrer">joint genotyping</a>. Read each sample column in the order given by FORMAT, `GT:AD:DP:GQ:PL`. In this diploid example, `0/1` means one reference allele and one copy of the first alternate allele. The slash marks an unphased genotype and leaves the allele order unspecified. All three people are `1/1` in the first row, meaning both copies carry the first alternate allele. HG002's `AD` is `0,60`, meaning zero reads counted for the reference allele and 60 for the alternate allele. His sample `DP`, the read depth GATK counted for him, is 60. His `GQ`, the [genotype quality](../../GLOSSARY.md#genotype-quality), is 99, the highest value GATK reports for this field. A `GQ` under 20 indicates lower confidence in the genotype. `PL` lists Phred-scaled genotype likelihoods. The most likely genotype has a score of zero. The FORMAT fields are defined in [Variants and VCF Files](../01-foundations/05-variants-and-vcf.md#the-eight-standard-columns-and-what-may-follow-them).

`QUAL`, 5432.73 here, is the confidence score for the variant site. Each person's `GQ` scores that person's genotype. The INFO `DP` is the depth across all samples at the site, 160 here. The three sample `DP` values count reads that pass GATK’s per-sample filters and add up to 157. Here `AF=1` means all six called chromosome copies carry the alternate allele. [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) uses a share of reads, another meaning of AF described in [What AF means](../01-foundations/05-variants-and-vcf.md#what-af-means).

In the recorded file, the lowest `QUAL` is 30.94, just above this run's threshold of 30. The mean INFO depth across the 1,433 rows is 110.2 reads per row, pooled across the three samples.

### Comparing genotypes across the trio {#what-the-family-adds}

At position 2,162, the cohort VCF gives a genotype for each person at the same site.

```text
chr20_10.0-10.5Mb	2162	A	T	2328.95	0/1:23,26:49:99	1/1:0,41:41:99	0/0:38,0:38:99
```

The son is heterozygous, `0/1`, his father homozygous for the change, `1/1`, and his mother `0/0`, homozygous for the reference base. In a variant-only VCF for the mother, this site could be absent. In the cohort VCF, she has a reference genotype with 38 reads counted and a `GQ` of 99. The son's genotype is consistent with inheriting the alternate allele from his father and the reference allele from his mother. In the recorded cohort, 814 rows carry an explicit `0/0` for at least one person, and `"$BCFTOOLS" view -H -i 'GT[*]="RR"' cohort.vcf.gz | wc -l` counts them.

Each person's genotypes split as the table shows.

| Genotype | HG002 (son) | HG003 (father) | HG004 (mother) |
|---|---|---|---|
| `0/0`, matches the reference | 386 | 223 | 406 |
| `0/1`, one copy carries it | 593 | 839 | 728 |
| `1/1`, both copies carry it | 414 | 331 | 260 |
| `./.`, no call | 12 | 10 | 8 |

Each sample column counts rows with the listed genotypes. Other genotypes, such as `1/2` for two different alternate alleles, are outside the table, so the columns add up to less than 1,433.

`bcftools` includes a plugin, `+mendelian2`, that checks every row against the rules of inheritance, given the son, the father, and the mother in that order.

```bash
"$BCFTOOLS" +mendelian2 cohort.vcf.gz -p HG002,HG003,HG004
```

The separately recorded plugin summary lists 1,385 rows consistent with inheritance, 25 inconsistent, and 27 with a missing genotype in at least one person. Those categories add up to 1,437. The recorded cohort VCF has 1,433 rows. Most of the 25 inconsistent rows are insertions or deletions inside repeats, called from a handful of reads with a `GQ` in single or low double figures, such as position 14,155, where the son is `1/1` from a single read. Adding `-i 'MIN(FMT/GQ)>=20'` to the command checks only the rows where every person's `GQ` is at least 20, and leaves 4 inconsistencies. Two are deletions in a run of repeated `TA` near position 117,590, and one is a deletion at 392,438, the first of four changes within 20 bases where the son reads as the reference and both parents as homozygous for the change. Repeats and tight clusters of changes like these are where short reads most often map or genotype wrongly, and finding them is how a trio catches genotyping errors.

The fourth is different. At position 429,138, 10,429,137 on the whole of chromosome 20, the son is `0/1` with 13 of 29 reads carrying a T, and both parents are `0/0` with 34 and 29 reads and a `GQ` of 99 and 81. A variant in a child that neither parent carries breaks the rules of inheritance by definition, and when the calls are this confident it is a candidate de novo variant, one that arose new in the child. HG002's benchmark independently calls this position heterozygous. Neither parent's benchmark has a row at this position. The benchmark supports HG002's genotype, while the suggestion of a new variant comes from comparing the cohort's three genotypes. Confirming one takes a second method, such as sequencing the three samples again.

Every row's FILTER column reads a bare `.`, meaning no filter was applied, not that the row passed. Joint genotyping applies no quality filters, and [Filtering, Selecting, and Summarising Variant Calls](03-filtering-selecting-and-metrics.md) covers the step that does, as [Three kinds of filter](../01-foundations/05-variants-and-vcf.md#three-kinds-of-filter) sets out.

### Joint genotyping provenance {#the-run-record}

The sidecar records the exact command, exit code, elapsed time, and GATK version for each GATK step. Its file records include a [checksum](../../GLOSSARY.md#checksum), a fingerprint computed from the file's contents, for stored inputs and outputs. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows how to read it. Cite the sidecar in a methods section rather than retyping the command from memory. If GATK returns a failure exit code, LGE attempts to remove the new results. The sidecar records the `failed` status and the failing step's exit code.

The GenomicsDB route writes a folder instead of a combined GVCF, holding GATK's own bookkeeping files. Delete it once the cohort VCF exists, unless you plan to add samples to the same store.

## What good looks like

Every sample you passed should appear as a column. `bcftools query -l cohort.vcf.gz` lists the names, `HG002`, `HG003`, and `HG004` here. A missing sample usually means a `--gvcf` flag was left out.

The row count should sit well above any one person's and far below the GVCFs'. `"$BCFTOOLS" view -H cohort.vcf.gz | wc -l` counts the rows, 1,433 here against HG002's 1,026 alone and 48,057 to 69,694 in each GVCF. A cohort VCF within a few fold of its input GVCFs suggests an ordinary VCF was passed where a GVCF was expected.

The combining tool in the preview should be the one you meant, since a mistyped strategy falls back to `auto` without a warning.

The lowest `QUAL` should sit at or above 30. `"$BCFTOOLS" query -f '%QUAL\n' cohort.vcf.gz | sort -g | head -1` prints it. A lower value means the file did not come from this command.

For a family, most rows should be consistent with inheritance. The separately recorded plugin summary lists 1,385 consistent rows, and nearly all the inconsistent ones should be low-quality calls, 21 of the 25 here. Many confident inconsistencies usually mean the samples were labelled wrongly, a parent swapped with an unrelated person.

Do not read a bare `.` in the FILTER column as a pass.

## On the command line

The whole chapter is one block, run from `LGE GATK` with the variables from [Reference Files for GATK](04-reference-packs.md#before-you-start) set. A larger cohort adds one `--gvcf` per sample and nothing else. Every flag is listed under [Calling variants](../appendices/cli-reference.md#calling-variants) in the CLI Reference.

```bash
for SAMPLE in HG002 HG003 HG004; do
  lungfish-cli gatk haplotype-caller --reference GRCh38.chr20.10.0-10.5Mb.fasta \
      --bam "$SAMPLE.sorted.bam" --output "$SAMPLE.g.vcf.gz" --execute
done

lungfish-cli gatk joint-genotype \
    --reference GRCh38.chr20.10.0-10.5Mb.fasta \
    --gvcf HG002.g.vcf.gz --gvcf HG003.g.vcf.gz --gvcf HG004.g.vcf.gz \
    --intermediate cohort.combined.g.vcf.gz \
    --output cohort.vcf.gz \
    --execute

"$BCFTOOLS" +mendelian2 cohort.vcf.gz -p HG002,HG003,HG004
```

## Next

The cohort VCF is unfiltered. Continue to [Filtering, Selecting, and Summarising Variant Calls](03-filtering-selecting-and-metrics.md), which marks calls not worth trusting, pulls out one person or one variant type, and summarises the finished call set.
