# Lungfish Genome Explorer

[![Swift 6.4](https://img.shields.io/badge/Swift-6.4-orange.svg)](https://swift.org)
[![CI](https://github.com/dhoconno/lungfish-genome-explorer/actions/workflows/ci.yml/badge.svg)](https://github.com/dhoconno/lungfish-genome-explorer/actions/workflows/ci.yml)
[![macOS 26+](https://img.shields.io/badge/macOS-26_Tahoe+-blue.svg)](https://www.apple.com/macos)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**Project site:** <https://dhoconno.github.io/lungfish-genome-explorer/> ·
**User manual:** <https://lungfish-genome-explorer.readthedocs.io/en/latest/> ·
**Download:** [Releases](https://github.com/dhoconno/lungfish-genome-explorer/releases)

<!-- The introduction below is also the landing page in docs/site/index.qmd.
     Keep the two in sync when editing either one. -->

## TL;DR

Lungfish Genome Explorer (LGE) is a free, open-source Mac app for working with sequencing data. You can bring in FASTA and FASTQ files from your lab or download public reads from the [NCBI Sequence Read Archive](https://www.ncbi.nlm.nih.gov/sra). You can check read quality, map reads to a reference, and look at an alignment and its variants in the same window.

I originally thought of LGE as my love letter to the Mac apps I learned to analyze sequences with. Now I think it’s more of a college-era mix tape. I’ve put a bunch of open-source tools I like into an app I want to use on a Mac.

## Why I made it

My parents bought a [Macintosh 512K](https://en.wikipedia.org/wiki/Macintosh_512K) when I was in second or third grade. Knowing how to *use* a Mac well felt like a superpower. I could type faster than I could write longhand, which came in handy for reports and newsletters. By the time I got to the University of Illinois in 1994, the Mac was also how I got onto the internet, with [Eudora](https://en.wikipedia.org/wiki/Eudora_%28email_client%29), [TurboGopher](https://www.macintoshrepository.org/265-turbogopher), and [NCSA Mosaic](https://en.wikipedia.org/wiki/NCSA_Mosaic).

The lab where I did my Ph.D. used Macs, so I learned to work with sequences in [AutoAssembler](https://www.researchgate.net/publication/225211684_AutoAssembler_Sequence_Assembly_Software) and [MacVector](https://macvector.com). Those apps taught me how much I could learn by seeing the data and moving around in it. [Geneious](https://www.geneious.com/features/prime) did that for the Illumina MiSeq data we were generating years later. I still have it on my laptop.

Sometimes a graduate student hands me a Geneious project and I can see the result but still have questions. Which reference did they use? Which version of the tool did they run? What settings did they change? I wanted those answers to travel with the project. When LGE makes an alignment, it saves a record of the command, tool version, settings, and inputs alongside it. I can hand the whole folder to someone else, or come back to it myself in six months and see what I did.

## How I built it

I started building LGE in February 2026 in Swift and AppKit with the help of coding agents. I’m a scientist who’s spent a lot of time using this kind of software. I knew how I wanted the app to behave, and for the first time I had a way to try building it. People in my lab now use it every day.

One of my favorite things about LGE is that a project is just a folder. If there’s a mapper I want to try that LGE doesn’t include, I can give Claude Code or Codex the project path and ask it to run the mapper on the reads there. I can then bring the alignment back into LGE and look at it. If there’s something you’d like the app itself to do, I hope you’ll fork it and try adding it.

## What LGE can do today

This is a snapshot as of the 2026.9 releases. The app changes every week, so treat it as a map rather than a contract. Everything below runs from the graphical app unless I say it is command-line only. You do not install the tools named here yourself: the core set arrives when you first launch the app, and the rest download the first time something needs them (see Getting the app). The exceptions are the pipelines that run in containers, which need Docker Desktop; I call those out where they appear.

### Reads

The starting point for most of my work is a pile of FASTQ files, so LGE spends a lot of effort on them. You can import paired or single-end reads of any size (the app previews a slice on screen while operations run on the whole file), plus Oxford Nanopore (ONT) run folders and sample sheets. The Tools menu then covers the things I actually do to reads before analysis. It trims adapters, primers, and low-quality bases with [fastp](https://github.com/OpenGene/fastp), filters by length, deduplicates, merges overlapping pairs, and repairs broken ones. It also orients reads to a reference, corrects errors, subsamples, and pulls out reads by ID or motif. Human reads are removed with [Deacon](https://github.com/bede/deacon) against its panhuman index, and the same engine strips ribosomal RNA. [BBTools](https://jgi.doe.gov/data-and-tools/software-tools/bbtools/) handles contaminant removal and low-complexity filtering. Barcoded runs can be demultiplexed, and Fluidigm ONT runs split by sample. For amplicons there is clustering with [Savont](https://github.com/bluenote-1577/savont) and with PacBio's [pbAA](https://github.com/PacificBiosciences/pbAA), which runs in a container and so needs Docker Desktop.

### Read mapping

Reads map with [minimap2](https://github.com/lh3/minimap2), [BWA-MEM2](https://github.com/bwa-mem2/bwa-mem2), [Bowtie 2](https://bowtie-bio.sourceforge.net/bowtie2/), or BBMap, and the output is always a sorted, indexed BAM. I feel strongly about that; unsorted SAM files are how projects rot. The pile-up viewer shows coverage on a linear, log, or square-root scale, along with mismatches and soft clips, and the Inspector shows the details of any selected read. On very deep amplicon data it draws a capped number of reads first and offers to load the rest, so the window stays responsive. From any alignment you can mark duplicates, extract a consensus with `samtools consensus`, select a region and pull its reads into a new FASTQ dataset, or primer-trim the BAM with [iVar](https://github.com/andersen-lab/ivar) using a primer scheme. Eight SARS-CoV-2 schemes ship in the app (ARTIC V3 through V5.3.2, Midnight, both NEB VarSkip schemes, and QIAseq DIRECT), and you can import your own as `.lungfishprimers` bundles. Converting a whole BAM back to FASTQ is command-line only for now.

### Variants

Most of the viral questions my lab asks end in a table of variants. The variant browser sorts and filters VCF records by CHROM, POS, REF, ALT, QUAL, FILTER, genotype, and allele frequency, with the full INFO and FORMAT fields in the Inspector. Selecting a variant jumps the genome view to it. Chromosome names are reconciled across RefSeq, UCSC, and Ensembl conventions so a VCF from somewhere else still lines up. You can also call variants on any alignment in the project with [LoFreq](https://github.com/CSB5/lofreq), iVar, [Medaka](https://github.com/nanoporetech/medaka), bcftools, or [Clair3](https://github.com/HKU-BAL/Clair3). GATK HaplotypeCaller and a GATK plus WhatsHap phasing workflow are in the same dialog, but their tool packs only appear in the Plugin Manager once you turn on experimental features in Settings.

### Classification and metagenomics

LGE runs [Kraken 2](https://github.com/DerrickWood/kraken2) with [Bracken](https://github.com/jenniferlu717/Bracken), [EsViritu](https://github.com/cmmr/EsViritu) for detecting known viruses by read mapping, and [TaxTriage](https://github.com/jhuapl-bio/taxtriage) for Kraken 2 classification with alignment-based confirmation (TaxTriage is a Nextflow pipeline and needs Docker Desktop). Kraken 2 databases download from the Plugin Manager: Standard, PlusPF, Viral, MinusB, EuPathDB, and 8 GB and 16 GB capped builds of Standard and PlusPF for smaller Macs, with SILVA and Greengenes rRNA databases built locally. Results from three pipelines that live outside LGE, [NVD](https://github.com/dholab/nvd), [NAO-MGS](https://github.com/securebio/nao-mgs-workflow), and [CZ ID](https://czid.org), import into the same taxonomy browser: a sortable hit table, a sunburst chart, a breadcrumb trail, and a detail pane. From any taxon you can extract its reads into a fresh FASTQ dataset or BLAST them against NCBI to check the call.

### Assembly

When mapping to a reference is the wrong question, de novo assembly runs with [SPAdes](https://github.com/ablab/spades), [MEGAHIT](https://github.com/voutcn/megahit), or [SKESA](https://github.com/ncbi/SKESA) for short reads, [Flye](https://github.com/mikolmogorov/Flye) for ONT and PacBio, and [hifiasm](https://github.com/chhylp123/hifiasm) for HiFi, including its haplotype-resolved mode. The assembly view pairs a contig table, a summary strip, and a detail pane with the ordinary sequence viewer, and selected contigs can be extracted for mapping or annotation.

### Sequence alignments and trees

[MAFFT](https://mafft.cbrc.jp/alignment/software/) builds multiple sequence alignments into a native alignment view with consensus and reference comparison, row selection, and export to aligned FASTA, PHYLIP, NEXUS, Clustal, Stockholm, A2M, or A3M. From there [IQ-TREE](https://iqtree.github.io) infers a maximum-likelihood tree into a tree view with layouts, coloring, and search, and right-clicking a node re-roots the tree or extracts the subtree as a new bundle. Existing alignments and Newick trees import directly. Building a consensus sequence, distance matrices, and column masking are command-line only.

### Amplicon genotyping

This is the part of LGE that is most specific to my lab. MHC genotyping takes MiSeq amplicons or full-length ONT reads, clusters them with Savont, and calls alleles against a library. The results open in a genotype view with a comparison matrix, a haplotype tape showing the two called haplotypes at each locus for the selected sample, cohort summaries, manual haplotyping, and an AI-assisted mode for discovering new haplotypes. Results export to Excel or a pivot table with samples across the top from the app, and to CSV, TSV, or LabKey-ready CSV from the command line. A 12S metabarcoding workflow, for working out which species are in a sample, matches merged reads to a deduplicated reference and resolves cross-species hits in its own review view.

### Viral genomics workflows

For SARS-CoV-2 I wanted the standard pipeline, not my own. A Viral Recon wizard runs [nf-core/viralrecon](https://nf-co.re/viralrecon) 3.0.0 for consensus and variant calling with the bundled primer schemes and lands the results in the project. It needs [Docker Desktop](https://www.docker.com/products/docker-desktop/), because it is a Nextflow pipeline that pulls containers. [Freyja](https://github.com/andersen-lab/Freyja), which estimates the mix of lineages in a wastewater sample, is command-line only and lives in an experimental pack.

### Reference data

You can search NCBI for genomes and annotations, SRA for reads (fetched through ENA or the SRA Toolkit), and [Pathoplexus](https://pathoplexus.org) for pathogen sequences without leaving the app. Whatever you fetch lands as an indexed reference bundle. FASTA, GenBank, GFF3, GTF, and BED files import from disk, as do Geneious exports. Sequences and annotations export as FASTA, GenBank, or GFF3. BigWig and bedGraph coverage tracks are also recognized, though BigWig detection only; there is no in-process reader for it yet.

### Extending LGE

Three doors are open. First, the Workflow Library runs your own [Nextflow](https://www.nextflow.io) or [Snakemake](https://snakemake.github.io) pipelines as `.lungfishflowpkg` packages, with parameter forms generated from the inputs the package declares, and every run is saved in the project so you can run it again; two hello-world examples live in [Examples/WorkflowPackages](Examples/WorkflowPackages), and the Plugin Manager installs both engines for you. Second, the Plugin Manager installs bioconda tool packs and databases with [micromamba](https://mamba.readthedocs.io) and checks for updates to them, so adding a tool is often just enabling a pack. From the command line, `lungfish-cli conda install --pack <id>` does the same. Third, and my favorite, is the one I described at the top: point Claude Code or Codex at the project folder. Because a project is just a folder of well-described bundles, an agent can run whatever tool you like on the data and write the results back where LGE will find them. Two more doors are not open yet. A Workflow Builder for chaining operations inside the app hides behind the experimental-features switch, and Apple's own container runtime is wired in and detected, but every pipeline that needs containers still drives Docker.

### Reproducibility

This is my answer to the Geneious-folder problem above. Every operation writes a small provenance file next to its output, recording the exact executable, version, command line, inputs, and outputs. File > Export > Provenance turns a project's history into a shell script, a Python script, a Nextflow pipeline, a Snakemake workflow, a methods paragraph for a paper, or raw JSON. The Operations panel lists each run with its phases. Right-click a failed run and you get the exact command that failed; the tool's output also lands in a report under `~/Library/Logs`. A project is a plain folder, so it copies to a thumb drive or a shared volume intact. Projects on a shared volume carry a lock, with a recovery dialog, so two people do not trample each other's work.

### The assistant and the command line

An AI assistant panel can search genes and variants, summarize what is on screen, navigate the genome view, and query PubMed. It supports Anthropic, OpenAI (including Azure endpoints), and Google Gemini with your own API key. It stays hidden until you turn on AI-powered search in Settings > AI Services and add a key, and it lets you preview the context it would send before you ask anything. Almost everything in the app is also reachable from `lungfish-cli`, which has 46 top-level commands and 44 `fastq` subcommands. Run `lungfish-cli --help` to see what is there, `lungfish-cli version --tools` for the core tool versions in your build, and `lungfish-cli tools` for the rest.

## Getting the app

LGE runs on Apple Silicon Macs with macOS 26 Tahoe or later. Download the Stable `.dmg`, drag the app to Applications, and open it. On first launch, LGE offers to install its core tools into `~/.lungfish`. You can install Preview alongside Stable if you want to try newer features. [Downloads are on GitHub Releases](https://github.com/dhoconno/lungfish-genome-explorer/releases).

To work with your own files, choose **File > New Project**, then **File > Import Center…**. If you have an SRA run accession, use **File > Search Online Databases > Search SRA…**. If you’d rather look at a project that already has results, start with **Help > Demo Projects…**.

Mappers, assemblers, and classifiers download the first time a workflow needs them. After that,
**Lungfish Genome Explorer > Check for Updates...** keeps you current.

You’ll need an SSD and internet access for tool installation and NCBI, SRA,
and Pathoplexus downloads. 8 GB of RAM is enough for viral genomes.
Metagenomics wants 16 GB with the capped Kraken 2 databases and 32 GB for
the full ones. Expect rough edges, especially with large local datasets
and long-running workflow tools. When something breaks, tell me. See
[Reporting issues](#reporting-issues).

## Documentation

Start with the [user manual](https://lungfish-genome-explorer.readthedocs.io/en/latest/).
It is being written alongside the app, so expect gaps.
[Developing LGE](docs/development.md) covers building, the
debug and release scripts, the module layout, and the tests that run real
tools. [Release notes](docs/release-notes/) has one file per shipped version.

## Building from source

```bash
git clone https://github.com/dhoconno/lungfish-genome-explorer.git
cd lungfish-genome-explorer
swift build -c release --arch arm64
```

## Debug build

Run `python3 scripts/release/release.py debug` for incremental local work. The
coordinator selects supported Xcode and assembles the GUI and CLI from one
native build graph. Add `--portable` for the full relocation and
self-containment diagnostic, and use `--jobs N` to bound build parallelism.
Neither option runs the unit or UI suites.

The upstream result is `build/Debug/Lungfish Debug.app`, displayed as
`Lungfish Genome Explorer Debug`, with bundle identifier
`com.lungfish.browser.debug`; its exact identity is defined by
`config/release-contract.json`. It is locally ad-hoc signed, not Developer ID
signed, and not notarized. The app is self-contained and relocatable, with no
checkout or `.build` dependency. Debug is not a release and has no updater or
publication path.

The release coordinator supports these commands.

```text
python3 scripts/release/release.py debug [--portable] [--jobs N]
python3 scripts/release/release.py configure-fork
python3 scripts/release/release.py configure-machine
python3 scripts/release/release.py setup [--profile PATH]
python3 scripts/release/release.py doctor [--profile PATH]
python3 scripts/release/release.py package preview|stable
python3 scripts/release/release.py publish preview|stable [--profile PATH] --evidence-read PATH
python3 scripts/release/release.py void COMMIT
python3 scripts/release/release.py yank preview|stable VERSION [--restore-appcast PATH] [--reason TEXT] [--execute] [--force]
```

Packaging, notarization, Sparkle updates, machine setup, and fork configuration
are covered in [docs/development.md](docs/development.md).

## Reporting issues

Open an issue for bugs, crashes, failed workflows, or anything that surprised
you. Partial reports are welcome; the templates exist to make triage easier,
not to make reporting harder. Include your macOS version and Mac model, the app
version (**Lungfish Genome Explorer > About Lungfish Genome Explorer**), the
dataset type and rough size, and the steps you took with the log from
**Operations > Show Operations Panel**.
Please keep private sequence data, protected health information, credentials, API keys, and unpublished
datasets out of public issues; public accessions, synthetic examples,
screenshots, or redacted logs work well instead.

## Forks and contributions

LGE is open source under the [MIT License](LICENSE). If you fork it,
`scripts/release/release.py configure-fork` renames the product, bundle
namespace, and update feed so your fork can ship its own signed builds. I'm
not taking pull requests, but issue reports shape what I work on next.

## Acknowledgements

LGE is mostly a friendly face on other people's tools. Every bundled and
on-demand tool is listed with its license in [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES), and
`lungfish-cli version --tools` prints the versions in the running build.

Lungfish Genome Explorer is built by Dave O'Connor and the O'Connor lab with support from Inkfish LLC.
