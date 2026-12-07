---
title: Importing Existing VCFs
chapter_id: 05-variants/06-importing-existing-vcfs
audience: bench-scientist
prereqs: [01-foundations/05-variants-and-vcf, 05-variants/02-reading-the-variant-browser]
estimated_reading_min: 14
task: Import a VCF produced somewhere else onto a reference bundle so its rows sit beside your own calls in the Variants tab.
tags: [variants, vcf, import, import-center, benchmark, table-drawer]
tools: [bcftools]
parameters_refs: [import.vcf]
entry_points:
  - "File > Import Center… > Variants > VCF Variants"
  - "Drag a VCF onto the viewport (always builds a new variant-only bundle)"
  - "CLI: lungfish-cli import vcf"
shots:
  - id: import-center-vcf-card
    caption: "The Variants tab of the Import Center showing the VCF Variants card and its Import… button."
  - id: name-imported-variant-bundle
    caption: "The Name Imported Variant Bundle prompt that appears when no reference bundle is open, with the project path in its message and the file's base name filled into the text field."
  - id: imported-benchmark-in-variants-tab
    caption: "The Variants tab of the table drawer after the benchmark import, with the Variant Track column separating the benchmark rows from the bcftools and LoFreq rows."
illustrations: []
glossary_refs: [accession, assembly, bcf, bcftools, benchmark-vcf, filter, fixture, genome, genotype, heterozygous, hg002, homozygous, import-center, inspector, lofreq, pipeline, plugin-pack, ploidy, provenance, qual, reference-bundle, sidebar, table-drawer, tabix, variant-caller, variant-only-bundle, variant-track, vcf]
features_refs: [import.vcf]
fixtures_refs: [hg002-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

You may already have a [VCF](../../GLOSSARY.md#vcf) from another program when you open Lungfish Genome Explorer (LGE). A VCF is a tab-separated text file of variant records. More than one record can refer to the same position, as [Walking through one row](../01-foundations/05-variants-and-vcf.md#walking-through-one-row) explains. It might be a published study's supplementary file, a clinical laboratory's variant file, a consortium’s benchmark call set for specific regions, or the output of a [pipeline](../../GLOSSARY.md#pipeline), a chain of analysis programs, you ran last year. This chapter gets that file into LGE so its rows sit in the same table as your own calls.

Each VCF position is on a named reference sequence, also called a contig. The matching [reference bundle](../../GLOSSARY.md#reference-bundle) contains the sequences those coordinates refer to. LGE answers the question from what you have open, not from the file. If a reference bundle is open in the viewport, including the reference bundle inside a mapping result, the VCF attaches to it as a new [variant track](../../GLOSSARY.md#variant-track). If no bundle is open, LGE asks you to name a new bundle built around the VCF alone. If no project is open, it refuses. Open the bundle the variants belong to before you import, and treat that choice as the real work.

A variant track names one set of calls in the table. An already-open human Variants table and a separate, already-open SARS-CoV-2 table use the same labels. **Chrom** names the reference sequence, and **Position** gives the coordinate on that sequence.

## Why you would do this

We’ll use a [fixture](../../GLOSSARY.md#fixture) from [HG002](../../GLOSSARY.md#hg002), a human reference sample. The reference in this example spans 500,001 bases of chromosome 20. The <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> consortium compares evidence from several sequencing technologies and [variant callers](../../GLOSSARY.md#variant-caller) to build its benchmarks. The fixture’s [benchmark VCF](../../GLOSSARY.md#benchmark-vcf) contains the published benchmark calls for this region.

[Calling Variants](01-calling-variants-from-amplicons.md) compares calls made with [bcftools](../../GLOSSARY.md#bcftools) and [LoFreq](../../GLOSSARY.md#lofreq) on the fixture reads. In the saved HG002 demo, the two tracks show 1,040 and 862 rows, respectively. Importing the benchmark adds its rows to the table alongside the two caller tracks. Matching positions, reference alleles, and alternate alleles (`Alt`) indicate agreement when the records use the same reference sequence and represent the change in the same way. Agreement across all three tracks supports the call. A missing benchmark row leaves the call without that comparison.

The same reasoning covers a reviewer's VCF behind a published figure, a collaborator's calls from another pipeline, or a clinical lab's variant file. In every case the value comes from putting the outside file beside your own rows, where the `Variant Track` column names the variant track each row belongs to, which for an imported VCF is the file's name.

## Before you start

You need a project open, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows.

For the import exercise, open **Human Mapping and Variants** from **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. The demo includes the reads and reference used in [Calling Variants](01-calling-variants-from-amplicons.md). The benchmark VCF is ready to import from `Practice Data/hg002-chr20/`, where its `.tbi` index sits beside it. To download the files yourself instead, follow the rest of this section.

The HG002 practice data cover a region of chromosome 20. Download `HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz` and its index `HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz.tbi` from the [hg002-chr20 fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains. Leave the `.gz` file compressed. The `.tbi` is a [tabix](../../GLOSSARY.md#tabix) index, a small companion file that lets a reader jump straight to a region. LGE reads the rows from the `.vcf.gz` alone, so you never select the `.tbi`.

Work through [Calling Variants](01-calling-variants-from-amplicons.md) first, which leaves the `HG002 bcftools` and `HG002 LoFreq` tracks in the reference bundle inside the mapping result. The project holds two copies of the reference. The one you picked sits under **Reference Sequences** in the [sidebar](../../GLOSSARY.md#sidebar) and has no tracks. The other is the copy inside the `minimap2-` result under **Analyses**, which holds the two caller tracks, so import the benchmark into that one. If you want to see the finished import, open **Human Mapping and Variants (with results)**. Under **Analyses**, the reference bundle inside `minimap2-2026-09-25T00-00-00` already has the `HG002.chr20.10.0-10.5Mb.benchmark.vcf` track beside the two caller tracks. If you import with no bundle open, [Import with no bundle open](#import-with-no-bundle-open) builds a [variant-only bundle](../../GLOSSARY.md#variant-only-bundle) from the benchmark alone instead.

No [plugin pack](../../GLOSSARY.md#plugin-pack), a group of tools LGE installs on request, is needed. LGE reads VCF with code built into the app.

## Procedure

The first four sections import onto an existing bundle, the path you want. The last describes what happens when no bundle is open.

### Open the HG002 mapping result {#open-the-bundle-the-variants-belong-to}

Click the `minimap2-` mapping result under **Analyses** in the sidebar, and wait for the viewport to show the `chr20_10.0-10.5Mb` sequence and ruler. Its name carries a date, and it is the result you called variants on. The Import Center attaches a VCF to the bundle on display, and for a mapping result that is the reference bundle inside it, so the benchmark will land beside the two caller tracks. One click on a single reference bundle or mapping result in the sidebar works the same way. This step decides where the variants go, and no later prompt asks again. If the benchmark lands in a bundle under **Reference Sequences** by mistake, right-click it in the sidebar, choose **Delete Variant Tracks…**, and import again.

The bundle from Calling Variants is the right one, because the benchmark's positions are measured on the same 500 kilobase slice, named `chr20_10.0-10.5Mb`, whose own positions start at 1. LGE does not check that a VCF's coordinates belong to the open sequence, and it does not shift positions to fit, so the check is yours, as [What good looks like](#what-good-looks-like) sets out. If the VCF names a sequence differently from the bundle, for example `20` for `chr20`, LGE renames it to the bundle's name when it can match them, and the `Chrom` column shows the bundle's name, while a name it cannot match stays as the VCF wrote it.

### Import the benchmark with VCF Variants {#open-the-import-center-and-choose-the-vcf}

Open the [Import Center](../../GLOSSARY.md#import-center) with **File > Import Center…** (Cmd-Shift-I), which [The Import Center](../01-foundations/06-the-lungfish-project.md#the-import-center) describes. Click the **Variants** tab. This tab has one card, **VCF Variants**, which lists the accepted extensions, `.vcf, .vcf.gz`. Click its **Import…** button, or drag the file from Finder onto the card, which takes the same path.

<!-- SHOT: import-center-vcf-card -->

In the file panel, select `HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz` from the folder you saved it in, which for the demo project is `Documents/LGE Demo Projects/Human Mapping and Variants.lungfish/Practice Data/hg002-chr20`, and click **Open**, leaving the `.tbi` alone. The panel accepts several files at once, and each becomes its own track on the open bundle. It offers only `.vcf` and `.gz` files, so a [BCF](../../GLOSSARY.md#bcf), the compact binary form of a VCF, cannot be chosen here. Convert one to VCF in Terminal first, as [Finding the program](../appendices/cli-reference.md#finding-the-program) introduces. Terminal does not search LGE's own bcftools, which comes with the Required Setup pack and sits in the [storage folder](../01-foundations/06-the-lungfish-project.md#where-lge-keeps-its-tools) (`~/.lungfish` for a Preview copy), so type its full path, `~/.lungfish/conda/envs/bcftools/bin/bcftools view -O v -o file.vcf file.bcf`, where `-O v` asks for plain VCF output and `-o` names the new file.

Dragging a VCF onto the viewport never attaches it to the open bundle, because it always takes the [no-bundle path](#import-with-no-bundle-open), so use the Import Center or the command line for that.

### Check the import in the Operations Panel {#wait-for-the-import-to-finish}

Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). A row titled `Importing HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz` appears with the detail `Importing VCF variants (Auto)...`, where `Auto` names the import profile in force, the memory setting the Settings section describes, and the command's own progress messages replace that detail within a moment. For this HG002 import, the finished row reads `961 variants imported`. LGE reloads the bundle and the Variants tab updates automatically. The row runs `lungfish-cli import vcf`, the command [On the command line](#on-the-command-line) shows. Right-click the row and choose **Copy CLI Command** (CLI is short for command-line interface) to copy a command that repeats the import.

LGE reads the VCF's rows into a database inside the bundle's `variants/` folder and records the import in a [provenance](../../GLOSSARY.md#provenance) record beside it. The new track is named after the file, without its last extension, so `HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz` arrives as `HG002.chr20.10.0-10.5Mb.benchmark.vcf`, and its id, the bundle's internal name for the track, also drops `.vcf`, leaving `HG002.chr20.10.0-10.5Mb.benchmark`.

An import never overwrites a track. Import a file whose name matches a track the bundle already holds, and its rows become a second track whose id gains `-2`, as in `HG002.chr20.10.0-10.5Mb.benchmark-2`. The `Variant Track` column shows the same name for both, so import a file twice only on purpose. Replacing a track takes an explicit choice, the `--replace` flag of the command line.

Only one operation can work on a bundle at a time. If a variant-calling run is still going, LGE shows an alert titled **Operation in Progress** and does not queue the import, so wait and start it again. If LGE refuses to start the import and shows an alert titled **Project Is Open Read Only**, [I cannot write to my project](../appendices/troubleshooting.md#i-cannot-write-to-my-project) explains what to check.

### Read the benchmark in the Variants tab

Look in the **Variants** tab of the [table drawer](../../GLOSSARY.md#table-drawer). The same table shows `HG002 bcftools`, `HG002 LoFreq`, and the benchmark. Check the `Variant Track` column to see which track a row came from. [Reading the Variants Table](02-reading-the-variant-browser.md#what-it-is) describes the rest of the table. Click the `Position` header once to sort ascending and read the three interleaved.

<!-- SHOT: imported-benchmark-in-variants-tab -->

To read the benchmark alone, open the [Inspector](../../GLOSSARY.md#inspector), the pane at the right of the window, click its **View** tab, click **Annotations** under **View Settings**, and under **Variant Tracks** clear the boxes of `HG002 bcftools` and `HG002 LoFreq`. Set the **Region / Genome** switch above the table to **Genome**, and look at the count at the right end of the tab row. `961 of 2,863` means 961 rows are showing out of the 2,863 variants across all three tracks.

### Import with no bundle open

Import a VCF with no reference bundle or mapping result on display or selected in the sidebar, and an alert appears titled **Name Imported Variant Bundle**. Its message names the project folder the bundle will be saved into, and a text field holds the VCF's base name, its file name without `.vcf.gz`. Buttons read **Create** and **Cancel**.

<!-- SHOT: name-imported-variant-bundle -->

Click **Create** and LGE builds a variant-only bundle, a `.lungfishref` bundle holding variant rows and no reference sequence, and opens it. You can read, sort, and filter its rows as in [Read the benchmark in the Variants tab](#read-the-benchmark-in-the-variants-tab), but with no reference sequence there are no bases to show. If a bundle of that name already sits in the project folder the message names, **Create** replaces it, and it cannot be recovered from inside LGE, so compare the name with that folder first.

The bundle records a default [ploidy](../../GLOSSARY.md#ploidy), the number of copies of each chromosome an organism carries, as `auto` for a single file and `haploid` when several VCFs dropped on the viewport together are merged into one track. LGE also reads the VCF's contig lines, the header lines that name each sequence, for an [assembly](../../GLOSSARY.md#assembly) or an NCBI [accession](../../GLOSSARY.md#accession) it recognizes, and downloads and attaches that reference from NCBI in the background, in a row of the Operations Panel that you can cancel. The benchmark's header lists the whole GRCh38 human assembly, so this path would fetch a whole human [genome](../../GLOSSARY.md#genome), about 3.1 billion bases, for a 500 kilobase example, which is why opening the right bundle comes first.

With no project open at all, an alert titled **No Project Open** asks you to open or create one first.

## Settings

The VCF Variants card has no controls of its own. One preference shapes the import.

**Import profile.** Chooses how much memory the import may use while writing the VCF's rows into the bundle's database, a preference under **VCF Import** in **Settings > General** rather than a control on the card. The default is **Auto**, which picks **Fast**, **Low Memory**, or an ultra-low-memory profile from the file's size and your Mac's memory, so it suits the 40 KB benchmark file. Choose **Fast** for a VCF of a few gigabytes on a Mac with 32 GB of memory or more, and **Low Memory** when a Mac with 8 or 16 GB slows to a crawl during a large import, since only **Auto** takes the ultra-low-memory profile, from about 5 GB of file, or 2 GB on a Mac with 16 GB or less. On the command line this is `--import-profile`.

## Reading the results

With the two caller tracks hidden, as [Read the benchmark in the Variants tab](#read-the-benchmark-in-the-variants-tab) shows, the table lists 961 benchmark records across the 500,001-base HG002 reference region, about one record per 520 bases. The 1000 Genomes Project found that a person's genome differs from the human reference at roughly one base in 700, and a short stretch can run denser, so one in 520 is ordinary. The **Variant Track** column identifies the benchmark and the two caller tracks. In the recorded example, the bcftools track has 1,040 rows and the LoFreq track has 862.

The table’s **Filter** column shows the VCF’s [FILTER](../../GLOSSARY.md#filter) value. It reads `PASS` for all 961 benchmark rows, so the **PASS** chip, a one-click filter button above the table, keeps them, while it hides the bcftools track entirely, because every bcftools row reads a bare `.`, as [FILTER, and the flags callers actually write](../01-foundations/05-variants-and-vcf.md#filter-and-the-flags-callers-actually-write) explains.

The benchmark reports a `Quality` value of 50 on every row. Sorting by `Quality` gives all those rows the same rank. `Quality` is the [QUAL](../../GLOSSARY.md#qual) score, a Phred-scaled score for the variant call. The benchmark's uniform score of 50 and the recorded bcftools scores of 3.2 to 228.4 come from different sources and do not rank the calls on a shared confidence scale.

The benchmark’s `Type` column shows 809 single-base substitutions, 77 deletions, and 75 insertions. LGE uses the first alternate allele with a sequence to classify a row that lists multiple alternates. Click the **SNV** chip and the count reads `809 of 2,863`, click **Indel** instead and it reads `152 of 2,863`, then click **Clear**. LoFreq called no insertions or deletions, because it skips them unless asked, so those 152 benchmark rows were never within its reach.

A [genotype](../../GLOSSARY.md#genotype) records which allele each chromosome copy carries. In the VCF, 0 means the reference allele, 1 means the first alternate allele under `Alt`, and 2 means the second alternate. In this diploid example, `0/1` means one copy carries the alternate allele. At a [homozygous](../../GLOSSARY.md#homozygous) alternate site labeled `1/1`, both copies carry it. The benchmark names its sample `HG002`. It contains 571 rows with `0/1`, 1 with `1/0`, 374 with `1/1`, 4 with `1/2`, and 11 with `2/1`. The file writes `1/0` and `0/1` in different orders for the same unphased genotype. The slash means the two copies have no assigned order. In a `1/2` or `2/1` row, the two copies carry different alternate alleles. The Calls table has no genotype column, so click **Genotypes** in the **Calls / Genotypes** switch, right-click the `GT` header, choose **Filter GT Equals…**, type `0/1`, and click **Apply**, and the count reads `571 genotypes`, after which **Clear Genotype Column Filters** in the same header menu removes the filter.

Position 250,527 is a [heterozygous](../../GLOSSARY.md#heterozygous) site, one copy changed and one not. To see it, switch back to **Calls**, show both caller tracks, set the switch to **Region**, go to `chr20_10.0-10.5Mb:250527` with **Sequence > Go to Location…** (Cmd-L), and read `Ref`, `Alt`, and `AF`. The benchmark reads `0/1` there, a reference `C` and an alternate `T`. Both callers agree, LoFreq with an allele frequency of 0.571, 57 percent of the reads, close to the half a heterozygous site gives, and bcftools with its own `0/1`.

## What good looks like

First, check that the imported sequence name matches the bundle. Sort `Chrom` ascending and then descending and read the first row each time. On this fixture both read `chr20_10.0-10.5Mb`, so every row of every track does. A track whose `Chrom` differs joined the wrong bundle, and every position it reports is meaningless.

Second, check that the positions land inside the reference. The slice is 500,001 bases long, because the region from 10,000,000 to 10,500,000 counts both ends, so positions run from 1 to 500,001. Sorted both ways, the benchmark alone runs from 2,078 to 499,138. A position above 500,001 cannot lie on this sequence, so a track that has one was probably called against a different slice or assembly.

Third, check the row count against the region. At roughly one variant in 700 bases, 500 kilobases hold about 700, and the three tracks here hold 862, 961, and 1,040. A handful of rows, or tens of thousands, probably means the file is not a call set for this slice.

Fourth, read the `Variant Track` column before drawing a conclusion from a filtered table. With three tracks in one table, a filter that empties the view may be correct, may read a column one track leaves empty, such as `AF`, which bcftools never writes, or may miss a track you thought was loaded. The `Variant Track` column tells you which.

## On the command line

`lungfish-cli import vcf` reproduces the import when `--output-dir` names an existing `.lungfishref` bundle. It validates the file, prints a summary, and attaches the VCF as a new variant track, named after the file unless `--name` gives another name. The flags used here are listed in [Importing into a project](../appendices/cli-reference.md#importing-into-a-project) in the CLI Reference. The block uses the conventions of [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block). Put your own mapping result folder in the `BUNDLE` line, listing the choices with `ls "$PROJECT/Analyses"` in the same Terminal window after the `PROJECT` line has run.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants.lungfish"
BUNDLE="$PROJECT/Analyses/minimap2-2026-09-27T11-21-19/GRCh38.chr20.10.0-10.5Mb.lungfishref"
VCF="$PROJECT/Practice Data/hg002-chr20/HG002.chr20.10.0-10.5Mb.benchmark.vcf.gz"

lungfish-cli import vcf "$VCF" --output-dir "$BUNDLE"

lungfish-cli import vcf "$VCF" --output-dir "$BUNDLE" \
  --replace HG002.chr20.10.0-10.5Mb.benchmark
```

The summary ends "VCF import complete" and names the track it attached, and its `Variants` line reads 961. Once the bundle also holds the two caller tracks, the Variants tab counts 2,863 variants in all.

The second command shows `--replace` with a track id, which swaps the new database and record in for that track's. `lungfish-cli bundle list "$BUNDLE" --tracks` prints the ids of the tracks a bundle holds.

## Next

This is the last chapter in Variants. For publishable calls on a person or a macaque, continue to [Reference Files for GATK](../06-human-germline-variants/04-reference-packs.md), the first chapter of Human Germline Variants (Experimental), which calls HG002 and its parents with GATK. For a sample that may hold more than one organism, go on to [Read Classification](../06-classification/01-what-is-classification.md). Either way, [Reading the Variants Table](02-reading-the-variant-browser.md) reads the three tracks you now have.
