---
title: Quality Control for Reads
chapter_id: 03-reads/03-quality-control
audience: bench-scientist
prereqs: [01-foundations/02-sequencing-reads, 03-reads/01-importing-fastq]
estimated_reading_min: 23
task: Read a FASTQ bundle's quality summary and decide whether the reads are fit to analyze.
tags: [reads, qc, quality, phred, sparkline]
tools: []
parameters_refs: [fastq.refresh-qc-summary]
entry_points:
  - "Tools > QC & Reporting > Refresh QC Summary…"
  - "FASTQ viewport > summary cards and sparkline strip"
  - "FASTQ viewport > Q / Position or Q Score Dist. sparkline > Click to Compute"
  - "CLI: lungfish-cli fastq qc-summary"
shots:
  - id: fastq-viewport-summary-cards
    caption: "The FASTQ viewport shows nine summary cards above three sparkline charts."
  - id: refresh-qc-summary-dialog
    caption: "In the FASTQ/FASTA Operations dialog, check the bundle under Inputs before you click Run."
  - id: fastq-sparkline-popover
    caption: "Follow the mean triangles in the full-size Q / Position chart to see where quality drops."
  - id: fastq-viewport-reads-tab
    caption: "Each row on the Reads tab shows one read from the stored file."
illustrations: []
glossary_refs: [fastq, fasta, phred-score, read, read-length, paired-end, mate, n50, quality-binning, gc-content, sparkline, quality-control, bundle, viewport, sidebar, project, fixture, adapter, library-prep, mapping, required-setup-pack, inspector, provenance, depth, command-line-flag, terminal, json, classifier, fastp, phix, sra, ena, ncbi, simplex-read, interleaved-fastq, read-merging, poly-g-tail]
features_refs: [viewport.fastq-dataset, fastq.qc-summary]
fixtures_refs: [hg002-chr20]
brand_reviewed: true
lead_approved: true
---

## What it is

[Quality control](../../GLOSSARY.md#quality-control), or QC, helps you judge whether the reads are suitable for the analysis you plan to run. A [read](../../GLOSSARY.md#read) reports the bases from all or part of a fragment. The sequencing software calls a base at each position and assigns a [Phred score](../../GLOSSARY.md#phred-score) based on how likely that call is to be wrong. Q30 means a Phred score of 30. A sequencing error can look like a variant, a difference between the sample and the reference genome.

In Lungfish Genome Explorer (LGE), choose a read [bundle](../../GLOSSARY.md#bundle) in the [sidebar](../../GLOSSARY.md#sidebar). The bundle opens in the [viewport](../../GLOSSARY.md#viewport), the main pane. It contains the [FASTQ](../../GLOSSARY.md#fastq) records for a sample. Each record gives the read’s name and sequence, along with a quality score for each base.

The nine cards summarize the bundle, and the three charts below them show how read lengths and quality scores vary. Open **Reads** next to **Operations** to see individual records. LGE shows the same cards and chart labels for a saved human QC summary and a separate saved SARS-CoV-2 summary. In either display, the **Reads** card counts records in the selected bundle.

Import fills the cards and usually fills the charts. To recalculate the summary, choose **Tools > QC & Reporting > Refresh QC Summary…**.

Adapters can go unnoticed in the summary. [Library preparation](../../GLOSSARY.md#library-prep) is the lab work that gets DNA ready for sequencing. An [adapter](../../GLOSSARY.md#adapter) is a short piece of synthetic DNA attached to a fragment end during that work. A raw Illumina read keeps its length when it runs into an adapter. If you suspect adapters, use **Adapter Removal…** under **Tools > Trimming & Filtering**. Compare the new and original **Bases** cards to see how much sequence the operation removed.

Single-end sequencing reads each fragment from one end only. For these reads, the trim can miss a rare adapter. On an Illumina NextSeq or NovaSeq run it also cuts [poly-G tails](../../GLOSSARY.md#poly-g-tail), false runs of G at the end of a read. See [Trimming and Filtering Reads](04-trimming-and-filtering.md) for the operation.

## Why you would do this

Before [mapping](../../GLOSSARY.md#mapping) the reads to a reference genome, check their quality. Reads with more errors can map poorly and affect variant calling, the step that reports differences from the reference. Finding a problem at this point can save you from repeating later steps.

The summary gives you a way to check that you opened the intended bundle. [Read length](../../GLOSSARY.md#read-length) is the number of bases in a read. In untrimmed Illumina data, most reads are close to the run’s configured length. Oxford Nanopore reads can vary in length because the DNA molecules vary in length. [GC content](../../GLOSSARY.md#gc-content) is the percentage of bases that are G or C. Use unexpected lengths or GC as a reason to check the files and what you expected to sequence.

In this chapter, we’ll read the QC summary for the HG002 chromosome 20 [fixture](../../GLOSSARY.md#fixture). HG002 is a human reference sample that <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> characterized so labs could compare their results. The fixture contains Illumina reads from a 500,001-base region of chromosome 20. They come from a [paired-end](../../GLOSSARY.md#paired-end) run, which reads each fragment from both ends. Each read in a pair is a [mate](../../GLOSSARY.md#mate). The run used 2×250 sequencing, with the instrument set to read 250 bases from each end.

## Before you start

You can read the examples below without opening LGE or downloading the data. To follow the procedure in LGE, open **Help > Demo Projects…** and choose Human Reads. It includes the `HG002.chr20.10.0-10.5Mb` bundle with its saved QC summary. With the demo open, you can start at the procedure below. See [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) for help opening it.

If you already imported these reads into another [project](../../GLOSSARY.md#project), open that project with **File > Open Project Folder…** (Cmd-O). [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) explains project setup. [Quality binning](../../GLOSSARY.md#quality-binning) rounds scores to a small set of values to save space. The demo bundle was imported with **Quality Binning** set to **None (keep every score)**.

To import the pair yourself, download `HG002.chr20.10.0-10.5Mb_R1.fastq.gz` and `HG002.chr20.10.0-10.5Mb_R2.fastq.gz` from the [hg002-chr20 fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20). Click each file's name, then click **Download raw file**. Leave the `.gz` files compressed. LGE reads them directly, as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains.

At import, the counts and mean quality come from `seqkit`, a program that counts and measures reads. Refresh QC Summary measures every read with LGE's own reader and does not call `seqkit`. For a fresh import, check that the [Required Setup pack](../../GLOSSARY.md#required-setup-pack), the set of common analysis programs that includes `seqkit`, is ready. Open **Tools > Plugin Manager…** (Cmd-Shift-B) and look for **Ready** on every row of **Required Setup** in the **Packs** tab. See [Plugin Packs](../01-foundations/07-plugin-packs.md#procedure) for help with setup.

To match the demo's quality charts, keep the original scores. Open **File > Import Center…** (Cmd-Shift-I) and choose **None (keep every score)** under **Quality Binning** in the **Import FASTQ** sheet, the import dialog. Follow the [Importing Sequencing Reads](01-importing-fastq.md#procedure) steps to finish. The default, **Q5 steps (8-level)**, stores each score as one of eight values. It can change the mean quality and chart shapes. Q20 and Q30 are the percentages of bases scoring at least 20 and at least 30, respectively. The default keeps each score on the same side of both cutoffs, so those percentages stay the same.

## Procedure

For the HG002 exercise, follow steps 1 through 3. The demo already has saved charts for all 91,148 reads. You can try the refresh in steps 4 and 5 to see how it works. For a single stored file, import builds charts from up to the first 100,000 reads. Use the refresh if a chart says **Click to Compute** or if you need charts based on every read in a larger bundle.

1. In the sidebar, open `Imports/` and click `HG002.chr20.10.0-10.5Mb`. The bundle takes its name from the part the `_R1` and `_R2` filenames share. The viewport includes both mates from each pair.

    <!-- SHOT: fastq-viewport-summary-cards -->

2. In the summary cards, start with **Mean Q (error rate)** for average base quality. **Q20** and **Q30** show the shares of bases that meet their respective cutoffs. **GC** shows the share of G and C bases. **Reads** and **Bases** count records and bases. **Mean Length** gives the average and **Median Length** gives the middle length after sorting. **N50** is the length at which reads that long or longer account for at least half of all bases. The card table in [Reading the results](#reading-the-results) shows the fixture values.

3. Below the cards, find the three [sparkline](../../GLOSSARY.md#sparkline) charts. These small charts have no axes. Click **Length Dist.**, **Q / Position**, or **Q Score Dist.** to open a full-size chart. Click elsewhere to close it. [Quality charts in the FASTQ viewport](#the-fastq-viewports-sparkline-charts) shows how to read the full-size quality chart.

4. Keep the bundle selected and choose **Tools > QC & Reporting > Refresh QC Summary…**. The **FASTQ/FASTA Operations** dialog opens on **Refresh QC Summary**. The dialog’s name refers to both FASTQ and [FASTA](../../GLOSSARY.md#fasta), which stores sequences without quality scores. Check the bundle under **Inputs**. **Output** shows **Output Strategy**, and the status line, **Cancel**, and **Run** are along the bottom. [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) describes the shared layout.

    <!-- WAIT ux-text TV-SHELL -->

    <!-- SHOT: refresh-qc-summary-dialog -->

5. Click **Run**. To follow the refresh, choose **Operations > Show Operations Panel** (Cmd-Shift-P) and look for `FASTQ: FASTQ QC Summary` in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel). The row shows **Elapsed** while the refresh runs and **Took** when it finishes. It turns red if the refresh fails. After a successful refresh, the updated cards and charts appear in the same viewport. LGE saves the new summary in the bundle.

If a card surprises you, click **Reads** below the charts to inspect individual records. Then use the four checks in [What good looks like](#what-good-looks-like) to decide whether to proceed.

If import couldn’t collect the chart data from the first 100,000 reads of the stored file, **Q / Position** and **Q Score Dist.** can show **Click to Compute**. Click either chart to open **FASTQ/FASTA Operations** on **QC & Reporting**, then click **Run**. The refresh fills in both charts and adds a [provenance](../../GLOSSARY.md#provenance) record to the bundle.

To check whether the quality charts are saved, look for **Quality Report** under **Dataset Statistics** in the [Inspector](../../GLOSSARY.md#inspector). **Cached** means the bundle has saved chart data. **Not Computed** indicates there’s no usable chart data for the quality report. Open the pane with **View > Show Inspector** (Cmd-Opt-I) if needed. The **Provenance** tab shows the record of the refresh.

## Settings

<!-- WAIT ux-text TV-SHELL -->

Refresh QC Summary has no tool-specific controls. The **FASTQ/FASTA Operations** dialog shows **Inputs** and **Output** for this operation. A [command-line flag](../../GLOSSARY.md#command-line-flag) is a named option you type after a command, such as `--output` for the report below.

**Output Strategy.** Offers the shared **Per Input** and **Grouped Result** choices for saving separate or pooled results from several bundles. The default is **Per Input**, and either choice gives the same result here because the refresh rewrites each bundle's own summary. Leave the default for this refresh and consult [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) when choosing how to save other results. This setting has no command-line flag.

## Reading the results

These cards describe the reads stored in the selected bundle. **Reads** counts each mate separately. **Bases** counts all sequence letters across those reads. K means thousands, Mb means millions of bases, and bp is a count of bases.

| Card | What it measures | This fixture |
|---|---|---|
| **Reads** | Number of read records, with each mate counted separately | 91.1K (91,148) |
| **Bases** | Number of bases across all the reads | 22.66 Mb (22,662,846) |
| **Mean Length** | Average read length, rounded to a whole base | 249 bp |
| **Median Length** | The middle value when read lengths are sorted from shortest to longest | 250 bp |
| **N50** | A length such that reads at least that long account for at least half the bases | 250 bp |
| **Mean Q (error rate)** | The mean estimated error probability expressed as a Phred score | 25.3 |
| **Q20** | The percentage of bases scoring 20 or higher | 94.6% |
| **Q30** | The percentage of bases scoring 30 or higher | 91.3% |
| **GC** | The percentage of bases that are G or C | 39.4% |

Open **Dataset Statistics** in the Inspector for the exact **Read Count**. **Base Count** is rounded there too, to 22.7 Mb in this example. **Min Length** and **Max Length** give the lengths of the shortest and longest reads. Point to **Mean Q (error rate)** for the definition of the average.

### The Reads and Bases cards

The 45,574 pairs in the fixture account for 91,148 reads because **Reads** counts each mate. For a delivery count quoted in pairs, double the pair count and add any unpaired reads before comparing it with **Reads**. If **Reads** is far below what you expect, check that you imported all the files. Providers can also quote gigabases. One gigabase is a billion bases.

Use **Bases** to estimate whether you sequenced enough for your goal. [Depth](../../GLOSSARY.md#depth), also called coverage, is the number of reads covering a position. Before mapping, divide **Bases** by the genome's total length for a whole-genome run, or by the size of the region you aimed to sequence for a targeted run. Treat the result as an upper bound, the highest average depth you could get. Reads outside the target and reads that do not map contribute to **Bases** without covering the region. Duplicate reads can increase measured depth while repeating evidence from the same original fragment.

The fixture contains reads selected from a whole-genome run by alignment to a chromosome 20 window. Dividing 22,662,846 sequenced bases by the window’s 500,001 bases gives about 45x, read as 45 times. An average across a region can hide positions with few reads. After mapping, check the depth at the positions you plan to analyze.

### Mean Length, Median Length, and N50

The mean gives the average length per read. The median tells you the length in the middle when you sort the reads by length. [N50](../../GLOSSARY.md#n50) counts bases instead. Add the read lengths from longest to shortest until you reach half the total number of bases. The length of the read that takes you to that point is N50. For reads of 100, 200, 300, and 400 bases, the total is 1,000. Adding the 400-base read and the 300-base read takes you past 500, so N50 is 300. The mean and median are both 250.

For the fixture, the cards read 249 bp for the mean and 250 bp for both the median and N50. The Inspector shows the mean to one decimal place, 248.6 bp. The **Length Dist.** chart shows how many reads fall at each length, including the shorter reads those three figures can hide.

### Q20 and Q30

**Q20** and **Q30** count the share of bases at or above each score. In the fixture, 94.6 percent of bases score at least 20 and 91.3 percent score at least 30. The Phred scale is logarithmic. An increase of 10 points divides the estimated chance of an error by ten.

| Phred score | Estimated chance of a wrong base call |
|---|---|
| 20 | One in a hundred |
| 25 | About one in 300 |
| 30 | One in a thousand |
| 40 | One in ten thousand |

### The GC card

In this chromosome 20 window, 39.4 percent of the read bases are G or C. The entire human genome averages about 41 percent, but regions differ. Compare the **GC** card with the region you sequenced when you know its expected GC.

### How LGE calculates Mean Q (error rate) {#mean-q-error-rate}

LGE converts each stored Phred score to an estimated error probability, averages those probabilities, and converts the average back to a Phred score. The stored HG002 bundle shows Q25.3, or about a 0.3 percent estimated error rate. Across the two original files, the same calculation gives about Q25.4. In this import, BBTools stored the ambiguous N bases at Q0 instead of their input Q2. Both scores are below Q20, so Q20 and Q30 still round to 94.6% and 91.3%.

!!! note "Why Mean Q sits below most of the scores"
    Q30 represents an error probability of 1 in 1,000 and Q10 represents 1 in 10. Averaging the scores gives Q20. Averaging the probabilities, 0.001 and 0.1, gives 0.0505, or about Q13. One Q10 base contributes as many expected errors as a hundred Q30 bases.

The **Mean Q (error rate)** card, the **Mean Q** column on the **Reads** tab, and `lungfish-cli fastq qc-summary` use this average. It is the figure `seqkit` calls AvgQual. The triangles in **Q / Position** use an ordinary average of the scores at each position. The two averages answer different questions.

FASTA records have no quality scores. Some other files use fixed values instead of a confidence estimate for each base. For example, SRA Lite uses one quality score across a read, 30 if the read passed the filter and 3 if it failed. A file that uses the same score for every base shows one bar in **Q Score Dist.**. Check the run’s provenance to see how the file was made.

LGE can show **No quality scores** when scores are missing or when it recognizes placeholders. If the scores are missing or you know they are placeholders, use checks that do not depend on them.

### Quality charts in the FASTQ viewport {#the-fastq-viewports-sparkline-charts}

The cards summarize all reads. The charts summarize every read after Refresh QC Summary. At import, short-read files can be reordered unless you clear **Optimize storage**, although mates stay together. The import charts use the start of the stored file, so refresh if you need to see whether a pattern holds across the bundle. With 91,148 reads, this fixture is below the 100,000-read limit and the import charts cover every read. To save an image, right-click a full-size chart and choose **Copy Chart as PNG** to copy it to the clipboard.

**Length Dist.** opens as **Read Length Distribution**. Each bar counts reads of a given length. In this example, 71.1 percent are exactly 250 bases long. The 249- and 250-base reads together account for 91.0 percent, and the shortest reads are 35 bases. The two mates can have different lengths, as [Paired-end reads](../01-foundations/02-sequencing-reads.md#paired-end-reads) explains. A separate group of shorter reads shows up as a second cluster to the left.

**Q / Position** compares the scores at the same position across reads. The miniature chart shows the median at each position against shaded bands at Q20 and Q30. The full chart, **Per-Position Quality Scores**, shows the spread too. If there is room for one box per position, each box describes that position. Otherwise LGE groups nearby positions and averages their plotted summaries. In the fixture view shown here, one box can span 113-114.

| Mark in the full chart | What it shows |
|---|---|
| Box | The middle half of the scores |
| Line across the box | The median, or middle score |
| Triangle | The mean, or plain average of the scores |
| Whiskers | The 10th and 90th percentiles, about a tenth and nine tenths of the way through the sorted scores |

In this fixture, mean quality falls in the last few positions, at the 3′ end of the reads. Even the last box has a mean above Q20.

| Box, counted from the right edge | Fixture mean |
|---|---|
| Every box except the last three | Above Q30 |
| The third and second boxes from the right, covering positions 245-246 and 247-248 | Just below Q30 (29.9 and 29.7) |
| The last box, covering positions 249-250 | About Q26 |

The axis labels only some boxes, such as 225-226. In the two-position view shown here, count from the right to match the last boxes to the positions in the table.

<!-- SHOT: fastq-sparkline-popover -->

**Q Score Dist.** counts bases at each stored score and opens as **Quality Score Distribution**. The import sheet's **Compression Tool** defaults to **BBTools clumpify**, which groups reads that share sequence so they take up less space. On every sequencing platform, the **Q5 steps (8-level)** default applies when import uses **BBTools clumpify** or when **Optimize storage** is cleared. The other **Compression Tool** choice, **Trim Galore --clumpify**, trims adapters and poor read ends as it stores the reads. With **Trim Galore --clumpify**, no binning runs. See the settings in [Importing Sequencing Reads](01-importing-fastq.md#settings) for details.

A tall bar means many bases share one stored quality score. That can happen because the instrument used a small range of scores or because scores were grouped at import. The NovaSeq 6000, NextSeq 500, and HiSeq X can show a small number of tall bars even with **None (keep every score)**. Binning changes the recorded scores while the sequence letters stay the same.

With **None (keep every score)**, the fixture shows a spread of bars. Q40 accounts for 42.6 percent of bases and Q39 for 25.0 percent. If import used **BBTools clumpify** or **Optimize storage** was off, look for the **Quality Binning** row in the Inspector’s **Ingestion** group. The row is absent when the import applied no binning.

### Inspect individual reads in the Reads tab {#the-fastq-viewports-reads-tab}

Open **Reads** to look at individual records behind the summary. Each row has a number, **Read ID**, **Length**, **Mean Q**, and **Sequence**. **Read ID** comes from the name on the first line of the FASTQ record. **Mean Q** uses the same average as the card, restricted to that read. Reading **Length** beside **Mean Q** shows whether a short read also has a low mean score.

<!-- SHOT: fastq-viewport-reads-tab -->

For the fields in an Illumina read name such as `D00360:94:H2YT5BCXX:1:1101:1582:14700`, see [The four-line FASTQ record](../01-foundations/02-sequencing-reads.md#the-four-line-fastq-record) for a breakdown. A run of `N` characters in **Sequence** marks positions with no base call. Most are bases the instrument could not call as A, C, G, or T. Runs of N at the ends of many reads can also be adapter bases that the provider's conversion software, which writes the instrument's calls into FASTQ files, masked by replacing them with N. Ask your provider which it is if many reads show this pattern.

The table shows the first 1,000 records in stored order. That order can differ from the order in the files you received. The rows give you examples of individual reads. The summary cards describe the whole bundle.

### Read sets made by an operation

Trimming cuts bases from reads, and filtering discards reads that fail a condition. A barcode is a short, known DNA tag added to a sample's fragments so pooled samples can be sorted apart. Demultiplexing uses those tags to split a pooled run by sample. These operations write a result bundle called a read set, with its own summary.

Some older read sets stored lengths and counts without quality or GC figures. LGE measures one of these read sets the first time you select it after each launch. The viewport shows `Measuring the read statistics for <name>...` with a running count. The result stays in memory, so LGE measures it again the next time you launch the app and select the read set. If you see `Could Not Measure the Read Statistics for <name>`, check that the source bundle is still in the project and that the disk can hold a copy of the reads, then select the read set again.

### What a poor QC summary does not block

Use the QC summary to decide whether to proceed. LGE still lets you map a bundle with a poor Q30. Check the pattern in the charts before you act on a single figure.

## What good looks like

Use these checks to decide whether to proceed or inspect the reads more closely. To estimate how much sequence you have for your region, see [The Reads and Bases cards](#the-reads-and-bases-cards) above.

**Compare quality with your sequencing platform.** Your provider's run report can help you identify it. For Illumina reads, compare Q30 with the specification for the kit and read length. A figure below that minimum is worth raising with your provider. This fixture's Q30 is 91.3 percent. For Oxford Nanopore reads with usable quality scores, look at **Mean Q (error rate)**. A [simplex read](../../GLOSSARY.md#simplex-read) comes from one strand of a DNA molecule read once.

A flow cell is the consumable chip that holds the sample while the instrument reads it. A basecaller is the program that turns the instrument's signal into bases. The basecalling model is the trained set of rules the program uses to make each call.

| Run | Quality comparison |
|---|---|
| Illumina 2x250 on the [NovaSeq 6000 with v1.5 reagents](https://www.illumina.com/systems/sequencing-platforms/novaseq/specifications.html) | Illumina's specification minimum, Q30 of at least 75% |
| Oxford Nanopore simplex | Depends on the flow cell and the basecalling model. Oxford Nanopore publishes the expected accuracy for each pairing. |

The fixture’s reads come from HiSeq 2500 runs in Rapid mode. The reads were selected because they aligned to the chromosome 20 window. The fixture’s Q30 describes that subset of the original runs.

Oxford Nanopore quotes modal read accuracy, the most common read accuracy in its measurements. **Mean Q (error rate)** averages estimated error probabilities across the bases in the bundle. Ask your sequencing provider how your bundle’s summary compares with their run report for that flow cell and model.

**Check where quality drops.** Open **Q / Position** at full size and compare the mean triangles with a Phred score of 20. The fixture's mean dips under Q30 over its last six bases. Inspect the boxes and lower whiskers to see how much the scores vary. If quality drops in the middle, check whether it recovers before the end. Trimming the ends can leave an internal low-quality stretch in place. If quality is low throughout, ask your provider about the run.

**Compare lengths with what you sequenced.** For an untrimmed fixed-length run, look for a spike near the configured length, 250 bases for this fixture. If you see a second hump or the lengths are quite different from what you expected, check the files you imported and whether they were trimmed. Oxford Nanopore reads can span a broad range of lengths.

**Compare GC with what you sequenced.** A difference in percentage points is the difference between the two percentages. If the figures differ substantially, check that you imported the intended files and that the expected GC fits the region you sequenced. If you suspect another organism, use a [classifier](../../GLOSSARY.md#classifier), a program that assigns reads to the organisms they most likely came from. See [Running Kraken 2](../06-classification/02-running-kraken2.md) for the steps.

If poor quality clusters at the ends, try **fastp Adapter & Quality Trim…** under **Tools > Trimming & Filtering**. It uses [fastp](../../GLOSSARY.md#fastp), a program that cuts adapters and low-quality ends. Trimming writes a new bundle. Before mapping, compare **Reads** to see how many whole records you retained and **Bases** to see how much sequence you retained. Check **Mean Length**, **Mean Q (error rate)**, **Q20**, and **Q30** to see how the retained reads compare.

[PhiX](../../GLOSSARY.md#phix) is the small genome of a virus that infects bacteria. Illumina sells it as a control that sequencing centers often mix into a run, so a few reads can come from it. If classification points to an unwanted sequence, [Decontaminating Sequencing Reads](05-decontamination.md) covers ways to remove human sequence, ribosomal RNA (the RNA in ribosomes), PhiX, or a sequence you can supply as a file. For an intentionally mixed sample, continue with classification.

## Where to find read statistics and metadata {#where-lge-shows-the-facts-about-your-reads}

Read length, platform, and library strategy help you choose how to analyze the reads. Library strategy describes how the library was prepared for sequencing. See [Know your reads before you choose a tool](../01-foundations/02-sequencing-reads.md#know-your-reads-before-you-choose-a-tool) for how those facts affect tool choices.

Amplicon reads come from selected regions copied by polymerase chain reaction (PCR). Shotgun sequencing samples fragments across the material in the library. The [Sequence Read Archive (SRA)](../../GLOSSARY.md#sra) is a public archive of raw sequencing reads. The [European Nucleotide Archive (ENA)](../../GLOSSARY.md#ena) is the European archive that mirrors it.

| Fact | Where LGE shows it |
|---|---|
| Platform | The **Platform** control on the **Import FASTQ** sheet records the sequencing platform, such as Illumina or Oxford Nanopore. The **Read Type** popup under **Sample Metadata** in the Inspector sets assembly defaults. It offers **Auto**, **Illumina short reads**, **ONT reads**, and **PacBio HiFi/CCS**. ONT stands for Oxford Nanopore Technologies. With **Auto**, the gray line below gives the type LGE detected |
| Read length | The **Mean Length**, **Median Length**, and **N50** cards, plus **Min Length** and **Max Length** under **Dataset Statistics** |
| Single, paired, or merged | The **Pairing** row under **Ingestion** in the Inspector shows how the reads are stored. See the labels below |
| Library strategy, amplicon or shotgun | For a run from SRA or ENA, the **Strategy** row in **SRA Metadata** or **ENA Metadata** |
| A reference for the organism | **File > Search Online Databases > Search NCBI…**, with the mode set to **Genome**, searches [NCBI](../../GLOSSARY.md#ncbi), the U.S. center that hosts public sequence databases. See [Downloading from NCBI](../02-sequences/02-downloading-from-ncbi.md) for the search steps |

[Interleaved](../../GLOSSARY.md#interleaved-fastq) means the two mates sit side by side in one file, as in this fixture. The **Pairing** row can show **Single End**, **Paired End**, or **Interleaved**. A [merged read](../../GLOSSARY.md#read-merging) joins the overlapping mates into one longer read. A file with pairs alongside merged or single reads shows "Pairs and single reads" with counts, such as "Pairs and single reads (5 pairs + 3 merged + 2 singles)". Here singles counts reads with a missing mate. Ask whoever prepared the library how it was made and how many genome copies the organism carries. FASTQ has no fields for these details.

## On the command line

Use this optional route to compare read 1 with read 2 in separate files. [Terminal](../../GLOSSARY.md#terminal) is the macOS app where you type commands. CLI is short for command-line interface, the way you run a program by typing commands. The commands use `lungfish-cli`, the program inside LGE. See [Finding the program](../appendices/cli-reference.md#finding-the-program) for setup.

The first command measures the bundle's stored file. The second measures the two original files under `Practice Data`, with one entry per file. Both save a [JSON](../../GLOSSARY.md#json) report, a plain text file structured for programs to read. To copy the command for a refresh you ran, right-click its row in the Operations Panel and choose **Copy CLI Command**.

The `PROJECT=` line sets the demo project's location. `$HOME` stands for your home folder. Quotation marks keep spaces in folder names together. A backslash at the end of a line tells Terminal that the command continues on the next line. If your project is elsewhere, edit only the `PROJECT` line. The conventions are explained in [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block).

[Read processing](../appendices/cli-reference.md#read-processing) in the CLI Reference lists every flag of `fastq qc-summary`.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Reads.lungfish"

# The same summary Refresh QC Summary writes, for the bundle's stored reads.
lungfish-cli fastq qc-summary \
  "$PROJECT/Imports/HG002.chr20.10.0-10.5Mb.lungfishfastq/HG002.chr20.10.0-10.5Mb.fastq.gz" \
  --output "$HOME/Desktop/hg002-bundle-qc.json"

# One report holding one entry per input file, here read 1 and read 2.
lungfish-cli fastq qc-summary \
  "$PROJECT/Practice Data/hg002-chr20/HG002.chr20.10.0-10.5Mb_R1.fastq.gz" \
  "$PROJECT/Practice Data/hg002-chr20/HG002.chr20.10.0-10.5Mb_R2.fastq.gz" \
  --output "$HOME/Desktop/hg002-pair-qc.json"
```

If a report already exists at the output path, the command stops unless you add `--force`, which overwrites it. Open the report in a text editor such as TextEdit, which comes with macOS. Each entry in `inputs` has a `statistics` section. The fields `meanQuality`, `q20Percentage`, and `q30Percentage` give the values before rounding for the cards. For the bundle's file they are about 25.30, 94.57, and 91.28.

To check which mate scored lower, compare the entries in the second report. The bundle's cards combine both mates.

| File | Mean Q | Q30 |
|---|---|---|
| Read 1 | 27.1 | 93.9% |
| Read 2 | 24.1 | 88.6% |

In this fixture, read 2 scores lower by 3.0 points of Mean Q and 5.3 points of Q30. Read 2 can score lower on paired-end Illumina runs. Ask your provider about a much wider gap.

## Next

Continue to [Trimming and Filtering Reads](04-trimming-and-filtering.md) to clean up reads and measure how much sequence you retain. If an unexpected GC value makes you suspect contamination, use [Running Kraken 2](../06-classification/02-running-kraken2.md) to check what organisms may be present. If you find unwanted sequence, follow [Decontaminating Sequencing Reads](05-decontamination.md) for removal options. See [the order of read preparation](01-importing-fastq.md#the-order-of-read-preparation) for the rest of the workflow.
