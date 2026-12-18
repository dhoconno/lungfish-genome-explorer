---
title: From a Subway Map to One Base
chapter_id: 12-pangenomes/02-reading-paths
audience: bench-scientist
prereqs: [12-pangenomes/01-first-comparison]
estimated_reading_min: 12
task: Follow a route and explain why visits at a segment can differ from the number of haplotypes in the graph.
tags: [pangenome, graph, gbz, haplotype, mhc]
tools: []
parameters_refs: []
entry_points: ["File > Import Pangenome…", "Help > Pangenome Explorer Guide"]
shots:
  - id: pangenome-subway
    caption: "Walk125 at 100 kb. Expand Single crossing or choose All 12 to separate the lines. The blue marker still points to base 33,001."
  - id: pangenome-routes
    caption: "At base 33,001 on Atlas, two rows account for all nine visits. The reference visits column explains the zeros under Haplotypes."
  - id: pangenome-local-one
    caption: "At Atlas base 33,001 the Inspector compares nine copies at 1 kb. Atlas and Fir appear together in Group 1."
  - id: pangenome-local-wide
    caption: "At 25 kb all twelve copies can be compared. Atlas stays with Indigo and Juniper. Birch now appears in Group 2. Detail still reads 1 kb."
illustrations: []
glossary_refs: [pangenome, haplotype, contig, coordinate, reference-bundle]
features_refs: [explore.pangenome]
fixtures_refs: [pangenomes]
brand_reviewed: false
lead_approved: false
---

## What it is

A subway map draws the paths through a DNA graph as lines. You can see where lines separate and meet again. In Lungfish Genome Explorer (LGE), you can also stop at a single segment and ask which paths pass through it.

A **visit** is one pass through the selected segment of DNA. You can count passes by tracing a path from left to right. A path can also cross the segment in reverse.

**Try it.** Each number below stands for a segment of DNA. How many times do the paths pass through segment **7**? How many different chromosome copies pass through it?

| Chromosome copy | Segments in order |
|---|---|
| Atlas | 3 → **7** → 9 |
| Birch | 3 → **7** → 5 → **7** → 9 |
| Cedar | 3 → 9 |

**Three visits, two copies.** Atlas passes through once. Birch comes back through 7. Cedar goes around it. The graph tells us about the three recorded paths. We have yet to measure a single sequencing read. A repeated pass alone cannot tell us whether a whole gene was duplicated.

## Why you would do this

You saw a difference between two copies. Now you can check whether both copies even pass through a particular point. **Visits** counts passes made by the recorded paths, including repeats. To check new DNA reads against a reference, use [read mapping](03-import-and-annotations.md#can-i-map-reads-to-these-paths).

## Before you start

Keep **Mafa** open at the 25 kb window from [your first comparison](01-first-comparison.md). Enter the base you recorded inside the block and press Return. Keep the reference, position and both row names handy. If you are following the pictures, open **Walk125** and enter `33001` on **Atlas · chrA**. Use **Selected Item** in the Inspector on the right.

The [pangenomes practice files](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/pangenomes) include source and license notes.

## Procedure

### Read the subway map

1. Choose **Subway map** where you chose **Compare**. Use the number field just before **bp** to set `25000` and press Return.
2. Choose **All 26** in Mafa or **All 12** in Walk125. Find the reference by its target symbol. Look for your two row names. Trace each line from left to right. Click a name to inspect its locations.
3. Choose **Grouped**. Click a group to open it and click again to close it. A group can include different routes. Treat a group name such as **Single crossing** as a description of placement in this window.
4. Type `100000` in the **bp** field and press Return. Watch which bends stay separate. Click the ruler over a bend to pick a base, then zoom in around it. Return to **Compare** for the blocks.

<!-- SHOT: pangenome-subway -->

Bends show differences between shared landmarks. The segment itself, the order or the direction can change. Nearby bends can merge. Use the scale for the reference position. The height and width of a bend cannot measure an insertion. A path can go around the selected base entirely.

| If you see | Read it this way |
|---|---|
| Left arrow, question mark or blank end | A reversed trace, too few ordered landmarks or an end that LGE cannot place. Check the placed count before comparing rows. |
| Orange repeat badge or loop | A label or walk can repeat. A loop marks repeated local matches. Check individual visits before estimating gene copies. |
| Purple bypass with a feature selected | A path skips the reference feature's segments. It may carry other sequence. |
| **Sampled paths** | The reference and up to five examples with shared endpoints. Click a name to highlight it. Hover over a bend for lengths in bases. Zooming can change the examples. |
| **Reference only** or a density plot | Repeats can prevent a match. Above 100 kb, or if LGE cannot trace the paths, the display can summarize just the reference. Zoom in before looking for alternatives. |

### Move without losing your place

There are three scales. A 100 kb map and a 1 kb detail can both be correct. Check which ruler you are moving.

| Question | Control | How to use it |
|---|---|---|
| Where am I on this sequence? | **Overview** | Expand it, choose **Fit** for the contig or a **View** width for a smaller region. Click a recorded stretch to pick a base. |
| Where do whole routes differ? | **Compare** or **Subway map** | Use the slider, type a width in **bp**, use the magnifiers to halve or double the width or choose **Fit map**. Move up and down through the rows. |
| Which step am I on? | **Detail** | Choose **100 bp**, **1 kb** or **5 kb**. Use its arrows to shift the local window. Read the bracketed letter on **Reference · 1-based**. |

Drag sideways to pan. Pinch or hold Option while scrolling over the ruler to zoom around the pointer. Let the preview settle and check the endpoints. The map initially follows local detail. After you set a wider interval, the map can move while the local selection stays put. Click a base to bring the two together.

For now, leave **Overview** as it is. You can [try fixed bins](#compare-neighboring-regions) after tracing one route.

### Trace a local route

1. Choose **Local stops** so you can see the local ruler even in a short window. In **Mafa**, choose **Detail > 1 kb**. Re-enter your recorded base. In **Walk125**, choose **1 kb**, enter `33001` again and press Return.
2. Find **Here**. Each stop is a segment. Lines that meet at a stop share that step. The drawing shows up to five steps to either side.
3. Click a line number or its legend entry to highlight a route. **End trace** clears the highlight. Click a next stop to inspect its branch in **Selected Item**. **Show all branches** clears that choice.
4. Click **Follow** for one example. This clears the highlight. Click its number again, then a stop farther along the line to move there. The immediately next stop selects a branch. The first base of a step can precede the selected base. **Split after** can fall later. **Return to base** brings you back to the reference.

Only six lines can appear here. Look for the count of visits left out. To see more routes, choose **Routes**.

To explore a second stop, click a tick on the local ruler or use **Next split** or **Previous split**. If neither is available, try the house. Record this new base separately.

## Reading the results

### Count visits at one stop

Return to your original base before counting. In both exercises, expect zero in **Haplotypes**. The file labels every copy as a reference even though only one supplies the ruler. Here **Haplotypes** counts just the other kind of copy, those without a reference label. For the picture, use Atlas base `33001` at **1 kb**. Choose **Routes** and set **Branch** to **All routes**. In Mafa and Walk125, use **Visits** and **Reference visits** for the counts. Read **Visits** down the column. Widen the pane for **Reference visits** and **Stops differing**.

<!-- SHOT: pangenome-routes -->

**Why nine visits in a graph with 12 rows?** Eight visits use one local route and one uses another. Some paths go around this stop. The Inspector shows eight in the displayed direction and one in reverse. Even if you can only see **Visits**, check that 8 + 1 = 9. Subtracting nine visits from 12 rows cannot tell you how many distinct copies bypass this stop.

A route groups visits with the same nearby steps and focus. A single copy can visit twice or contribute to different groups. Branch buttons count visits, including repeats. **Branch support** in the Inspector counts distinct labels with a recorded continuation and lists references separately. A path that ends here has no next step to count. These totals cannot measure population frequency.

| To do this | Use this control |
|---|---|
| Compare two routes | Select a row to compare it with the followed example. Choose **Follow example** to make that row the new baseline. L numbers correspond to lines in **Local stops**. |
| Read **Steps vs followed** | The focus is shaded. A dot matches, a bold letter or ≠ differs, a square stands for a longer segment and a dash means unavailable context. Underlines flag a different segment or direction at the same step offset. This compares steps without aligning bases. |
| Narrow the table | Sort by a heading. **Branch** filters this table by departure or **No next stop**. A check marks the selected branch. **All routes** removes the filter. |
| Check completeness | Read **Grouping limit** for omitted visits. Grouping has a limit of 512 plus reserved cases. For very busy segments, switch to **Graph details**. |

### Inspect a branch and follow one copy

1. Choose **Graph details**. Find the selected segment between its neighbors. Plus and minus show direction. Thicker outgoing links carry more visits. Use the chevrons for more neighbors.
2. Choose **Next sequence** or an outgoing neighbor. Read **Branch support** in **Selected Item > Local detail**. Choose **Clear Branch** for **Segment visits**. **Record details** separates directions.
3. Use **Find sample** to look for visits in either direction at this segment or branch. Choose a hit to follow it. The search shows up to 100 visits. Under **Visits**, page through 20 at a time. **Exact** restricts direction. Choosing from **All** clears the branch.
4. Under **Walks in this direction**, expand **Show N examples** if available. Click a step or use **Previous step** and **Next step** (Option-Command-Left or Right). Read **Following** for the fragment, step and available DNA letters.
5. Use **Return to base** to restore the reference. Check your marker against your notes.

For a closer look, enter a one-based **Step**, **Position** when the origin is known or **Local base**, then press Return. The same segment number can recur at different steps. A local position on another walk cannot give you its whole chromosome coordinate.

Click an incoming neighbor to move there. Right-click a neighbor for **Center on…**. **Reverse view** flips the graph and keeps the reference ruler in order. **Flip Segment** appears when you have no followed path. **Compare alternatives** compares the displayed continuations for up to 64 steps, excluding the flanks. Choose an example to follow it.

### Which copies have the same DNA here?

Can two copies match here and differ nearby? **Local DNA groups** compares the DNA letters in assembled chromosome copies. You can try it without annotations or sequencing reads. If you have Preview 2026.12.5, skip this exercise and the chromosome guide. Both need a newer build.

<!-- DRAFT_VIDEO P01-local-dna -->

For keyboard use, press Tab to move between controls and Space to press a button. If Tab skips controls, check the keyboard settings on your Mac.

1. Open **Walk125** from [the first lesson](01-first-comparison.md). Choose **Graph** if you were in **Read Mapping**. On **Atlas · chrA**, enter `33001` in **Feature, base or range** and press Return.
2. Choose **View > Show Inspector** if the right pane is hidden. Choose **Selected Item**, expand **Local DNA groups** and check that it names base 33,001.
3. Choose **1 kb** inside **Local DNA groups**, then **Compare DNA**. The width control is labeled **Reference window size** for VoiceOver. Leave **Detail** and the map alone.

**Read the short result.** Look for **Bases 32,501–33,500** and **Compared 9 of 12 chromosome copies**. All nine match. Find `Atlas#0` and `Fir#0` together in **Group 1**. The number after # is the copy label stored in this graph. Zero is a valid label.

<!-- SHOT: pangenome-local-one -->

Scroll inside the result to **Could not compare · 3**. You should find `Birch#0`, `Cedar#0` and `Kiwi#0`. Write down those names and the interval before moving on.

**Keep the base and widen the comparison.** Choose **25 kb** in the Inspector. The old result clears. Choose **Compare DNA** again. Check **Bases 20,501–45,500** and **Compared 12 of 12 chromosome copies**.

<!-- SHOT: pangenome-local-wide -->

There are ten groups. **Group 1** holds Atlas, Indigo and Juniper. Scroll down to find Fir alone in **Group 6**. Atlas and Fir have the same DNA in the short interval and differ somewhere in the longer one. In this teaching graph Fir has 450 extra bases after Atlas base 37,000. That spot lies outside the short interval. Group numbers apply to one result. Follow the names when comparing intervals.

**Why did three copies reappear?** A **landmark** marks where to start or stop comparing letters. LGE looks for two of these points near the edges of the requested window. It needs one clear, continuous route between them on each copy. In Walk125, Birch, Cedar and Kiwi all go around the segment that holds the short interval’s stopping point. A gap, a repeated landmark, uncertain bases or a rearrangement can prevent a comparison. Widening the window gave Birch, Cedar and Kiwi usable landmarks. **Could not compare** alone cannot show that a gene is absent.

LGE compares every base between the landmarks in the same direction, including extra sequence on a path. One different base is enough to separate two copies, even if the difference comes from an assembly error. The range can shift or shrink near a fragment end. Record the reported endpoints. If LGE cannot choose landmarks on the reference itself, try a nearby base or a different width.

**Why nine again?** At this stop, **Routes** counted nine passes by paths. Here, nine chromosome copies have identical DNA across the short interval. A path can pass a stop twice, or bypass it and still span both landmarks. The two counts can differ. Neither counts reads.

**Try Mafa.** Return to the base and two names you recorded in the first lesson. Compare at **25 kb** and **100 kb**. Pins do not limit the comparison. Record the reference, contig, reported interval, number compared and whether your two copies match, differ or could not be compared. A match over part of a gene leaves the rest untested. A change in grouping alone cannot establish recombination or identify a founder haplotype.

This control works with panels of 2 to 128 named, numbered copies. You can still browse larger graphs. To test new reads against recorded paths, see [Map Reads to a Pangenome Graph](05-map-reads.md).

### Read a chromosome guide

Look between the line naming your base in **Local DNA groups** and the width choices. A fresh import of Walk125 or Practice has no guide, so you will see no guide line.

An assembly can consist of many **contigs**, each a continuous stretch of assembled DNA. If someone has prepared a coordinate guide for your project, **Local DNA groups** shows the approximate chromosome interval for the selected base. For example, a contig with a laboratory name can have a guide label on chromosome 4.

* **≈** means that the guide places a neighborhood. It does not identify the exact equivalent base. The arrow shows whether the contig sequence runs forward or in reverse relative to the guide.
* **No call here** means the guide has no usable placement for this base. Try a nearby position. A gap between two placed intervals may have no reliable chromosome assignment.
* When you move along a contig, the chromosome or direction can change. Inspect the underlying paths before drawing a conclusion about a rearrangement.

The navigator and the DNA comparison still use the contig's coordinates. Record both the contig and the guide name when sharing a location. A coordinate guide does not add a sample, contribute DNA to any group or become a target for read mapping.

### Compare neighboring regions

The overview arrows move about three quarters of a window. Its magnifiers change the width fivefold. In a narrow window open the ellipsis menu for those controls. **Show selected base** brings the marker back on screen. The overview can show presets from 1 bp to 10 Mb. **Fit** can show a longer contig.

For Mafa, widen **Overview** to at least 200 kb using **Fit**. Try **25 kb bins** and **100 kb bins**, then **Auto bins**. A bin summarizes a stretch, starting the first bin at base 1. Allow room for at least two bins. Hover for a value. The end bins can include bases just outside the window.

| Label or shape | What contributes |
|---|---|
| Splits | A step with several observed next segments counts at its last base. Repeated steps can count again. Bar height uses a logarithmic scale per recorded kb. |
| **Estimated segments/kb** | Reference segmentation. Expect this estimate when a scan would span more than 1 Mb including edge bins or cannot finish. |
| Gap in the baseline | The graph has no recorded reference there. Choose a position on the line. |

Neither height measures how common a variant is. To get **Compare** back after trying bins, open the **View** pop-up in **Overview**, choose **1 kb** and re-enter your recorded base. To return to a position, use **Back**, **Forward** or the clock for up to 20 recent positions in this session. The house restores the suggested region.

## What good looks like

In Walk125 you should be able to return to base 33,001 and find two rows in **Routes**, one with eight visits and one with a single visit. In **Local DNA groups** at 1 kb, look for one group of nine copies. In Mafa, find one of your pinned copies in **Subway map**, then look for it with **Find sample** at one stop. If it is missing, check the branch filter, both directions and whether its route passes through that stop. A missing visit alone cannot tell you whether the animal carries a gene.

## Next

[Choose a reference, search annotations and check both sides of a feature](03-import-and-annotations.md).
