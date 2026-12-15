---
title: The Viral Recon Wizard
chapter_id: 04-alignments/05-viral-recon-wizard
audience: bench-scientist
prereqs: [01-foundations/03-amplicon-vs-shotgun, 01-foundations/07-plugin-packs, 03-reads/02-downloading-from-sra, 04-alignments/01-mapping-reads-to-a-reference, 04-alignments/03-primer-trimming]
estimated_reading_min: 20
task: Run the nf-core/viralrecon pipeline from a four-control wizard so one SARS-CoV-2 amplicon sample yields an alignment, variant calls, a consensus genome, and lineage assignments in one pass.
tags: [alignments, workflows, viralrecon, nf-core, nextflow, amplicon, consensus, sars-cov-2]
tools: [nextflow, nf-core/viralrecon, bowtie2, ivar, bcftools, pangolin, nextclade]
parameters_refs: [workflow.viral-recon]
entry_points:
  - "Tools > Variant Calling > Viral Recon (SARS-CoV-2)…"
  - "CLI: lungfish-cli workflow run nf-core/viralrecon"
  - "CLI: lungfish-cli bundle export-report --input <table> --preset ryan-variant --output <folder>"
shots:
  - id: viral-recon-menu-item
    caption: "The open Tools > Variant Calling submenu, with Viral Recon (SARS-CoV-2)… as its second item below Call Variants…"
  - id: viral-recon-wizard-overview
    caption: "The Viral Recon pane of the FASTQ/FASTA Operations dialog, showing the header with its Docker Desktop note, the Inputs section with its read-layout caption, the Scheme menu reading Choose a scheme… with its two captions and the link Why isn't my scheme listed?, Minimum mapped reads, the collapsed Advanced disclosure, and the footer line beside Run."
  - id: viral-recon-advanced-open
    caption: "The Advanced disclosure expanded, showing the annotation note, the Choose GFF... button, and the Extra parameters field with its schema-checking caption."
  - id: viral-recon-inspector-outputs
    caption: "The Inspector after a finished run, headed by the sample name and listing the Consensus, Lineage, and Quality sections with one row per output file."
illustrations:
  - id: viral-recon-flow
    brief: "A left-to-right pipeline flow on a white background. Boxes in order, joined by Deep Ink arrows, read 'FASTQ reads', 'Bowtie2 maps', 'iVar trims primers', 'iVar calls variants (AF 0.25 or more)', 'bcftools writes the consensus (AF 0.75 or more, depth under 10 masked as N)', then two boxes side by side, 'Pangolin lineage' and 'Nextclade clade'. Under each output a small Lungfish Creamsicle tag names where it appears in LGE, 'Viral Recon Alignment track', '<sample> Variants track and the Variants tab', 'Consensus section of the Inspector', 'Lineage section of the Inspector'. IBM Plex Mono for the tool names."

glossary_refs: [adapter, alignment-track, allele-frequency, amplicon, amplicon-dropout, annotation, bam, checksum, consensus-fasta, container, coverage-breadth, depth, docker, fastp, genbank, gff, inspector, interleaved-fastq, ivar, lineage, materialization, mosdepth, multiqc, nextflow, nextstrain-clade, nf-core, operations-panel, paired-end, pango-lineage, pipeline, primer-scheme, provenance, read-bundle, reference-bundle, required-setup-pack, run-bundle, sample-sheet, shotgun, table-drawer, titer, vcf, virtual-bundle]
features_refs: [align.viral-recon, bundle.export-report]
fixtures_refs: [sarscov2-srr36291587]
brand_reviewed: false
lead_approved: false
---

## What it is

A [pipeline](../../GLOSSARY.md#pipeline) is a fixed chain of analysis steps that runs from start to finish without stopping to ask you anything. You supply reads at one end and collect an alignment, a list of variants, a consensus genome, and quality reports at the other. This chapter covers the Viral Recon wizard in Lungfish Genome Explorer (LGE), which runs one such pipeline on SARS-CoV-2 amplicon reads.

The pipeline is [nf-core/viralrecon](../../GLOSSARY.md#nf-core), an openly published workflow that rebuilds a virus's genome sequence from reads compared against a known reference. nf-core is a community that curates pipelines written in [Nextflow](../../GLOSSARY.md#nextflow), a language for describing analysis steps and the files passed between them. LGE pins release 3.0.0 of the pipeline, meaning it always runs that exact version, so the same reads give the same answer months apart. To see the pin, choose **About Lungfish Genome Explorer** from the app menu, the first menu after the Apple menu, and look under Workflow Credits for "Pinned 3.0.0 (395079f1d2)". A Preview build adds Preview to that menu item. The characters in parentheses name the exact code revision, and they matter only when you compare your results with someone else's.

Five programs do the main work inside the pipeline, and each owns one step.

| Program | What it contributes |
|---|---|
| Bowtie2 | Places each read where it best matches the reference |
| [iVar](../../GLOSSARY.md#ivar) | Cuts primer bases off the read ends, then calls the variant positions |
| BCFtools | Writes the [consensus genome](../../GLOSSARY.md#consensus-fasta), the sample's own sequence with its variants applied |
| Pangolin | Assigns the consensus a SARS-CoV-2 [lineage](../../GLOSSARY.md#lineage) name |
| Nextclade | Assigns the same consensus a clade, a branch of the virus family tree, under a second naming system |

<!-- ILLUSTRATION: viral-recon-flow -->

The wizard asks for a primer scheme and a minimum read count, keeps two more options under Advanced, shows a Platform control only when it cannot tell the machine, and settles everything else for you. It reads the sequencing platform from the read bundle, writes the [sample sheet](../../GLOSSARY.md#sample-sheet) that tells the pipeline which read files belong to which sample, fetches the reference genome, and stages the primer files, with no action from you. When the run finishes, LGE copies the outputs into your project and adds the alignment and the variants as tracks over one [reference bundle](../../GLOSSARY.md#reference-bundle). A track is a layer in the viewport. In a saved result, the ruler shows the reference coordinates used by both the alignment and variant tracks. The Inspector shows the sample name and lists the available files under headings such as **Consensus**, **Lineage**, and **Quality**.

The wizard handles one virus and one library design. The reference is always the Wuhan-Hu-1 genome `MN908947.3`, the [GenBank](../../GLOSSARY.md#genbank) record, an entry in NCBI's public sequence archive, that SARS-CoV-2 results are reported against, so the pane has no reference control. The trailing `.3` is the version of that record. An [amplicon](../../GLOSSARY.md#amplicon) protocol copies the target in overlapping PCR pieces, and its [primer scheme](../../GLOSSARY.md#primer-scheme) lists where each primer binds, as [Amplicons and Shotgun Sequencing](../01-foundations/03-amplicon-vs-shotgun.md#amplicon-sequencing) explains. A [shotgun](../../GLOSSARY.md#shotgun) library is made from DNA broken at random, so reads land anywhere on the genome. The examples here are SARS-CoV-2 because the pipeline is viral by design and the wizard accepts no other organism.

So use the wizard when your sample is SARS-CoV-2 amplicon material and you want the standard analysis in one pass, and use the separate mapping, primer-trimming, and variant-calling chapters for any other virus or for a shotgun library.

## Why you would do this

This part took this same run through each step by hand. [Mapping Reads to a Reference](01-mapping-reads-to-a-reference.md) placed the reads, [Primer Trimming an Alignment](03-primer-trimming.md) trimmed them, and [Call the trimmed amplicon track with iVar](../05-variants/01-calling-variants-from-amplicons.md#call-the-trimmed-amplicon-track-with-ivar) calls them. A pipeline offers something else, which is sameness from one sample to the next.

Consider a laboratory sequencing twenty SARS-CoV-2 samples a week for public-health surveillance. If sample 7 was mapped with different settings from sample 12, a difference between their consensus genomes could be biology or could be the settings, and nothing tells you which. A pipeline puts every sample through identical steps with identical parameters, so a difference in the output reflects a difference in the sample.

The pipeline also writes outputs you would probably not build by hand. [Amplicon dropout](../../GLOSSARY.md#amplicon-dropout) happens when one amplicon fails to amplify, so no reads cover that stretch of the genome and the variant caller reports nothing there. On screen, a stretch with no reads looks the same as a stretch that matched the reference perfectly. The Coverage Depth by Amplicon table is what tells the two apart.

This chapter's example is SRR36291587, a public SARS-CoV-2 run prepared with the QIAseq Direct amplicon kit and sequenced on an Illumina machine. A [paired-end](../../GLOSSARY.md#paired-end) run reads each fragment from both ends, and LGE stores the two mates of a sample together in one bundle. This run holds 85,199 read pairs.

## Before you start

You need a project open, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows.

Open the SARS-CoV-2 Amplicons demo project with **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. It already holds run `SRR36291587` under `Imports`, so the SRA download below is done. To fetch the reads yourself instead, follow the rest of this section.

To run your own samples, import the FASTQ files from the sequencer as one [read bundle](../../GLOSSARY.md#read-bundle) per sample, as [Importing FASTQ](../03-reads/01-importing-fastq.md#procedure) shows. A read bundle is the folder LGE makes from a sample's FASTQ files, with a name ending in `.lungfishfastq`, and it appears under `Imports` in the sidebar.

This chapter uses the sarscov2-srr36291587 fixture, the manual's name for its practice data. Its reads are not stored on GitHub, so download them into your project from the SRA as accession `SRR36291587`, as [Downloading Reads from the SRA](../03-reads/02-downloading-from-sra.md) shows. Developers can also open [The sarscov2-srr36291587 fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.40/Tests/Fixtures/sarscov2-srr36291587), which holds the `MN908947.3` reference, its [GFF3](../../GLOSSARY.md#gff) [annotation](../../GLOSSARY.md#annotation), expected variant files, and a script that rebuilds them. You do not need it, because the wizard fetches its own reference.

This pipeline runs its tools in [containers](../../GLOSSARY.md#container), sealed packages of a program and what it needs. LGE runs them through [Docker](../../GLOSSARY.md#docker) Desktop, a separate Mac application that LGE does not install. Download it from https://docker.com/products/docker-desktop, install it like any Mac application, and start it before you click **Run**, as [Tools that run in containers](../01-foundations/07-plugin-packs.md#tools-that-run-in-containers) explains.

Nextflow arrives with the [Required Setup pack](../../GLOSSARY.md#required-setup-pack), which the Welcome window offers to install the first time you open LGE. If you skipped that offer, choose **Tools > Plugin Manager…** (Cmd-Shift-B), open the **Packs** tab, and install the pack from its **Required Setup** section.

The first run downloads the reference and, through Nextflow, the pipeline and its container images over the internet. LGE first looks for the `MN908947.3` reference in the project's `Downloads` and `Reference Sequences` folders and uses a copy whose sequence name is that one or is missing, because the primer positions are written against that one record. If it finds none, it fetches the record into `Downloads`, and an earlier download there that holds another sequence goes to the Trash. Expect a first run on a laptop to take tens of minutes, most of it spent downloading containers. Later runs are faster.

## Procedure

### Opening the wizard

1. Click the SRR36291587 read bundle once in the sidebar to select it. The wizard takes the selected bundles as its input. With nothing selected, the line in the dialog's footer reads "Select at least one FASTQ dataset."

2. Choose **Tools > Variant Calling > Viral Recon (SARS-CoV-2)…**. It sits below **Call Variants…** because it ends in variant calls and a consensus genome. The dialog follows the layout [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) describes, with a footer that holds a status line, **Cancel**, and **Run**.

    <!-- SHOT: viral-recon-menu-item -->

3. Read the pane from the top, in screen order. A heading reads Viral Recon, with the line "SARS-CoV-2 consensus and variant analysis from FASTQ bundles. Requires Docker Desktop." beneath it. Next come the Inputs section, the Primer scheme section, the Minimum mapped reads section, and a collapsed Advanced disclosure, a section that stays closed until you click its triangle. Last, the footer line beside **Run** says what the wizard still needs.

    <!-- SHOT: viral-recon-wizard-overview -->

### Filling in the controls

1. Check the **Inputs** section. One selected bundle shows its path inside the project, and several show a count such as "3 FASTQ bundles selected." A line beneath reads `Platform: Illumina` or `Platform: Oxford Nanopore`, taken from the bundle's own record of the machine or from its read headers. For an Illumina sample this line needs nothing from you. For each Illumina bundle a caption says how its reads reach the pipeline, as the table after these steps sets out.

    The rest of this step covers the rare cases. Reads of unknown platform take the pipeline their read lengths suggest, Nanopore for long reads and Illumina for short ones. A **Platform** control appears here only when LGE still cannot settle the machine, as for PacBio reads, which the pipeline has no mode for, or for reads whose lengths fit neither. The section refuses three kinds of mistaken selection in orange, besides a bundle with no FASTQ reads, and each of the three messages says what to change. **Run** stays off until you change the selection. Illumina and Nanopore bundles chosen together must be split by platform. Two bundles whose sample names match, even when only their letter case differs, are refused, because the pipeline would mix their results. A sample name holding a space is refused too, because the pipeline's sample sheet does not accept one.

2. In the **Primer scheme** section, open the **Scheme** menu and choose **QIAseq Direct SARS-CoV-2 with Booster A · 240 bp**, the kit this library was prepared with. The menu starts empty, reading "Choose a scheme…", with a caption asking for the scheme the amplicons were made with, and **Run** stays disabled until you pick one. A second caption reads "Only SARS-CoV-2 schemes on MN908947.3 are listed, because Viral Recon maps reads to that genome." The menu lists the built-in schemes Viral Recon can use, which are 21 of the 96 that LGE ships. Each item reads the scheme's name, its amplicon size, and its upstream status when the scheme states one, as in "ARTIC SARS-CoV-2 V5.3.2 · 400 bp · validated" or "QIAseq Direct SARS-CoV-2 with Booster A · 240 bp". Items run from validated, tested, and draft ("draft, not validated upstream") to schemes with no stated status, and deprecated schemes come last. Among them are the eight kit schemes this chapter uses, which are four ARTIC versions (ARTIC SARS-CoV-2 V4, V4.1, V5.3.2, and V3), Midnight 1200 bp V1, NEB VarSkip Long v1, NEB VarSkip Short v1, and QIAseq Direct SARS-CoV-2 with Booster A, with their primer and amplicon counts in [Shipped schemes](../appendices/primer-schemes.md#shipped-schemes). [Which tool can use which scheme](../appendices/primer-schemes.md#which-tool-can-use-which-scheme) says why the other 75 are not listed. To match your kit, read its name and version number off the box or the protocol sheet and choose the menu name that says the same. A scheme from the project's Primer Schemes folder also appears, marked (Project), when Viral Recon can use it, and [Building a scheme from a BED file](../appendices/primer-schemes.md#building-a-scheme-from-a-bed-file) covers a kit that none of these names. A scheme imported on `NC_045512.2` alone is listed and runs, because LGE renames that sequence to `MN908947.3` when it stages the scheme. Under the menu a caption names the scheme's reference accession, its primer count, and its amplicon count, which for this scheme reads `MN908947.3 · 563 primers · 223 amplicons`. A wrong scheme trims the wrong positions and nothing on screen warns you, so compare the counts with your kit's documentation. Under the captions a link reads "Why isn't my scheme listed?" Beside it a count reads "1 project scheme is left out." or, for more, "3 project schemes are left out." Click the link to see each project scheme the menu leaves out, with its reason, such as "Its primers sit on MT903344.1, not MN908947.3.", "It covers 8 sequences.", "It is drawn on a consensus sequence, not MN908947.3.", or "Its primer amplicon7 on line 2 has no strand, and its name ends in no direction such as _LEFT." Click the link again to hide the list. When nothing is left out, the list reads "Every primer scheme in this project is listed."

3. Leave **Minimum mapped reads** at 1000, the fewest reads that must align to the genome for a sample to be analyzed, as [Settings](#settings) explains.

4. Leave **Advanced** collapsed. It holds a replacement annotation file, which is a table of where the genes sit, and a field for extra pipeline parameters, and a standard run needs neither. The picture shows it opened so you can see what is inside.

    <!-- SHOT: viral-recon-advanced-open -->

5. Read the footer line. While something is missing it names only the first problem, in the order inputs, platform, scheme, minimum mapped reads, and extra parameters, so a second message can appear after you fix the first. When nothing is missing **Run** is enabled.

Each Illumina bundle reaches the pipeline according to what it holds, and its caption in the Inputs section says which row applies. LGE stores the R1 and R2 files you import as one interleaved file, so the second row is the usual one for sequencer output.

| What the bundle holds | How the pipeline gets its reads |
|---|---|
| Separate R1 and R2 files | Paired-end |
| Each read pair as two neighboring records in one file, an [interleaved](../../GLOSSARY.md#interleaved-fastq) file, as in SRR36291587 | Paired-end. The caption says the interleaved pairs will be split into R1/R2 and run paired-end, and LGE does that split inside the run |
| Merged single reads mixed with pairs, or the separate pair and single files a merge or repair step leaves, which you meet only if you ran such a step | Single-end with every read, and the caption turns into a warning that gives the reason |
| Reads imported as several files | One single-end sample of every file |
| A list of reads rather than the reads themselves, a [virtual bundle](../../GLOSSARY.md#virtual-bundle) | [Materialized](../../GLOSSARY.md#materialization) first, then run on every read it lists. Demultiplexing and Orient write virtual bundles and an import does not, so most readers can skip this row. A virtual Nanopore bundle is refused with a message that names the terminal command `lungfish-cli fastq materialize`, which an advanced user runs first |

### Watching the run

Click **Run**. While LGE prepares the inputs, the footer reads "Preparing inputs…" and **Run** stays off. LGE first writes a run bundle named `viralrecon.lungfishrun` into the project's `Analyses/` folder, and a repeat run gets `viralrecon-2.lungfishrun`. A [run bundle](../../GLOSSARY.md#run-bundle) records the run before it starts, as [Running External Workflows](../08-workflows/03-running-external-workflows.md#reading-the-results) explains. This one holds the sample sheet, the staged primer files, and every parameter the wizard passed, and you never need to open it.

When LGE writes a sample's reads out for the pipeline, as it does to split interleaved pairs, it writes them in a fixed shuffled order with mates kept together, so the grouped order the import leaves does not decide which reads the pipeline's trimming step sees first. For a sample that runs single-end, LGE also names the Illumina [adapters](../../GLOSSARY.md#adapter), the synthetic sequences a library adds to each fragment, for the pipeline's [fastp](../../GLOSSARY.md#fastp) trimming step, which would otherwise guess them.

Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). The row is titled Viral Recon. Its detail line names the platform, the sample count, and the reference, then reports whether the reference was downloaded or found in the project. If Docker Desktop is not running, LGE asks macOS to start it and waits, and the line reads "Starting the pipeline..." once Docker answers. If Docker never answers, the run fails with the message "Docker Desktop is not running or daemon is unreachable. Start Docker Desktop and retry." In that case open Docker Desktop yourself, wait until its whale icon sits in the menu bar, and start the run again from **Tools > Variant Calling > Viral Recon (SARS-CoV-2)…**, and [Containers and pipelines will not start](../appendices/troubleshooting.md#containers-and-pipelines-will-not-start) lists what else to check. Click the row's **Log** button to read the pipeline's own messages as they arrive. A finished run shows a green check mark on its row, "Took" and the elapsed time beside it, and a detail line that begins "Viral Recon completed." and gives the output and run bundle paths. A failed run turns its row red, and [Start here, at the failed row](../appendices/troubleshooting.md#start-here-at-the-failed-row) explains what to copy from it.

Keep LGE open and the Mac awake until the row finishes. The result lands under `Analyses/` in a new folder, as [Where results land](../01-foundations/06-the-lungfish-project.md#where-results-land) describes. For this wizard that folder is `viralrecon-<timestamp>`, such as `viralrecon-2026-11-25T09-30-00`. A run over several samples writes one `viralrecon-batch-<timestamp>` folder instead, with one subfolder per sample.

## Settings

The pane has five settings. Scheme and Minimum mapped reads sit in plain view, Platform appears only when LGE cannot settle the machine, and Annotation and Extra parameters live inside the Advanced disclosure.

**Platform.** Tells the pipeline which kind of sequencing machine produced the reads, because short paired Illumina reads and long Nanopore reads pass through different steps. The default is Illumina, and the control appears only when neither the bundles' records, their read headers, nor their read lengths settle the platform, so most runs never show it. Set it by hand whenever the control appears, because LGE could not settle the machine from the reads, and check that the choice matches how the library was sequenced. On the command line this is `--param platform=illumina` or `--param platform=nanopore`.

**Scheme.** Sits in the Primer scheme section and names the set of PCR primers that amplified the virus, so the pipeline knows where each amplicon starts and ends and can cut the primer bases off the reads. There is no default. The menu reads "Choose a scheme…" until you pick one, and the footer line reads "Select a SARS-CoV-2 primer scheme." meanwhile. Pick the scheme your kit used on every run, because primer bases are copies of the primer rather than of the sample, and a wrong scheme leaves them in place to fake variant calls at the amplicon edges. The menu lists only schemes Viral Recon can use. If the chosen scheme cannot be used, the footer line reads, for example, "Viral Recon cannot use Other Genome Scheme. Its primers sit on MT192765.1, not MN908947.3. Choose another scheme." and **Run** stays off. On the command line this is `--param primer_bed=<path>`, together with `--param primer_left_suffix` and `--param primer_right_suffix`.

**Minimum mapped reads.** Sets how many reads must align to the SARS-CoV-2 genome before a sample is analyzed, and a sample with fewer is dropped rather than given a consensus built on too little evidence, as the caption under the control says. The default is 1000, and the arrows beside the number move it in steps of 100 between 1 and 1,000,000. Lower it for low-[titer](../../GLOSSARY.md#titer) samples, meaning samples carrying very little virus, when a partial consensus is still useful, and raise it when you would rather have no result than one full of unknown bases. On the command line this is `--param min_mapped_reads`.

**Annotation.** Points the run at a GFF3 file, a gene annotation listing where each gene sits on the genome, so variants are reported against named genes. The default is none, and LGE then gives the pipeline the reference bundle's own annotation, because iVar needs it to merge changes in one codon and the pipeline's variant-effect step needs it to name genes. Choose a file only when you hold a curated annotation that differs from the reference's own, and click **Clear** to return to the default. On the command line this is `--param gff`.

**Extra parameters.** Passes further viralrecon parameters to the pipeline, each written as two dashes, the name, a space, and the value, so `--variant_caller bcftools --skip_fastqc true` sets two. The default is empty, and each name is checked against the pipeline's own parameter list before the run starts, so a misspelling is refused at the pane rather than minutes into the run. Leave it empty for a standard run and use it only for a pipeline option the pane does not show, after reading the published list at https://nf-co.re/viralrecon/3.0.0/parameters. On the command line this is `--param`.

The field refuses every parameter the wizard sets from its own controls, among them `input`, `outdir`, `platform`, `protocol`, `genome`, `fasta`, `gff`, and the four `primer_` parameters, with a message saying the wizard sets it. It also refuses `skip_freyja` and `skip_freyja_boot`, because the pipeline's Freyja container is built for Intel processors and fails on Apple Silicon Macs. Assembly and Kraken 2 are skipped by default, and `--skip_assembly false` or `--skip_kraken2 false` turns them back on. The wizard also passes `max_cpus`, set to your Mac's core count up to 8, and `max_memory`, set to `8.GB`.

## Reading the results

A run leaves three items under `Analyses/`. The `viralrecon.lungfishrun` run bundle records how the run was set up, `viralrecon-results-<code>` is the pipeline's raw output, and `viralrecon-<timestamp>` is the result to open. Find the `viralrecon-<timestamp>` row under the **Analyses** group at the top of the sidebar and click it. The viewport opens the copy of the `MN908947.3` reference bundle inside it, with two tracks drawn along the same positions, Viral Recon Alignment and the sample's Variants track. A [BAM](../../GLOSSARY.md#bam) file holds one row per aligned read, with an index beside it that lets a viewer jump to any position. The [alignment track](../../GLOSSARY.md#alignment-track), named Viral Recon Alignment, is the primer-trimmed BAM the variant caller read. For a batch run, click one sample's subfolder instead, since the batch folder itself shows only a prompt to pick a sample.

The second track holds the iVar variant calls and is named after the sample, ending in Variants. A [VCF](../../GLOSSARY.md#vcf) is a tab-separated file with one row per position where the sample differs from the reference. The rows appear on the **Variants** tab of the [table drawer](../../GLOSSARY.md#table-drawer), which opens with **View > Show Drawer** (Cmd-Ctrl-B) if it is closed and which [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md#what-it-is) covers.

The right-hand [Inspector](../../GLOSSARY.md#inspector) lists the saved outputs under the sample name. The heading also shows the output count. If the pane is hidden, choose **View > Show Inspector** (Cmd-Opt-I). A section appears when it has files, and also when the run's record says an expected output was not written, in which case the section holds a line that says why, such as "Consensus sequence file missing from its expected location." Clicking a row opens that file in the Mac's default application for its type.

<!-- SHOT: viral-recon-inspector-outputs -->

| Section | Rows | What each row holds |
|---|---|---|
| Consensus | Consensus Sequence | The sample's own genome as a FASTA file |
| Lineage | Pangolin Lineage, Nextclade Clade | Two independent naming assignments for that genome |
| Quality | Run Quality Summary | One row per sample with read counts, coverage, and variant totals |
| Quality | Coverage Depth by Amplicon, Coverage Depth Across Genome | The [mosdepth](../../GLOSSARY.md#mosdepth) tables of read depth per amplicon and along the genome |
| Quality | Read Trimming Report, Full Run Report | The read-trimming page and the [MultiQC](../../GLOSSARY.md#multiqc) page combining every step, both opening in your web browser |

Open Run Quality Summary first and Coverage Depth by Amplicon second, since the checks below follow that order. The result folder keeps its own copies of the consensus, lineage, and report files in `consensus/`, `lineage/`, and `reports/`, so the Inspector still works after the raw output is cleaned up. To copy the consensus out, right-click the `viralrecon-<timestamp>` row in the sidebar, choose **Show in Finder**, and open `consensus/`, where the file is named `<sample>.consensus.fa` for an Illumina run and `<sample>.consensus.fasta` for a Nanopore run. The pipeline's raw output tree stays untouched beside the result folder in `Analyses/viralrecon-results-<code>/`.

The consensus in the Consensus section is a variants-applied consensus, the reference with the sample's confident changes written in. The pipeline writes a change into it only when at least three quarters of the reads carry it, and it masks as `N` every position with fewer than 10 reads, which is how dropout shows up in the sequence. [Pileup consensus versus variants-applied consensus](../05-variants/05-consensus-and-lineage.md#pileup-consensus-versus-variants-applied-consensus) sets this kind beside the pileup consensus LGE's Consensus tab builds.

### Export a variant table with reported indels

In the results Inspector, choose **Original iVar Table** to open the saved rows. If you are browsing a TSV or CSV as a standalone file, choose **Explore Table…** in the file preview. In the layout menu, choose `Ryan — Variant workbook`. If LGE lists missing columns, check that you opened the original table with its case-sensitive source headers. The layout matches columns by name, so their order in the source can vary.

1. Search or use **Filter…** to limit the rows. Click a column heading to sort.
2. Choose **XLSX**. Use **Export Shown…** for all rows in the current view. To export a subset, select rows and use **Export Selected…**.
3. Choose a new report folder. Open the workbook and check both worksheets.

**Report** keeps the 20-column layout. Column E (`freq`) uses General. Column S (`pval`) uses scientific notation (`0.00E+00`) so a small value stays visible. The display format leaves the stored numeric value intact.

**Indels** lists exported rows whose original `ALT` starts with a plus or minus sign followed by an allele, such as `+AT` or `-AT`. It keeps the export order and repeated entries. A lone dash does not qualify. If no exported rows match, the sheet contains just the headings.

| Indels column | How to read it |
| --- | --- |
| Source row | Count from 1 at the first data row in the original table, excluding its header. Sorting and filtering leave this number unchanged. |
| Gene and Allele | Values from `GFF_FEATURE` and `ALT` |
| Reported ref AA, Reported AA position and Reported alt AA | Values from `REF_AA`, `POS_AA` and `ALT_AA` on that same source row |

For example, if the third data row becomes the first visible row after filtering, **Source row** still reads **3**. A blank amino acid cell means that value was empty in the source. It gives no evidence about the effect of the indel. LGE copies the reported annotations without predicting changes or filling gaps.

The report folder also contains `presentation.json`, which records the layout, column formats and source row numbers. Keep it and the provenance record with the workbook. To export the complete table from Terminal, use a new destination folder.

```sh
lungfish-cli bundle export-report --input "variants.tsv" --preset ryan-variant \
  --file-type xlsx --output "Variant review"
```

TSV, CSV and **Copy Selected** carry one table and preserve cell text, including leading signs and negative numbers. Spreadsheet apps may interpret these values as formulas. Import untrusted delimited data as text. Use XLSX for the separate **Indels** worksheet.

To save several files together, choose **Report Collection…** in the file preview, choose **Add Files…**, then set each output name, format and layout. **Save Selection** keeps a template for another sample. **Export Collection…** writes the files. Use **Open Saved Collection…** to reopen the exported group.

## Reading the lineage calls

A [lineage](../../GLOSSARY.md#lineage) is a named subgroup within a viral species, defined by a characteristic set of variants. Two naming systems label SARS-CoV-2 genomes, and the pipeline runs one program for each on the consensus. Neither reads the reads. Each compares the consensus with its own family tree of named genomes and reports the branch it fits best, so a consensus full of `N` gives a vaguer or failed call.

Pangolin names [Pango lineages](../../GLOSSARY.md#pango-lineage). A Pango name is letters followed by numbers joined by dots, and each dot is one step down the family tree, so `BQ.1.23` is a branch inside `BQ.1`. Long chains are shortened to a new letter pair, an alias, so `BQ.1` stands for a branch several steps down inside Omicron's BA.5. Nextclade names [Nextstrain clades](../../GLOSSARY.md#nextstrain-clade), coarser groups written as a year and a letter with a common name in brackets, such as `22E (BQ.1)`, the clade that holds BQ.1. The results table holds the bare clade, `22E`.

LGE lists both reports in the Inspector's Lineage section and opens them in the Mac's default application for a comma-separated file, such as Numbers or Excel. In a batch run, each sample's Lineage section lists only that sample's own reports. LGE does not read the lineage out of them for you. In Pangolin's file, `<sample>.pangolin.csv`, read the `lineage` column for the call, `qc_status` for whether Pangolin trusted the consensus, and `note` for how the call was made. In Nextclade's file, which sits in the same section, read `clade` for the Nextstrain clade, `Nextclade_pango` for its own Pango name, and `qc.overallStatus` for its quality verdict. A trusted Pangolin call has `pass` in `qc_status`, meaning the consensus met Pangolin's minimum length and maximum share of `N` bases, and `fail` otherwise, as [Pangolin's output page](https://cov-lineages.org/resources/pangolin/output.html) lists. Nextclade's `qc.overallStatus` is `good`, `mediocre`, or `bad`, as [Nextclade's results page](https://docs.nextstrain.org/projects/nextclade/en/stable/user/output-files/04-results-tsv.html) lists, and `good` is the value to want. Nextclade writes these files with semicolons between the columns, so if a spreadsheet puts each row in one cell, open the file in TextEdit instead.

A project run gives Nextclade its dataset itself, `sars-cov-2` at the tag `2024-10-17--16-48-48Z`, so every sample that makes a consensus gets a clade. The run's parameters list both values as `nextclade_dataset_name` and `nextclade_dataset_tag`, and the **Extra parameters** field refuses `nextclade_dataset`, `nextclade_dataset_name`, and `nextclade_dataset_tag`, because the record of the run must name the dataset that ran. A sample with no variants makes no consensus, so it has no clade table. A result made by an earlier version has no clade, and its Inspector reads these words.

```text
Nextclade did not run: the version that ran this gave it no SARS-CoV-2 dataset. Run Viral Recon again with this version for clades.
```

Trust a lineage call as far as three checks allow. The two tools should agree at the level of the larger branch, such as Omicron BA.5 descendants, even when their finest labels differ. Both quality verdicts should be `pass` and `good`. And the call should fit what else you know about the sample, such as its collection date. For this run expect both tools to place the genome in Omicron. EsViritu's closest match for these reads is an Omicron BQ.1.23 genome, `OP400692.1`, as [Running EsViritu](../06-classification/03-running-esviritu.md#the-reference-run) shows. Lineage definitions are revised as new genomes arrive, so record the tool and data versions with every call. Pangolin's report carries its own in its version columns, and the run's provenance names the pipeline release that pinned both tools. A sample holding a mixture of lineages, such as wastewater, needs [Running Freyja](../06-classification/07-running-freyja.md) instead, because one consensus can name only one lineage.

## What good looks like

Work through three checks in order. A failure at one makes the checks after it meaningless.

First, confirm the sample was kept. A sample with fewer mapped reads than Minimum mapped reads produces no consensus, so an empty or missing Consensus section usually means the pipeline set the sample aside on purpose. Run Quality Summary shows how many reads mapped.

Second, read the per-amplicon coverage. [Depth](../../GLOSSARY.md#depth), also called coverage, is the number of reads covering one position, and [coverage breadth](../../GLOSSARY.md#coverage-breadth) is the share of positions with at least one read. Every amplicon should carry reads. An amplicon at or near zero depth is dropout, and the stretch under it has no evidence either way, so an absence of variant calls there means nothing. No fixed cut-off applies, so compare each amplicon with the others in the same run, and with an earlier run of the same kit that you trust, and treat one far below its neighbors as suspect. Dropout is common in surveillance material and is not by itself a reason to discard a sample, but it limits what you can say about that region.

Third, read the lineage calls as [Reading the lineage calls](#reading-the-lineage-calls) describes, looking for `pass` and `good`. The run's [provenance](../../GLOSSARY.md#provenance) record, which [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) reads, holds every parameter the wizard passed.

## Comparing with the manual route

This section is optional and assumes you followed the manual route by hand with SRR36291587. Setting the two results side by side shows what the pipeline decided for you. The table compares them, and [allele frequency](../../GLOSSARY.md#allele-frequency), the share of reads at a position that carry a change, is where they differ most.

| Step | By hand in this manual | In Viral Recon |
|---|---|---|
| Mapping | minimap2 with the Short-read preset | Bowtie2 in its local, very sensitive mode, which also soft-clips read ends that do not fit, keeping their bases in the file but out of the alignment |
| Primer trim | `ivar trim` with the QIAseq Direct scheme, the scheme you chose | `ivar trim` with the scheme you chose |
| Variant calls | iVar at LGE's Minimum Allele Frequency of 0.05 and Minimum Depth of 10 | iVar at 0.25 and 10 |
| Consensus | [Extracting a Consensus Sequence](../05-variants/05-consensus-and-lineage.md), from the pileup | bcftools, changes at 0.75 or more written into the reference, depth under 10 masked |

The variant threshold is the difference you will see first. On the hand-called track, 81 of the 93 rows sit at an allele frequency of 0.8 or more, one sits at 0.50 at position 27,415, and 11 fall below 0.2, as [Call the trimmed amplicon track with iVar](../05-variants/01-calling-variants-from-amplicons.md#call-the-trimmed-amplicon-track-with-ivar) reports. The pipeline leaves out every change carried by fewer than a quarter of the reads, so expect its Variants table to hold the fixed changes and few or none of those eleven. Neither is wrong, because the pipeline reports the genome's consensus changes and the hand route at 0.05 also shows minority changes.

To compare call by call, open the pipeline's `<sample> Variants` track and your own iVar track one after the other and sort each by `Position` in the Variants table, as [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md) shows.

## On the command line

This section is optional, because it uses a terminal, the text window where commands are typed, and the wizard needs none of it. The block below repeats the procedure, reusing the sample sheet and primer files the wizard staged in its run bundle, and it follows the path convention in [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block). Every flag of `workflow run` is listed in [Workflows](../appendices/cli-reference.md#workflows) in the CLI Reference.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/SARS-CoV-2 Amplicons.lungfish"
RUN="$PROJECT/Analyses/viralrecon.lungfishrun"

lungfish-cli workflow run nf-core/viralrecon \
  --executor docker \
  --version 3.0.0 \
  --input "$RUN/inputs/samplesheet.csv" \
  --results-dir "$PROJECT/Analyses/viralrecon-results-cli" \
  --expected-output "$PROJECT/Analyses/viralrecon-results-cli" \
  --bundle-root "$PROJECT/Analyses" \
  --param platform=illumina \
  --param protocol=amplicon \
  --param genome=MN908947.3 \
  --param primer_bed="$RUN/inputs/primers/primers.bed" \
  --param primer_fasta="$RUN/inputs/primers/primers.fasta" \
  --param primer_left_suffix=_LEFT \
  --param primer_right_suffix=_RIGHT \
  --param variant_caller=ivar \
  --param consensus_caller=bcftools \
  --param min_mapped_reads=1000 \
  --param skip_assembly=true \
  --param skip_kraken2=true \
  --cpus 8 \
  --memory 8.GB
```

The rest of this section is for readers who script their runs. Two differences change what you get. The wizard hands the pipeline the reference bundle it checked, with `--param fasta=` and an annotation with `--param gff=`, where the block names the genome with `--param genome=`. The command also stops at the raw output tree and the run bundle, because only the app builds the viewable result folder with its tracks and Inspector list. Instead of a samplesheet, `--input` also takes the `.lungfishfastq` bundle itself, as in `--input "$PROJECT/Imports/SRR36291587.lungfishfastq"`, and the command then builds the samplesheet the wizard would build, splitting interleaved pairs the same way and recording the decision in the run bundle's `inputs/read-pairing.json`. On a Mac with fewer than eight cores, set `--cpus` to your core count.

The command also refuses a primer BED that Viral Recon cannot run, before it writes anything, and exits with status 3. A BED on another genome, a BED on `NC_045512.2`, and a primer with no strand each stop with their own message, in that order here.

```text
Viral Recon did not run. The primer BED names MT903344.1. Viral Recon in Lungfish maps reads to SARS-CoV-2 (MN908947.3) only. Choose a SARS-CoV-2 primer scheme on MN908947.3.

Viral Recon did not run. The primer BED names NC_045512.2, and this command does not rename sequences. Write MN908947.3, the same genome, in column 1 of the BED and run again.

Viral Recon did not run. Primer amplicon7 on line 2 of the primer BED has no strand, and its name ends in no direction such as _LEFT. Add + or - as column 6 and run again.
```

`NC_045512.2` is the same genome as `MN908947.3` under its RefSeq name. The wizard renames it when it stages the scheme, and the command does not.

## Next

This is the last chapter in Alignments. Continue to [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md), the first chapter of Variants, which calls both routes' alignments by hand, the HG002 shotgun track with bcftools and LoFreq and this run's primer-trimmed track with iVar, and shows what each caller assumes about your sample.
