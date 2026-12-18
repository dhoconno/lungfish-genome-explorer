---
title: Your First Pangenome Comparison with the MCM MHC
chapter_id: 12-pangenomes/01-first-comparison
audience: bench-scientist
prereqs: [01-foundations/06-the-lungfish-project]
estimated_reading_min: 8
task: Compare two chromosome copies with a reference and explain a difference without guessing its cause.
tags: [pangenome, graph, gbz, haplotype, mhc]
tools: []
parameters_refs: []
entry_points: ["File > Import Pangenome…", "Help > Pangenome Explorer Guide"]
shots:
  - id: pangenome-compare
    caption: "Walk125 at 25 kb. Birch and Dahlia are pinned below Atlas. Follow the purple band in Birch across the columns."
illustrations: []
glossary_refs: [pangenome, haplotype, contig, coordinate, reference-bundle]
features_refs: [explore.pangenome]
fixtures_refs: [pangenomes]
brand_reviewed: false
lead_approved: false
---

## What it is

Imagine laying copies of the same chromosome region side by side. Where do they follow the same DNA sequence? Where does one take a different route? In Lungfish Genome Explorer (LGE), **Compare** lets you ask those questions one stretch at a time.

Our [pangenome](../../GLOSSARY.md#pangenome) brings together 26 copies of the major histocompatibility complex (MHC), a region rich in immune genes, from Mauritian cynomolgus macaques (MCM). The graph stores stretches of DNA as **segments**. A **walk** records which segments a copy uses, in order and direction. Two walks can share a stretch, part ways and meet again.

Each time the path of a chromosome copy passes through a segment, LGE counts one **[visit](../../GLOSSARY.md#segment-visit)**. If the same path comes back through the segment, that makes two visits from one path. You can count these passes before you have any reads.

## Why you would do this

Start with one question. **Can I find a stretch where two rows differ, then tell what each row did there?** A single gene can have several copies in the MHC. A good first observation describes the routes you can see and leaves the gene names for a later check.

## Before you start

Use **one** of the following starting points. Both open a graph stored in a GBZ file. The pictures show the practice graph so you can repeat them without access to the macaque assemblies.

| If you have | Start here | Check the heading in Compare |
|---|---|---|
| The lab's **MCM MHC.lungfish** project | Choose **File > Open Project Folder…** and select that project. Expand **Imports** on the left and click **Mafa**. It is the only dataset. | **Reference + 25 haplotypes** |
| No lab project | Save [Walk125.gbz](../../fixtures/pangenomes/Walk125.gbz){ download } to your Mac. Choose **File > New Project** (Command-N) and save a practice project. Choose **File > Import Pangenome…**, select the file and click **Import**. Click **Walk125** under **Imports**. | **Reference + 11 haplotypes** |

If your lab supplied another MHC project, select its graph under **Imports**. Use that graph wherever these lessons say **Mafa**. You can leave the original GBZ file where it is. Neither exercise needs gene annotations. If the right pane is hidden, choose **View > Show Inspector**. Click **Selected Item** there.

The [pangenomes practice files](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/pangenomes) include source and license notes.

## Procedure

### Find your place

1. Choose **Graph** above the center pane, then **Compare** above the rows. In a wide window, look for **Indexed GBZ**. In a narrow window, open the menu showing the current view name. The count may shorten to **Ref + 11** in Walk125.
2. For **Mafa**, click the house button (**Suggested region**, with the tip **Return to the suggested region**). For **Walk125**, choose **Atlas** and **chrA** in the reference menu, type `33001` in **Feature, base or range** and press Return.
3. Read the reference name at the top and the base number by the blue marker. If the marker is hidden, read the number in the position field. Write down the reference, contig and base. The reference supplies the ruler. It is one of the copies in your graph.
4. Read down the names at the left of the grid. Each row represents one chromosome copy, identified by sample and copy number. The heading calls these copies [haplotypes](../../GLOSSARY.md#haplotype). Count the reference once. In Mafa, 1 + 25 gives 26 rows.

If **Compare** is missing, check that you opened the right graph. Enter a single recorded position. In **Overview**, open the **View** pop-up and choose **1 kb**. For a large population graph, go straight to [Subway map](02-reading-paths.md#read-the-subway-map). **How to read** gives help for the current view.

### Put two copies beside the reference

1. Find the slider **above the rows**. Click the number just before **bp** near **Fit map**, press Command-A, type `25000` and press Return. Check for **View 25 kb** in **Overview**. A kilobase (kb) is 1,000 base pairs (bp). Leave **Detail** at 1 kb for the close look later.
2. In **Mafa**, start with the first two rows below the reference before pinning. Look for a blue number. Read straight down that column. Choose that row and a row with an unmarked gray cell there. If every row matches, try `100000` in the same field. In **Walk125**, choose **Birch** and **Cedar**. Find the long band marked ↷ in Birch and ≠ in Cedar. The picture shows an earlier pin on Dahlia. Replace it with Cedar if you are following along.
3. Click the pin beside each of your two names. They move beside the reference. To change one, click its filled pin first. **Find haplotype** locates a row by name. Clear the search to see all rows.
4. Click **inside a block** on one pinned row. In **Selected Item**, read **Reference block**. Record the reference, contig, both row names, the block endpoints and the mark. Pick one base inside the block for the next lesson. Use Up or Down to check the same column in the other row. Left and Right move between blocks.

<!-- SHOT: pangenome-compare -->

With keyboard focus on a comparison row, press Right to start at the first block or Left to start at the last. VoiceOver can adjust the row block by block. Listen for the position and a result such as “Matches reference” or “Different route 1”. For the longer bands, listen for “Skips reference sequence” in Birch and “Other route across blocks” in Cedar. You can also enter a position directly and [read the route counts](02-reading-paths.md#count-visits-at-one-stop).

Click a name to see **Window placement** for that copy. A pin keeps a row handy. A block picks the interval to inspect. **Back to selection** or **Back to feature** leaves the row inspection.

## Reading the results

A column, or **block**, runs between two landmarks on the reference. LGE looks for segments that most copies visit once to use as landmarks. Blocks can cover different numbers of bases. Read down one column before moving across. Open **Key** if the full legend is hidden. Zoom in if the symbols are too small.

**Check the length in Mafa.** Click a numbered block. Compare the two base counts in **Selected Item** when they are available. Both leave out the boundary segments. Even equal counts can describe different walks. The order of the segments matters.

| Mark | What you can say | What still needs checking |
|---|---|---|
| Gray | This row follows the reference steps here. | Another block can differ. |
| Blue number | This row takes a different route. Equal numbers in this column share a route. | A 1 in another column or view can mean something else. The number gives no length or count. |
| Orange × | A boundary occurs more than once on this copy. | Which occurrence belongs here and how many gene copies exist. |
| Outlined dot or blank edge | LGE could not place the route or one end with confidence. | Whether any DNA is missing. |
| Purple ↷ | The walk goes directly between outer landmarks with zero intervening bases. | The cause of the difference. |
| Purple ≠ | The path carries intervening sequence but misses an internal landmark. | What sequence lies between them. Individual blocks inside the band can remain unresolved. |
| ↶ or ↗ | Check direction (↶) or uncertain placement (↗). | Direction can disagree at the two ends. A change in direction alone cannot establish an inversion. |

**Try reading the picture.** Birch (↷) goes straight across a stretch where Cedar (≠) takes another route. They both differ from Atlas, in different ways. Calling both rows deletions would lose that distinction.

**What if the only mark is ×?** A useful Mafa observation might read “The boundary repeats in the first copy. The second follows the reference here. I cannot tell which occurrence to compare in the first copy.” You can stop there.

**Why 26 rows if you know M1 through M7?** Those names describe extended MHC haplotypes shared in this population, as shown in [Figure 2 of Haplessly Hoping](https://pmc.ncbi.nlm.nih.gov/articles/PMC3814398/). Several sampled copies can share a type. A short matching stretch cannot assign a type to an entire chromosome. Different parts can have different histories.

## What good looks like

Try `100000` in the **bp** field, then return to `25000`. Check the actual endpoints each time. The viewer can combine steps into at most 48 columns. Compare positions using the ruler because the columns can change. If **Limited** appears, narrow the view before drawing conclusions.

Can you give someone the reference, the interval, two row names and a description of the difference? For Mafa, keep those notes with the private project. You can finish this lesson without knowing which gene lies there.

## Next

[Follow the same copies through the subway map and inspect one base](02-reading-paths.md). To look up a gene, exon or other named feature later, see [Add annotations](03-import-and-annotations.md#add-annotations). If your project already has mapped reads, you can [inspect them on the graph](05-map-reads.md#explore-reads-on-the-graph).
