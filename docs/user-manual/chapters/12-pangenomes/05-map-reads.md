---
title: Map Reads to a Pangenome Graph
chapter_id: 12-pangenomes/05-map-reads
audience: bench-scientist
prereqs: [12-pangenomes/01-first-comparison]
estimated_reading_min: 17
task: Map a read file to a GBZ graph and say what the path-match counts can and cannot show.
tags: [pangenome, graph, gbz, haplotype, read-mapping]
tools: [vg]
parameters_refs: []
entry_points: ["Tools > Mapping > Map Reads to Pangenome…", "Help > Pangenome Explorer Guide"]
shots:
  - id: pangenome-mapping-form
    caption: "In the Mapping dialog, Map Reads to Pangenome uses Practice as the reference and examples.fastq as the input."
  - id: pangenome-mapping-result
    caption: "Of four reads, three mapped. One fits Birch alone and two fit several copies. Birch has a 1 in each column. The Inspector lists the result files."

illustrations: []
glossary_refs: [pangenome, haplotype, read, paired-end, primary-alignment, secondary-alignment, mapping-quality, operations-panel]
features_refs: [explore.pangenome]
fixtures_refs: [pangenomes]
brand_reviewed: false
lead_approved: false
---

## What it is

A pangenome graph stores stretches of DNA called segments. Each chromosome copy used to build the graph is stored as a recorded path through those segments. In this chapter **copy** always means a chromosome copy, one [haplotype](../../GLOSSARY.md#haplotype) of one sample. A duplicated gene on that chromosome is part of the same copy's path.

Lungfish Genome Explorer (LGE) can align your own sequencing reads to the graph with vg Giraffe, a graph mapper. Each [read](../../GLOSSARY.md#read) end gets one primary record. It reports either a chosen placement, the [primary alignment](../../GLOSSARY.md#primary-alignment), or no placement. LGE then asks one question of every mapped primary alignment. Does the whole alignment follow the recorded path of one copy, of several copies, or of none?

The answers are counts of alignments, one per read end, sorted by which recorded paths they fit. They describe how your reads fit the paths. They do not say which chromosome a read came from.

## Why you would do this

In the MHC, one chromosome can carry several similar genes. Chromosomes differ in which genes they carry. After you compare copies in the graph, the next question is often which recorded paths your sample's reads fit. Path matches give a first, cautious answer and show where to look more closely.

## Before you start

**Already have mapped reads?** Select the graph under **Imports** and choose **Read Mapping**. In a narrow window, open the **Graph** menu to find **Read Mapping**. The result menu above the reads shows the sample, read type and date. Choose a result, then [explore the alignments](#explore-reads-on-the-graph). You can inspect saved results without installing vg or running the mapper again.

To start a new run, use a build with **Tools > Mapping > Map Reads to Pangenome…**. Preview 2026.12.5 predates it. If you have that version or cannot install vg, follow the pictures and try the [four-read check](#what-good-looks-like).

<!-- DRAFT_VIDEO P02-map-reads -->

If you imported **Practice** in [Import and annotations](03-import-and-annotations.md), reuse that project and the four reads in `examples.fastq`. Otherwise, choose **File > New Project**, download the [annotated Practice lesson](../../fixtures/pangenomes/Practice-annotations.zip){ download } and unzip it. You will use `Practice.lungfishpan` and `examples.fastq`.

Practice has the twelve paths from Walk125 divided into shorter segments that Giraffe can index. One of the four reads should fail to map. For mapping alone, [Practice.gbz](../../fixtures/pangenomes/Practice.gbz){ download } and [examples.fastq](../../fixtures/pangenomes/examples.fastq){ download } give the same counts without the feature labels.

Use Tab to move between controls and Space to press a focused button. If Tab skips buttons, check the keyboard settings on your Mac.

### Get vg ready

There is no ready-made vg download for LGE yet. **How to get vg** on the pack's card opens [a build recipe](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/scripts/pangenomics/vg-native). Someone with software building experience must use it to make vg 1.79.0 for Apple Silicon. The recipe needs Terminal, Pixi and Apple's command line tools. Ask for the whole `dist` folder. It holds `bin/vg`, `lib` and `manifest.json`. LGE runs the program you choose, so accept a build only from someone you trust.

If nobody can help, use the pictures and the [four-read check](#what-good-looks-like). You can browse graphs and open saved results without vg.

1. Open **Tools > Plugin Manager… > Packs** and find **Pangenomics**.
2. Click **Choose vg…** and select the file named `vg` in the `dist/bin` folder. Leave the rest of the folder in place.
3. Click **Install Pangenomics**. Stay online while LGE downloads the other three tools in the pack.
4. Wait until every tool on the card shows **Ready**. If the mapping window is already open, it checks again and keeps your choices.

Each Mac needs its own copy. You can then move the original `dist` folder, but keep it in case you need to install again.

### Choose the right graph

Giraffe searches **the entire imported graph**. Moving the viewer to a gene or zooming out never changes the target. The results also cover the whole graph. Selecting a gene leaves the counts unchanged. To compare assembled DNA at one location, choose **Graph** and open [Local DNA groups](02-reading-paths.md#which-copies-have-the-same-dna-here).

Choose the graph by the reads you sequenced.

| Your reads | Graph to use |
|---|---|
| The four example reads | **Practice**, which is for learning only |
| Exome or genome reads from a new sample | A whole-genome GBZ built from the same species |
| Known MHC examples | A regional graph such as the Mafa MHC graph |

A graph containing just the MHC leaves out similar DNA elsewhere in the genome. Reads from those sites may look like strong MHC matches. For a new sample, start genome-wide and interpret placements in the region of interest. Never switch to a regional graph just to make a run smaller.

The practice files do not include a whole-genome graph. For human reads, see the public [Human Pangenome Reference Consortium graphs](https://github.com/human-pangenomics/hpp_pangenome_resources#minigraph-cactus) and check the [GBZ requirements](../appendices/file-formats.md#explore-a-whole-genome-gbz) before you download one. For macaque or another species, ask your data provider for a whole-genome GBZ that matches your samples.

The first run builds a distance index and two files for finding short sequence matches. A whole-genome index can need more space and memory than the mapping itself. Your data provider can [prepare these files on a larger machine](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/scripts/pangenomics/giraffe-index) and include them in the project's `Analyses` folder. LGE checks that they belong to this graph and read type before reuse.

A small GBZ file can expand into a very large mapping index. Before starting a new short-read index, LGE estimates memory for the graph sequence and the initial search table. If those alone exceed this Mac's installed memory, it stops before launching Giraffe. The estimate is at least 39 GiB for a graph with 3.3 billion bases and at least 83 GiB for 10 billion. Passing this check does not guarantee that the remaining indexes will fit. For long reads, and when an index already exists, LGE checks only a rough minimum. For a genome-wide analysis, move the project to a machine with enough memory for the whole graph.

### Plan for a full library

LGE maps every read you select. Before you start a large run, check these points.

* **Disk space.** `alignments.gaf` and `evidence.tsv` are not compressed, and `evidence.tsv` can list many matching copies for a single read. A human genome sequenced to 30x depth has about 600 million read ends. As a rough estimate, those two files can need from several hundred gigabytes to more than a terabyte. The total depends on how many copies each read fits. LGE estimates the space before it scans the reads and stops if the disk has too little. Its estimate allows for a match to every copy, so it can be higher than the files turn out to need.
* **Viewing reads.** After mapping finishes, check whether **Alignments** is enabled for your result. A run can exceed the viewer’s limits and still give you the totals and both files. See [When a run is too large for Alignments](#when-a-run-is-too-large-for-alignments).
* **A trial run.** Map a small random subset first with [Subsample by Count](../03-reads/06-subsetting-and-extraction.md#subsample-by-count). It shows whether the graph, read type and pairing are right before you commit the time.

The [pangenomes practice files](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/pangenomes) include source and license notes.

## Procedure

### Bring the two files into one project

1. If **Practice** already appears under **Imports**, skip to step 2. Otherwise, choose **File > Import Pangenome…** and open `Practice.lungfishpan`. If you downloaded the plain graph, open `Practice.gbz` instead.
2. In Finder, copy `examples.fastq` into the same project's `Reads` folder. Create that folder if needed. You can also use [Importing Sequencing Reads](../03-reads/01-importing-fastq.md) to make a read bundle.
3. Keep the project open. A copy of the FASTQ left in Downloads cannot be selected for this run.

### Choose the reads and reference

1. Select **examples.fastq** under **Reads** in the project sidebar. LGE may put it into a bundle named **examples**. If so, select **examples**.
2. Choose **Tools > Mapping > Map Reads to Pangenome…**. The same Mapping dialog also lists the single-reference mappers.
3. Under **Reference**, choose **Imports/Practice**. If the project has just one imported GBZ, LGE selects it for you. If the list is empty, cancel and choose **File > Import Pangenome…**.
4. Check that the input is `examples.fastq`. Set **Read type** to **Short reads (Illumina)** if needed. The four reads are single ends.

<!-- SHOT: pangenome-mapping-form -->

### Run and open the result

Choose **Run**. Follow the job in **Operations > Show Operations Panel** (Cmd-Shift-P). The first run can take longer while Giraffe builds indexes.

When the run finishes, select **Practice** under **Imports** and choose **Read Mapping** above the graph. Choose **Summary**. If needed, choose **Refresh**. With several runs, choose the one for `examples` by date and time in the menu beside **Summary**. LGE saves each run in the project's `Analyses` folder, in a folder whose name starts with `Pangenome-`.

**Check the totals first.** Expect four records, three mapped and one unmapped. Of the three mapped reads, one fits a single copy (33.3%) and two fit several (66.7%). The other two path categories are zero. Find **Birch · copy 0** in the table. Why does it have a 1 in both columns?

<!-- SHOT: pangenome-mapping-result -->

The [four-read check](#what-good-looks-like) traces the two numbers back to individual reads. You can skip the settings on a first pass.

## Settings

**Read type.** Tells vg Giraffe what kind of reads to expect. LGE suggests a setting when it recognizes the reads. Check it before running. Use **Short reads (Illumina)** for the example. Choose **PacBio HiFi** or **Oxford Nanopore** for long reads. The Nanopore setting uses vg's R10 mode, so older R9 reads may align less well. On the command line this is `--preset`. It uses `short` unless you set it.

The mapper needs each Nanopore sample in one file. A run folder imported with **Optimize storage** off keeps several files for each barcode, and LGE cannot map those bundles. Import the folder again with [Optimize storage](../03-reads/07-ont-runs.md#settings) turned on.

**Paired ends.** Tells the mapper that R1 and R2 come from the two ends of one fragment. What you select depends on how the reads are stored.

| How the reads are stored | Select | Then check |
|---|---|---|
| One bundle with both ends in one file, as a standard LGE import makes | The bundle | The form says **Paired ends in one interleaved file**. |
| One bundle that holds separate R1 and R2 files | The bundle | **Paired ends** is on and R1 is listed first. |
| Separate R1 and R2 files | Both files | R1 is listed first. Turn on **Paired ends** to confirm they belong together. |
| Single ends | The file or its bundle | The form lists one file and shows no pairing control. |

If R1 and R2 are the wrong way round, click **Swap R1 and R2**. LGE compares every pair of read names before mapping and stops if they do not match. When the names leave out which end is which, LGE cannot notice a swap, so check the order yourself.

Pairs must be short reads in matching order. The files may be gzipped. Separate any unpaired reads before running. A read with no bases left after trimming also stops the run, so remove it together with its mate.

Each run takes one library. If R1 and R2 each came as several lane files, join the lanes in the same order for R1 and for R2 before importing. Run unrelated samples separately.

On the command line this is `--paired`. Always include it for paired reads. Give one interleaved file, or name the R1 file and then the R2 file.

If the result says **Giraffe fell back to single-end mapping**, the mapper could not use the estimated distance between the two ends. Interpret the ends independently. Check that the pairs belong together and that the graph includes the regions your experiment sampled. See `giraffe.log` for the mapper's warning.

**Advanced > Threads.** Sets how many processor threads the mapper may use. The default is one fewer than this Mac's processor count, up to 16, which leaves room for the rest of LGE. Lower it to keep the Mac responsive during a long run. On the command line this is `--threads`. Without it, the command uses every processor.

## Reading the results

### Recorded paths, reads and chromosome copies

Return to the imaginary segment 7 in [the subway example](02-reading-paths.md#what-it-is). You can follow the example without finding that segment in Practice. Atlas's path passes segment 7 once. Birch's path passes it twice, because the path loops back. Cedar's path goes around it. You map 1,000 reads from your sample, and 30 of their primary alignments cross segment 7.

| Thing counted | One unit is | Comes from | Segment 7 example |
|---|---|---|---|
| Visits to a segment | One pass of a copy's path | The graph, built before you sequenced | 3 passes |
| Reads | One sequenced end, with one primary alignment | Your FASTQ file | 30 alignments |
| Chromosome copies | One sample and copy label | The graph | 2 copies, Atlas and Birch |

Birch is still one copy. Its two passes do not make two copies, and an alignment that fits Birch counts once in Birch's row. Thirty alignments say nothing about how many copies of a gene your sample carries. The **Graph** views call a pass a "visit".

### Reads and alignments

**Alignment records** counts every record in `alignments.gaf`. One read can have more than one record. In Practice, an unmapped read also has a record.

Some results prepared outside LGE show **Records before filtering** instead. There the summary counts all mapper records. Look for **Saved alignments** and **All mapped reads** in the Inspector. In these results, `alignments.gaf` and `evidence.tsv` keep every mapped alignment and omit unmapped ends. Use **Summary** to check the total number of ends submitted. Runs made in LGE keep unmapped ends in both files.

**Secondary records left out** counts reported extra placements excluded from the totals below. LGE does not request extra placements in this run. A zero here cannot rule out other possible placements. **Mapped** counts primary alignments placed in the graph, and **Unmapped** counts those with no placement. An unmapped read does not prove that its sequence is absent from your sample or from the graph.

### How mapped alignments match the recorded paths

| Line | What it means | What it does not mean |
|---|---|---|
| **Match one copy's path** | The whole alignment follows one copy's recorded path, in either direction. | The sequence is unique to that copy, the read was placed correctly, or the sample carries that allele. |
| **Match several copies' paths** | The whole alignment follows two or more copies' paths. Those copies are tied. | A poor alignment. A placement can be shared even at high [mapping quality](../../GLOSSARY.md#mapping-quality). |
| **No complete matching path** | No single recorded path holds the whole alignment. | A new haplotype or an error. It may cross between copies or use a route no copy records. |
| **Could not be checked** | LGE could not establish the full set of matching paths. | That nothing matches. |

Each percentage uses **Mapped** as its total. If no reads mapped, there are no percentages. **Partial alignment or end insertion** counts alignments that cover only part of the read or show extra bases at an end. They are also counted in the four lines.

LGE compares the order and direction of the segments where the read aligned. A match can include base differences or leave part of the read unaligned. On a copy with two similar class I genes, the read can fit the other gene as well, and the count cannot tell you which gene it came from.

### Chromosome copies

Each row groups paths that have the same sample and copy label, even across several contigs. A missing row cannot establish biological absence. The label identifies a copy, such as **Birch · copy 0**, or **Atlas · copy not numbered** when the graph records no copy label. **Only this copy** counts alignments that match this copy's path and no other. **This and other copies** counts alignments that match this copy and at least one more. An alignment that matches three copies appears in all three rows. Never add up **This and other copies** to count reads. In Practice, one alignment appears in twelve rows and another in nine. Those 21 entries represent just two reads.

Rows start in name order. Their order is not a ranking. Sort by choosing a column heading. Below the table, **Reads, recorded paths and chromosome copies** opens a short reminder of the three terms.

### With VoiceOver or the keyboard

The accessible copy label includes both counts. For Birch, listen for one alignment that fits only Birch and one that also fits other copies. Both numbers count alignments. The result does not rely on color.

### The Inspector

The file `alignments.gaf` stores the graph alignments. Use **Alignments** to explore a region or **Summary** to check totals for the whole run. For a table you can use outside LGE, see `evidence.tsv` below.

Choose **View > Show Inspector** if needed, then **Selected Item**. Under **Read mapping**, the Inspector lists the **Sample**, **Read type**, **Created** date, **vg version**, **Graph** and **Folder**. **Sample** comes from the read filename. On the command line you can set a clearer name with `--sample`. The copy names come from the graph. **Graph** reads "Matches this graph". **Files** marks `mapping.json`, `alignments.gaf`, `evidence.tsv` and `provenance` as **Present** or **Missing**. It also lists `pileup.bin` when the result has one. LGE uses that index to open **Alignments**. **Present** means LGE found the file. **Show in Finder** reveals the result folder. Results from a different graph are not listed.

### Explore reads on the graph

In **Read Mapping**, choose a result and click **Alignments**. The **guide** is the chromosome copy and sequence that supply the ruler. It is a recorded path in the graph, unlike the approximate [chromosome guide](02-reading-paths.md#read-a-chromosome-guide) in the previous lesson. The pileup stacks reads at the positions where they align on this guide. **Summary** covers the whole run. The pileup shows one region at a time.

**Start at a feature or find coverage.** If you selected a feature in **Graph**, look at that region first. To try a different location, click **Find reads**. This clears the filters and looks for coverage on the current guide. On a long sequence it searches only near the start, at most the first 2 million bases. If it finds nothing there, enter a known interval or choose another guide.

#### Follow one read in Practice

1. Click the guide name above the pileup. Choose **Atlas** and **chrA**. Enter `351-600` in **Base or range** and press Return. If **Reset** appears in the filter bar, click it.
2. Click the read. In **Selected Item**, look for **Selected read** and the name `shared`. Check **Position in view** for bases 401–550. Its mapping quality (MAPQ) is 60. It fits all twelve copies.
3. Expand **12 haplotypes** below the reads if needed. A checkmark beside each name means the selected alignment follows that copy's path. At base 450, **Depth** is one. The twelve checkmarks refer to the same read.
4. Change **All reads** to **One copy**. The read disappears because its path fits several copies. Click **Reset**, then select the read again.
5. Choose **Follow read** and pick **Birch**. Check the guide name and the read name. The guide changed and the read stayed the same. Use the Back arrow to return to Atlas.

#### Compare paths and samples

| Question | What to do |
|---|---|
| Which reads fit this copy? | Click a haplotype row to filter the reads. The ruler stays on the current guide. Click the row again to clear that filter. |
| Where does this read fit on another copy? | Select the read and choose **Follow read**. This needs a compatible copy with an indexed sequence. Choose a location if several match. |
| Does a second sample cover this region? | Keep the window open and pick another sample from the result menu. The guide, interval, path match and MAPQ filters carry over. The read selection and copy filter clear. Check the filters before comparing depth. |
| How do I see individual bases? | Use the magnifiers, pinch, or scroll with Option held down. Drag across the reads to pan. The menu between the magnifiers offers windows up to 100 kb. With focus in the reads, use Up and Down to move between reads and Escape to clear the selection. |

**Read the marks.** Arrows show direction on the guide. Colored letters show differences from the read's own route through the graph. A plus marks an insertion and a minus marks a deletion. In the haplotype rows, darker bands show more overlapping compatible reads. A shared read can contribute to several rows. The number beside a name counts compatible ends in this window. Band shading stops changing at ten overlapping ends.

**Check the depth.** Each aligned end passing the filters counts once at each guide base it covers, except for uncertain repeats. A paired fragment can contribute two ends. LGE does not mark duplicate reads in this run, so extra copies made during library preparation can raise the depth. **Depth alone cannot tell you how many gene copies a sample carries.**

If you see **hidden · zoom in**, LGE has limited the individual reads it draws. Their contributions to depth and the haplotype rows still count. Zoom in or filter to inspect a smaller set. Changing the view leaves the saved alignments intact.

#### Check an MHC feature across samples

If the graph carries annotations or the project contains a matching annotated `.lungfishref`, look above the ruler for genes and other features on the current guide. Click a feature to inspect it, then choose **Zoom to feature** to center the reads on it. Features longer than 100 kb extend beyond the widest window. If several features overlap, choose one from the list. **Annotations** opens the same search and filter drawer you use for a single reference. The arrow beside it shows the annotation source.

In an annotated MHC project with several saved results, [find a feature](03-import-and-annotations.md#find-any-feature) such as a `Mafa-B` exon. Record the guide, contig, interval and feature name. Choose **Read Mapping** and **Alignments**. Check the same interval in a second sample. Keep the guide fixed for this comparison. A difference in depth can reflect differences in sequencing coverage or which regions were captured. It does not show that one sample carries more copies of the gene.

When you choose **Follow read**, the track changes to the new guide's own annotations. An empty track can mean the guide lacks a matching annotation source. It does not prove a gene is missing. The Practice download has no matching annotated reference.

#### Check an empty interval

If the filter bar shows **Reset**, click it to see all reads in the window. A minimum MAPQ excludes reads with an unavailable score (255). **No full match** means no recorded copy contains the entire aligned route. **Unresolved** means LGE could not check every path.

Only the parts of each alignment on the guide's graph segments can be drawn. A branch can take a read off this guide and back. An empty row does not prove that a sequence is missing. Dashed reads have uncertain repeat placements and are left out of depth and row counts. On large sequences the repeat check covers a limited region, so farther repeats can be missed. If edit details are missing, use the alignment spans only.

### When a run is too large for Alignments

LGE saves a display index named `pileup.bin` so that **Alignments** can open quickly. A run that passes any one of these limits gets no index. The mapping form lists the same limits under **Advanced**.

| Limit | What is counted |
|---|---|
| 10 million mapped read ends | Every end with a placement. A pair can count twice. |
| 20 million steps | Every time an alignment enters a segment |
| 1 million distinct nodes | The different segments that any read touches. Node is the graph file's word for a segment. |
| 1 GiB | The size of the index itself |

Reads spread over a whole genome touch many different segments. Such a run can pass the node limit long before it reaches 10 million ends.

**What you keep.** For a run made in LGE, **Summary**, `alignments.gaf` and `evidence.tsv` still cover every read. If a result prepared elsewhere shows **Records before filtering**, use **Summary** for the total. The two files contain only mapped alignments. LGE dims **Alignments** for that result and leaves `pileup.bin` out of its folder. Under **Files**, the Inspector says "Alignment viewer unavailable for this result size." Mapping the same reads again will not change this.

| What you want | What to do |
|---|---|
| Totals for the whole run | Use **Summary**. Nothing is missing. |
| The evidence for certain reads | Look up their names in `evidence.tsv`. Use a program made for large tables, because a spreadsheet may drop rows past about one million. |
| To see reads from an exome, panel or amplicon library | Take 100,000 reads with [Subsample by Count](../03-reads/06-subsetting-and-extraction.md#subsample-by-count) and map them to the same graph as a new run. Halve the number if **Alignments** is still dimmed. |
| To see one gene in whole-genome reads | A subset small enough to open may leave few or no reads at that gene. Ask someone who works with GAF files to examine `alignments.gaf`. |

A subset lowers the depth everywhere. Use it to look at how reads align, and take your totals from the full run. Keep the same graph for both. A smaller graph can pull in reads that belong elsewhere.

## What good looks like

**Mapped** plus **Unmapped** should equal the number of reads in your file. The four path-match lines should add up to **Mapped**. For Practice, check that 1 + 2 + 0 + 0 equals 3. Every file in the Inspector should read **Present**. Practice is small, so `pileup.bin` should be listed too.

In paired runs each mate counts separately. A run of 100 pairs should account for 200 read ends.

**Working without vg?** Use the table below and skip the file steps. Decide which read gives Birch each 1 before checking the answer.

**Trace the four reads.** In the Inspector choose **Show in Finder**, open the result folder and open `evidence.tsv` as a tab-separated table. Keep rows with `secondary` equal to 0. Read the names under `query` in any order. Check `status` first, using [the table below](#what-the-status-column-means). In this file `assemblies` lists the matching chromosome copies and `assembly_count` gives their number.

| Read in `evidence.tsv` | Result | Why |
|---|---|---|
| `shared` | 12 matching copies | All paths use this stretch. |
| `skipping` | 1 matching copy | Only Birch follows this shortcut. |
| `match` | 9 matching copies | Several paths follow the same branch. |
| `nohit` | Unmapped | The sequence contains only unknown bases. |

**Answer for Birch.** The zero in **Birch · copy 0** is its label in Practice. The read `skipping` supplies the 1 under **Only this copy**. The read `shared` supplies the 1 under **This and other copies**. You can find that same read in the count for every other copy.

Look at `mapq` for `shared`. Its mapping quality is 60 and it fits all twelve copies. You can be confident about a placement and still have no way to choose among copies at that spot.

Check `mapq` for a read under **Only this copy** too. In Practice, choose **Birch** and **chrA** in **Alignments**, enter `31900-32100` and choose **One copy**. Select `skipping` and compare its **MAPQ** in the Inspector with the value in the table. A score near zero gives little confidence in the placement. For example, a similar MHC gene elsewhere could fit the read about as well.

**Return after a local comparison.** If you switched to Walk125, select **Practice** under **Imports** and choose **Read Mapping** again. Look for `examples`. Each graph has its own results. Comparing DNA at a different base leaves the saved counts unchanged.

### What the status column means

Each row of `evidence.tsv` has one of five values under `status`. For rows with `secondary` equal to 0, they match the lines in **Summary**.

| `status` | Line in **Summary** | What it means |
|---|---|---|
| `singleAssembly` | **Match one copy's path** | The whole alignment follows one copy's path. |
| `multipleAssemblies` | **Match several copies' paths** | The whole alignment follows two or more copies' paths. |
| `partial` | **No complete matching path** | No recorded path holds the whole alignment. |
| `unresolved` | **Could not be checked** | LGE could not establish the full set of matching paths. |
| `unmapped` | **Unmapped** | The read has no placement. |

**The word `partial` is easy to misread.** It describes the recorded paths, not the read. A `partial` read can be aligned from end to end. A read aligned over only part of its length can still be `singleAssembly`.

The count under `assembly_count` is 0 for `partial`, `unresolved` and `unmapped`. Only `partial` means that LGE checked the paths and found none that fit.

To find reads aligned over only part of their length, compare `query_start` and `query_end` with `query_length`. This can miss some reads, because the mapper may record extra bases at an end as an insertion. **Partial alignment or end insertion** in **Summary** counts both kinds.

**Positions in this file start at 0.** The end position is the first base after the alignment, so 0 to 150 covers 150 bases. The `query` positions count along the read. `path_start` and `path_end` count along the segments listed under `walk`. They are not chromosome positions. **Alignments** shows positions on the guide, which start at 1.

### When one copy stands out

A copy with sequence that no other copy shares may collect more **Only this copy** counts than a copy that shares most of its sequence. The count reflects how distinct the copy is in the graph, not only your reads. Reads from a copy the graph never recorded may fit one or more recorded paths, follow no complete path or remain unmapped. Treat a high count as a place to look before naming a haplotype or genotype.

## On the command line

See [map-pangenome](../appendices/cli-reference.md#map-pangenome) for the equivalent command. The app runs this same command and records it in the Operations Panel. The result's provenance keeps the full vg command, including extra limits that LGE sets for long reads. LGE saves graph alignments in GAF format and does not write a BAM file.

## Next

The [CLI Reference](../appendices/cli-reference.md) begins the Reference part and lists every flag. To map reads to one linear reference instead, see [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md). To trace a copy you found here, return to [the subway map](02-reading-paths.md).
