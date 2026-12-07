---
title: Provenance and Reproducibility
chapter_id: 01-foundations/08-provenance-and-reproducibility
audience: bench-scientist
prereqs: [01-foundations/06-the-lungfish-project]
estimated_reading_min: 16
task: Read the run record Lungfish Genome Explorer keeps for a result, check it before trusting the result, act on an affected-result warning, follow a lineage of steps, and verify a signed record.
tags: [foundations, provenance, reproducibility, inspector, lineage, signing, affected-results]
tools: []
parameters_refs: []
entry_points:
  - Inspector > Provenance tab
  - Settings… (Cmd-,) > General > Provenance Signing
  - "CLI: lungfish-cli provenance verify"
shots:
  - id: inspector-provenance-section
    caption: "The GRCh38.chr20.10.0-10.5Mb reference bundle selected in the Human Mapping and Variants (with results) demo project, with the Inspector's Provenance tab open on the right showing Run Summary at the top and the Lineage, Files & Outputs, Invocation & Options, Runtime, and Raw JSON blocks below it."
  - id: provenance-lineage-step-expanded
    caption: "The Provenance section with HG002 bcftools chosen in the Source picker and one bcftools step expanded in Lineage, showing that step's own Command, Inputs, Outputs, Exit Status, and Wall Time."
  - id: affected-result-band
    caption: "A result made by a release with a known fault, with the pale yellow band above the viewport that says what may be wrong with the result and what to do about it."
illustrations:
  - id: provenance-graph-cartoon
    brief: "Schematic of the chain in the Human Mapping and Variants (with results) demo project: an imported GRCh38.chr20.10.0-10.5Mb reference FASTA and an imported pair of HG002 FASTQ files feed a minimap2 mapping that produces the HG002 minimap2 alignment track, which feeds a bcftools variant call that produces the HG002 bcftools variant track. Each stage is a node, arrows show which stage produced inputs for the next, and each arrow carries a small SHA-256 label. Use Lungfish Creamsicle for nodes, Deep Ink for arrows and labels, Peach to highlight the variant track at the end as the item you would select before exporting."
glossary_refs: [provenance, provenance-sidecar, reproducibility, checksum, inspector, methods-export, run-record, project, bundle, conda, pileup, exit-status, wall-time, variant-track, standard-error, viewport, affected-result, environment-variable, json, reference-genome, hg002, minimap2, terminal, sidebar, fai, fasta, bam, sam, thread, read-clumping, primer-analysis-bundle, allele-frequency, de-novo-assembly, read-classification, demultiplex, accession, nextflow, snakemake, demo-project, fastq, vcf]
features_refs: [provenance.inspector, provenance.export]
fixtures_refs: [hg002-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

When you open a result months later, its [provenance](../../GLOSSARY.md#provenance) tells you what ran and which files it used. Lungfish Genome Explorer (LGE) saves the run record next to the result in a file called a [provenance sidecar](../../GLOSSARY.md#provenance-sidecar). The file uses [JSON](../../GLOSSARY.md#json), a text format that pairs field names with values.

We’ll start with the `GRCh38.chr20.10.0-10.5Mb` reference [bundle](../../GLOSSARY.md#bundle) in the Human Mapping and Variants (with results) [demo project](../../GLOSSARY.md#demo-project). The name tells you which human [reference genome](../../GLOSSARY.md#reference-genome) build it uses, GRCh38, and which region it covers, positions 10.0 to 10.5 million on chromosome 20. In the **Provenance** tab, open step 1 under **Lineage** and look at **Command**. In the JSON, the `reproducibleCommand` field shows how to express the import on the command line. The command begins with `lungfish-cli`, LGE’s command-line program.

```json
"reproducibleCommand": "lungfish-cli import fasta <workspace>/lge-demo-build/inputs/hg002-chr20/GRCh38.chr20.10.0-10.5Mb.fasta --output-dir '@/' --name GRCh38.chr20.10.0-10.5Mb"
```

Here `@/` means the project folder. `<workspace>/` stands in for the temporary folder used to build the demo. In **Raw JSON**, an older record may show each slash with a backslash before it. JSON reads the two characters as a single slash in the path. [Reading the results](#reading-the-results) explains how LGE writes paths.

The record lists a [checksum](../../GLOSSARY.md#checksum) for each input and output file. A checksum is a value calculated from the file’s bytes. LGE displays <a href="https://csrc.nist.gov/pubs/fips/180-4/upd1/final" target="_blank" rel="noopener noreferrer">SHA-256</a> checksums as 64 hexadecimal characters. Compare the full checksum to check your copy against the record. A match is strong evidence that the files contain the same bytes. A mismatch means the bytes differ. To print the SHA-256 for your copy, type `shasum -a 256` followed by its path in [Terminal](../../GLOSSARY.md#terminal), the Mac app for entering commands. [Reading an On the command line block](06-the-lungfish-project.md#reading-a-command-line-block) explains how to read examples like this.

[Reproducibility](../../GLOSSARY.md#reproducibility) means getting the same result when you rerun an analysis under the same conditions. The provenance record lets you check the inputs, tool version, settings, and software environment.

## Why you would do this

Suppose you need to write a methods paragraph six months after calling variants. The demo project’s `HG002 bcftools` [variant track](../../GLOSSARY.md#variant-track), a named set of calls in a reference bundle, records its bcftools package as `bioconda::bcftools=1.24=h6bd33b9_2`. Read that as a [conda](../../GLOSSARY.md#conda) package from the `bioconda` channel, at version `1.24` and build `h6bd33b9_2`. The build identifies how that release was packaged.

If a run fails, **Run Status** in **Run Summary** shows how it ended. Look under **Warnings** for any problems the record reports. If a fault turns up in a release of LGE, the record can tell you whether that release made your result. The **Provenance** tab shows the tool version and file details in the same places for human and SARS-CoV-2 results.

We’ll read three linked records. The first describes importing the `GRCh38.chr20.10.0-10.5Mb` reference. The second describes mapping reads with [minimap2](../../GLOSSARY.md#minimap2), which places reads along a reference. The reads came from [HG002](../../GLOSSARY.md#hg002), the human DNA sample introduced in [Sequencing Reads](02-sequencing-reads.md#why-you-would-do-this). The third record, in [Reading a lineage](#reading-a-lineage), describes the `HG002 bcftools` calls made from that alignment.

## Before you start

Open the Human Mapping and Variants (with results) demo project. The alignment and variant calls are already in the project. [The Lungfish Genome Explorer Project](06-the-lungfish-project.md#procedure) shows how to open a project. To get this one, choose **Help > Demo Projects…** and click **Download & Open** beside it, as described in [Demo projects](06-the-lungfish-project.md#demo-projects). By default, LGE saves it in `LGE Demo Projects` inside Documents, where the command-line section looks for it.

You can inspect these records without installing a plugin pack or rerunning the analyses.

## Procedure

1. Select the `GRCh38.chr20.10.0-10.5Mb` reference bundle under `Reference Sequences/` in the [sidebar](../../GLOSSARY.md#sidebar). Open the [Inspector](../../GLOSSARY.md#inspector) if it is hidden, as [The Inspector](06-the-lungfish-project.md#the-inspector) shows.

2. Click the **Provenance** tab at the top of the Inspector. Its content, which this chapter calls the Provenance section, fills the Inspector.

    <!-- SHOT: inspector-provenance-section -->

3. Read **Run Summary** at the top. Click the small arrow beside a block's title to open or close the block, and Run Summary starts open. **Workflow** reads `lungfish import fasta`, the record's name for the import that `lungfish-cli import fasta` runs, and **Tool** repeats it with the LGE version that made the demo. **Run Status** says how the run ended, here Completed. The [exit status](../../GLOSSARY.md#exit-status) is the number a tool reports when it stops, where 0 means success and any other number means failure. The [wall time](../../GLOSSARY.md#wall-time) is how long the run took by an ordinary clock, under a second here, which the row shows as `<1s`. This import ran three steps, LGE's own import, `bgzip` to compress the sequence, and `samtools` to index it, writing a small lookup file, a [FAI file](../../GLOSSARY.md#fai), that lets a program jump to one position without reading the whole sequence.

4. Find **Files & Outputs**, which is open when the tab loads. It lists the [FASTA](../../GLOSSARY.md#fasta) file the import read, `GRCh38.chr20.10.0-10.5Mb.fasta`, a plain-text file of the sequence, and the compressed copy it wrote, whose path ends in `sequence.fa.gz`, each with its checksum. [Reading the results](#reading-the-results) shows the two values to expect.

5. Select the mapping result `minimap2-2026-09-25T00-00-00` under `Analyses/`, and read its Run Summary in the same Provenance tab. **Workflow** reads `lungfish map`, **Tool** reads minimap2 at version 2.31, and **Steps** reads 7. They are the mapping, four `samtools` steps that filter, sort, index, and count the reads, and two steps of LGE's own, one that rewrites the header of the [BAM](../../GLOSSARY.md#bam) alignment file so it names no private folders and one that builds the viewer bundle. In **Files & Outputs**, a **Reference** row names the compressed sequence from step 4 with the same start, `e8d07729`, so this record reaches back to the one before it.

To hand a run to someone else as a script, a text file of commands, or as a [Nextflow](../../GLOSSARY.md#nextflow) or [Snakemake](../../GLOSSARY.md#snakemake) pipeline, see [Exporting as Nextflow or Snakemake](../08-workflows/02-exporting-as-nextflow-or-snakemake.md#procedure).

## Reading the results

**Run Summary** shows how the run ended. **Lineage** shows the steps that led to the result. **Warnings** appears when LGE has something to flag, such as a missing detail, a failed step, or a known fault in the release that made the result. See [When a result is marked affected](#when-a-result-is-marked-affected) for how to read that warning. The file list is under **Files & Outputs**. Expand **Invocation & Options**, **Runtime**, or **Raw JSON** to see more detail.

Look for **Filter provenance** above the sections when the record has more than six steps, more than eight files, or more than eight options. Type a word from the step you want to find. **Copy provenance text** in the header copies the record as readable text.

The line under the Provenance title describes the record. “Complete record” means LGE found the details it expects. If it says “Incomplete record,” look under **Warnings** for what’s missing. “Invalid record” can appear when LGE finds a problem verifying the record of a [primer analysis bundle](../../GLOSSARY.md#primer-analysis-bundle). **Warnings** gives the reason. A clock icon marks an “Older record format.” Details the old format didn’t save show as “Not recorded.”

**Run Status** reads Completed, Failed, Cancelled, Not finished, or Not recorded. “Not finished” means the last status saved was that the run was still going. “Not recorded” means the record gives no outcome. If **Tool** is `lungfish-cli`, **Step Tools** can list other programs the run used, such as `kraken2 v2.17.1`. If a pipeline step recorded a release tag and a commit, LGE shows the name, tag, and first seven characters of the commit. Those characters identify the code revision. **Steps** counts the actions in the record, including steps LGE carried out itself. The examples have three for the chr20 import, seven for mapping, and twelve for the bcftools track. **Inputs** and **Outputs** count files. **Signatures** appears on signed records, as [Signing a record](#signing-a-record) explains. **Sidecar** shows the path to the record file.

**Lineage** lists the earlier records that contributed to the result. The last row is the selected result’s own record. Expand a row to see its numbered steps. Expand a step to see **Command**, the **Inputs** and **Outputs** file lists, **Exit Status**, **Wall Time**, and messages the program wrote to [standard error](../../GLOSSARY.md#standard-error). That row is labeled **stderr**. It can hold progress messages as well as errors. Check **Exit Status** to see how the step ended.

In **Command**, a project file appears with its path from the project folder. A discarded temporary file appears by name alone. Hover over the command to see it as it ran. Right-click the step title or **Command** row. **Copy Step** copies that step’s details, **Copy Command** copies the command with full paths, and **Copy All Steps** copies the steps in that record in order. You can also select the step title and press Cmd-C to copy the step. The same three actions are available in VoiceOver.

Running a copied command in Terminal can overwrite the step’s outputs. If you renamed or duplicated a folder in the sidebar, such as the bundle with this record, a note under **Command** gives the old and new paths. **Copy Command** uses the new path. A step that ran inside LGE has a note explaining why **Copy Command** is disabled.

Depending on what was recorded, a step may show these rows.

| Row | Shows when | What it says |
|---|---|---|
| **Environment** | LGE changed the [environment variables](../../GLOSSARY.md#environment-variable) a step ran with, the named values passed to a program when it starts | Which variables LGE set or removed. The row shows their names |
| **Version and build** | A step on a [Linux machine](#a-run-on-a-linux-machine) recorded its tool version | The version, the build if known, and where the version information came from |
| **Compressed by**, **Compression level**, **Clumpify groups** | A read import recorded how it compressed the reads | The program that wrote the compressed file, the level it actually used, and how many groups the [read clumping](../../GLOSSARY.md#read-clumping) program `clumpify.sh` used to fit the reads in memory |
| **Termination** | The step was stopped, ended by a signal, or never started | Why the step stopped, for example cancellation, a time limit, or a signal that told the program to stop |
| **Output** | An output was cut short, or a failed step recorded nothing about it | Incomplete or Not recorded |

**Files & Outputs** lists the files recorded for the run. Look for roles such as Input, Output, Reference, Index, Log, or Report. When available, the row shows the size, format, and SHA-256 checksum. Files inside the project appear with a path from the project folder, such as `Imports/HG002.chr20.10.0-10.5Mb.lungfishfastq`. For files outside the project, LGE shows the name and where the file sits relative to the project. “Intermediate file, not kept” marks a file discarded after the run. For example, minimap2 writes an unsorted [SAM](../../GLOSSARY.md#sam) file. Samtools sorts the alignment, and the sorted result stays in the project.

The chr20 import records the input FASTA as `sha256 3ee1418353a681cbd415a278ecc0bd9579121eac2bc483448ab78ca679840101` and the compressed reference sequence it wrote as `sha256 e8d07729ea4729764967e236a2450ff1e356ee7947020dab68dc73dc85589a1e`. Look for the first eight characters, such as `e8d07729`, to find the file in the list. When you verify the file, compare all the characters. A difference anywhere means the file differs from the one in the record.

**Invocation & Options** shows the values used for the run. **Explicit** means the run was given that value. **Default** means the default stayed in place. **Resolved Default** means LGE filled in a value at startup, such as a folder path. A [thread](../../GLOSSARY.md#thread) is one worker inside a program. Some tools can produce slightly different results with a different number of threads. The demo’s minimap2 record shows `-t 14`, meaning that run used 14 threads on the Mac that made the demo. [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md#settings) describes the **Threads** field.

An EsViritu or TaxTriage record, which [Read Classification](../06-classification/01-what-is-classification.md) introduces, also lists `databaseIdentityStatus`. It reads `pinned` when a SHA-256 checksum LGE computed over the database's files names it, held in `databaseDigest`, and `unpinned` when none does, as for a database put in place by hand. An imported classification result reads `namedBySource` or `notNamedBySource`, by whether the result states the database version that made its calls.

**Runtime** shows where the run took place. The chr20 record lists the LGE version, processor type `arm64` for Apple silicon, dependency set `2026.2`, and operating system `macOS 26.6.2 (arm64)`. A dependency set names the whole collection of tools that release installed. LGE leaves the account name out of the project record.

**Raw JSON** shows the record file as text. Use **Copy** to copy the full text, including fields that the other sections may omit. Read `@/` as the project folder and `<workspace>/` as the temporary work folder. `<tool-root>/` marks a file in LGE’s tools folder. After `<external>/`, you’ll see the name of a file from outside those folders. These prefixes let the project refer to the files without recording the account or the Mac’s full directory paths. LGE shows the first 80 lines of a long record and gives the total. If the file is too large to show, it offers **Reveal in Finder**. [Provenance sidecars](../appendices/file-formats.md#provenance-sidecars) lists the fields in the file.

### Reading a lineage

Open the `HG002 bcftools` variant track in the demo project to see which steps contributed to a result. The track lives in the reference bundle inside the mapping result, as [Where results land](06-the-lungfish-project.md#where-results-land) explains.

1. Click the `minimap2-2026-09-25T00-00-00` result under `Analyses/` in the sidebar. LGE opens the reference bundle in the [viewport](../../GLOSSARY.md#viewport), the main part of the window, as [Find the HG002 alignment](../04-alignments/01-mapping-reads-to-a-reference.md#open-the-mapping-result) shows.
2. In the Inspector’s **Provenance** tab, choose `HG002 bcftools` from the **Source** picker. **Mapping** shows the mapping result’s own record. Each named variant track has an entry for its record.
3. In **Lineage**, click the last row, which is the track’s own record, and then click step 4.

<!-- SHOT: provenance-lineage-step-expanded -->

The steps are numbered from 1 within each record. The last row has twelve steps. The first two prepare the alignment for bcftools and unpack the compressed reference to a temporary work folder. Step 3 indexes the reference with `samtools faidx`. Step 4 is the [pileup](../../GLOSSARY.md#pileup), which gathers the read bases at each reference position. Step 5 uses that evidence to call variants.

Step 6 records a **Minimum Allele Frequency** of 0.05 and a **Minimum Depth** of 10. A call had to meet both cutoffs to stay in the track. At least 5 percent of the reads at the position had to support the alternate allele, and at least 10 reads had to cover the position. The [allele frequency](../../GLOSSARY.md#allele-frequency) here is the fraction of reads supporting an allele at a position. [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md#read-the-dialog-before-you-change-anything) describes the fields in the dialog. Here’s how steps 4 and 5 appear, with three dots for long folder paths and `<id>` for the alignment track’s internal identifier.

```text
bcftools mpileup -Ou -A -d 0 -a FORMAT/AD,FORMAT/DP,INFO/AD -f .../reference.fa .../aln_<id>.bam
bcftools call --ploidy 2 -mv -Ov -o .../bcftools.raw.vcf
```

In step 5, `--ploidy 2` records the dialog’s **Diploid** choice under **Ploidy**. That lets the caller report positions where the two copies of a chromosome differ in the human sample. Two more `bcftools` steps attach the reference’s sequence names and sort the rows. Next, `bgzip` compresses the file and `tabix` indexes it. LGE then loads the rows into the database the variants table searches. The final `lungfish-cli variants call` step lists the finished work files as its inputs and the track files in the bundle as its outputs.

If you already have a bcftools track from [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md), compare its lineage with the demo. The thread count and file paths may differ on your Mac.

### When a result is marked affected

A release can have a fault that affects particular kinds of results. Examples include [classification](../../GLOSSARY.md#read-classification), which assigns reads to organisms, [assembly](../../GLOSSARY.md#de-novo-assembly), which joins reads into longer sequences, and variant calls. A fault can also affect trimming, [demultiplexed](../../GLOSSARY.md#demultiplex) reads split by barcode, or mapping from two separate read files. LGE checks the release in the record and the kind of result against its list of known faults. LGE calls it an affected result when both the release and the kind of result match a known fault.

Look for **Affected result** under **Warnings** in the Provenance tab. It tells you what may be wrong and what to check. The same message appears in a pale yellow band above the viewport, where you can select and copy it. If several faults apply, the band gives the first message and tells you how many more are under **Warnings**.

<!-- SHOT: affected-result-band -->

Read the whole note before deleting anything. It may ask you to check a detail, such as whether two inputs shared a name. If that condition did not occur, your result may be sound. The band stays until a release without the fault makes the result again. If the note calls for remaking the result and you’re still on the affected release, see [Updating LGE](06-the-lungfish-project.md#updating-lge) first.

### A run on a Linux machine

Some projects contain records from a lab server or an HTCondor pool, which shares jobs across computers. The launcher is the program that started the run on Linux. [Running on a Linux Machine](../08-workflows/04-running-on-a-linux-machine.md) explains how those results come back into the project as a bundle. **Run Summary** shows **Wall Time (Linux run)** in place of **Wall Time**. That is how long the run took on Linux. **Runtime** adds these rows below **Dependency Set**.

| Row | What it says |
|---|---|
| **Steps ran on** | The release of the Linux kernel, the core of the operating system, and the processor type |
| **Steps ran with** | `lungfish-executor`, the LGE program that ran each step there, with its build and its SHA-256 checksum |
| **Leftover processes** | What happened to programs a tool started and left running. If the executor looked for each program through its parent, it could miss one that detached. If the executor took over the remaining programs, it stopped them before the step ended |
| **Reported by the launcher** | Details supplied by the launcher, such as the machine’s name. LGE displays them as reported |

## What good looks like

Check **Run Status** first. A successful run should show **Completed**. An individual step can exit with status 0 before the rest of the run is cancelled. If an older record shows **Not recorded** for **Run Status**, an exit status can still tell you how the tool stopped.

In **Files & Outputs**, check the input names and compare the full checksums with the files you meant to use. A checksum is calculated from a file’s contents. Matching SHA-256 checksums let you check that the files contain the same bytes. If an input differs, find the original before you try to reproduce the result.

In **Lineage**, look at the names of the steps and which tool versions they used. The demo project records 3 steps for the import, 7 for the minimap2 mapping, and 12 for the bcftools call. If you need the exact package build, click **Copy** in **Raw JSON**. A step may show `v1.24` in **Lineage** and record the build as `bioconda::bcftools=1.24=h6bd33b9_2` in the JSON.

Read any **Affected result** entry under **Warnings** before using the result. If a step failed, expand it in **Lineage** and read its **stderr**, where the tool writes diagnostic messages. A FASTA, [FASTQ](../../GLOSSARY.md#fastq), BAM, or [VCF](../../GLOSSARY.md#vcf) copied into a project by hand can show **Missing provenance**. If you see that warning for a result LGE produced, use **Help > Report an Issue…**.

Keep the exact input files if you need to repeat the analysis later. An [accession](../../GLOSSARY.md#accession) identifies a database record, and the database may revise that record after you download it. If a rerun gives a different result, compare the tool build, runtime, and recorded settings, including the thread count. For a paper or report, use **File > Export > Provenance > Methods Section…** to draft a [methods export](../../GLOSSARY.md#methods-export). Add any missing accessions, access dates, and database citations. See [Exporting as Nextflow or Snakemake](../08-workflows/02-exporting-as-nextflow-or-snakemake.md#procedure).

## Signing a record

A signature lets you check whether a provenance record matches the bytes that were signed. LGE derives a key pair from secret text you supply. It uses the private key to sign the record and writes the signature in a file ending in `.signature.json`. The matching public key, in a file ending in `.pub`, lets someone verify the signature. Both files sit beside the record.

LGE reads the signing key from the environment of the app or command writing the record. `LUNGFISH_PROVENANCE_SIGNING_KEY` contains the secret text. `LUNGFISH_PROVENANCE_SIGNING_KEY_FILE` specifies a file containing that text. A key applies to subsequent writes that support signing. Some records, including database install receipts, are written unsigned.

Renaming, moving, or duplicating a result folder in the sidebar can change paths in its records. For a rewritten record whose previous signature verified, LGE signs the new version if the operation can access a signing key. Without a key, LGE removes the old signature and public key. See [Shared Projects and Bundle Migration](../appendices/shared-projects.md#provenance-expectations) for what happens when you copy an item between projects.

Open **Settings…** (Cmd-,), choose **General**, and look under **Provenance Signing**. The status message tells you whether the running app found a signing key in either environment variable. Use the command below to verify the signature on a particular record.

## On the command line

The command below checks a signed record against its signature, following the convention in [Reading an On the command line block](06-the-lungfish-project.md#reading-a-command-line-block). If Terminal cannot find `lungfish-cli`, see [Finding the program](../appendices/cli-reference.md#finding-the-program). The command is listed in [Projects, provenance, and run history](../appendices/cli-reference.md#projects-provenance-and-run-history) in the CLI Reference. It takes a sidecar file, a bundle, or a result folder, looks for the two files beside the sidecar that [Signing a record](#signing-a-record) names, and checks only records signed with the Local provider.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants (with results).lungfish"
lungfish-cli provenance verify "$PROJECT/Reference Sequences/GRCh38.chr20.10.0-10.5Mb.lungfishref"
```

Pointed at the demo project's unsigned chr20 bundle, as here, the command prints "This record carries no signature, so there is nothing to verify.", names the signature file it looked for, says how LGE signs a record, and ends with exit status 3, the command line's code for an input error, here a record with no signature to check. That is the expected answer for a record nobody signed, and typing `echo $?` straight afterward shows the number. A signed record that matches its signature prints "Signature valid" with the provider and the record's SHA-256, and a record changed after it was signed fails with a message that names the mismatch.

## Next

Foundations is complete. Continue to [Importing and Viewing a Sequence](../02-sequences/01-importing-and-viewing.md), the first chapter of the Sequences part, where you bring a human gene record into a project and read it base by base. To go straight to the kind of data you have, the [reading paths](../../index.md#reading-paths) on the home page list a chapter order for each.
