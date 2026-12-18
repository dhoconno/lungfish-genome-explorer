# Pangenome Explorer Guide

Open a project and choose **File > Import Pangenome…**. Select the imported pangenome in the project sidebar. A sequence graph connects stretches of DNA called segments. A walk records the segments a path visits and the direction it takes through each one. A visit is one pass through a segment. A path that passes twice counts twice, even before you map any reads.

## Go to a position in a GBZ graph

Choose the reference and contig beside the search field. Enter a base or a range and press Return. Positions start at 1. On a graph with GRCh38, try **chr6:29943003**. Changing references changes the coordinate system.

Use **Back** and **Forward** to revisit selections. Choose the house button to return to the suggested region.

## Find a gene, transcript or exon

If the pangenome includes annotations, LGE loads the matching assembly’s tracks automatically. Use the arrow beside **Annotations** to check the source or choose another annotated .lungfishref bundle from this project. If prompted, confirm only after checking that the assembly and coordinates agree. Lungfish does not convert positions between assemblies.

Enter a feature name in the position field and choose **Go**. For example, try **HLA-A** with an annotated human reference. In the annotation drawer, select a row to visit that feature. Check its type, strand and coordinates in the inspector. Several records can share a name.

To narrow the results, enter **type=exon** in the drawer. For an exact GFF3 ID, use **feature_id=ID** and replace ID with the full identifier, preserving case and any version suffix.

Choose **Flanking paths** to inspect visits to the bases immediately outside the feature. The span includes gaps between annotation blocks. **Direct join** means zero bases lie between those flanks. A missing flank alone cannot establish a deletion, and a spanning walk cannot establish gene function.

## Zoom and read the Subway map

Click to inspect a base and drag to move along the reference. Pinch, hold Option while scrolling, or use the slider and plus and minus controls to zoom. For an exact width, enter the number of bases beside the slider and press Return. Zoom in to one base or choose **Fit map** to see the whole contig.

At 100 kb or less, eligible GBZ graphs can show a cohort. Other graphs show **Sampled paths** when available. Wider windows and windows crossing reference gaps show reference density only.

Bends mark differences between shared segments in reference order. Nearby bends can merge on screen. Their positions and widths are schematic. The map cannot establish a base alignment or allele frequency.

## Compare haplotypes across a region

Choose **Compare** for a window of up to 100 kb within one reference fragment. Every sample in the GBZ must be a declared reference. The graph must have 2–64 haplotypes including the reference, 2–256 paths and at most 40 million oriented visits. Each sample and phase combination counts once. The largest and smallest node IDs must differ by less than two million. Additional search limits apply.

Use **Find haplotype** to select a row. Pin up to two rows to keep them beside the reference while you scroll. Each column compares walks between two shared segments called boundaries. Numbers identify different routes only within one column. They do not rank the differences.

Select a block to see its positions and compare the number of bases on a different path with the number on the reference. Both counts exclude the boundary segments. Two routes can have the same length and still visit different segments.

**↷ Skips** means the path goes directly between the boundaries with zero intervening bases while the reference has sequence between them. A skip can fit inside one block or cross several.

**≠ Other route** means the path has intervening sequence but lacks one or more internal boundaries. A purple span compares the two outer boundaries across several blocks. The lengths apply to that whole span. The individual blocks inside it remain unresolved.

**↶ Reversed** flags an unexpected direction or a disagreement between boundary orientations. **↗ Check placement** flags an unclear direction, a distant position or an unexpected order. Inspect the fragment coordinates before interpreting either mark. Neither mark alone establishes a rearrangement.

**× Repeated boundary** means a boundary occurs more than once on this haplotype, possibly on another fragment. **· Unresolved** means there is too little evidence to compare the walks. Blank edges lack shared boundaries. **Limited** means the search may be incomplete. Missing evidence cannot establish a deletion.

Zoom in if marks are too narrow to read. If there are too few shared boundaries, zoom out within 100 kb or choose **Subway map** to trace individual paths.

## Check for identical DNA

Select a position on a supported GBZ graph. In **Selected Item**, expand **Local DNA groups**. Choose a reference window size and click **Compare DNA**. Each group contains chromosome copies with identical DNA between the two landmarks used for that comparison. Check the reported interval before comparing results.

Try a second window size at the same position. Two copies that matched in the first window may differ in the extra sequence. Group numbers apply to the current comparison only. **Could not compare** means LGE could not establish a comparison for that copy. It tells you nothing about whether the DNA matches.

## Map reads to a GBZ graph

Mapping uses the entire imported graph, regardless of zoom. For exome or genome reads, use a whole-genome graph so that similar sequences elsewhere can compete. Import the reads into the project first. Select the FASTQ reads in the project sidebar and choose **Tools > Mapping > Map Reads to Pangenome…**. You need a writable project and the **Pangenomics** pack with vg Giraffe from **Tools > Plugin Manager…**. Choose the imported GBZ under **Reference**, check **Read type** and choose **Run**. Follow progress in **Operations**. Select the graph under **Imports** and choose **Read Mapping** to see the results. LGE saves them in the project's Analyses folder, in a folder starting with Pangenome-. Choose **Graph** to return to the graph.

Three things are counted differently. A recorded path is one chromosome copy's route through the graph, and it can pass the same segment twice. A read is a sequenced end of a fragment. A pair contributes two read ends. Each end has one primary record, mapped or unmapped. The path counts leave out secondary alignments. A chromosome copy is one sample and copy number, such as **Birch · copy 0**, never a gene copy. Picture a segment that Atlas's path passes once and Birch's path passes twice. That is three passes, which other sections call "visits", from two copies. If 30 of your reads align across it, you get 30 alignments and still two copies.

The counts sort primary alignments by which recorded paths they fit. They do not say which chromosome a read came from. **Match one copy's path** does not show that the sequence is unique to that copy, that the read was placed correctly or which alleles the sample carries. **Match several copies' paths** leaves those copies tied, even at high mapping quality. **No complete matching path** does not mean a new haplotype or an error.

In **Chromosome copies**, an alignment that matches several copies appears in each of their rows. Never add up **This and other copies**. VoiceOver reads each row as one sentence, and its second number counts alignments, not copies. Real reads contain errors, so treat each count as a place to look.

## Compare a feature across the cohort

Select a feature in **Annotations**. Use **Grouped** for an overview or **All** to see individual lanes. The reference stays visible. When the selected gene has candidate annotations, choose Feature for the local grouping or Across genes for candidates shared by all labelled genes in each assembly’s graph fragments. Conflicting means no candidate fits every label. Check individual annotations before interpreting a possible recombinant.

Feature groups use annotation evidence for the selected feature. For names with an allele suffix, Lungfish matches the part before the asterisk. For example, `GENE1*02` matches `GENE1`. Group labels use inferred hints when available and observed annotation labels otherwise.

Each lane shows the main chain of shared segments in order along one recorded fragment. Look for the selected feature and any detours. Check the additional fragments listed for that lane. Blank stretches can reflect clipping or uncertain placement. A path may visit a segment more than once.

If several annotations match, inspect their locations for evidence of duplication. The count describes annotation records. It cannot establish copy number or genotype. A gene can be present even when no annotation matches.

On the cohort map, **Bypass** means one fragment connects the flanks without visiting any segment of the selected feature. It can follow another route between them. This observation alone cannot establish a deletion.

## Compare sampled paths

The map shows the reference and up to five example walks that cross both endpoint segments in the matching orientations. Moving the endpoints can change which walks qualify. Select a walk name to highlight its line.

When you zoom in, the map may trace a wider interval to include paths that skip the focus. Check the context length before comparing base counts. The labels count bases along each walk across the traced interval.

## Inspect a branch

Choose **Local stops** to follow recorded steps around the selected segment. A split marks different recorded next steps. In **Routes**, select a row to compare it with the pinned path. Choose **Follow example** to pin its representative. **Graph details** shows local links. These views stay local even when the Subway map spans a whole contig.

Use **Find sample** in the local inspector to search visits in either direction. An opposite direction alone cannot establish an inversion. Visit counts include repeats and reference paths. Haplotype counts exclude references, and a haplotype can take several routes. A path that bypasses the focus may be missing from these results.

## Compare gene families

Open an imported Rtab table and choose a minimum core frequency. A family present in three of four samples with known results meets a 75% threshold. Missing results stay separate from absences.

Choose **Save View** to keep the current filters, pins and threshold in the project. Choose **View > Reset View** to return to the last saved settings. If you have never saved a view, this restores the initial settings.

## View individual graph alignments

Open the graph and choose **Read Mapping > Alignments**. The guide supplies the coordinates. Choose **Find reads** to jump to coverage, drag to pan and pinch or Option-scroll to zoom. Only portions on guide segments appear. A gap may be an alternate route. Dashed repeat placements are omitted from depth and haplotype counts.

Select a read to highlight every copy whose path fits the entire aligned route. Click a haplotype row to filter or choose **Follow read** to see it on another indexed guide. Check **Selected Item** for mapping quality and matching paths. Each read end counts once in depth at each base it covers. Shared matches do not identify the source chromosome.

The track above the ruler shows features from the active guide’s embedded annotations or a matching project reference. Click a feature to inspect it or choose **Annotations** to search and filter. Use the arrow beside **Annotations** to check the source. **Follow read** switches to the new guide’s own annotations. A blank track does not establish that a gene is absent.
