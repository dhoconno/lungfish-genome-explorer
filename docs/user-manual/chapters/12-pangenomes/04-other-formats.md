---
title: Exploring GFA Graphs, Rtab Tables and Multisample VCFs
chapter_id: 12-pangenomes/04-other-formats
audience: bench-scientist
prereqs: [01-foundations/06-the-lungfish-project]
estimated_reading_min: 13
task: Follow two routes through a graph, find gene families shared by a group and check which samples carry an alternate allele.
tags: [pangenome, gfa, graph, rtab, gene-families, vcf, genotype, cohort]
tools: []
entry_points:
  - "File > Import Pangenome…"
  - "CLI: lungfish-cli import pangenome"
parameters_refs: []
shots:
  - id: pangenome-family
    caption: "With all six samples in the comparison, pilA is present in three of six. The Inspector shows the threshold and the current filters."
illustrations: []
glossary_refs: [allele, bundle, contig, fasta, genotype, haplotype, tsv, vcf]
features_refs: [explore.pangenome]
fixtures_refs: [pangenomes]
brand_reviewed: false
lead_approved: false
---

## What it is

A pangenome describes genetic variation across genomes. In Lungfish Genome Explorer (LGE), the file you open decides what you can compare. A graph shows how stretches of DNA connect. A gene family table reports which samples have a gene or a group of related genes. A variant file lists differences from a reference sequence.

These are three independent exercises. Pick the one that matches your file. For a GBZ graph, start with [your first comparison](01-first-comparison.md).

## Why you would do this

Two sequences can differ by just two bases. In a graph you can follow each sequence to see where those bases occur. In a gene family table you can ask whether every sample in a group carries the same family. At a variant site you can look for samples that carry a particular version of the DNA, called an [allele](../../GLOSSARY.md#allele). In each case, check which observations went into the count before you interpret it.

## Before you start

Open a project you can write to. Download the practice file for your question. Each exercise takes a few minutes. The readers are built into LGE and need no extra plugin pack or database.

| Question | Practice file | What opens |
|---|---|---|
| [Which sequences take a shorter route?](#follow-a-branch-in-a-gfa-graph) | [Variation.gfa](../../fixtures/pangenomes/Variation.gfa){ download } | Graphical Fragment Assembly (GFA) graph with six segments and seven links |
| [Which families do the northern samples share?](#compare-gene-families-in-an-rtab-table) | [Families.Rtab](../../fixtures/pangenomes/Families.Rtab){ download } | Presence and absence table with 11 families and six samples |
| [Which samples carry an alternate allele?](#check-sample-genotypes-in-a-multisample-vcf) | [Calls.msvcf](../../fixtures/pangenomes/Calls.msvcf){ download } | [Variant Call Format (VCF)](../../GLOSSARY.md#vcf) file with two sites and four samples |

1. Choose **File > Import Pangenome…** (Option-Shift-Command-P).
2. Select the downloaded file and click **Import**.
3. Select the new item under **Imports** in the project sidebar if it did not open automatically.
4. If the right pane is hidden, choose **View > Show Inspector**.
5. In the Inspector, check **Bundle** against the counts above. Switch to **Selected Item** for the exercise.

The new item is a [bundle](../../GLOSSARY.md#bundle), a folder that holds the project copy of your file and its import record. Repeat the import for each file you want to try. Use the menu for an ordinary `.vcf` too. Dropping that file on the sidebar can take you to the [linear variant workflow](../05-variants/06-importing-existing-vcfs.md).

The [pangenomes practice files](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/pangenomes) include source and license notes.

## Follow a branch in a GFA graph

A **segment** holds a stretch of DNA. A **link** says two segments can connect in a particular direction. A **path** records an ordered list of steps through the graph. Each step is one **visit** to a segment. A record can visit the same segment more than once. A **walk** describes the steps a sample takes through the graph. It can cover just part of a sequence. GFA files use `P` lines for named paths and `W` lines for walks.

### Measure the difference between two routes

1. Open the graph from `Variation.gfa`. Choose **Graph details**. Read the signs after the segment names. A plus means forward and a minus means reverse complement, the opposite strand read in the other direction.
2. Click **Find in Graph** and choose **Paths**. Enter `other` and select that path. **Following** should read `other`. Its first step is `2+`, the four bases `CTAG`.
3. Under **Outgoing**, click `4+`. The center stays at `2+`. You have selected a branch to investigate. Look for **Outside selected branch** in the Inspector. The path you are following still goes through `3+`.
4. In **Selected Item**, expand **Record details** under **Branch support**. Two records go directly from `2+` to `4+`. Both are walks from the same declared reference, `sprout`.
5. Expand **Compare alternatives** in the center. Look for the routes that rejoin at `4+`. The direct route has zero bases in between. The route through `3+` has two, the sequence `TT`. Both counts exclude the two shared segments.

Click one of the alternatives. The pin moves to that visit. Check **Following** to see which walk you now follow.

The file contains one named path and three walks. The two walks that take the direct route each have 13 bases. The other two records each have 15. One record, `other`, has no sample name. This is why counting four records gives a different answer from counting distinct samples.

### Find a particular base or visit

Choose **Go to Position…** and enter `leaf:5`. The three walks share the contig name `leaf`. A [contig](../../GLOSSARY.md#contig) is one continuous sequence. In the first walk, base 5 lies in `3+`. In the second and third it lies in `4+`. Choose the hit for the walk you want. To narrow the search to the second walk, enter `sprout#2#leaf:5`.

Use an exact name before the colon. A number alone searches the path you are following. **Position** includes the walk's known starting offset on its contig. **Local base** counts from 1 within a record. The displayed start belongs to the whole step and can precede the base you entered. If steps overlap, choose the visit you mean. An rGFA file can supply a **Reported stable interval** for a segment. Check its sequence name before using those coordinates.

| To do this | Use this control |
|---|---|
| Move along a record | Under **Recorded paths and walks**, click a step or use the step arrows (Option-Command-Left and Option-Command-Right). Choose **Step**, **Local base** or **Position** when available, type a number and press Return. |
| Find a segment or sample | **Find in Graph** searches **Segments** by identifier and **Paths** by path or mapped sample name. Search for `2` without its sign. An exact identifier comes first. Use the arrows for more results. |
| Inspect a disconnected region | **Find in Graph > Components…** groups segments joined by links in either direction. Choose **Without recorded paths** to find groups that no record visits. Selecting a group opens its first segment. |
| Inspect the other strand | **Reverse View** reverses step order and complements the bases. It clears the branch and keeps source step numbers fixed. **Flip Segment** in the Inspector changes just a standalone segment's direction. |
| Move to a neighbor | Right-click a neighbor and choose **Center on** followed by its name. Click **Clear Branch** to remove a branch selection without moving. |
| Check a previous selection | Use **Back** (Command-[) and **Forward** (Command-]). The bookmark menu offers **Bookmark Selection**, saved locations and **Remove Bookmark**. |
| Read sample names from paths | Use **Map Samples…** only if the file producer confirms the naming convention. For `sample#1#contig`, use `#` in **Separator** and click **Apply**. Reopen **PanSN #** to change it or choose **Clear Mapping**. |

This convention, called PanSN, expects a sample, a numeric haplotype and a contig separated by the same single character. A [haplotype](../../GLOSSARY.md#haplotype) label identifies a genome copy within a sample. Walks keep their recorded labels. Names that do not fit stay unmapped. Leave mapping off for the practice graph.

### Read the local map and the Inspector

Choose **Subway map** to see recorded routes through the current segment. The dot marks the focus. Each stop represents a segment in one direction. Two lines that cross share DNA there only if they share a stop. Distances on the drawing have no base scale.

Click a line number or its row under **Local routes** to trace it. **End trace** removes the highlight. **Follow** pins the example record for that route. Click the next stop to select a branch, or another stop to move along an example. Trace a line first at a shared stop. **Show all branches** clears the selection. **How to read** explains the current drawing.

A line groups visits with the same steps up to five stops on either side. The map shows up to six lines. Check the displayed visit total for omitted routes. It includes repeats, references and visits read in reverse. Return to **Graph details** for possible links, including links that no recorded path follows.

In **Selected Item**, use the information button by **Segment visits** or **Branch support** to check the counting rules. **This direction** counts distinct labels with the indicated orientation. Branch totals include only labels with a recorded next step. Ends and jumps drop out. **Reverse complement** reports the opposite traversal. **Either direction** counts a shared label once. Declared references appear separately. One label can occur on several branches.

Under **Visits**, **Exact** shows matches in the displayed direction and on the selected branch, if any. **All** includes other visits to the segment. The switch appears when the lists differ. Use the page arrows to see more visits and click one to follow it. Choosing from **All** clears the branch. Check the source step, segment bases and any warnings before exporting.

## Compare gene families in an Rtab table

A binary Rtab is a plain text table. Each cell records a present family (`1`, checkmark), an absent family (`0`, minus) or a missing result (`NA`, a dot or a blank field, shown as a question mark). A **core** family meets your minimum frequency among the samples with known results. A star marks it. Pipelines that count every sample can report a different core set when calls are missing.

### Check what a missing result changes

1. Open the table from `Families.Rtab`. Read the totals below **Find sample**. At the initial threshold of 100 percent, three of the 11 families qualify as core.
2. Select `rpoB`. **Selected family** shows five known results, all present. The missing result for **South 3** leaves a frequency of five out of five.
3. Select `fimB`. Three samples have it, two lack it and **North 3** has no result. The frequency is three out of five, or 60 percent.
4. Under **Filter families**, set **Core ≥** to 60 percent. The star appears beside `fimB` because equality counts. Six families now qualify.

<!-- SHOT: pangenome-family -->

### Compare just the northern samples

1. Click **Reset Filters and Pins** in **Selected Item**. The threshold returns to 100 percent.
2. Enter `North 1` in **Find sample** above the table and click **Find**. The magnifying glass marks the column. All six samples still count.
3. Under **Limit comparison**, enter `North` in **Only names containing…**. Check that the comparison now includes three samples.
4. Turn on **Core families only**. The four remaining rows are `recA`, `dnaA`, `pilA` and `rpoB`. All three northern samples carry `pilA`. Across all six samples it was present in only half.
5. Choose **Export > Filtered Matrix Rtab…** to keep those four rows and three sample columns. Choose a new filename outside the source bundle.

**Family name** limits rows by part of a name. **Sort** offers **Input order**, **Family** or **Frequency** with the highest frequencies first. The matching family count above the grid includes rows hidden by **Core families only**.

Click a sample heading to pin it at the front. Click it again to unpin it. Columns appear in name order within the pinned and unpinned groups. **Pinned only** restricts the comparison to pins that also match the name filter. **Clear Pins** removes all pins. The sample arrows change pages. **Present / known** always includes the whole comparison across pages.

## Check sample genotypes in a multisample VCF

A cohort is a group of samples. The **Indexed VCF** viewer shows a cohort's recorded variants on the reference sequence used to make the file. A [genotype](../../GLOSSARY.md#genotype) (`GT`) records which alleles a sample has at one site.

### Find a partial call

1. Open the bundle from `Calls.msvcf`. Under **Cohort variants**, enter `1:8` in **Start** and click **Go**. This means contig `1`, base 8.
2. Select the row at **POS** 8. **REF** gives the reference base `T`. **ALT** lists `C,A` in that order. A genotype uses `0` for T, `1` for C and `2` for A. A dot means that allele is missing.
3. Check **Selected variant** in the Inspector. Under **All samples**, two of four genotypes are complete. One is partial and one is missing.
4. Under **Sample genotypes (GT)**, set **Show** to **Any alternate allele**. Both Birch and Cedar appear. **Called** stays at 2 and **Nonref** stays at 1.
5. Choose **Partial with alternate**. Only Birch remains. Its `./2` reports an A and one unknown allele.

| Sample | Recorded genotype | How LGE counts it |
|---|---|---|
| Ash | .&#124;. | Missing. Neither allele is known. |
| Birch | `./2` | Partial with alternate. The plus sign beside **Nonref** alerts you to an additional partial call. |
| Cedar | 1&#124;0 | Complete with alternate. Both **Called** and **Nonref** include Cedar. |
| Elm | `0/0` | Reference only. **Called** includes Elm. |

**Called** counts complete sample genotypes. **Nonref** counts complete genotypes containing at least one alternate allele. A dash means there are no complete genotypes. Each sample contributes at most one to each count. These numbers cannot tell you the frequency of a particular allele.

### Look for an exact genotype

Set **Show** back to **All samples**. Enter `GT=1|0` in **Sample name or GT=0/1**. Only Cedar matches at position 8. The order and separators must match exactly. A search for `GT=0/1` misses `1/0`, `0|1` and `1|0`. To check for two different known alleles, choose **Complete with alternate** and inspect both alleles in each result. This filter also includes calls with two identical alternate alleles. A vertical bar marks phased alleles, whose order tracks the genome copies. A slash leaves phase unspecified. A sample's `PS` value identifies a phase set, a group of sites phased together within that sample on that contig.

Clear the search and select position 45. Cedar now has `0|1` with phase set 45. Check the allele list again. At this site `1` means A. You cannot assume the two sites belong to the same phase set.

You can also type part of a sample name. **Show** offers **Reference only**, **Complete with alternate**, **Partial**, **Missing** and the choices above. A name or genotype must also meet the current filter. Use the sample arrows to page through more than 30 matches. These controls leave the counts for all samples unchanged.

### Change the interval

Click the contig name and use **Find a contig** to choose another sequence. Enter a starting base and press Return. The width menu starts at 1 kb (1,000 bases) and offers widths from 1 base to 1 million bases. The arrows move one window at a time. Try **1 bp** at base 8 to see just that position.

Ticks mark displayed start positions. Several records can share one tick. **FILTER** gives the source file's filter result. Expand **VCF information** when present for additional fields. Check the source for any value shortened with an ellipsis.

## Keep a view or export data

For GFA and Rtab, **Save View** keeps the current settings when you close the project window. The button becomes available after a change in a writable project. Adding or removing a graph bookmark saves the current view too. A graph keeps the selection and sample mapping. A table keeps the filters, threshold, pins and sort order. The selected family and graph history are temporary.

For an Rtab, **View > Reset View** returns to the last saved settings or the original settings if you never saved. **Reset Filters and Pins** returns to the defaults even if you saved other settings. Neither command changes the data.

Choose **Export** above the graph or table. [FASTA](../../GLOSSARY.md#fasta) is a text format for sequences. [TSV](../../GLOSSARY.md#tsv) is a table with tabs between fields. SVG is a drawing you can resize.

| Export choice | What the file contains |
|---|---|
| **Oriented Segment FASTA…** | The selected segment's bases on the displayed strand. |
| **Followed Path FASTA…** | The complete record under **Following**, even if it takes a different branch. |
| **Matching Paths in This Direction FASTA…** | Each matching record once, in the displayed direction. All matches must have recoverable sequence. |
| **Matching Visits in This Direction TSV…** | One row per matching visit, including repeats. Source steps start at 1. The fragment offset counts bases before the step, starting at 0. |
| **Local Graph SVG…** | The selected segment and its local connections. Dashed lines indicate jumps. |
| **Filtered Matrix Rtab…** | Every matching row and sample across all pages in the current order. Missing values become `NA`. |
| **Original File…** | The complete original GFA or Rtab, including any compression. |

Save outside the source bundle. Each export comes with a record ending in `.lungfish-provenance.json` that identifies the input and settings. Check the data and record for sample names and local paths before sharing. The project bundle still contains the full dataset, even when a filter hides samples. Keep the whole `.lungfishpan` bundle to move the data and view together. The VCF viewer has no **Save View** button or **Export** menu. Its filters and position are temporary.

## What good looks like

### When your own file will not import

| File | What to check |
|---|---|
| GFA | Use GFA 1 with segment records. LGE accepts text, gzip or BGZF. Check that linked segments exist and that each walk has links with zero overlap. Support for GFA 1.2 jumps and rGFA intervals is partial. |
| Rtab | Start with `Gene` and unique sample names separated by tabs. Use a unique family name and the same number of fields in every row. Counts above one and lists of gene names need a different table. |
| Multisample VCF | Use VCF 4.x with sample columns. Keep each contig together and sort by increasing position within it. Ties are allowed. Use plain text or BGZF, a block form of gzip. LGE builds its own index. |

### When a result looks incomplete

**Graph.** Check the path name, step and direction. A link alone cannot show that a sample took that route. Open **Warnings** if present. A graph with no recorded paths opens on a segment. Click a neighbor to move along a possible connection. Use the link arrows for more neighbors. A jump marks an unresolved connection and interrupts the base scale. Jumps, missing sequence or uncertain overlaps can prevent FASTA export. Try the visits table to keep a record of the matching steps. **Compare alternatives** checks up to 12 example records and looks ahead at most 64 steps, stopping at gaps. If the rejoin is unclear, check the individual records. If the drawing is clipped, it shows up to 100 incident records plus the followed continuation. A missing route cannot establish a deletion.

**Families.** Check the number of samples in the comparison and **Known results** for the selected family. No known results means unknown frequency and core status. If no rows remain, clear the sample and family filters and check **Pinned only**. A presence call gives no copy number.

**Variants.** Check the source assembly and exact contig name. The viewer includes both ends of the interval but tests only where each variant starts. For a deletion that may start earlier, move the start to the left. In an empty window, **Go to First Record** returns to the first record on that contig.

A window shows at most 500 records and fewer in large cohorts. **Continue** starts at the next reported position and may repeat rows sharing that position. If too many rows share one start, check the original file. LGE reads later genotypes as you visit them. If a window fails to load, try a smaller width and **Try Again** if offered. Check the indicated record in the original VCF if the error persists.

## On the command line

[Importing into a project](../appendices/cli-reference.md#importing-into-a-project) explains how to prepare an existing project. From the folder containing the three downloads, change the project path below to your own. These commands repeat the imports. Open the results in LGE for the exercises.

```bash
PROJECT="$HOME/Documents/My Project.lungfish"
lungfish-cli import pangenome Variation.gfa --project "$PROJECT"
lungfish-cli import pangenome Families.Rtab --project "$PROJECT"
lungfish-cli import pangenome Calls.msvcf --project "$PROJECT"
```

## Next

The [CLI Reference](../appendices/cli-reference.md) explains how to run imports from Terminal. Check [File Formats](../appendices/file-formats.md#pangenome-explorer-local-preview) for supported inputs and size limits. To work with a graph that has project annotations, return to [importing a graph and adding annotations](03-import-and-annotations.md).
