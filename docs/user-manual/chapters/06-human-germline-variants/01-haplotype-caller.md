---
title: HaplotypeCaller
chapter_id: 06-human-germline-variants/01-haplotype-caller
audience: power-user
prereqs: [06-human-germline-variants/04-reference-packs, 01-foundations/05-variants-and-vcf, 05-variants/01-calling-variants-from-amplicons]
estimated_reading_min: 11
task: Call germline SNVs and indels with GATK HaplotypeCaller from the Call Variants dialog or the command line.
tags: [gatk, haplotypecaller, germline, experimental, cli, gui]
tools: [gatk, whatshap]
parameters_refs: [variants.call-gatk-haplotypecaller, variants.call-gatk-whatshap-phased]
entry_points:
  - "GUI: Tools > Variant Calling > Call Variants… > GATK HaplotypeCaller"
  - "CLI: lungfish-cli variants call --caller gatk"
  - "CLI: lungfish-cli gatk haplotype-caller"
  - "CLI: lungfish-cli variants phase"
shots:
  - id: call-variants-dialog-gatk
    caption: "The Call Variants dialog with GATK HaplotypeCaller selected, showing the tool sidebar, the Overview section's Alignment Track picker and Output Variant Track Name field, the Thresholds fields the GATK tools ignore, and the readiness line in the footer."
illustrations: []
glossary_refs: [alignment-track, bam, benchmark-vcf, depth, genotype, germline, gvcf, haplotype, heterozygous, homozygous, indel, inspector, interval-list, joint-genotyping, local-reassembly, lofreq, phase-set, ploidy, plugin-pack, provenance, qual, read-backed-phasing, read-group, reference-bundle, sequence-dictionary, shotgun, snv, table-drawer, variant-caller, vcf]
features_refs: [variants.gatk-germline]
fixtures_refs: [hg002-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

<a href="https://gatk.broadinstitute.org/hc/en-us/articles/30332006386459-HaplotypeCaller" target="_blank" rel="noopener noreferrer">GATK HaplotypeCaller</a> is the Broad Institute's [variant caller](../../GLOSSARY.md#variant-caller) for [germline](../../GLOSSARY.md#germline) variation, which can be passed from parent to child. It starts with aligned reads in a [BAM](../../GLOSSARY.md#bam) and reports variant calls in a [VCF](../../GLOSSARY.md#vcf). Each variant record in the VCF describes the reference and alternate alleles at a position.

HaplotypeCaller uses [local reassembly](../../GLOSSARY.md#local-reassembly). When the reads suggest a variant in a short region, it uses them to reconstruct possible sequences for that region. It then scores how well each sequence explains the reads. This takes extra time and helps around [indels](../../GLOSSARY.md#indel), short insertions or deletions that an aligner may place differently from one read to the next. The caller assumes two chromosome copies by default. A diploid genotype reports the two alleles, or sequence versions, that the caller assigns to the sample at a site. Both copies can have the same allele. The Call Variants dialog's bcftools also writes diploid genotypes on a human reference, as [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md#choosing-a-tool) explains, but without reassembly.

### Candidate haplotypes

A [haplotype](../../GLOSSARY.md#haplotype) is the set of alleles that occur together along one copy of a chromosome. In HaplotypeCaller, a candidate haplotype is one possible sequence for a short region, reconstructed from the reads that cover it. The caller considers several candidates before reporting a genotype. The VCF reports the alleles at each variant site. Where the calls are phased, the VCF also shows which alleles occur together on a chromosome copy. [MHC Allele Genotyping](../09-genotyping/01-what-is-mhc-genotyping.md#alleles-loci-and-haplotypes) explains how haplotypes are named for MHC loci.

Lungfish Genome Explorer (LGE) builds the GATK command, runs it in a managed environment, and saves the result with a [provenance](../../GLOSSARY.md#provenance) record. The Call Variants dialog runs HaplotypeCaller on an [alignment track](../../GLOSSARY.md#alignment-track) in a [reference bundle](../../GLOSSARY.md#reference-bundle) and adds the calls to the same bundle, through the same `lungfish-cli variants call --caller gatk` command you can type. `lungfish-cli gatk haplotype-caller` runs the tool on loose files. Use the dialog when you want calls to read in the window. Use the command line when you will genotype several samples together later, because only the command line writes the [GVCF](../../GLOSSARY.md#gvcf) that step needs. A GVCF records candidate variants and estimates how confidently both copies match the reference at other positions. It can group consecutive positions with similar confidence into one record, called a reference block.

## Why you would do this

This chapter uses HG002 reads from a 500-kilobase region of human chromosome 20. The <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> consortium used several sequencing methods to establish benchmark calls for HG002 in defined regions. The [benchmark VCF](../../GLOSSARY.md#benchmark-vcf) that ships beside these reads has 961 records. Within the benchmark regions, you can compare the calls you make with those benchmark calls. The recorded example ran in under a minute.

## Choosing a tool

Check that your reads are short-read shotgun data from one diploid individual, as [Know your reads before you choose a tool](../01-foundations/02-sequencing-reads.md#know-your-reads-before-you-choose-a-tool) shows, and that this is the route you want, as [Which variant-calling route](../01-foundations/05-variants-and-vcf.md#which-variant-calling-route) sets out. For a person or a macaque the choice then rests on how much the indels matter and whether the sample will later be analysed together with others. LGE offers two callers for short-read diploid calling, bcftools and GATK HaplotypeCaller.

**bcftools** scores each possible genotype at a position against the read bases, as [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md#choosing-a-tool) explains through an example. It comes with LGE, needs nothing beyond the reference bundle, and finishes quickly, which makes it a good first pass and a useful independent check. It does not rebuild the local sequence from the reads, so around indels it has less to go on than HaplotypeCaller. bcftools itself can call several samples together, but it has no way to add samples later and genotype the whole cohort again.

**GATK HaplotypeCaller** finds stretches where the reads suggest variation, rebuilds candidate haplotypes there by local reassembly, scores every read against every candidate, and only then writes genotypes. The reassembly makes it stronger at indels and at clusters of nearby changes, at a cost in time and memory. It is, along with DeepVariant, which LGE does not ship, the usual caller in published human germline studies. Through a GVCF it supports [joint genotyping](../../GLOSSARY.md#joint-genotyping), which genotypes a growing cohort together so that a position called in one sample is judged in every other sample too. In LGE it sits in the experimental GATK Core (`gatk-core`) [plugin pack](../../GLOSSARY.md#plugin-pack), which stays hidden until you turn on experimental features, as [Experimental packs and features](../01-foundations/07-plugin-packs.md#experimental-packs-and-features) shows, and may change between releases. It needs a [sequence dictionary](../../GLOSSARY.md#sequence-dictionary) beside the reference.

Two limits matter for real samples. HaplotypeCaller keeps at most 50 reads that start at the same position, and amplicon reads all start at a primer, so on amplicon data it discards most of the depth unless you type `--max-reads-per-alignment-start 0`, which GATK documents as switching the cap off, in Extra arguments. The dialog also always calls diploid, so for a male sample such as HG002 the X and Y chromosomes outside their shared regions, and the mitochondrion, are called diploid, and calls there need care. This chapter's chromosome 20 region avoids both.

A third route, GATK followed by WhatsHap, adds phase, which of the nearby variants sit on the same copy of a chromosome. Its dialog entry, GATK + WhatsHap Phased, is switched off in this release, so run it from the command line, as [Call and phase HG002 variants with GATK and WhatsHap](#use-the-command-line-for-the-phased-route) describes.

| Tool | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| bcftools | Fast per-position genotyping | You want a quick answer or a second opinion on one sample | Indels matter, or the cohort will grow and be genotyped again |
| GATK HaplotypeCaller | Diploid germline calls with local reassembly | Results are for publication, indels matter, or samples will be genotyped together | You need a quick check, or the data are amplicon rather than shotgun |
| GATK + WhatsHap | HaplotypeCaller calls with phase added | You need to know which variants share a chromosome copy | You need only genotypes, or want to work in the dialog |

In the recorded runs on this fixture, bcftools wrote 1,040 rows, as [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md#reading-the-results) shows, and HaplotypeCaller wrote 1,026. The benchmark VCF has 961 rows. This chapter uses HaplotypeCaller because HG002 is a human shotgun sample and the chapter teaches the route to joint genotyping. For one human or macaque sample and a quick look, bcftools is enough, and for long reads use Clair3 from [Nanopore Variant Calling](../05-variants/04-nanopore-variant-calling.md). GATK4 and WhatsHap are cited in [Tools installed by a plugin pack](../appendices/bibliography.md#tools-installed-by-a-plugin-pack), bcftools in [Tools installed with every copy of LGE](../appendices/bibliography.md#tools-installed-with-every-copy-of-lge), and DeepVariant in [Other works cited in the manual](../appendices/bibliography.md#other-works-cited-in-the-manual).

## Before you start

Start with [Reference Files for GATK](04-reference-packs.md). The dialog route needs the **GATK Core** (`gatk-core`) pack from **Tools > Plugin Manager…** and the HG002 mapping result with the `HG002 minimap2` track. For the command-line route, use the `LGE GATK` working folder prepared in that chapter.

GATK needs a FASTA index and a [sequence dictionary](../../GLOSSARY.md#sequence-dictionary) next to the FASTA it reads. The command-line route uses the FASTA in the working folder, where you already prepared both files. The dialog uses the FASTA in the reference bundle inside the mapping result. [Where results land](../01-foundations/06-the-lungfish-project.md#where-results-land) shows where that copy lives. The bundle already has the FASTA index. If you’re using the dialog, create a dictionary beside that FASTA before running GATK. Use your own mapping result’s folder name in the example path below. Type the lines into Terminal, as [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block) explains, and see [Finding the program](../appendices/cli-reference.md#finding-the-program) for running `lungfish-cli` there. The example uses the default project and tool storage folders. A Preview copy, named Lungfish Genome Explorer Preview on screen, uses `.lungfish` for `.lungfish-stable` in the `TOOLS=` line, as [Release channels](../01-foundations/06-the-lungfish-project.md#release-channels) shows.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants.lungfish"
TOOLS="$HOME/.lungfish-stable/conda/envs"
GATK="$TOOLS/gatk-core/bin/gatk"
cd "$PROJECT/Analyses/minimap2-2026-09-27T11-10-11/GRCh38.chr20.10.0-10.5Mb.lungfishref/genome"
"$GATK" CreateSequenceDictionary -R sequence.fa.gz
ls
```

The example name `minimap2-2026-09-27T11-10-11` stands for the HG002 mapping result under **Analyses** in your sidebar. The command writes `sequence.dict` beside `sequence.fa.gz`, the bundle’s compressed reference. Check that `ls` lists the dictionary there. That’s the copy GATK uses in the dialog run.

A [read group](../../GLOSSARY.md#read-group) is the `@RG` entry in a BAM header that names the sample and library. GATK requires it and uses its sample name for the VCF column. The mapping in Reference Files for GATK sets that name to `HG002`. If you mapped in the app with the defaults, the column is named for the full read bundle, `HG002.chr20.10.0-10.5Mb`. The alignment should also be [shotgun](../../GLOSSARY.md#shotgun) data, made from DNA broken at random, for the amplicon reason given in [Choosing a tool](#choosing-a-tool).

For the phased route only, also install **Variant Phasing** (`phasing`) from **Tools > Plugin Manager…** as you did for GATK Core.

## Procedure

### Open the Call Variants dialog

1. Under Analyses in the sidebar, click the HG002 mapping result. Wait for the `chr20_10.0-10.5Mb` sequence and ruler to appear. LGE selects the only contig in the table and opens the reference bundle in the result, where the `HG002 minimap2` track lives. [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) shows the layout.
2. Choose **Tools > Variant Calling > Call Variants…**. The same dialog opens from the **Call Variants…** button on the **Variant Calling** tab, one of the [six tabs](../04-alignments/02-reading-an-alignment.md#the-inspector-summary-and-the-analysis-tabs) under the **Analysis** tab of the [Inspector](../../GLOSSARY.md#inspector), the pane at the right of the window. Both are grayed out until the loaded bundle holds a sorted and indexed BAM track, which a track mapped in LGE already is.

### Read the GATK HaplotypeCaller dialog {#select-gatk-haplotypecaller-and-read-the-dialog}

Click **GATK HaplotypeCaller** in the tool sidebar, whose subtitle reads "Germline SNP and indel calling with standard VCF genotypes." A badge reading "Requires GATK Core Pack" or "Requires GATK4" means the pack, or GATK inside it, is not ready yet.

In the right pane, **Overview** shows the **Alignment Track** picker and **Output Variant Track Name**. **Thresholds** lists **Minimum Allele Frequency** and **Minimum Depth**. **GATK HaplotypeCaller settings** shows only the message "GATK HaplotypeCaller will write a standard genotype VCF for the selected BAM." **Extra arguments** is a text field. Its gray hint `--call-indels` is an example for [LoFreq](../../GLOSSARY.md#lofreq), another caller in the dialog. LGE leaves the hint out of the command. Once you select a track, the line at the bottom reads "Ready to run GATK HaplotypeCaller on <track>."

<!-- SHOT: call-variants-dialog-gatk -->

The Thresholds fields do nothing for GATK HaplotypeCaller. They drive the threshold filter the other callers' output passes through, which [Three kinds of filter](../01-foundations/05-variants-and-vcf.md#three-kinds-of-filter) describes, but the dialog leaves them out of the command it runs, so they reach neither GATK nor the run's provenance. GATK decides which alleles to write from its own genotype likelihoods, scores for how well the reads fit each possible genotype.

### Run HaplotypeCaller

Check that the Alignment Track picker names `HG002 minimap2`, or `HG002 minimap2 [dup-marked]` after duplicate marking, leave every field alone, and click **Run**. If it names another sample, close the dialog and click another `minimap2-` result. Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P).

The row runs `lungfish-cli variants call --caller gatk`, which runs GATK inside the `gatk-core` environment, writes the VCF to the bundle's `variants/gatk/` folder, and attaches it as a variant track described as "GATK HaplotypeCaller variants from <alignment>". Each call keeps its own run record, and Copy CLI Command on the row copies the command with every value the dialog chose. The dialog always asks for a plain VCF of variant positions, `--emit-ref-confidence NONE`, never a GVCF. That matters only when you combine this sample with others, which [Joint Genotyping](02-joint-genotyping.md) covers and which needs a GVCF from the command line.

### Find the HG002 calls in the Variants tab {#read-the-calls-in-the-variants-tab}

With the bundle still open, look in the **Variants** tab of the [table drawer](../../GLOSSARY.md#table-drawer). [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md#open-the-variants-tab) shows the layout. The table can include rows from earlier tracks, such as bcftools, alongside the new calls. The new track’s default name is `HG002 minimap2 • GATK HaplotypeCaller`. To read it alone, open the Inspector, click its **View** tab, click **Annotations** under **View Settings**, and under **Variant Tracks** clear the box of every other track. Set the **Region / Genome** switch above the table to **Genome**, and look at the count at the far right of the tab row. For a bundle with just this track, it reads `1,026 variants`. With other tracks hidden, it reads `1,026 of` followed by the total across all tracks.

### Call and phase HG002 variants with GATK and WhatsHap {#use-the-command-line-for-the-phased-route}

The phased route adds WhatsHap, a separate program that reads a set of calls and works out which nearby variants sit on the same copy of a chromosome. The dialog does not list it, so the route takes four steps, two in the app and two in Terminal.

1. Install the Variant Phasing (`phasing`) pack, as Before you start says.
2. Run `lungfish-cli variants phase` from the `LGE GATK` folder, as [On the command line](#on-the-command-line) shows. It runs GATK and then WhatsHap and writes `phased/HG002.phased.vcf.gz`.
3. Run the `tabix` line of that block, which writes an index, only if another program will read the file, since LGE's import does not need it.
4. With the HG002 mapping result still open, import the phased VCF through the **VCF Variants** card of the Import Center, as [Importing Existing VCFs](../05-variants/06-importing-existing-vcfs.md#open-the-import-center-and-choose-the-vcf) shows.

## Settings

The GATK HaplotypeCaller entry shows five controls. Where the dialog's `variants call` command has a matching flag, the entry names it, with the phased route's flag where that differs.

**Alignment Track.** Chooses which alignment GATK reassembles reads from. The default is the first analysis-ready BAM track the bundle holds, meaning one whose file and index are both present, or its `[dup-marked]` copy when that first track is the `[unmarked]` original of a Mark Duplicates run, and not the alignment on display. Change it when the bundle holds more than one alignment, and prefer whole-genome or exome shotgun data over amplicon data. For the phased route the alignment also decides how much phasing can work, since [read-backed phasing](../../GLOSSARY.md#read-backed-phasing) links two variants only when single reads or read pairs span both. On the command line this is `--alignment-track`, or `--bam` for the phased route.

**Output Variant Track Name.** Names the variant track the run creates, while the VCF itself is saved under a generated file name. The default is the alignment name, a bullet, and the tool name, and a name already in use gets a number added so runs never overwrite each other. Change it when you want a clearer label. On the command line this is `--name`.

**Minimum Allele Frequency.** Has no effect on GATK HaplotypeCaller, because the dialog leaves it out of the command. The field shows 0.05 because the dialog draws it for every caller, and the other callers use it. Leave it alone here.

**Minimum Depth.** Has no effect on GATK HaplotypeCaller, for the same reason. [Depth](../../GLOSSARY.md#depth), also called coverage, is the number of reads covering one position. The field shows 10 and accepts a whole number or a blank. Leave it alone here.

**Extra arguments.** Passes text straight to GATK without LGE checking it, after the options the dialog sets. The default is empty, which is right for almost every run. Use it for a GATK option the dialog does not set, such as an [interval list](../../GLOSSARY.md#interval-list). It cannot change [ploidy](../../GLOSSARY.md#ploidy), the number of copies of each chromosome, the calling threshold, or any other option the dialog always sends, [listed below](#on-the-command-line), because the dialog sends `--ploidy 2` and `--stand-call-conf 30.0`, which reach GATK as `--sample-ploidy` and `--standard-min-confidence-threshold-for-calling`, and GATK stops with an error when an option is given twice. On the command line this is `--extra-args`, and for the phased route `--extra-gatk-args`, which reaches only the GATK half.

## Reading the results

The recorded HG002 run wrote 1,026 VCF rows. LGE assigns the `Type` column from the first alternate allele for ordinary sequence changes. It labels a row with a `*` allele `COMPLEX`. In VCF, `*` marks an allele missing at that position because a deletion spans it. The recorded tally divides the rows into 843 [SNVs](../../GLOSSARY.md#snv), or single-base changes, 178 indels, or insertions and deletions, and 5 complex rows. With only the GATK track shown, click the **SNV** chip and then the **Indel** [chip](../05-variants/02-reading-the-variant-browser.md#filter-with-the-preset-chips) to check their counts. The 5 complex rows account for the rest of the 1,026.

In a [genotype](../../GLOSSARY.md#genotype), `0` means the reference allele and `1` and `2` mean the first and second alternate alleles. The recorded run had 589 `0/1` rows, which are [heterozygous](../../GLOSSARY.md#heterozygous) for the reference and first alternate alleles. Another 418 were `1/1`, [homozygous](../../GLOSSARY.md#homozygous) for the first alternate allele. The 19 `1/2` rows are heterozygous too, with two different alternate alleles. About 57 percent of the recorded rows are `0/1`, or about 59 percent heterozygous if you include the 19 `1/2` rows. With only the GATK track shown, click **Genotypes** in the **Calls / Genotypes** switch, right-click the `GT` header, choose **Filter GT Equals…**, type `0/1`, and click **Apply**. The count reads `589 genotypes` on the recorded run. **Clear Genotype Column Filters** in the same menu removes the filter. Read genotype notation in full in [Variants and VCF Files](../01-foundations/05-variants-and-vcf.md#the-eight-standard-columns-and-what-may-follow-them).

The `Quality` column shows [QUAL](../../GLOSSARY.md#qual), the caller’s Phred-scaled confidence in the alternate-allele call at that position. Each increase of 10 points divides the model’s estimated error probability by ten. A QUAL of 30 corresponds to an estimated error probability of about one in a thousand under the caller's model. The dialog sends `--stand-call-conf 30.0`, which sets the minimum confidence for emitting a call in this run. The recorded mean was 903, and some values reached the thousands. Check a call whose QUAL sits just above 30 before you trust it.

In the recorded run, the mean per-sample depth across the 1,026 called positions was 38 reads per position. The mean across the full reference region was 44.7 reads per position. The two averages cover different positions and may also count different sets of reads because GATK applies read filters.

The recorded GVCF from the same reads had 48,057 rows. Of those, 46,858 were reference blocks. Each block groups consecutive positions called homozygous reference with genotype quality scores in the same range. The other 1,199 rows recorded a specific alternate allele. That is more than the 1,026 rows in the final call set because a GVCF can retain candidate alleles that genotyping does not turn into final calls.

The phased output still had 1,026 rows. A `0/1` genotype leaves the allele order unspecified. In `0|1` and `1|0`, the bar marks the order as meaningful within a phase set. Within each of these [phase sets](../../GLOSSARY.md#phase-set), the first allele belongs to one chromosome copy and the second to the other. That copy order is local to the phase set. In the recorded run, 373 of the 589 `0/1` calls were phased across 125 phase sets. The remaining 216 stayed `0/1`, so the output gives no phase assignment for those calls.

## What good looks like

Check the sample name in the **Samples** tab of the table drawer. It should match the read group's sample name, `HG002` from the mapping in Reference Files for GATK or `HG002.chr20.10.0-10.5Mb` from a window mapping with defaults. A different name is a reason to check which alignment the run used.

Check the total against the benchmark's 961 records, which [Importing Existing VCFs](../05-variants/06-importing-existing-vcfs.md) attaches beside your calls from `Practice Data/hg002-chr20`. The recorded run has 1,026 rows, or 65 rows more, about 7 percent. The benchmark was built from deeper data by several methods. Compare positions and alleles directly to see which calls agree, even if two call sets have equal totals. A count of a few dozen rows or tens of thousands in a file expected to contain final calls is a reason to check the input and output type.

The `0/1` rows made up about 57 percent of this run. That fraction describes the fixture. An unusually high or low fraction on its own does not establish the cause. For example, a command-line run with `--ploidy 1` would not report two-allele genotypes.

Check that the run finished. The row in the Operations Panel should show that it completed, and the bundle should show the new variant track. If a run fails, LGE attempts to remove output files created by that run. The provenance record names the GATK version and records the exact command. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows where to read it.

## On the command line

Run these from the `LGE GATK` working folder with the variables from [Reference Files for GATK](04-reference-packs.md#before-you-start) set. Every `lungfish-cli gatk` command prints the GATK command and stops unless you add `--execute`, while `variants call` runs at once. The CLI Reference lists `variants phase` under [Calling variants](../appendices/cli-reference.md#calling-variants) and `gatk haplotype-caller` under [Human Germline Variants (Experimental)](../appendices/cli-reference.md#human-germline-variants-experimental), and `lungfish-cli variants call --help` lists the GATK flags of `variants call`.

```bash
# The dialog's own call, attached to the bundle that owns the track
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants.lungfish"
BUNDLE="$PROJECT/Analyses/minimap2-2026-09-27T11-10-11/GRCh38.chr20.10.0-10.5Mb.lungfishref"
lungfish-cli variants call \
    --bundle "$BUNDLE" \
    --alignment-track "HG002 minimap2" \
    --caller gatk

# A genotyped VCF from loose files in the working folder
cd "$HOME/Documents/LGE GATK"
lungfish-cli gatk haplotype-caller \
    --reference GRCh38.chr20.10.0-10.5Mb.fasta \
    --bam HG002.sorted.bam \
    --output HG002.chr20.vcf.gz \
    --emit-ref-confidence NONE --execute

# The phased route, GATK then WhatsHap, then an index for the result
lungfish-cli variants phase \
    --reference GRCh38.chr20.10.0-10.5Mb.fasta \
    --bam HG002.sorted.bam \
    --output-vcf phased/HG002.phased.vcf.gz \
    --output-dir phased --execute
"$TOOLS/htslib/bin/tabix" -p vcf phased/HG002.phased.vcf.gz
```

Use the same mapping result name as in Before you start. `--alignment-track` takes a track's identifier or, as here, its name when only one track carries it. The `variants call` command takes the values the dialog sends, a plain VCF, `--ploidy 2`, `--pcr-indel-model CONSERVATIVE`, `--stand-call-conf 30.0`, `--max-alternate-alleles 6`, and `--pair-hmm-threads 4`, as its defaults, and `--intervals` restricts it to the regions of a BED file or interval list. One default of `gatk haplotype-caller` differs from the dialog's. It writes a GVCF unless you pass `--emit-ref-confidence NONE`, where the dialog always writes a plain VCF. Its `--ploidy` defaults to 2, as the dialog's does, and setting 1 gives a haploid call set. The phased route always writes genotyped calls, since WhatsHap cannot phase a GVCF. On the recorded run `gatk haplotype-caller` with `--emit-ref-confidence NONE` wrote the same 1,026 rows as the dialog.

## Next

Continue to [Joint Genotyping](02-joint-genotyping.md), which calls HG002's parents as well and genotypes the three together. To read these calls beside the part's other call sets in the window, [Importing Existing VCFs](../05-variants/06-importing-existing-vcfs.md) attaches any VCF to a bundle.
