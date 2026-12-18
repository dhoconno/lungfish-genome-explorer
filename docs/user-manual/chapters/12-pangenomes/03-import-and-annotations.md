---
title: Importing Pangenomes and Finding Features
chapter_id: 12-pangenomes/03-import-and-annotations
audience: bench-scientist
prereqs: [12-pangenomes/02-reading-paths]
estimated_reading_min: 10
task: Choose the right file and reference, search any annotated feature and check the paths on either side.
tags: [pangenome, graph, gbz, haplotype, mhc]
tools: []
parameters_refs: []
entry_points: ["File > Import Pangenome…", "Help > Pangenome Explorer Guide"]
shots: []
illustrations: []
glossary_refs: [pangenome, haplotype, contig, coordinate, reference-bundle]
features_refs: [explore.pangenome]
fixtures_refs: [pangenomes]
brand_reviewed: false
lead_approved: false
---

## What it is

A graph records where paths go. An annotation gives a stretch of sequence a name, a type and a location on a particular reference. Lungfish Genome Explorer (LGE) can show the two together when the graph and the annotations use the same coordinates.

Start with the MHC graph from [your first comparison](01-first-comparison.md). You can search for a feature such as an exon if the graph bundle includes annotations for the selected chromosome copy or the project has a matching annotated reference. The public **Walk125** and **Practice** graphs have no annotations.

## Before you start

Choose the question that matches your file. The readers come with LGE. You need a writable project, enough space for a copy of the input and its index, and permission to use the data. Keep private assemblies and their annotations together in approved storage.

| I want to… | Open | What I can inspect |
|---|---|---|
| Compare walks over a region or chromosome | Indexed graph archive (`.gbz`) | **Compare** on eligible collections, **Subway map**, **Local stops**, **Routes**, **Graph details** and linked annotations |
| Inspect the links in a small sequence graph | Graphical Fragment Assembly (`.gfa`) | Segments, paths, sample names and exact sequence where available |
| Ask which samples carry a family | Binary gene presence table (`.Rtab`) | Known and missing calls, core families and filtered sample groups |
| Check genotypes at reported sites | Sorted multisample VCF, including compatible DRAGEN `.msvcf` files | Reference positions, alleles and sample calls |
| Bring an existing dataset into another project | Complete `.lungfishpan` bundle | The viewer for its original format |

A multisample VCF lists calls against one reference. To trace the assembled sequence through a duplication, obtain a graph that records those paths. The [other formats lesson](04-other-formats.md) includes a small file for each of the three table and text formats.

The [pangenomes practice files](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/pangenomes) include source and license notes.

## Procedure

### Import a graph once

1. Open a writable project or create one with Command-N. If the graph already appears under **Imports**, select it and skip the import.
2. Choose **File > Import Pangenome…** (Option-Shift-Command-P). Select one file or bundle and click **Import**. You can also drop GBZ, GFA or Rtab files on the project sidebar. Use the menu for VCF.
3. Follow progress in **Operations**. You can cancel there or copy the command. Look under **Imports** for the new item. LGE adds a number if that name is taken.
4. Click the item. In the Inspector, check **Bundle** for the source name, size and SHA-256 checksum, a fingerprint of the file. **Provenance** records the import. Switch to **Selected Item** for your observations.

LGE keeps the original file unchanged. To move a graph, copy its whole `.lungfishpan` folder, including the index. If the index fails verification, import the original again. To repeat a graph observation, save the checksum, reference, contig, interval, mode and names of the copies. A graph bundle carries its embedded annotations with it. Saved read mappings stay in the original project’s `Analyses` folder. The GBZ viewer has no saved views, bookmarks or direct export. Other formats have [different export choices](04-other-formats.md#keep-a-view-or-export-data).

### Pick a reference and position

1. Click the reference and contig name above the graph. Choose **Reference**, then use **Find contig** and click a result. The menu shows up to 100 matches. A [contig](../../GLOSSARY.md#contig) is a continuous sequence in an assembly.
2. In **Feature, base or range**, enter a base or a range and press Return or click **Go**. Try `chrA:21001-45001` on **Walk125** with **Atlas** selected. The first base is 1. Both ends count, so this interval has 24,001 bases and centers on 33,001.
3. Check the overview endpoints and the local base. A wide range sets the overview while **Detail** stays within 5,000 bases. For an exact 25 kb window, use `25000` in the map's **bp** field.

Switching reference starts at the first recorded base on that track. Each assembly has its own ruler. A number from the previous assembly can point to a different gene here. The menu uses declared references and generic paths, falling back to the first sample if needed. A phase suffix such as `#1` identifies one copy.

### Add annotations

Choose a chromosome copy above the graph. Click the arrow beside **Annotations** to open **Annotation source**. Check the name at the top before searching. The source belongs to the copy that supplies the ruler.

| What you see | What to do |
|---|---|
| **In pangenome** beside the source name | The bundle includes annotations for this copy. You can [find a feature](#find-any-feature) without adding a whole genome. |
| A matching project reference | Check the assembly and sequence version, then open the annotation drawer. |
| No matching source | Try another copy or use an annotated project. The lab's original **MCM MHC.lungfish** has only the graph. In **Mafa MHC.lungfish**, check for **Annotated haplotypes** and choose **Imports > Mafa**. |

An annotation can extend past the edge of a regional graph. The Inspector keeps the original coordinates. You can explore only the part inside the graph.

#### Try the same feature on two guides

You can do this exercise without a lab project or a mapper. Download the [annotated Practice lesson](../../fixtures/pangenomes/Practice-annotations.zip){ download } and unzip it. The genes are invented for this lesson.

1. In a new project, choose **File > Import Pangenome…** and select **Practice.lungfishpan**. The plain GBZ file lacks the feature labels.
2. Open **Practice** under **Imports**. Choose **Atlas** and **chrA**. Open **Annotations**, search for `Turn` and select the gene. It spans bases 31,851 to 32,150 on the forward strand.
3. Change the guide to **Dahlia**. Search for `Turn` again. The same interval now has a reverse-strand feature. Check the source beside **Annotations** before you compare the two.

Only three of the twelve guides have annotations in this example. Choose a guide other than Atlas, Birch or Dahlia to see what a guide without labels looks like. You cannot tell from the empty track whether the gene is present.

#### Connect a separate reference if needed

If the graph has no embedded annotations, use a project containing the graph and an indexed, annotated [reference bundle](../../GLOSSARY.md#reference-bundle) (`.lungfishref`) for the same assembly. See [importing sequences](../02-sequences/01-importing-and-viewing.md).

1. In the graph, choose the assembly whose features you want to see. Click **Annotations** or choose **View > Show Drawer** (Control-Command-B). Drag the divider to make room.
2. Open **Annotation source** beside **Annotations**. LGE can link a unique, exact assembly name or accession. Use **Refresh** and **Choose a matching reference** if needed. Choose **Show Annotations** to display them.
3. If the assembly label is missing, check the sequence version, contig names, lengths, strand and starting offsets against the graph source before choosing **Coordinates match**. For an extracted MHC region, whole chromosome coordinates may start millions of bases away. Stop if you cannot verify the match.
4. After changing references, check the source again. Conflicting labels, ambiguous sequence names or a graph extending past the reference can prevent a link. LGE performs no coordinate conversion.

### Find any feature

1. Choose **Sequence > Go to Feature…**. For the annotated macaque project try `Mafa` or copy a name from the drawer. Select a single result to center the graph. Return or a double-click centers it again. For gene records, **Sequence > Go to Gene…** (Option-Command-G) opens direct search.
2. Try a second type such as an exon. Use the type buttons or add `type=exon` to the name if your source includes exons. **All** restores all types and **None** clears them. Typing a name in the graph's position field also opens a filter.
3. Click a mark on the ruler. Choose a feature if several overlap. Double-click an isolated mark for details. Click empty track space to clear. The arrow shows strand. At wide scales you may see only genes. Zoom in for other types or when more than 5,000 records match.
4. Read **Genomic span**, **Blocks**, **Annotated bases** and **Qualifiers** in the Inspector. Choose **Zoom to feature**. For a multipart feature the span includes the gaps between blocks. The annotated bases count just the pieces.

Search covers matched chromosomes in the chosen reference. Only a feature that fits the mapped track can open. Use the exact names in your source. For example, in a human GRCh38 project with GENCODE v49, try `HLA-A type=exon`, then clear the search and try `feature_id=ENST00000376809.10`.

| To do this | Try this |
|---|---|
| Narrow by location and direction | Combine filters with spaces, for example `type=exon region=chr1:100-900 strand=+`. Substitute your own contig and range. |
| Find a specific record | `feature_id=` matches the exact ID including case. `id=` searches text. |
| Organize the results | Sort, resize, move or hide columns. Right-click a heading to filter. **Clear Annotation Column Filters** removes those filters. |
| Limit marks on the graph | **Viewport** limits marks to the displayed results. Use **Tracks > Visible** to hide or show a track. A selected feature can stay visible. |
| Keep or expand a result | Right-click a row for **Copy > Copy Name**, **Copy Coordinates** or **Select Related Gene Features** where available. The drawer is read-only here. For a separate reference, use its bundle for annotation export. |

## Reading the results

### Does the path cross the feature?

Choose **Flanking paths** for the selected feature. Think of two flags, one base before the whole span and one base after it. LGE looks for visits to those flags. Both bases must lie on one recorded reference fragment, and the feature span can be at most 1 Mb.

1. Read **Both flanks**. Compare visits with distinct paths. A copy that passes twice contributes two visits.
2. Use **Find sample or contig** to look up one row. Turn **Both flanks** on to require a pair. Turn it off to include visits with only one flag. Paths that miss both flags never enter this list.
3. Read **Copy** as the phase and **Direction** relative to the source path. **Bases between** leaves out the flags. **Direct join** means zero intervening bases. An unpaired visit has no measured distance.
4. Select a row to see its archive path, fragment offset, segment and orientation, visit and steps including both flanks. Check for repeated visits, reversed direction and any limit message. Click **Show graph** to return.

In **Subway map**, a **Bypass** means a fragment connects the flanks without using any of the feature’s graph segments. A long distance could include a duplication or unrelated DNA. Crossing both flanks tells you where the walk went. To ask what it carried, check the annotations and sequence on that assembly.

### Does another copy have the same annotation?

In **Compare**, click a row name and choose **Inspect locations…** when available. Picking a location opens that assembly and clears the feature selection. Record your original reference and interval first. **Back to feature** returns from row inspection while the feature is still selected.

| Evidence | What it tests |
|---|---|
| **Window placement** and **Window crossings** | How many compatible pairs of boundaries occur on one fragment of this copy. Repeats can add crossings. Adjacent blocks can use different fragments. |
| Matching annotations | Each assembly needs its own annotations in the graph bundle or in a matching reference. Gene matching uses the name before an asterisk. A name ending in `-like` indicates a related label. Other features use a name or ID. |
| **Exact feature walks** | How many times the complete ordered graph steps match in the same orientation across fragments. Repeats count. A matching name and a matching walk are separate observations. |

For example, a shared **Mafa-B** label can refer to different copies in a duplicated region. Check the flanking genes, the walk and the local coordinates on both assemblies before treating two labels as the same locus. If several annotations match one copy, inspect their locations. Two records can describe overlapping parts of one gene. Counting them alone cannot establish a duplication.

Some gene annotations supply a grouping label. When LGE finds one suitable attribute, compare **Feature** with **Across genes**. Slashes separate possible labels. **Across genes** keeps only candidates shared by the nonempty lists for that attribute across fully contained, labelled genes on indexed fragments, including genes outside the window. **Row order** can switch between **Name** and **Shared candidates**.

**Conflicting** means the lists have no candidate in common. Missing evidence leaves the question open. Neither outcome establishes recombination or assigns an MHC type. To report a suspected bypass, record the two flanks, the intervening length, any repeats and what the companion annotation actually says.

## What good looks like

A colleague can return to the same assembly, find the same feature and distinguish a matching label, a matching walk and a crossing. Check these limits when the display differs from what you expect.

| Symptom | What to check |
|---|---|
| GBZ import fails | Ask the provider to check the [archive version and fragment coordinates](../appendices/file-formats.md#explore-a-whole-genome-gbz). |
| No **Compare** | Try one continuous reference stretch up to 100 kb. Every sample needs a reference label. For [larger collections](../appendices/file-formats.md#compare-many-haplotypes), try **Subway map**. |
| **No comparable blocks at this scale** | Try **Zoom out** within 100 kb. **Limited** warns that some results may be missing. |
| **Clipped to the current fragment** or **Region unavailable** | The midpoint can fall in a gap. Choose a recorded base, **Try Again**, **Try 100 bp** or **Suggested Region**. Dense windows may retry at 100 bp and then 1 bp. Check the width that opened. **Cancel** can restore the last page. |

## Can I map reads to these paths?

The **Visits** and **Branch support** counts come from the assemblies used to build the graph. They tell you nothing about the number of sequencing reads in a new sample.

Select the reads in the sidebar and choose **Tools > Mapping > Map Reads to Pangenome…** to [align them against the entire imported GBZ](05-map-reads.md). To inspect a saved result, select the graph under **Imports** and choose **Read Mapping**. Choose **Summary** for the table or [**Alignments** for individual reads](05-map-reads.md#explore-reads-on-the-graph). The subway map shows paths through the graph.

**Try interpreting one read.** Suppose a mapper placed a read on a stretch of DNA shared by copies A, B and C. The read spans the entire stretch but stops before the paths split. Which copy supplied it?

| Observation | Conclusion |
|---|---|
| The mapper reports one placement with high mapping quality. | You have a position in the graph. All three copies pass through it. |
| The entire read matches A, B and C equally well. | Keep it shared. It counts as one read. |
| A longer read spans the split and continues along a route recorded only in B. | This supports B locally among the copies tested. Check other matches, sequencing errors and any repeated locations. |

**For linear references.** [Map Reads](../04-alignments/01-mapping-reads-to-a-reference.md) runs sequence mappers such as minimap2. If the provider also supplies the exact path sequences, you can compare reads against one FASTA containing all the copies together. Give every fragment a separate name and keep a key to its sample and copy. Keep secondary alignments to inspect alternatives. A mapper may still omit some ties or pick one tied match as primary. The resulting alignments appear on the sequence reference.

A read matching a single copy in a panel could also match an unrepresented copy or a sequence elsewhere in the genome. One short interval cannot establish a whole MHC type. For real samples, check independent reads at several informative positions and consider paired reads together.

## Next

Try the [human chromosome 6 exercise](../appendices/file-formats.md#pangenome-explorer-local-preview) or [explore GFA graphs, gene families and multisample VCFs](04-other-formats.md). **Help > Pangenome Explorer Guide** gives a reminder in the app.
