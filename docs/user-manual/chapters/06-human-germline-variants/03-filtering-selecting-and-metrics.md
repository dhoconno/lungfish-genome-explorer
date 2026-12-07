---
title: Filtering, Selecting, and Summarising Variant Calls
chapter_id: 06-human-germline-variants/03-filtering-selecting-and-metrics
audience: power-user
prereqs: [06-human-germline-variants/02-joint-genotyping]
estimated_reading_min: 12
task: Flag the untrustworthy calls in a cohort VCF, pull out one sample or one variant class, normalize indels, export a table, and summarise the call set against a known-variant file.
tags: [gatk, variantfiltration, selectvariants, variantstotable, metrics, cli]
tools: [gatk]
parameters_refs: [variants.gatk-plans]
entry_points:
  - "CLI: lungfish-cli gatk filter --vcf <vcf> --output <vcf>"
  - "CLI: lungfish-cli gatk select --vcf <vcf> --output <vcf>"
  - "CLI: lungfish-cli gatk variants-to-table --vcf <vcf> --output <tsv>"
  - "CLI: lungfish-cli gatk leftalign --reference <fasta> --vcf <vcf> --output <vcf>"
  - "CLI: lungfish-cli gatk collect-metrics --vcf <vcf> --dbsnp <vcf> --output-prefix <path>"
shots: []
illustrations: []
glossary_refs: [allele-frequency, benchmark-vcf, checksum, dbsnp, filter, hard-filter, indel, interval-list, known-sites, left-alignment, multi-allelic, novel-variant, phred-score, picard, provenance, provenance-sidecar, quality-by-depth, reference-genome, snv, strand-odds-ratio, transition-transversion-ratio, tsv, vcf]
features_refs: [variants.gatk-germline]
fixtures_refs: [hg002-chr20, giab-trio-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

[Joint Genotyping](02-joint-genotyping.md) ends with a cohort [VCF](../../GLOSSARY.md#vcf), a tab-separated file that records the cohort's variant calls relative to the [reference genome](../../GLOSSARY.md#reference-genome). The [FILTER](../../GLOSSARY.md#filter) column reads `PASS` when a row passed all the filters applied to it, and `.` when no filter was applied, as [FILTER, and the flags callers actually write](../01-foundations/05-variants-and-vcf.md#filter-and-the-flags-callers-actually-write) explains. Every row in the example cohort VCF starts with `.`.

This chapter uses the trio's cohort VCF and the reference files from the earlier chapters. All five commands in Lungfish Genome Explorer (LGE) are available through `lungfish-cli gatk`.

| Subcommand | GATK tool | What it does |
|---|---|---|
| `filter` | `VariantFiltration` | Writes the names of failed tests in the FILTER column and keeps the rows |
| `select` | `SelectVariants` | Writes a VCF for a selected sample, variant class, or region |
| `leftalign` | `LeftAlignAndTrimVariants` | Moves an [indel](../../GLOSSARY.md#indel), an insertion or deletion, toward the start of the reference where it can represent the same sequence change, making records easier to compare across files |
| `variants-to-table` | `VariantsToTable` | Exports selected VCF fields to a [TSV](../../GLOSSARY.md#tsv), a tab-separated table you can open in a spreadsheet |
| `collect-metrics` | Picard `CollectVariantCallingMetrics` | Summarises calls for the cohort and for each sample, including counts of calls at positions listed in the supplied known-variant file |

The example uses `filter` to flag rows and shows what each of the other commands writes.

## Why you would do this

The caller can report a variant even when the supporting evidence is uneven. For example, reads from one strand may support the call much more often than reads from the other. A filter label makes that row identifiable in the output VCF.

The [hard filter](../../GLOSSARY.md#hard-filter) in this example uses fixed cutoffs for statistics in each row's INFO column. The LGE preset uses cutoffs published by GATK for human germline calls. GATK also describes Variant Quality Score Recalibration (VQSR) for larger human cohorts. VQSR uses a model trained with data from the call set and known variants to score the calls.

Here a filter writes a flag in the VCF's FILTER column and leaves the row in the file. In [Three kinds of filter](../01-foundations/05-variants-and-vcf.md#three-kinds-of-filter), you'll also see the Call Variants dialog's Minimum Allele Frequency threshold, which removes rows, and the Variants table's chips, which hide rows on screen.

In the recorded run on the trio's cohort VCF, the filter marked 13 rows out of 1,433, under 1 percent. The flagged rows remain in the output, so you can see which tests they failed.

## Before you start

Run the commands in `LGE GATK`, the working folder from [Reference Files for GATK](04-reference-packs.md#before-you-start). Start with `cohort.vcf.gz` and its tabix index, `cohort.vcf.gz.tbi`, from [Joint Genotyping](02-joint-genotyping.md).

To left-align the indels, keep `GRCh38.chr20.10.0-10.5Mb.fasta`, its `.fai` index, and its `.dict` sequence dictionary in that folder. The metrics command uses the dictionary and `known-sites.vcf.gz`, the HG002 benchmark prepared in [Reference Files for GATK](04-reference-packs.md#known-sites). Each step took a few seconds for this chromosome 20 region.

## Procedure

LGE includes `lungfish-cli`. [Finding the program](../appendices/cli-reference.md#finding-the-program) shows how to run it. By default the subcommands print the GATK command they would run and stop. Add `--execute` to run it.

### Filter the cohort with VariantFiltration

Preview the filter first.

```bash
lungfish-cli gatk filter \
    --vcf cohort.vcf.gz \
    --output cohort.filtered.vcf.gz
```

Look for ten tests in the preview. GATK’s six published tests for substitutions come first, then four for indels. In the command each `--filter-expression` gives the test and the matching `--filter-name` gives its label. The command applies all ten to each row. For example, the substitution threshold `SOR3` can also mark an indel row.

| Test | Reads | Marks a row when | Meaning |
|---|---|---|---|
| `QD2` | `QD` | `QD < 2.0` | Quality divided by depth is low, so the call is weak per read |
| `FS60`, `FS200` | `FS` | `FS > 60.0` (SNP list), `FS > 200.0` (indel list) | Supporting reads came from one strand far more than the other |
| `MQ40` | `MQ` | `MQ < 40.0` | The reads here mapped poorly |
| `MQRankSum-12.5` | `MQRankSum` | `MQRankSum < -12.5` | Reads carrying the variant mapped worse than reference reads |
| `ReadPosRankSum-8`, `ReadPosRankSum-20` | `ReadPosRankSum` | below -8.0 (SNP list), below -20.0 (indel list) | The variant sits near read ends, where errors gather |
| `SOR3`, `SOR10` | `SOR` | `SOR > 3.0` (SNP list), `SOR > 10.0` (indel list) | A second strand-imbalance measure, steadier at high depth |

`QD2` starts both lists, so you’ll see it twice in the preview. GATK adds that label once to a row that fails the test. Run the same command with `--execute` added. Look for "GATK execution completed with exit code 0." and the path to `.lungfish-provenance.json` in the output folder. The next `--execute` that writes to that folder replaces the provenance file. To keep each record, copy it after each run or save each step’s output in its own folder.

### Select HG002 SNPs and indels with SelectVariants {#pull-out-one-person-and-one-variant-class-with-selectvariants}

Both commands read the filtered trio VCF. `--sample HG002` keeps the son’s sample column. `--type` selects the variant class, so the first VCF contains SNPs and the second contains indels.

```bash
lungfish-cli gatk select \
    --vcf cohort.filtered.vcf.gz --sample HG002 \
    --type SNP --output HG002.snps.vcf.gz --execute

lungfish-cli gatk select \
    --vcf cohort.filtered.vcf.gz --sample HG002 \
    --type INDEL --output HG002.indels.vcf.gz --execute
```

### Left-align indels and split multiallelic rows {#normalise-indels-with-leftalignandtrimvariants}

This command uses the filtered cohort. It moves indels as far left as the reference and search limits allow. It also splits rows with several alternate alleles into separate rows.

```bash
lungfish-cli gatk leftalign \
    --reference GRCh38.chr20.10.0-10.5Mb.fasta \
    --vcf cohort.filtered.vcf.gz \
    --output cohort.leftaligned.vcf.gz \
    --split-multi-allelics --execute
```

### Export a TSV from the filtered cohort {#export-a-table-with-variantstotable}

This writes `cohort.table.tsv`, a tab-separated table drawn from the filtered cohort VCF.

```bash
lungfish-cli gatk variants-to-table \
    --vcf cohort.filtered.vcf.gz \
    --output cohort.table.tsv --execute
```

### Summarise the call set with CollectVariantCallingMetrics

Set `--output-prefix` to the folder and the beginning of the report filenames. [Picard](../../GLOSSARY.md#picard), the toolkit GATK includes for counting, adds its own endings. LGE creates the output folder if needed.

```bash
lungfish-cli gatk collect-metrics \
    --vcf cohort.filtered.vcf.gz \
    --dbsnp known-sites.vcf.gz \
    --sequence-dictionary GRCh38.chr20.10.0-10.5Mb.dict \
    --output-prefix metrics/cohort --execute
```

## Settings

None of these subcommands has a window, so every setting is a command-line flag. The table in [What it is](#what-it-is) names the subcommands, and the entries below are their flags. Every flag is listed under [Calling variants](../appendices/cli-reference.md#calling-variants) in the CLI Reference.

**Preset.** Chooses which published list of hard-filter tests `filter` applies, `best-practices-snp`, `best-practices-indel`, or the default `best-practices-both`, which applies both lists to every row. Choose a single-class value when you have split the cohort with `select` and want to tune one class apart. An unrecognised value does not fail but silently applies `best-practices-both`, and the value `custom`, which `--help` does not list, applies no tests at all, so read the preview. On the command line this is `--preset`.

**Sample.** Keeps only the named sample's column in `select`. The default is empty, which keeps every sample. Set it when handing one person's calls to someone who should not receive the rest. On the command line this is `--sample`.

**Type.** Keeps one class of variant in `select`, `SNP` for single-base substitutions, `INDEL` for insertions and deletions, or `MIXED` for a position whose alternatives include both. The default is empty, which keeps every class. Set it when a later step treats the classes differently, which most do, and check the preview for `-select-type`, because an unrecognised value is dropped and the command then selects every row. On the command line this is `--type`.

**Intervals.** Restricts `select` or `leftalign` to regions named in an [interval list](../../GLOSSARY.md#interval-list), a BED file, or a contig name. A BED file holds one region per line, the contig, a start counted from zero, and an end, separated by tabs. The default is empty, so the whole file is used. Set it for a gene panel or other defined region. On the command line this is `--intervals`.

**Fields.** Lists the VCF fields `variants-to-table` turns into table columns, as one comma-separated string. The default is `CHROM,POS,REF,ALT,QUAL,AF,DP`, where `AF` is the fraction of the cohort's chromosome copies carrying the variant and `DP` the reads covering it. Change it when you want a statistic the default omits. On the command line this is `--fields`.

**Reference.** Names the FASTA that `leftalign` checks each indel against. There is no default, and `leftalign` requires it. Point it at the FASTA the calls were made against, with its `.fai` index and `.dict` dictionary beside it. On the command line this is `--reference`.

**Split multi-allelics.** Splits a [multi-allelic](../../GLOSSARY.md#multi-allelic) row, one carrying more than one alternate allele, into one row per allele. The default is off, which keeps GATK's per-allele statistics on one row. Turn it on when a later tool reads only the first alternate allele, and expect the row count to rise. On the command line this is `--split-multi-allelics`.

**Max indel length.** Sets the longest indel, in bases, `leftalign` will realign. The default is 200, which covers nearly all indels short-read sequencing produces. Raise it when you call long insertions or deletions, because a longer one passes through unchanged with no note in the output. On the command line this is `--max-indel-length`.

**Max leading bases.** Sets how far left, in bases, `leftalign` will shift an indel looking for its leftmost position. The default is 1000, far enough to leave most repeats. Raise it for indels inside long repeats, since one outside the window stays where the caller wrote it and looks normalized when it is not. On the command line this is `--max-leading-bases`.

**Output prefix.** Names the path stem the two metrics files grow from. There is no default. Expect two files ending `.variant_calling_summary_metrics` and `.variant_calling_detail_metrics`. On the command line this is `--output-prefix`.

**dbSNP.** Names the VCF of known variants each call is checked against. There is no default, because the split between known and [novel](../../GLOSSARY.md#novel-variant) calls is the point of the step. Real work uses a release of [dbSNP](../../GLOSSARY.md#dbsnp), the public catalogue of human variation, and the file must describe the same contigs as your calls. On the command line this is `--dbsnp`.

**Sequence dictionary.** Names the `.dict` file for the reference. The default is empty, so Picard uses the contig list in the VCF headers. Pass it when a header lacks contigs or you want the check made against the reference itself. On the command line this is `--sequence-dictionary`.

**GVCF input.** Tells Picard the input is a GVCF rather than a VCF. The default is off, which suits this chapter's cohort VCF. Turn it on only for a GVCF. On the command line this is `--gvcf-input`.

**Execute.** Runs the composed command instead of printing it. The default is off. Add it once you have read the preview. On the command line this is `--execute`.

**Dry run.** Stops at the preview even when `--execute` is present. The default is off. Use it in a script where `--execute` is fixed. On the command line this is `--dry-run`.

**Extra args.** Passes text straight to the composed GATK command without LGE checking it. The default is empty, which is right for almost every run. Use it for a GATK option LGE does not offer, in one pair of quotes. On the command line this is `--extra-args`.

## Reading the results

### Reading FILTER tags {#what-the-filter-marked}

`VariantFiltration` writes a label in the FILTER column and leaves the row in the VCF. The recorded cohort VCF had 1,433 rows before filtering and 1,433 after it.

| FILTER value | Rows |
|---|---|
| `PASS` | 1,420 |
| `SOR3` | 12 |
| `QD2` | 1 |

The recorded run marked 13 rows, 0.9 percent of the cohort. The other eight tests marked none. The output header has a `##FILTER` line for each test. Read that line to see the expression behind the label, such as `SOR > 3.0` for `SOR3`.

[SOR](../../GLOSSARY.md#strand-odds-ratio), the strand odds ratio, measures strand bias by comparing how reads on the two strands support the reference and alternate alleles. A high value flags an imbalance. Most of the 12 `SOR3` rows are insertions or deletions in short repeats. At position 21,811, `G` becomes `GTTT` and the SOR is 3.29. [QD](../../GLOSSARY.md#quality-by-depth), quality by depth, divides QUAL by allele depth from samples with a nonreference genotype. The one `QD2` row, at position 87,517, is a deletion in an `AT` repeat with a QUAL of 47.03 and a QD of 1.34.

### Counts by variant type and sample {#what-select-kept}

`select` returned 1,167 SNP rows and 261 indel rows in the recorded run. `--type MIXED` returned 5 more, for a total of 1,433. GATK uses `MIXED` for records with alternate alleles of different types, such as a substitution and an insertion. On this file, `bcftools view -v snps` counted 1,171 rows and `-v indels` counted 266. These `bcftools` selections can overlap because a row qualifies if any allele matches the selected type. The GATK selections retained the FILTER labels. The SNP file had 1,162 `PASS` rows and the indel file had 253.

In the recorded run, `--sample HG002` removed the parents' columns and kept every row. This includes the 386 rows where HG002 is `0/0` and the 12 where he has no call. `SelectVariants` can keep rows at which the selected sample has no alternate call. To keep only the son's own variants, add GATK's option through `--extra-args "--exclude-non-variants"`. On the cohort that leaves 1,035 rows.

### Row counts after splitting multiallelic records {#what-leftalign-changed}

`leftalign` with `--split-multi-allelics` increased the recorded cohort row count from 1,433 to 1,488. Each of the 46 multiallelic records became one row per alternate allele. At position 27,382, the row with reference `T` and alternates `TAA,TA` became two rows, one for `TAA` and one for `TA`.

### Reading the exported variant table {#the-table}

`variants-to-table` includes rows with `PASS` or an unset FILTER value (a period) by default. The recorded export from the filtered cohort VCF had 1,420 rows. Add `--extra-args "--show-filtered"` to keep all 1,433. The first two data rows read as follows.

```text
CHROM	POS	REF	ALT	QUAL	AF	DP
chr20_10.0-10.5Mb	2078	G	A	5432.73	1.00	160
chr20_10.0-10.5Mb	2162	A	T	2328.95	0.500	129
```

`AF` here is the fraction of called chromosome copies that carry the alternate allele. It is 1.00 when all six copies carry it and 0.500 when three do. A frequency-based caller may use the same name for a share of reads. [What AF means](../01-foundations/05-variants-and-vcf.md#what-af-means) explains how to tell which meaning applies.

### Cohort and per-sample metrics {#the-metrics-files}

`collect-metrics` writes two plain-text files. `cohort.variant_calling_summary_metrics` has one row for the cohort. `cohort.variant_calling_detail_metrics` has one row per sample and adds fields such as `SAMPLE_ALIAS` for the sample name and `HET_HOMVAR_RATIO` for the ratio of heterozygous to homozygous alternate calls. Picard tallies qualifying calls for each sample and reports the cohort separately. These counts are smaller than the `select` counts above, which describe rows in the selected VCFs.

| Metric | HG002 | HG003 | HG004 | What it means |
|---|---|---|---|---|
| `TOTAL_SNPS` | 839 | 968 | 822 | Biallelic substitutions in `PASS` rows where this person carries the alternate allele |
| `NUM_IN_DB_SNP` | 806 | 692 | 561 | Of those, found in the known-variants file |
| `NOVEL_SNPS` | 33 | 276 | 261 | Of those, absent from the supplied known-variants VCF |
| `PCT_DBSNP` | 0.9607 | 0.7149 | 0.6825 | Fraction of counted substitutions found in the supplied known-variants VCF |
| `DBSNP_TITV` | 2.237 | 2.204 | 2.066 | Transition to transversion ratio among known calls |
| `NOVEL_TITV` | 2.000 | 2.494 | 2.527 | The same ratio among novel calls |
| `TOTAL_INDELS` | 148 | 181 | 148 | Insertions and deletions in `PASS` rows where this person carries the alternate allele |
| `HET_HOMVAR_RATIO` | 1.484 | 2.595 | 2.877 | Heterozygous calls divided by homozygous alternate calls |

The recorded cohort summary reports 1,159 substitutions, of which 806 were found in the known-variants file, for a fraction of 0.6954. It also reports 219 indels. The `FILTERED_SNPS` count of 5 plus the `FILTERED_INDELS` count of 8 equals 13, the number of rows marked in the recorded filter output.

Read the known fraction against the file you supplied. Here `known-sites.vcf.gz` is HG002's own [benchmark VCF](../../GLOSSARY.md#benchmark-vcf). For HG002, the 96 percent is the share of the substitutions Picard counted that it found in that benchmark. The denominator is the number of substitutions Picard counted in HG002’s calls. The parents' shares are about 70 percent using their son's benchmark. Picard labels calls absent from the supplied file novel, and the parents' novel Ti/Tv is about 2.5 here. That label describes presence in this file. With a dbSNP release as the comparison file, the fraction describes overlap with that catalogue.

The [transition to transversion ratio](../../GLOSSARY.md#transition-transversion-ratio), Ti/Tv, divides transitions by transversions. A transition swaps bases within a chemical family, A with G or C with T. A transversion swaps across those families. Ratios around 2 to 3 are common for human variants and depend on the genomic region. The 0.5 comparison assumes each possible substitution is equally likely. The recorded Ti/Tv values in the table range from about 2.0 to 2.6.

`HET_HOMVAR_RATIO` can vary with the sample and with call quality. Compare it between runs on similar samples and regions.

If the step fails with a message beginning "Sequence dictionary for (DBSNP" and ending "does not match sequence dictionary for (INPUT)", or with "Sequences at index 0 don't match", the known-variants header does not describe the same contigs at the same lengths as your calls. Rebuild it as [Prepare the HG002 benchmark as a known-sites VCF](04-reference-packs.md#known-sites) shows. Real work against a whole reference and a dbSNP release does not meet this.

LGE writes a [provenance sidecar](../../GLOSSARY.md#provenance-sidecar) in the output directory. The recorded command includes the filter expressions. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows how to read the record. If GATK returns a failure exit code, the record is marked `failed` and LGE attempts to remove the new outputs.

## What good looks like

The row count should not change across the filter. A shorter output means something other than `VariantFiltration` removed rows.

The filter marked under 1 percent of rows in this recorded run. A double-digit percentage is a reason to look at the kinds of calls being marked and at the mapping and calling that preceded the filter.

For HG002, 96 percent of the substitutions counted for the metric were also in his benchmark. Compare the known fraction against the identity and coverage of the file you supplied.

The recorded Ti/Tv values range from about 2.0 to 2.6. Values around 2 to 3 are common in human call sets, depending on the region. Under the equal-substitution comparison, a value near 0.5 is consistent with random substitutions.

Read the preview before every `filter` and `select` run, since a mistyped `--preset` or `--type` shows only there.

## On the command line

The Procedure above is the whole command-line route, gathered here as one block with two variations. `--extra-args "--show-filtered"` keeps marked rows in the exported table, and `--intervals` restricts a step to one region. A `select` restricted to the first 100 kilobases with the BED line from [Write a BED interval file (optional)](04-reference-packs.md#write-an-interval-list-if-you-need-one) returned 315 rows ending at position 99,174.

```bash
lungfish-cli gatk filter --vcf cohort.vcf.gz --output cohort.filtered.vcf.gz --execute
lungfish-cli gatk select --vcf cohort.filtered.vcf.gz --sample HG002 \
    --type SNP --output HG002.snps.vcf.gz --execute
lungfish-cli gatk leftalign --reference GRCh38.chr20.10.0-10.5Mb.fasta \
    --vcf cohort.filtered.vcf.gz --output cohort.leftaligned.vcf.gz \
    --split-multi-allelics --execute
lungfish-cli gatk variants-to-table --vcf cohort.filtered.vcf.gz \
    --output cohort.all.tsv --extra-args "--show-filtered" --execute
lungfish-cli gatk collect-metrics --vcf cohort.filtered.vcf.gz \
    --dbsnp known-sites.vcf.gz --sequence-dictionary GRCh38.chr20.10.0-10.5Mb.dict \
    --output-prefix metrics/cohort --execute
lungfish-cli gatk select --vcf cohort.filtered.vcf.gz --output first100kb.vcf.gz \
    --intervals first100kb.bed --execute
```

## Next

This is the last chapter of Human Germline Variants. To read the filtered cohort in the window, attach `cohort.filtered.vcf.gz` to the reference bundle inside a trio mapping result as [Importing Existing VCFs](../05-variants/06-importing-existing-vcfs.md) shows, then switch the Variants table to per-sample genotypes as [Calls and genotypes](../05-variants/02-reading-the-variant-browser.md#calls-and-genotypes) describes. The manual continues with [Read Classification](../06-classification/01-what-is-classification.md), which turns from what a person's genome carries to which organisms a sample holds.
