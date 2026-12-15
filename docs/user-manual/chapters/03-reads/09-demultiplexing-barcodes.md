---
title: Demultiplexing by Barcode
chapter_id: 03-reads/09-demultiplexing-barcodes
audience: bench-scientist
prereqs: [01-foundations/02-sequencing-reads, 03-reads/01-importing-fastq]
estimated_reading_min: 27
task: Split a pooled read bundle into one bundle per sample with Demultiplex Barcodes, on any sequencing platform.
tags: [reads, demultiplex, barcodes, dual-index, illumina, nanopore, cutadapt, chance-floor, barcode-scout]
tools: [cutadapt]
parameters_refs: [fastq.demultiplex-barcodes]
entry_points:
  - "Tools > Demultiplexing > Demultiplex Barcodes…"
  - "View > Show Drawer (Control-Command-B) > Demux > Detect, Demultiplex…"
  - "CLI: lungfish-cli fastq demultiplex"
  - "CLI: lungfish-cli fastq scout"
shots:
  - id: demux-tab-detect-barcodes
    caption: "The Demux tab of the FASTQ drawer for the pooled NRG1 bundle after Detect and Proceed, with Advanced ticked so the plan table and its Output Name column show beside the Demultiplex… button."
  - id: demultiplex-barcodes-pane
    caption: "The Demultiplex Barcodes pane with ONT Native Barcoding V14 (SQK-NBD114-96, 96) chosen for the pooled NRG1 bundle, where a caption stands in place of the Location and distance controls."
  - id: demultiplex-chance-summary
    caption: "The Operations Panel row of the Exact Bare Barcode run on the pooled NRG1 bundle, whose line under the name says the run was not checked for chance matches."
illustrations: []
glossary_refs: [flow-cell, demultiplex, bundle, barcode, library-prep, fragment, barcode-kit, csv, tsv, adapter, fastq, dual-index, index-hopping, operations-panel, paired-end, hg002, accession, cutadapt, indel, chance-floor, reverse-complement, minknow, amplicon, mate, required-setup-pack, virtual-bundle, barcode-scout, terminal, provenance, derived-bundle, unclassified-reads]
features_refs: [fastq.demultiplex]
fixtures_refs: [nrg1-ont-barcoded, illumina-dual-index-pool]
brand_reviewed: false
lead_approved: false
---

<!-- SCOPE: Splitting a pooled read bundle into one bundle per sample with Demultiplex Barcodes, on every platform. -->

## What it is

A sequencing pool combines samples for one run on a [flow cell](../../GLOSSARY.md#flow-cell), the chip where sequencing takes place. Each sample has its own barcode. [Demultiplexing](../../GLOSSARY.md#demultiplex) uses those barcodes to sort the reads by sample. In Lungfish Genome Explorer (LGE), Demultiplex Barcodes splits a pooled read [bundle](../../GLOSSARY.md#bundle) into separate bundles for the samples it identifies.

### Barcodes, kits, and dual indexes

The marker is a [barcode](../../GLOSSARY.md#barcode), a short synthetic DNA sequence, usually 8 to 24 bases long, that [library preparation](../../GLOSSARY.md#library-prep), the bench work that readies DNA for the instrument, attaches to every [fragment](../../GLOSSARY.md#fragment) of one sample, each piece of its DNA bound for the instrument. Barcodes come in commercial sets called [barcode kits](../../GLOSSARY.md#barcode-kit). LGE ships twenty, from Oxford Nanopore, Illumina, PacBio, and Fluidigm, plus the M13 primers. When your barcodes came from an index sheet, a plate layout, or primers your lab designed, you give LGE a Custom Definition instead. That is a plain text file with one row per barcode and the columns `id`, `sequence`, an optional `secondary_sequence`, and an optional `sample_name`. The columns may be split by commas, as in a [CSV](../../GLOSSARY.md#csv) file, by tabs, as in a [TSV](../../GLOSSARY.md#tsv) file, or by spaces. A header line that names the columns lets you give sample names without second sequences. The Illumina fixture's `kit.csv` starts like this, with a header and one row for each library:

```
id,sequence,secondary_sequence,sample_name
D701-D501,ATTACTCG,TATAGCCT,HG002-lib1
D702-D502,TCCGGAGA,ATAGAGGC,HG002-lib2
```

Write such a file in a text editor and save it as plain text. In TextEdit, choose **Format > Make Plain Text** first, because a rich text file holds formatting codes that are not barcodes.

A barcode is the tag itself. In the Illumina example, it’s called an index. The file may record the tag in a different place from the sample sequence. On a nanopore run the barcode is part of the read itself. It sits near each end of the read, where the start is its 5' end and the finish its 3' end, inside a stretch of [adapter](../../GLOSSARY.md#adapter), the fixed synthetic DNA that lets the instrument grab the molecule. On an Illumina run the barcode is called an index, and the instrument reads it in a short read of its own, apart from the read of the sample's DNA. The programs that turn an Illumina run into [FASTQ](../../GLOSSARY.md#fastq) files, the plain-text files that hold reads, bcl2fastq and BCL Convert, either split the reads by index themselves or write the index at the end of each read name, the header line that starts each FASTQ record. A read name that ends in `1:N:0:TCCGGAGA+ATAGAGGC` carries two indexes, `TCCGGAGA` and `ATAGAGGC`. In LGE, click the bundle and open its **Reads** tab, in the middle of the viewport. Its **Read ID** column stops at each name's first space, so an index after the space does not show there. Detect, which the Procedure describes, reports how many reads carry an index in their names, and for a file that holds one sample, which is what a run already split by your core gives, it says "this file holds one sample and needs no demultiplexing."

Two indexes per sample make a [dual index](../../GLOSSARY.md#dual-index). The first, called i7, is read from one end of the fragment and the second, called i5, from the other, and a sample is named by the pair rather than by either index alone. The pair guards against [index hopping](../../GLOSSARY.md#index-hopping), a known fault of pooled Illumina runs in which a read picks up an index that belongs to another library in the pool. When no two samples share an index, as in this chapter's Illumina pool, a hopped read carries a pair that no sample owns, so a split by pairs can set it aside. In a Custom Definition the first index goes in `sequence` and the second in `secondary_sequence`. When a search of the read bases looks for such pairs, you may write the second indexes in either of two forms, so long as every row of the file uses the same form, because a file that mixes the two makes the run stop. The two forms are the index as it appears at the end of the read and the i5 primer's barcode, its reverse complement. The run checks which form the first 10,000 reads carry, uses it, and says which in the [Operations Panel](../../GLOSSARY.md#operations-panel), the window that lists LGE's running and finished operations.

Before you split a pool, find out which kit tagged it and whether its barcodes sit in the reads or only in the read names, because those two facts settle every choice in this chapter. The kit's name is on your library-prep sheet, on the sequencing core's submission form, or as a code on the kit's box. If no listed kit fits, write a Custom Definition from your index sheet. [Oxford Nanopore](https://nanoporetech.com/support/library-prep/kit-descriptions-and-use/what-are-the-native-barcoding-kits-sqk-nbd114-24-sqk-nbd114-96-and-sqk-mlk114-96xl) writes its codes with a period, so SQK-NBD114.24 is the 24-barcode Native Barcoding Kit V14 and SQK-NBD114.96 is the 96-barcode one. Twelve samples fit either kit, so the code decides. LGE writes the second as ONT Native Barcoding V14 (SQK-NBD114-96, 96) and lists the first as ONT Native Barcoding (NBD104/NBD114, 24).

## Why you would do this

A pooled file combines reads from several samples. To interpret a result for one sample, you need to know which reads belong to it. A read assigned to the wrong sample can make a variant or transcript appear in that sample. That is why LGE checks the barcodes it finds against chance, and why it stops a run in which no barcode turns up in more reads than chance alone would give, rather than hand you sample files made of accidents.

You can read the examples below without opening LGE or downloading the data. To follow the procedure in LGE, you’ll need a project with a pooled read bundle and its barcode information.

Both practice pools use human reads. The Illumina pool has 9,958 [paired-end](../../GLOSSARY.md#paired-end) read pairs from the mitochondrial DNA of [HG002](../../GLOSSARY.md#hg002), a Genome in a Bottle reference sample. Each pair comes from the two ends of one fragment. The fixture groups the pairs under four library names, HG002-lib1 to HG002-lib4. The pool is constructed. Each read pair went to one library at random, its read names were given that library's dual index, and a few index errors and hopped indexes were planted on purpose. A truth table records the right library for every pair. All four libraries hold one person's DNA, so read no biology into a difference between them. They exist so that a split can be checked read by read.

The nanopore pool comes from a human sequencing study. It holds 2,400 reads of human NRG1 (neuregulin 1) transcripts from six samples, 400 reads each. The samples were tagged with barcodes NB85 to NB91 of Oxford Nanopore's Native Barcoding Kit 96 V14, except NB88, which the fixture's README lists no sample for, and the reads still carry those barcodes at their ends. Every read name begins with the [accession](../../GLOSSARY.md#accession) of the run it came from, the run's identifier in the public archive, which also names its true barcode, so this split can be checked too.

LGE uses the same labels in an existing human report and a separate, already-generated SARS-CoV-2 report. The sample label names the group, and the read count tells you how many reads the report lists for that group.

Your own pool will have no truth table. Plan how you will check a split before you run it, since the checks at the end of this chapter need only the samples you expect and their rough sizes.

## Choosing a tool

Demultiplex Barcodes offers three engines, the part that finds each read's barcode. Which one fits depends on where the barcode sits, in the read name or in the read bases, and on how many errors the reads carry.

Read Names searches nothing. It reads the index that bcl2fastq or BCL Convert wrote in each read name and compares it with the kit's indexes, allowing at most one wrong base in each index, where an `N`, a base the instrument could not call, counts as wrong. A read gets a sample only when exactly one barcode matches. It takes the direction of i5 for each file from most of that file's first 1,000 read names, since instruments differ in the strand they read i5 from. It keeps reads unchanged and keeps the two reads of a pair together. It is built for Illumina files whose read names carry the index, which no search of the read bases can split, because those bases hold no barcode.

[Cutadapt](../../GLOSSARY.md#cutadapt) is an established program that searches the read bases for a known sequence by alignment. It tolerates a set share of wrong bases and small [indels](../../GLOSSARY.md#indel), bases missing or added, so it suits reads with errors. For a long-read kit, which means the built-in nanopore kits, the Fluidigm Access Array kit, and M13 Universal Primers, LGE has it search each end of the read for the whole barcode construct, the adapter, the barcode, and the short flanking sequences the kit puts around it, in both orientations. When such a kit puts barcodes at both ends, as a native barcoding kit does, a read is assigned only when both ends carry the same barcode, and otherwise one barcode at either end is enough. The PacBio Sequel kits are searched as bare barcodes, like an Illumina-family kit. For an Illumina-family kit or a Custom Definition, Cutadapt searches for the bare barcode alone, its letters with no adapter around them, and a short barcode can turn up by chance in a read that carries none. LGE's [chance floor](../../GLOSSARY.md#chance-floor) guards that search, as [The chance floor and the run summary](#the-chance-floor-and-the-run-summary) explains. As the dialog's default engine with an Illumina-family kit or a Custom Definition, it first checks whether the read names carry the indexes of two or more of the kit's barcodes and hands such files to Read Names.

Exact Bare Barcode is matching LGE does itself, without an outside program. It searches the whole read and its [reverse complement](../../GLOSSARY.md#reverse-complement), the same sequence read from the other strand, for a letter-perfect copy of each barcode, and it never trims. It takes only the built-in Fluidigm Access Array kit or a Custom Definition with one barcode of plain A, C, G, or T letters per row. It suits barcodes that sit at no fixed place in the read. It checks nothing against chance, so use it only on reads that carry the barcodes in their bases. On nanopore reads, which carry errors from basecalling, the step that turns the instrument's signal into bases, it misses every read whose barcode holds even one error at both ends.

Two more routes belong to [Oxford Nanopore Runs](07-ont-runs.md). [MinKNOW](../../GLOSSARY.md#minknow), the program that runs a nanopore sequencer, can split a barcoded run into one folder per barcode as it goes. To check, look inside the run's `fastq_pass` folder for subfolders named `barcode01`, `barcode02`, and so on, as the NRG1 fixture's run folder has. ONT Fluidigm Sample Split handles Fluidigm Access Array [amplicons](../../GLOSSARY.md#amplicon), stretches of DNA copied by PCR from chosen targets, in nanopore reads.

As a rule, choose Read Names when your read names end in an index, such as `1:N:0:TCCGGAGA+ATAGAGGC`, and otherwise leave **Engine** on Cutadapt.

| Tool | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| Read Names | Illumina files whose read names carry the index | The read names end in indexes, such as `1:N:0:TCCGGAGA+ATAGAGGC` | The barcodes sit in the read bases |
| Cutadapt, long-read kit | Nanopore reads tagged with a built-in nanopore kit, or reads carrying M13 Universal Primers | You know the kit and want the barcode and adapter trimmed | The run was already split into barcode folders |
| Cutadapt, Illumina-family kit or Custom Definition | Barcodes in the read bases at or near a read end | The barcodes sit at a fixed place near the read ends | The index is only in the read names, or the barcodes are only a few bases long |
| Exact Bare Barcode | One plain barcode per sample, anywhere in a read | The reads carry the barcodes and you want no inexact match | The reads carry many errors, or the barcodes sit only in the read names |

The Illumina pool uses Read Names, because its indexes sit only in its read names. The nanopore pool uses Cutadapt with its built-in kit, then Exact Bare Barcode with a Custom Definition on the same reads. Cutadapt is cited in [Tools installed with every copy of LGE](../appendices/bibliography.md#tools-installed-with-every-copy-of-lge).

## Before you start

You need a project open, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows. The steps below are practice on two fixtures. For your own pool, use your own bundle wherever they name `nrg1-pooled` or `reads`, and your own barcode file wherever they name `kit.csv` or `nrg1-barcodes.csv`. To follow them as written, open the Long Reads and Assembly demo project with **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. The demo already includes the `nrg1-pooled` bundle under `Imports/` and the Custom Definition `nrg1-barcodes.csv` under `Practice Data/nrg1-ont-barcoded/`. If either is missing, download it from the fixture folder. The original read file, `pooled/nrg1-pooled.fastq.gz`, and the CSV both come from the nrg1-ont-barcoded fixture. See the source and citation in [the nrg1-ont-barcoded fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/nrg1-ont-barcoded).

The Illumina exercise uses the separate `illumina-dual-index-pool` fixture made from HG002 mitochondrial reads. Download `reads_R1.fastq.gz`, `reads_R2.fastq.gz`, and `kit.csv` from [the illumina-dual-index-pool fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/illumina-dual-index-pool), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains. The two read files hold the first and the second read of each pair, the two [mates](../../GLOSSARY.md#mate). Import both files together as one paired bundle. Choose **File > Import Center…** (Cmd-Shift-I), click the **Sequencing Reads** tab and the **Sequencing Read Files** card, select the first file, Command-click the second, and click **Open** and then **Import**, as [Importing Sequencing Reads](01-importing-fastq.md#procedure) shows in full. The import typed in On the command line names that bundle `reads` and counts 19,916 reads in 9,958 pairs. `kit.csv` is a Custom Definition that lists the four libraries' index pairs with their sample names.

Cutadapt arrives with the [Required Setup pack](../../GLOSSARY.md#required-setup-pack), which the Welcome window offers to install the first time you open LGE. Read Names and Exact Bare Barcode need no outside program. A Cutadapt run can write its sample files uncompressed and compress them at the end, so keep free disk space for the reads at their uncompressed size. No source here gives a multiple of the file size, so unzip one read file in Finder to read its uncompressed size.

No run record gives a time for either pool or for a run of millions of reads. Watch each run in the Operations Panel, which opens with **Operations > Show Operations Panel** (Cmd-Shift-P).

## Procedure

Detect is optional. Take the Tools menu route when you already know the kit and your samples' barcodes, and start with Detect when you are unsure which kit tagged the pool. Both routes end in the same Demultiplex Barcodes dialog.

### Check the NRG1 pool with Detect Barcodes {#check-a-nanopore-pool-with-detect-barcodes-on-the-demux-tab}

Detect Barcodes counts the barcodes of one kit in the first 10,000 reads of a bundle, so a wrong kit shows before a full run. For Illumina and Element kits it counts the index in the read names, and for other kits it searches the read bases. It sits on the Demux tab of the drawer under the reads viewer, where its button reads **Detect**. The tab hides **Detect** for a dual-index kit, such as TruSeq HT Dual Index (96 combinations), whose two indexes differ. To count a dual-index pool, type `lungfish-cli fastq scout` as [On the command line](#on-the-command-line) shows.

1. In the sidebar, select `nrg1-pooled`. Choose **View > Show Drawer** (Control-Command-B), then click **Demux** in the drawer.

2. Choose ONT Native Barcoding V14 (SQK-NBD114-96, 96) in the **Kit** menu, the kit whose barcodes NB85 to NB91 tagged the six samples, and click **Detect**. The drawer's status line shows "Scouting barcodes..." as the count starts.

3. In the Barcode Detection Results sheet for this example, look for **Status**, **Hits**, and **%**. **Hits** counts reads carrying that barcode. **%** gives their share of the reads scanned. A barcode with as many hits as the **Accept ≥** box is accepted, and one with no more than the **Reject ≤** box is rejected. Click the status of any accepted barcode that belongs to none of your samples so that it shows rejected. Type a name under **Sample Name** for each barcode you keep, such as IPSC-progenitors-long for NB85, and click **Proceed**. The status line then reads "6 barcodes added to the plan. Demultiplex… opens Demultiplex Barcodes with it."

4. Tick **Advanced**, the checkbox just below the **Kit** menu, to see the plan as a table. Its **Output Name** column shows the name each sample's bundle will take, the typed name with spaces, commas, quotes, and slashes turned into underscores.

    <!-- SHOT: demux-tab-detect-barcodes -->

5. Click **Demultiplex…**. LGE writes the plan into the project's `Barcode Definitions` folder as a Custom Definition and opens Demultiplex Barcodes with that file chosen. Click **Run** there.

The command-line scout of this pool, which makes the same count, scanned all 2,400 reads and assigned 1,842 of them (76.8 percent). It accepted the six barcodes NB85, NB86, NB87, NB89, NB90, and NB91, with 293 to 315 reads each, and rejected NB88, which no read carried. The other 558 reads matched no barcode of the kit at either end.

The command-line scout of the Illumina pool counted the index in the read names. It scanned the first 10,000 reads and assigned 9,924 of them (99.2 percent). It accepted the four true pairs, with 3,588, 2,736, 2,216, and 1,358 reads, and three hopped pairs, D701-D502 and D702-D503 with 6 reads each and D703-D501 with 4, each 0.04 to 0.06 percent of the reads. A hopped pair held 4 to 6 reads where a true pair held 1,358 to 3,588, a gap of more than two hundredfold, the kind of gap to look for, though no source gives a limit. No library owns a hopped pair, so leave the three out of the Custom Definition you write for the pool, as `kit.csv` does. A count from the read names is accepted only above its chance bound, so the scout's accept and reject limits do not apply to it.

### Demultiplex an Illumina dual-index pool with the Read Names engine

This route splits the same pool straight from the Tools menu, with `kit.csv` as the Custom Definition of the four index pairs.

1. Click the paired pool bundle and choose **Tools > Demultiplexing > Demultiplex Barcodes…**. The FASTQ/FASTA Operations dialog opens on its Demultiplex Barcodes pane, with the layout [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) describes.

2. Set **Barcode Source** to Custom Definition. In the Inputs section, click **Choose…** on the **Barcode Definition** row and pick `kit.csv`. An info button beside **Barcode Source** explains the file's format.

3. Set **Engine** to Read Names. The pane shows no other barcode control, because a split by read names searches no bases and trims nothing.

4. Click **Run**.

Four bundles named for the `id` column, `D701-D501` to `D704-D504`, appear nested under the pool bundle with an `unassigned` bundle beside them. Click the arrow at the left of the pool bundle's name in the sidebar to show them. Each records its library's name from the `sample_name` column. Leaving **Engine** on Cutadapt would take the same route here, since Cutadapt reads the read names first, but choosing Read Names makes that choice yours.

### Demultiplex a pooled nanopore bundle with Cutadapt

MinKNOW can split a barcoded run for you, as [Oxford Nanopore Runs](07-ont-runs.md#procedure) shows, so first look for `barcode01`-style folders as described above. The split may be left to you when MinKNOW wrote one undivided `fastq_pass` folder, when the run used barcodes it does not know, or when the library carries a second, inner barcode. The `nrg1-pooled` bundle stands for the first case.

1. Click the `nrg1-pooled` bundle under `Imports` in the sidebar.

2. Choose **Tools > Demultiplexing > Demultiplex Barcodes…**.

3. Leave **Barcode Source** on Built-In Kit and change **Built-In Kit**, which starts on ONT Native Barcoding (NBD104/NBD114, 24) for nanopore reads, to ONT Native Barcoding V14 (SQK-NBD114-96, 96), the kit the library was made with. The pane hides **Location** and both distances and shows this caption in their place. "If the kit puts barcodes at both ends, both must carry the same barcode. Otherwise, one barcode at either end is enough. Location and distance settings do not apply."

    <!-- SHOT: demultiplex-barcodes-pane -->

4. Leave **Engine** on Cutadapt, **Error Rate** at 0.15, the share of a barcode's bases that may be wrong, and **Trim Barcodes** on, then click **Run**.

When the run finishes, one bundle per barcode that received reads appears nested under `nrg1-pooled` in the sidebar, named by the barcode's identifier, from `NB85` to `NB91`, with an `unassigned` bundle beside them for reads that matched no barcode. Click the arrow beside `nrg1-pooled` to show them. On disk they sit in a `demux` folder inside the bundle, and a later run on the same bundle keeps them and writes its own beside them in `demux-2`, then `demux-3`. Each barcode bundle is a [virtual bundle](../../GLOSSARY.md#virtual-bundle), which stores the list of its reads rather than a copy, as [What a virtual bundle stores](06-subsetting-and-extraction.md#virtual-bundles) explains. A run that fails or that you cancel leaves no barcode bundle behind.

Because a barcode holds only the list of its reads, LGE also records a digest of the source's reads when the run finishes. Before it rebuilds a barcode's reads for any later step, it checks that the source still holds the same reads. A source that was replaced or edited since the run stops the rebuild with this message, which names the barcode and its source.

```text
The reads of “NB85” cannot be rebuilt: its source “nrg1-pooled” has changed since demultiplexing. Demultiplex the run again, or restore the original file.
```

A barcode made before this check was added has no digest and rebuilds as it always did. If the source bundle has moved, LGE finds it again only when exactly one top-level bundle of the project holds a file of the source's name and its reads match the digest, or match the first read the barcode lists when there is no digest. To keep a barcode's reads without the source, right-click the barcode and choose **Save Independent Copy…**, or choose **Materialize in Place** to store the reads in the barcode bundle itself. [What a virtual bundle stores](06-subsetting-and-extraction.md#virtual-bundles) describes both.

### Demultiplex with a custom definition and the Exact Bare Barcode engine

This run sends the same reads through the exact engine, with the six barcodes of `nrg1-barcodes.csv`.

1. With `nrg1-pooled` selected, choose **Tools > Demultiplexing > Demultiplex Barcodes…** and set **Barcode Source** to Custom Definition.

2. On the **Barcode Definition** row of the Inputs section, choose `nrg1-barcodes.csv` from the **Project File** menu, which lists the definition files already in the project, or click **Choose…** and pick it.

3. Set **Engine** to Exact Bare Barcode. The caption under it warns that this engine does not check for chance matches, so use it only on reads that carry the barcodes in their sequence.

4. Click **Run**.

The bundles take their names from the `id` column, `NB85` to `NB91`, and record the `sample_name` column, such as `IPSC-progenitors-long` for NB85 (IPSC means induced pluripotent stem cell), as each bundle's sample name. The engine never trims, so every read keeps its adapter and barcode.

### Demultiplex paired short reads

Demultiplex Barcodes keeps the two mates of each pair together on every engine, with one call for the whole fragment. A pair whose mates carry the same barcode goes to that barcode, and so does a pair in which only one mate carries a barcode. A pair whose mates carry different barcodes goes to `unassigned` whole, as the input held it, because its two mates name two different samples. Merged reads and reads whose mate is missing keep their own call. No pair is ever split between two bundles, whether the bundles hold their reads or are virtual.

The split of the Illumina pool called both mates alike in 9,838 pairs, the pairs of its four bundles. The run records these counts under `mateCalls` in `demux-manifest.json`, as [File Formats](../appendices/file-formats.md#the-read-dataset-bundle) lists.

### Check barcodes with barcode scout before you commit

The [barcode scout](../../GLOSSARY.md#barcode-scout) is the count behind **Detect**, so Detect does in the app what `lungfish-cli fastq scout` does when you type it in [Terminal](../../GLOSSARY.md#terminal), the macOS window for typed commands. The command writes `scout-result.json` with each barcode's hits and a mark of accepted, rejected, or undecided. A count from the read names is accepted only above its chance bound, the most reads that chance alone would give that barcode. A search of the read bases accepts a barcode with 10 hits or more, rejects one with 3 or fewer, and leaves 4 to 9 hits undecided, a mark that says only that the count fell between the two limits. Either route confirms the kit before a long demultiplex, and [On the command line](#on-the-command-line) shows the typed one.

## Settings

The pane shows only the controls that the chosen engine and kit use. **Location**, **5' Distance**, **3' Distance**, **Error Rate**, and **Trim Barcodes** appear only while **Engine** is Cutadapt, and a long-read kit hides **Location** and both distances too. **Keep Unchecked Samples** appears only for a run that the check for chance matches would otherwise refuse. With Read Names the pane shows nothing past **Engine** but **Output Strategy**.

**Barcode Source.** Chooses where the barcode sequences come from, offering Built-In Kit and Custom Definition. The default is Built-In Kit, which covers the commercial kits most libraries use. Pick Custom Definition when the barcodes came from an index sheet, a plate layout, or an in-house primer set, then choose the file on the **Barcode Definition** row of the Inputs section. On the command line this is `--kit`.

**Built-In Kit.** Names the commercial barcode set the library was tagged with, from twenty kits, a list that narrows with Exact Bare Barcode to the kits that engine can match. The default follows the reads' platform, so nanopore reads start on ONT Native Barcoding (NBD104/NBD114, 24), Illumina and PacBio reads start on their platform's first kit, and mixed or undetected reads start on TruSeq Single Index Set A (D701-D712). Set it to the kit named on the kit box or in the library preparation record, because a wrong kit sends almost every read to Unassigned, and use a Custom Definition of your index sheet in place of IDT for Illumina UD Indexes (96 pairs), which every route refuses for now, so that menu entry cannot be used yet. On the command line this is `--kit`.

**Engine.** Chooses how each read's barcode is found, offering Cutadapt, Exact Bare Barcode, and Read Names, which the info button beside it compares. The default is Cutadapt, which tolerates errors and indels, and which first reads the read names of an Illumina-family kit or a Custom Definition and splits by them when they carry the indexes of two or more of the kit's barcodes. Choose Read Names for files whose index sits only in the read names, and Exact Bare Barcode for plain barcodes that sit at no fixed place in reads that carry them. On the command line this is `--engine`.

**Location.** Tells Cutadapt which end of the read a barcode may sit at, offering Both Ends, 5' End, and 3' End. The default is Both Ends, the only choice that a dual-index kit or a Custom Definition with second sequences accepts, because such a pair is found with its first barcode at the start of the read and its second at the end. Narrow it to one end only for single barcodes that the library puts at that end. On the command line this is `--location`.

**5' Distance.** Sets how many bases in from the start of the read a barcode may begin. The default is 0, which means the barcode must start at the very first base, as it does in a clean short-read library. Raise it to the number of bases your barcodes sit in from the start, as when part of an adapter comes before them, and know that above 0 a read stays in a sample only when that sample's barcode fits it better than any other's, so a read that two samples fit equally well goes to Unassigned. On the command line this is `--max-distance-5prime`.

**3' Distance.** Sets how many bases in from the end of the read a barcode may end. The default is 0, which means the barcode must end at the very last base. Raise it to the number of bases that follow your barcodes, and when the ends differ in a dual-index Custom Definition, whose two distances serve both strands, set both to the longer of the two. On the command line this is `--max-distance-3prime`.

**Error Rate.** Sets the fraction of barcode bases that may be wrong in a match, so at 0.15 a 20-base barcode tolerates three wrong bases and an 8-base Illumina index tolerates one. The default is 0.15, loose enough for nanopore errors without letting similar barcodes blur together. Lower it toward 0.05 when samples cross-assign, and raise it when a large share of reads lands in Unassigned. On the command line this is `--error-rate`.

**Trim Barcodes.** Removes the matched barcode, and for a nanopore kit the adapter around it, from the start of each read before writing it out, while for a kit that tags both ends the copy at the far end of the read stays in it. It starts on, so each read begins with the sample's own sequence. Turn it off when a later step needs the barcode still in the read, such as a second demultiplex on an inner barcode, and every read then stays whole in every bundle, virtual bundles included. On the command line this is `--no-trim`.

**Keep Unchecked Samples.** Makes the sample files of a run that LGE would otherwise refuse because its check for chance matches cannot judge the samples, either a Cutadapt search whose barcodes match about half of all reads or more by chance, as the Fluidigm Access Array kit and very short custom barcodes do, or an Exact Bare Barcode run whose read names carry two or more of the kit's barcodes. It starts off, so such a run stops before it writes anything, and the caption under the box points to a better route, such as the Read Names engine or ONT Fluidigm Sample Split. Tick it only when you know the read bases carry these barcodes, then check every sample against your sample sheet. On the command line this is `--keep-unchecked-samples`.

**Output Strategy.** Chooses Per Input, which saves each selected bundle's split as a result of its own, or Grouped Result, which keeps the splits of all the selected bundles together in one result folder with one sub-folder for each input. The default is Per Input, and either way each bundle is split on its own, so reads from different bundles are never pooled. Keep Per Input unless you want the splits of a batch kept together in one place. This setting has no command-line flag.

## Reading the results

Select a barcode bundle to see its **Reads** card in the FASTQ viewport. [Quality Control for Reads](03-quality-control.md#reading-the-results) explains the other summary cards. The run’s [provenance](../../GLOSSARY.md#provenance) names the input bundle. A virtual result still needs its source reads, unless you save an independent copy of it or materialize it in place. Its input can itself be a [derived bundle](../../GLOSSARY.md#derived-bundle), such as a subsample or trimmed read set. For the exact command LGE ran, use **Copy CLI Command** on the run’s row, as [The Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel) describes.

The recorded Illumina result with `kit.csv` starts with 19,916 reads. Each mate counts as one read, so a complete pair contributes two reads. **Assigned** gives the total read count across the sample bundles and its percentage of the input. **Unassigned** gives the count of reads left out of the sample bundles.

| Library | Index pair | Reads | Read pairs |
|---|---|---|---|
| HG002-lib1 | D701-D501 | 7,118 | 3,559 |
| HG002-lib2 | D702-D502 | 5,528 | 2,764 |
| HG002-lib3 | D703-D503 | 4,342 | 2,171 |
| HG002-lib4 | D704-D504 | 2,688 | 1,344 |
| Assigned | | 19,676 (98.8%) | 9,838 |
| Unassigned | | 240 | 120 |

Checked against the truth table, every read in each bundle belongs to the library the bundle is named for, so no read went to a wrong library. The bundles hold the pairs whose index was exact or one base off. The 240 unassigned reads are the 30 hopped pairs and the 90 pairs with two wrong bases in one index, which the one-mismatch rule cannot place. With the whole built-in TruSeq HT Dual Index (96 combinations) kit in place of `kit.csv`, the split gave the same four bundles with the same reads, plus ten small bundles of 2 to 12 reads named for the hopped combinations, such as `D701-D502` with 12 reads, and only the 180 reads of the two-mismatch pairs stayed unassigned. For a real pool, prefer your own list of pairs, which leaves hopped reads in Unassigned and not in extra bundles you must drop.

### The chance floor and the run summary

A search of the read bases can find a barcode in a read that carries none, by chance, the way a short word turns up inside a long text. The shorter the barcode and the higher the Error Rate, the more often that happens. For each barcode, the chance floor is the largest number of reads that chance alone would give it, worked out from the barcode and the Error Rate. A barcode beats the floor only when its read count lies above that number at odds below one in a million for the whole kit. A run in which no barcode beats the floor stops and makes no sample files, with a message that starts "No barcode of" and names the kit. A barcode that has reads but does not beat the floor keeps its file, and the run names it as a possible chance match.

Each route checks chance in its own way.

| Route | What checks chance | What the run says |
|---|---|---|
| Cutadapt with an Illumina-family kit or a Custom Definition | The chance floor | The row's line starts "Some barcodes could be chance matches." when a barcode sits within the floor, and "Check samples with few reads against your sample sheet." otherwise |
| Cutadapt with a long-read kit | Nothing, since the adapter around each barcode makes a chance match far rarer than one read | No chance words |
| Read Names | Detect and the automatic choice of route count a barcode in the read names only above its chance bound | A run whose read names carry no index of the kit stops with no files |
| Exact Bare Barcode | Nothing | The row's line starts "Not checked for chance matches." |

A warning turns the finished row into Completed with Warnings, and the row's **Log** button, at its top right, opens the warning in full. For a barcode within the floor, it starts `Could be chance matches:` and names each such barcode with its reads.

The floor has one limit it cannot close, which the Log of every run that passed it states. A barcode that is not in your pool can still pass as a sample, in about one run in 1,000 for each such barcode, and more often in an amplicon file, whose reads share their first bases. Such a false sample holds a few reads, as a real small sample does, so check every sample with few reads against your sample sheet.

<!-- SHOT: demultiplex-chance-summary -->

The `lungfish-cli fastq demultiplex` summary prints the same chance lines after its `Barcodes with reads:` line, and its `Barcodes read from:` line names the route that ran, such as `the index in each read name, at most one mismatch in each index (header-index)`.

### Read counts for the NRG1 nanopore pool {#the-demultiplex-of-the-pooled-nanopore-bundle}

The NRG1 pool has 2,400 reads, 400 from each of six human samples. This saved result from Exact Bare Barcode with `nrg1-barcodes.csv` counts individual reads in each sample bundle.

| Barcode | Sample name | Reads |
|---|---|---|
| NB85 | IPSC-progenitors-long | 339 |
| NB86 | IPSC-macrophages-long | 332 |
| NB87 | monocytes-long | 305 |
| NB89 | IPSC-progenitors-short | 348 |
| NB90 | IPSC-macrophages-short | 286 |
| NB91 | monocytes-short | 311 |
| Assigned | | 1,921 (80.0%) |
| Unassigned | | 479 |

Every one of the 2,400 reads is accounted for, as assigned or unassigned, and every assigned read went to the barcode its run accession names. The 479 unassigned reads carry at least one basecalling error in the barcode at both ends, which an exact search cannot forgive, so the 20 percent lost went to errors and not to wrong samples. The exact engine also left the adapter and barcode on every read. No run record gives the assigned count of a Cutadapt run on this pool, so the manual quotes none. Read your own Cutadapt run barcode by barcode against the reads each sample put in. Cutadapt's error tolerance can place reads whose barcodes carry a few errors, and it trims the adapter and barcode off the start of each assigned read, while the copy at the far end stays.

### Unassigned reads and Keep Unchecked Samples

MinKNOW puts [`unclassified`](../../GLOSSARY.md#unclassified-reads) reads in its `unclassified` folder during sequencing. LGE uses `unassigned` for reads its own demultiplexing step leaves out of the sample bundles. If you chose to keep those reads, LGE stores them in `unassigned.lungfishfastq`. You can open the `unassigned` bundle to see what it contains. The engine’s rules explain why a read is in that bundle.

| Engine | A read goes to `unassigned` when |
|---|---|
| Read Names | Its index matches no barcode or two of them, differs from a barcode by two or more bases in one index, or carries i5 in the other direction from most of its file |
| Cutadapt | No barcode fits within the Error Rate, or, with a distance above 0, two samples' barcodes fit it equally well |
| Exact Bare Barcode | No barcode appears in it letter for letter |
| Every engine | Its two mates name two different samples |

A run you kept with **Keep Unchecked Samples** makes its sample files with no chance check behind them. Its row says so, with "The check for chance matches could not check this kit." for a Cutadapt run or "Not checked for chance matches." for an Exact Bare Barcode run. Treat each of its samples as unchecked until it matches your sample sheet.

## What good looks like

Your own pool has no truth table, so nothing can prove its split right. Four comparisons can show it wrong, and no source gives a cut-off for any of them, so the manual names none.

**Read the run's words first.** A finished row that says Completed with Warnings, or a Log line that starts `Could be chance matches:`, names barcodes that hold no more reads than chance gives. The run never shows the chance floor as a number. It names the barcodes at or below it, and each of those samples stays unproven until it matches your sample sheet.

**Compare the unassigned share with its cause.** The Assigned share is the percent of all reads that reached a sample, and the rest are unassigned. The Illumina pool lost 1.2 percent, all to planted errors and hops, and the nanopore pool lost 20 percent, all to basecalling errors in an exact search. A large share you cannot explain points at the wrong kit, an Error Rate too strict for the reads, barcodes that sit further in than the distances allow, or reads that carry no barcode at all, and Detect tells those cases apart.

**Count the reads on barcodes outside your sample list.** Each barcode with reads gets a bundle, so a bundle for a barcode you never pooled holds hopped or chance-matched reads, like the ten small bundles of the Illumina pool's split by the whole kit. Their total shows roughly how often reads land on wrong barcodes, though only as a simplification, since a wrong call can also land on a barcode you did use.

**Compare each sample with what the pooling aimed for.** Samples pooled in equal amounts rarely come out even, but one sample far below the rest, or one holding almost everything, points at a failure at the bench or at the wrong kit. The Illumina libraries hold 1,344 to 3,559 pairs because they were drawn that way, and the six nanopore samples kept 286 to 348 of their 400 reads each.

Even an exact match can be wrong. A hopped read carries a real index of another sample, and when the fixture's full 6,000 nanopore reads were pooled the same way, the exact engine assigned 4,733 of them and put one in the wrong sample. With unique dual indexes, where no two samples share an index, a hopped read carries a pair no sample owns and can be set aside, as [Illumina describes](https://www.illumina.com/techniques/sequencing/ngs-library-prep/multiplexing/index-hopping.html). If you can still design the pool, use them, and check every sample with few reads against your sample sheet.

### When a run stops

A run that stops publishes no sample file, so your project keeps no half-made split. Its message names the cause and what to try. The first column quotes a phrase from each message as the app writes it, with KIT for the kit's name, N for a count, and A and B for barcode ids.

| The message says | What it means | What to change |
|---|---|---|
| No barcode of KIT matched more reads than chance alone gives | No barcode beat the chance floor | Choose the kit the library was made with, check the barcode sequences, or set the distances to where the barcodes sit |
| No read name carried an index of KIT | Read Names found no index of this kit in the names | Choose the kit the library was made with, or search the read sequences with Cutadapt |
| The kit "KIT" has its first index at the start of a read and its second at the end, so it can be searched only at Both Ends | A dual-index kit or definition was set to one end | Set **Location** to Both Ends |
| The built-in sequences for "KIT" are being checked | That kit's table is off for now | Enter your index pairs in a Custom Definition |
| That is more than the 6,000 a run can take | Too many barcodes, strands, and distances to search at once, such as 96 pairs with both distances at 5 | Trim the adapter around the barcodes first, or lower the distances |
| The read names carry N of the barcodes of the kit "KIT" | Exact Bare Barcode would find them in the bases only by chance | Choose Read Names |
| The check for chance matches cannot tell this pool from reads that carry no barcode, and nothing was run | The barcodes match about half of all reads or more by chance | Use ONT Fluidigm Sample Split or Read Names, or tick **Keep Unchecked Samples** |
| Barcodes A and B differ at N bases, so one read error could give a read the wrong sample | A and B are the ids of two barcodes within 2 bases of each other in every index they share, and N adds the differences of both indexes. It names the first such pair it finds | Correct the definition, or remove one of the two barcodes, and run again in case another pair is named |

## On the command line

This section is optional, since every step above works from the menus. `lungfish-cli` is LGE's typed-command program, and you need it only to repeat a run by typing it. The block follows [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block), and [Demultiplexing and Oxford Nanopore runs](../appendices/cli-reference.md#demultiplexing-and-oxford-nanopore-runs) in the CLI Reference lists every flag of these commands. Set `POOL` to the folder that holds the Illumina fixture's files. If you already imported the pool in the window, skip the import and change `reads.lungfishfastq` to your bundle's name if it differs.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Long Reads and Assembly.lungfish"
POOL="$HOME/Downloads/illumina-dual-index-pool"

# Import the Illumina pool as one paired bundle.
lungfish-cli import fastq "$POOL/reads_R1.fastq.gz" "$POOL/reads_R2.fastq.gz" \
  --project "$PROJECT"

# Count the kit's index pairs in the first 10,000 reads. Detect is not offered for a dual-index kit.
lungfish-cli fastq scout "$PROJECT/Imports/reads.lungfishfastq" --kit truseq-ht-dual \
  --output "$HOME/Desktop/pool-scout.json"

# Split the pool by the indexes in its read names.
lungfish-cli fastq demultiplex "$PROJECT/Imports/reads.lungfishfastq" \
  --kit "$POOL/kit.csv" --engine header-index -o "$PROJECT/Analyses/pool-read-names"

# Split the nanopore pool with the built-in kit.
lungfish-cli fastq demultiplex "$PROJECT/Imports/nrg1-pooled.lungfishfastq" \
  --kit ont-nbd114-96 -o "$PROJECT/Analyses/nrg1-cutadapt"

# Split it again with the custom definition and the exact engine.
lungfish-cli fastq demultiplex "$PROJECT/Imports/nrg1-pooled.lungfishfastq" \
  --kit "$PROJECT/Practice Data/nrg1-ont-barcoded/nrg1-barcodes.csv" \
  --engine exact-bare -o "$PROJECT/Analyses/nrg1-exact"
```

The engines are written `cutadapt`, `exact-bare`, and `header-index` on the command line. With no `--engine`, `fastq demultiplex` reads the first read names and splits by them when they carry the indexes of two or more of the kit's barcodes, and it searches the read bases with Cutadapt otherwise. Name `--engine cutadapt` to force the search of the read bases. A Cutadapt run needs its output folder inside a project, which is why the block writes into `$PROJECT/Analyses`. `fastq demultiplex` writes its bundles into the folder `-o` names rather than into the input bundle, and it refuses a folder that already holds files, naming them, unless you add `--replace`. Even then it refuses a folder that holds the input or anything else the run reads. With `--replace` it makes every check first, sets the old contents aside, removes them once the new bundles are in place, and puts them back if the run fails.

## Next

Continue to [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md), the first chapter of the Alignments part, because lining each sample's reads up against a reference genome is where most analyses of a split pool go next. For run folders and the Fluidigm split, see [Oxford Nanopore Runs](07-ont-runs.md), and to merge or orient reads before mapping, see [Read Processing](08-read-processing.md).
