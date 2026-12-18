---
title: File Formats
chapter_id: appendices/file-formats
audience: analyst
prereqs: []
estimated_reading_min: 46
task: Look up the structure and conventions of any file format Lungfish Genome Explorer reads or writes.
tags: [reference, file-formats, fasta, fastq, bam, vcf, gff3, lungfishref, bundles, rnaseq, plan-folder]
tools: [samtools, bcftools]
entry_points: []
shots: []
illustrations: []
glossary_refs: [bam, bcf, bed, coordinate, demo-project, design-reference, primer-analysis-bundle, bgzip, bundle, checksum, csi, csv, fai, fasta, fastq, gff, msa, newick, primer-scheme, provenance-sidecar, reference-bundle, run-bundle, tabix, tsv, vcf, virtual-bundle, workflow-bundle, bedgraph, bigbed, bigwig, cram, embl, format-registry, genbank, gtf, oci-layout, sam, two-bit, assembler, byte-offset, camel-case, classifier, contig, cz-id, ena, fixture, gc-content, half-open, haplotype, json, materialization, metabarcoding, n50, nextflow, ont, paired-end, pha4ge, phase, phred-score, primer-pool, repeat-masking, rooting, samtools, snake-case, spliced-feature, sra, stderr, table-drawer, tarball, twelve-s, variable-site, xlsx, zero-based, selenocysteine, count-matrix, umi, counting-route, reference-set, matrix-market, cell-map, embedding, pseudobulk, plan-folder, linux, htcondor, run-record, adopt, operations-panel, hidden-file]
features_refs: [explore.pangenome, bundle.inspect, viewport.rnaseq-result, rnaseq.export, import.fastq-linux-plan, import.rnaseq-plan]
fixtures_refs: [hbb-gene, hg002-chr20, primate-mito]
brand_reviewed: false
lead_approved: false
---

## What it is

Lungfish Genome Explorer (LGE) works with two kinds of file. The first kind is the standard bioinformatics formats that every genomics tool understands, such as FASTA for sequences and BAM for alignments, each defined in its own section below. The second kind is LGE's own bundle formats, which are ordinary folders. macOS shows the reference, multiple sequence alignment, tree, primer analysis, and MHC reference kinds as a single icon, and double-clicking one opens it in LGE rather than a folder window. The other kinds LGE writes look like normal folders in the Finder, and in every kind the files inside are ordinary files. A text editor shows most files, such as FASTA and JSON, while binary ones such as BAM and `.xlsx` need a program built for them, which [Sharing and inspecting bundles](#sharing-and-inspecting-bundles) names.

This appendix covers the structure of every file and bundle format LGE reads or writes, and nothing else. Read one section at a time. Each says what one format holds, what LGE does with it, and how to look inside it.

Two ideas recur throughout. An index is a small companion file that lets a program jump straight to one position in a large file instead of reading the whole thing from the start, and LGE writes one beside almost every data file it produces. A manifest is a small text file inside a bundle that describes what the bundle holds, and reading it is how you learn what a bundle actually contains rather than guessing from the folder name.

The examples come from the manual's practice data and from two [demo projects](../../GLOSSARY.md#demo-project), which [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains how to download. Human Mapping and Variants (with results) supplies the mapping result, its alignment [track](../../GLOSSARY.md#track), meaning one BAM file drawn under a reference sequence, and its variant tracks. Genes and Sequences supplies the HBB record and, once you have run [Aligning Sequences](../02-sequences/04-aligning-sequences.md) and [Building Trees](../02-sequences/05-building-trees.md) in it, the alignment and tree bundles. Every line quoted here was read off disk rather than invented.

## Pangenome Explorer {#pangenome-explorer-local-preview}

New to graphs? Start with [the MCM MHC and a practice graph](../12-pangenomes/01-first-comparison.md). For other files, try [three short exercises](../12-pangenomes/04-other-formats.md). The examples below include human chromosome 6.

Open a project you can write to. Choose **File > Import Pangenome…** (⌥⇧⌘P), select one graph, gene family table, multisample VCF or pangenome bundle and click **Import**. LGE checks the input and creates a new `.lungfishpan` bundle under **Imports** in the project sidebar. If the name is already in use, LGE adds a number. The source stays unchanged.

You can also drop a GBZ, GFA or Rtab file on the project sidebar. Follow the import in **Operations**, where you can cancel it or copy its command. For example, to import a graph from Terminal into an existing project, run `lungfish-cli import pangenome graph.gfa --project Study.lungfish`.

Select the bundle under **Imports** to return to it. The graph, variant list or matrix appears in the center viewer. In the Inspector on the right, **Bundle** shows the source name, size, counts and SHA-256 checksum. **Selected Item** shows the evidence for a graph selection, variant genotypes or the calls and filters for a gene family.

| Input | What opens | Limits |
|---|---|---|
| GBZ v1 and .lungfishpan version 3 | Whole archive with a project index and regional graph viewer | Sampled GBWT v5, named paths, untranslated GBWTGraph v3. Later compressed encodings need conversion. |
| GFA 1.0 and 1.1 | Plain text, gzip or BGZF with segments, oriented links, paths and walks | IUPAC DNA. Unknown bases and unresolved overlaps prevent exact path export. |
| GFA 1.2 and rGFA | Jump display and reported stable intervals | Partial support. A gap interrupts the coordinate axis. A stable tag alone gives no sample identity. |
| Binary Rtab | Plain tab-separated table headed by Gene followed by distinct sample names | Use 1 for present, 0 for absent and NA, a dot or an empty field for missing. Counts and member lists need a separate reader. |
| Sorted multisample VCF 4.x | One-based reference positions, alleles, filters and sample genotypes | Plain text or BGZF. Use the pangenome import menu for ordinary .vcf files. |
| .lungfishpan version 2 | A copy of the VCF and a compact position index | Experimental. The position and sample filters are temporary. |
| .lungfishpan version 1 | A project folder bundle with the complete original data and view settings | LGE verifies checksums and rebuilds indexes on open. Import an earlier single-file .lungfishpan to create a new bundle. |
| GFA2, GAF, ODGI and aligned annotation tracks | No direct support here | Use an independently checked GFA 1 export for a sequence graph. Alignments alone do not define a graph. |

GFA and matrix snapshots have a 512 MiB input limit. Expanded graphs must fit 384 MiB, 1.5 million segments, 2.5 million links, 6 million steps and 200,000 path or walk records. Keep individual lines within 64 MiB. Binary Rtab files must fit 128 MiB, one million rows and 20,000 samples. Start with a region or a sample subset when a file exceeds these limits. Link and jump tags remain in the original file.

### Explore a whole-genome GBZ

The experimental reader accepts GBZ v1 with named bidirectional sampled GBWT v5 paths, metadata v2 and untranslated GBWTGraph v3. Ask the provider for absolute zero-based fragment offsets and nonoverlapping fragments. Standalone GBWT and externally compressed archives need conversion.

Import the .gbz file into a writable project. Allow enough space for another copy of the archive and a small index. Choose the imported graph under **Imports**. The opening view suggests a nearby split when possible.

1. Choose the reference and contig at the top of the viewer. Paste a position or an inclusive range. Ranges wider than 5,000 bases set the overview. The detailed graph opens at the midpoint. For the public HPRC v2.1 graph, try **GRCh38** and `chr6:29,943,003`. The bracketed letter is the base at your position. The step may start earlier.
2. Choose **Next split** to move to a segment with multiple outgoing connections. Use **Back** to restore the prior window and selection. The overview jumps farther. The arrows beside **Detail** pan the local ruler and its width control changes the window. The clock lists recent locations and the house returns to the suggested region. Dense regions may open at 100 bp. For a gap, choose a nearby recorded base.
3. Choose **Local stops**. At the chromosome 6 example, the shared segment starts with G and ends at 29,943,023. The choices at 29,943,024 are **C** with 356 visits and **A** with 108. Select **A**. Checkmarks identify two routes, with 105 and 3 visits. **Selected Item** reports 107 distinct non-reference haplotypes and one matching reference. Use **Find sample** to look up a name, or **Show all branches** to remove the filter.
4. Try **CHM13** chromosome 6 at 29,806,930. The same oriented segment begins there. Changing references does not translate coordinates.

#### Find a gene or feature in a pangenome

Keep an annotated `.lungfishref` bundle in the same project as your indexed GBZ. Choose the matching assembly in the graph. If several bundles match, use the arrow beside **Annotations** to choose one. For a reference without an assembly label, verify the coordinates before confirming. The viewer does not convert coordinates between assemblies.

1. Choose **Sequence → Go to Feature…** or open **Annotations**. Type a name, filter by any available feature type, and select a row to center the graph. The same search field, type filters and sortable columns appear on a single reference. The source annotations stay read-only here.
2. On an annotated GRCh38 reference with GENCODE v49, try `HLA-A`, `HLA-A type=exon`, or `feature_id=ENST00000376809.10`. The last query matches the exact case-sensitive ID attribute. Use **Go to Gene…** for a shortcut that prefers the gene record.
3. Click a feature in the navigator to select it in place. The Inspector shows its type, strand, genomic span and stored attributes. Double-click a single feature for details. Click empty track space to clear the selection. At wider scales the overview summarizes genes. Zoom in to see other feature types.
4. Choose **Flanking paths** to trace visits between the two bases just outside the selected genomic span. For multipart features this span includes intervening sequence. **Show graph** returns to the local graph.

A path can visit a flank more than once. A row with one flank means a partner could not be identified. Paths touching neither flank are invisible to this query. A traversal alone cannot establish presence, absence or function.

### Move from a chromosome to a local graph

**Overview** starts with the whole reference. Drag or scroll to pan. Click a point to inspect the graph there. Pinch or Option-scroll to zoom around the pointer. Use the magnifying glasses to zoom around the selected base, or choose a width such as **100 kb**, **25 kb** or **1 bp** from the overview menu. **Fit** restores the full reference. If you pan away, **Show selected base** brings the selection back into view. Try GRCh38 `chr6:29,443,003-30,443,003` to frame 1,000,001 bases.

Use the bin menu to compare neighboring intervals. Choose **25 kb bins** or **100 kb bins**. The overview opens up to eight bins around the selection. For example, the first two 25 kb bins cover 1–25,000 and 25,001–50,000. Their boundaries stay fixed as you pan. Each visible bar includes the entire bin within the reference extent, even at the edge of the screen. Hover over a bar for its interval and split count when exact data are available. Zoom in closer than two bins to see finer detail. Choose **Auto bins** for a continuous plot.

The baseline marks recorded reference sequence. Gaps can be narrower than a pixel. Recorded sequence can include unknown bases. Read the label under the plot to understand what the bars show.

- **Estimated segments/kb** uses the index, which marks every 512th reference step. A taller bar means shorter segments on average. A short recording or the end of a fragment may have a baseline without an estimate.
- **Splits** counts reference positions where a segment has at least two recorded next segments. The position is the last base before the choice. The same segment can occur at several positions. This direct count is available for intervals up to 1 Mb including complete edge bins, subject to the graph reader's work limit. Bar heights use a logarithmic scale per recorded kilobase.

Neither measure establishes a variant count, haplotype frequency or sequence quality.

**Detail** loads the local graph for up to 5,000 reference bases. Drag or scroll on its ruler to pan. A gesture previews coordinates before loading a new graph. At very high magnification the overview shows individual reference letters while the graph retains nearby context. Use **Back** to restore a previous zoom level, selected path or branch. In very dense regions LGE can retry at 100 bp and then 1 bp. A notice gives the actual and requested widths.

### Compare many haplotypes

Use a continuous reference stretch up to 100 kb. The index needs every sample declared a reference, 2 to 64 sample and phase pairs, 2 to 256 archive paths, at most 40 million oriented visits and a node identifier span up to two million. Other resource limits can apply. **Subway map** also works on larger graphs.

On eligible GBZ collections, [Compare](../12-pangenomes/01-first-comparison.md) shows one row per sample and phase. Use the width field beside **bp** to compare up to 100 kb at a time. The following human example uses the local route table, which also works on larger collections.

Choose **Routes** for a sortable list of local paths. For a repeat-rich example in the public HPRC project, choose CHM13 and enter `chr2:90,038,523`. The viewer narrows the requested 1 kb to 100 bp. Sort by **Visits** or **Haplotypes**, filter by the next branch, or select a row to compare the example against the recording you follow. The filter applies only to the table. The inspector continues to describe your selection in the graph.

Each row groups identical walks over the displayed steps. L1 to L6 identify routes in **Local stops**. **Follow** can bring another route onto the map. Counts include both orientations. One haplotype label can appear on multiple rows, so use the inspector for distinct totals. Read the grid outward from the shaded center. A dot matches the path you follow. A highlighted letter or ≠ marks a different stop. A dash means that at least one path has no stop to compare. The comparison uses step offsets. An insertion can shift all later comparisons. The underlines cannot be interpreted as base substitutions or an alignment. A message reports visits outside the table if the grouping limit is reached.

#### Zoom the GBZ subway map

Drag to pan. Pinch or Option-scroll to zoom around the pointer. The slider runs from a whole contig to a single base. **Fit map** returns to the full contig. Click a position to inspect the reference. For a 25 kb example in HPRC, enter `chr6:29,931,701-29,956,700` on GRCh38. **25 kb bins** compares several neighboring windows, while **View 25 kb** sets the entire visible width.

In **Sampled paths**, the top path is the reference. Select a path name to highlight it. Bends show differences in graph steps between ordered, shared segments. Hover over a bend to compare lengths. Nearby bends merge on screen. A detour can be longer than the reference segment it replaces.

Small GBZ collections with every assembly marked as a reference can show the full cohort. In **Grouped**, select a chevron to reveal the group members. **All** lists every sample and phase. Select a name to inspect annotations, exact feature walks and paired window crossings. Select a recorded interval to open it on its own assembly. A group can contain different walks. Candidate groups come from the selected annotation and can change at another gene. A slash separates possible labels. Repeated matching annotations need independent copy-number confirmation.

In **Sampled paths**, up to five other examples span the same boundary segments. Below 1 kb the map crops a wider context and lists lengths for that context. Examples can change with the interval. Paths missing an endpoint, repeating the left anchor or exceeding a read limit can be absent. A straight line cannot rule out variation in other paths. Above 100 kb or across gaps, the map shows reference density. See **Help > Pangenome Explorer Guide**.

### Read local stops

For GBZ choose **Local stops**. For GFA choose **Subway map**.

A pangenome brings DNA from multiple genomes together. On the map, the dot marks your segment. Each stop represents an oriented segment. Read from left to right. Lines sharing a stop share that piece of DNA. A crossing without a stop has no connection. Short sequences show letters and longer segments show lengths. Spacing is schematic and all lines have equal width.

- Select a number or row to trace a route. A line groups identical recorded steps up to five stops on each side of your segment. The example is one recording from that group. **Follow** opens that example. Select a next stop to compare branches or another stop to move along an example. Trace a line first to pick the example at a shared stop.
- At most six lines appear. The total above the list includes visits on omitted routes. Zooming can change the stops available for grouping. Ends can indicate a drawing limit, the loaded region, a gap or a recording boundary. Trace the route to check its edges.
- A visit is one pass through your segment. Visits include repeated passes and references. A haplotype label identifies one genome copy within a sample. The same label may occur on multiple routes, so adding haplotype counts can count a copy twice. Opposite traversals appear as reverse complements. Direction alone does not establish an inversion.
- **Graph details** shows links and individual paths. For GFA with paths, start in **Graph details** and choose **Subway map** to see the recorded routes. A link may exist even if no recorded route follows it.

For GBZ, **Selected Item** counts distinct labels in either direction and lists declared references separately. A change that skips the entire window may be invisible. Missing a branch here cannot establish absence or population frequency. Zoom out to examine both flanks. The graph stays in the project. Locations and history are temporary.

### Inspect variants across samples

Choose **File > Import Pangenome…** for a sorted `.vcf`, `.msVCF` or BGZF equivalent ending in `.gz` or `.bgz`. This leaves the usual linear VCF workflow available. Allow space for the original file and a small index inside the project. A cohort file describes positions on its source reference. It cannot tell you all possible paths through a graph.

Select the imported bundle. Choose the contig and enter a starting position, or enter both together, for example `chr6:29940001` on a file that uses chr6. Click **Go**. Window boundaries include both ends. The ticks mark where variants start. A deletion starting before the window can overlap it without appearing. Widen the search to the left to investigate. Check that the assembly and contig spelling match your data.

Select a row to inspect **Selected Item**. **Called** counts samples with a complete genotype. **Nonref** counts those complete calls containing at least one alternate allele. A dash means there are no complete calls. Neither count is an allele frequency. A plus sign flags additional partial calls with an alternate allele. Select **Any alternate allele** to include those calls or **Partial with alternate** to isolate them. For example, `./1` records an alternate allele and one missing allele. In `0|2`, 0 is reference and 2 means the second allele listed under ALT. A vertical bar indicates phasing, while a slash leaves phase unspecified. A phase set belongs to a sample. Avoid inferring continuity across samples, contigs or phase sets.

A large window shows up to 500 records at a time, fewer for very wide cohorts. Follow the continuation prompt or narrow the window. Records with the same start can exceed one page. Refer to the original file when the viewer indicates a limit. Sparse spVCF, BCF and encrypted DRAGEN reference files require different readers.

### Check a branch

Choose **Find in Graph** to search by path, mapped sample or segment. Choose **Go to Position** for a known one-based coordinate. Enter an exact contig or path name followed by a colon and a position. Pick the assembly and visit you want. A number alone searches the current path. A walk with a known start uses the contig coordinate, including its offset. A path without that information uses its local bases. A stable segment interval identifies its own coordinate system. **Reverse View** reverses the display and complements the bases. Source step numbers stay fixed.

Choose an outgoing branch. Read the number of records beside its endpoint, then look in **Selected Item** for distinct mapped samples and haplotypes. A single sample can contribute multiple paths, and a repeated segment may lead down different branches in the same record. In the test graph `vg.gfa`, two of four records go from **2+** to **3+**. Only one of those records identifies a sample. Select a step in a row to follow that visit.

Expand **Compare alternatives** at the split. The direct route from **2+** to **4+** has zero intervening bases. The anchor passes through **3+**, which contributes two bases. Choose an alternative in the list to make it the new anchor. The comparison considers the specific visits shown in the rows. It checks up to 64 following steps, stops at gaps and leaves a repeated or reordered join unresolved. An off-screen visit can have a different continuation.

Choose **Find in Graph** and then **Components…**. Select **Without recorded paths** to find disconnected regions. Components use links in either orientation and exclude jumps. Use **Segments** to find an isolated node. A graph with no recorded paths opens there. The drawing shows possible connections and has no distance scale. Directional branch totals include distinct labels with a next step at this segment in that direction. Ends and jumps are excluded. Reverse-complement support is shown separately. The Inspector counts GFA RS reference labels separately from other mapped samples. Undeclared references cannot be identified automatically. Counts describe this file and cannot establish population frequency, genotype or ancestry. Only use **Map Samples…** when you know the P names encode sample, numeric haplotype and contig in that order.

### Compare families

Import a binary Rtab. In the center table a checkmark means present, a minus sign means absent and a question mark means missing. Select a row and open **Selected Item** to see present, absent and missing calls. Use **Find sample** above the table to locate a column without changing the counts. Use **Limit comparison** in the Inspector to restrict the denominator deliberately. Set **Core** to 75% to include a family found in three of four called samples. The threshold includes equality. The numerator counts present calls and the denominator counts called samples after filtering. A row with no calls never qualifies. Click a sample heading to pin it, then select **Pinned only** to restrict the denominator. Samples appear in name order with pins first. The missing count includes active samples on other pages. Sorting by frequency keeps the family names with their calls. A family can contain several genes. Binary presence gives no copy number.

### Keep a result

For indexed GBZ, record the reference, contig, interval and source checksum. Keep the complete bundle with its index. The GBZ viewer has no direct export or saved views.

For GFA graphs and family tables, choose **Save View** to keep a graph selection and sample mapping or the matrix filters, pins, sort order and threshold. Adding or removing a graph bookmark saves the current view too. Otherwise changes are temporary. In a read-only project you can explore existing bundles but cannot save a view.

The bundle contains `manifest.json`, `dataset.pan` and an import record named `.lungfish-provenance.json` that can include local file paths. For GFA and Rtab, `dataset.pan` holds the original bytes together with the initial session. For GBZ and multisample VCF, it holds the input file itself. If the source is on a separate drive, you can disconnect that drive after import. LGE saves later view changes in `.viewstate.json` and checks the source checksum before applying them. To use the data and saved view in a second project, import the entire bundle there. It includes all samples, even when a filter hides some of them.

For GFA graphs and family tables, use **Export** to write the oriented segment, the complete anchor sequence where known, complete matching paths once per record and matching visits as TSV in the displayed direction, a local SVG diagram or the filtered matrix. A branch can differ from the anchor path. Check the visit list before exporting an anchor. TSV columns give one-based source steps and zero-based fragment offsets. Open labels as plain text in spreadsheet software. **Original File…** retrieves the exact input including compression and comments.

Choose a destination outside the source bundle. Each export includes a companion `.lungfish-provenance.json` file with the source, checksum and settings. Check both files for identifying labels and paths before sharing.

## Before you type anything

Most of this appendix inspects files with commands typed into Terminal, which [Before you type anything](cli-reference.md#before-you-type-anything) shows how to open and move into a folder. The `lungfish-cli` program ships inside LGE, and [Finding the program](cli-reference.md#finding-the-program) shows how to run it.

Two of the programs used here are not `lungfish-cli`. Samtools reads alignment files and bcftools reads variant files. LGE installs both with the [Required Setup pack](../../GLOSSARY.md#required-setup-pack), the Third-Party Tools card of the Welcome window, so typing either bare name at a fresh prompt may find nothing. The block below sets their full paths for the Stable app, `Lungfish.app`, which keeps its tools under `~/.lungfish-stable`, where `~` is your home folder. The Preview app, `Lungfish Preview.app`, uses `~/.lungfish` instead, as [Where LGE keeps its tools](../01-foundations/06-the-lungfish-project.md#where-lge-keeps-its-tools) explains, so change `.lungfish-stable` to `.lungfish` in its first line. Run the block once in each Terminal window, and later blocks call the programs as `$SAMTOOLS` and `$BCFTOOLS`.

```bash
TOOLS="$HOME/.lungfish-stable/conda/envs"
SAMTOOLS="$TOOLS/samtools/bin/samtools"
BCFTOOLS="$TOOLS/bcftools/bin/bcftools"
```

Each command block sets `PROJECT` to one demo project's folder first, following [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block). A reader who works entirely in the window can skip every code block without losing anything.

## The format registry

LGE keeps an internal catalog of the formats it recognizes, called the format registry. Each entry names the format and lists the filename extensions that identify it. Each entry also says whether LGE can read the format and whether LGE can write it, and assigns a category. The category decides how a file of that format is grouped in the sidebar. The categories are sequence, annotation, variant, alignment, coverage, and index, plus two more for the documents and images that ride along as attachments.

A format LGE can read is one it can open and display. A format LGE can write is one LGE's own code produces directly. Many results are written by an outside tool such as samtools instead, so a format can be central to your work and still show No in the write column. BAM is the clearest case, since LGE's own code never writes a BAM, and the BAMs it shows were written by samtools or by the program that made your file.

Two entries in the registry are detection only. LGE recognizes a BigWig or a BigBed file by its extension, or by its contents when the extension is missing, and labels it correctly in the interface, but it has no reader for either, so it cannot draw their contents. Seeing a BigWig track means converting it to bedGraph first with the UCSC `bigWigToBedGraph` utility, which you download from the [UCSC binary utilities directory](http://hgdownload.gi.ucsc.edu/admin/exe/) and which prints its usage when you run it with no arguments.

| Format | Extensions | Category | LGE reads | LGE writes |
|---|---|---|---|---|
| FASTA | `.fa`, `.fasta`, `.fna`, `.faa`, `.ffn`, `.frn`, `.fas` | Sequence | Yes | Yes |
| FASTQ | `.fq`, `.fastq` | Sequence | Yes | Yes |
| GenBank | `.gb`, `.gbk`, `.genbank`, `.gbff` | Sequence | Yes | Yes |
| GFF3 | `.gff`, `.gff3` | Annotation | Yes | Yes |
| GTF | `.gtf` | Annotation | Yes | No |
| BED | `.bed` | Annotation | Yes | Yes |
| VCF | `.vcf` | Variant | Yes | Yes |
| BCF | `.bcf` | Variant | Yes | No |
| SAM | `.sam` | Alignment | Yes | Yes |
| BAM | `.bam` | Alignment | Yes | No |
| CRAM | `.cram` | Alignment | Yes | No |
| BigWig | `.bw`, `.bigwig` | Coverage | Detection only | No |
| BigBed | `.bb`, `.bigbed` | Coverage | Detection only | No |
| bedGraph | `.bedgraph`, `.bg` | Coverage | Yes | Yes |
| FASTA index | `.fai` | Index | Yes | No |
| BAM index | `.bai` | Index | Yes | No |
| PDF | `.pdf` | Document | No | No |
| Plain text | `.txt`, `.text` | Document | No | No |
| Markdown | `.md`, `.markdown` | Document | No | No |
| CSV | `.csv` | Document | No | No |
| TSV | `.tsv` | Document | No | No |
| PNG | `.png` | Image | No | No |
| JPEG | `.jpg`, `.jpeg` | Image | No | No |
| TIFF | `.tiff`, `.tif` | Image | No | No |
| SVG | `.svg` | Image | No | No |

Text files that macOS cannot preview, such as [Nextflow](../../GLOSSARY.md#nextflow) `.nf` and `nextflow.config`, [Snakemake](../../GLOSSARY.md#snakemake) `.smk` and `Snakefile`, `.R` scripts, [YAML](../../GLOSSARY.md#yaml) and TOML settings files, and small extension-less text files, show in the [viewport](../../GLOSSARY.md#viewport) as read-only plain text. Files over 2 MB show their first 2 MB.

FASTA's seven extensions differ only in what the file holds. `.faa` holds protein sequence and the other six hold nucleotide sequence, and LGE treats all seven the same way.

The document and image rows read No in both columns because LGE identifies those files so it can label an attachment or an export, not so it can open them. A PDF you attach to a sample stays a PDF that the macOS Preview app opens.

Four more formats are known to the registry by name only, with no row in the table above. The practical effect is that LGE can name the file type when it sees one but cannot open it as a track. They are EMBL (`.embl`), the European counterpart to GenBank, 2bit (`.2bit`), a packed binary sequence format from the UCSC genome browser, and the two index formats CSI (`.csi`) and tabix (`.tbi`), described under the alignment and variant sections below. EMBL is the one of the four you can actually get into the app, because `lungfish-cli import fasta` accepts an EMBL file.

## Standard sequence formats

Every code block in this section shows lines as they sit in the file, and a block shortened at the right edge says so in the sentence introducing it.

<a href="https://www.ncbi.nlm.nih.gov/genbank/fastaformat/" target="_blank" rel="noopener noreferrer">FASTA</a> is the plainest sequence format there is. A record starts with a line beginning `>`, which holds a name and an optional description, and the sequence follows on the lines after it. Here are the first three lines of the human chromosome 20 slice from the `hg002-chr20` [fixture](../../GLOSSARY.md#fixture), one of the manual's practice data sets. HG002 is a widely used reference human sample whose genome has been sequenced many times over, and the name `chr20_10.0-10.5Mb` was chosen by whoever cut the slice to record that it covers positions 10.0 to 10.5 megabases of chromosome 20.

```fasta
>chr20_10.0-10.5Mb
GAACAAGTTCCAGAAGATAGCTAGAGGATGGGAGCACATGAAGAGCAGAT
CACAACCATCCCTGGGgagcccagcctggaccagctacagccacccgtct
```

Lowercase bases are normal and need no action from you. They mark repeat-masked regions, meaning stretches a repeat-finding program flagged as repetitive, and they carry the same meaning as their uppercase equivalents when a tool reads the sequence. LGE's [sequence viewport](../../GLOSSARY.md#sequence-viewport) draws them like any other base rather than marking them out.

A <a href="https://www.htslib.org/doc/faidx.html" target="_blank" rel="noopener noreferrer">FASTA index</a>, extension `.fai`, is a plain-text table that lets a program fetch one region without reading the file from the start. The whole index for that half-megabase slice is a single line.

```text
chr20_10.0-10.5Mb	500001	19	50	51
```

The line is the sequence name followed by four numbers. They are its length in bases, the byte offset at which its sequence starts, the number of bases per line, and the number of bytes per line including the line ending. A byte offset is a count of characters from the very start of the file, so 19 here means the sequence begins at the twentieth character, just past the name line.

LGE writes a `.fai` for you whenever it imports a FASTA, so importing a reference never leaves you needing to make one. To make one by hand, run `samtools faidx` from the folder holding the FASTA.

```bash
"$SAMTOOLS" faidx GRCh38.chr20.10.0-10.5Mb.fasta
```

[FASTQ](../../GLOSSARY.md#fastq) stores each read as four lines, a name, the bases, a separator, and one quality character per base. A [Phred score](../../GLOSSARY.md#phred-score) is a per-base quality on a logarithmic scale, where 20 means one wrong base in a hundred and 30 means one in a thousand. Here is the first read of `HG002.chr20.10.0-10.5Mb_R1.fastq.gz`, the file of first reads (R1) of each pair, shortened at the right edge. The read name is generated by the sequencing instrument, and its seven colon-separated fields record the instrument, the run, the [flow cell](../../GLOSSARY.md#flow-cell), the lane, the tile, and the x and y position of the read, as [The four-line FASTQ record](../01-foundations/02-sequencing-reads.md#the-four-line-fastq-record) tabulates.

```fastq
@D00360:94:H2YT5BCXX:1:1101:1503:41403
GCTGGGATTACAGGCATGAGCCACCGCCCAGCCATTTCTGTTTTTTTAGATGTAGTCCTGCTTTATTGCCCA
+
0<0DD=1<DGHHE@?FFC?@CGCDGDHE<E1DG11<1<<1<11D1<E1CEC@D11D1<D@1@1D1<1<<11<
```

Reading those characters by eye is not expected of anyone. LGE plots them in the FASTQ viewport, which [Quality Control for Reads](../03-reads/03-quality-control.md#reading-the-results) reads card by card.

<a href="https://www.ncbi.nlm.nih.gov/genbank/samplerecord/" target="_blank" rel="noopener noreferrer">GenBank</a> is a richer sequence format that carries annotations and curator notes alongside the bases. LGE reads GenBank on import and converts each record into a FASTA plus a GFF3 annotation track, keeping the original record in a small database inside the bundle so nothing is lost. A GenBank file that LGE writes, such as one from the sidebar's **Export Sequences…**, keeps the key and location each imported feature arrived with, unless you have changed the feature since. The key is the feature's type word, such as `CDS`, and a `<` or `>` in a location marks a feature that runs past the start or end of the record. It leaves out the `_lf_` attributes LGE keeps for its own use, described under the annotation formats below.

The `import fasta` command accepts a compressed input directly and recognizes five compression suffixes, which are `.gz`, `.bgz`, `.bz2`, `.xz`, and `.zst`. All five are ordinary compression formats and LGE handles them the same way, with `.gz` the one you will meet almost every time. You do not have to decompress a reference before importing it.

### How LGE stores U and T

LGE stores every nucleotide sequence with T and treats RNA as a label for the molecule rather than as a separate alphabet. U stands for uracil, the base RNA carries where DNA carries thymine. On import LGE rewrites each U as T, and each u as t, in the files the table names.

| File | Where it comes from |
|---|---|
| A FASTA reference or a GenBank record | **File > Import Center…**, `lungfish-cli import fasta`, or a download from NCBI |
| An alignment | An imported alignment file, or the rows that MAFFT, the program LGE aligns sequences with, returns |
| A [primer scheme](../../GLOSSARY.md#primer-scheme)'s primer FASTA | An imported primer scheme |

Name lines are never changed. Anything that holds a letter found only in proteins, such as E or L, keeps its U, because in a protein U stands for [selenocysteine](../../GLOSSARY.md#selenocysteine), a rare amino acid. FASTQ reads are never rewritten. **View > Show as RNA (U instead of T)** draws U again when you want to read the RNA form, as [Importing and Viewing a Sequence](../02-sequences/01-importing-and-viewing.md#what-it-is) shows.

## Standard annotation formats

An annotation is a labeled region of a genome, such as a gene or an exon. <a href="https://github.com/The-Sequence-Ontology/Specifications/blob/master/gff3.md" target="_blank" rel="noopener noreferrer">GFF3</a> is the annotation format LGE prefers. Every feature line carries nine tab-separated columns. The first five are the sequence name, the source that produced the feature, the feature type, the start coordinate, and the end coordinate. The last four are a score, the strand, a reading-frame phase, and a semicolon-separated list of attributes. Phase says which base of a codon the feature begins on, written as 0, 1, or 2, and a dot everywhere the question does not apply, which is most rows and is safe to ignore.

Here are the first three lines of the annotation track LGE wrote when it imported the HBB gene record, read from `Reference Sequences/NG_000007.3.lungfishref/annotations/imported_annotations.gff3` in the Genes and Sequences demo project. The attribute column of both feature lines is cut in the middle, marked by an ellipsis, because it runs several times the width of this page. Semicolons separate one attribute from the next, so each `name=value` pair between two semicolons is one attribute.

```text
##gff-version 3
NG_000007	.	gene	52070	53062	.	+	.	_lf_raw_genbank_location=52070..53062;db_xref=GeneID:103344929,...;gene=BGLT3;gene_synonym=BGL3%3B%20LINC01083%3B%20lncRNA-BGL3;note=beta%20globin%20locus%20transcript%203
NG_000007	.	ncRNA	52070	53062	.	+	.	_lf_raw_genbank_location=52070..53062;...;gene=BGLT3;gene_synonym=BGL3%3B%20LINC01083%3B%20lncRNA-BGL3;...;product=beta%20globin%20locus%20transcript%203;transcript_id=NR_121648.1
```

Those attribute values are percent-encoded, meaning `%20` stands for a space and `%3B` for a semicolon, because the format reserves those characters as separators. Both codes appear in the `gene_synonym` value above. The `_lf_raw_genbank_location` attribute is LGE's own addition, preserving the original GenBank location string. That matters for a spliced feature, meaning one built from several separate pieces of sequence with the intervening stretches left out, which a single start and a single end cannot record. This particular feature is one unbroken stretch, so its location string is the plain `52070..53062`, and a spliced one would read as a list of ranges instead.

A GFF3 file that LGE writes, from **File > Export > Annotations (GFF3)…** or from `lungfish-cli bundle export-gff3`, puts a dot in the source column, keeps each feature's imported `ID`, and leaves any `_lf_` attributes in place, which another program reads as extra attributes to ignore. A feature that arrived without an `ID` gets one that starts `lungfish-row-`, the same in every export of the bundle. A list attribute such as `Parent=mRNA1,mRNA2`, where `Parent` names the features this one belongs to, keeps its commas as separators, while a comma inside a `Note` is written `%2C`, so each note comes through whole.

GTF is an older relative of GFF3 that uses the same nine columns with a different attribute syntax. LGE reads GTF and converts it, and the registry marks GTF as read only because LGE never writes one back out.

BED is a plain table of genomic intervals, at minimum three columns giving a sequence name, a start, and an end. Its most important job inside LGE is holding primer coordinates in a primer scheme bundle, where the fourth column names the primer, the fifth gives its pool, meaning which of the reaction's primer mixes the primer belongs to, and the sixth gives its strand. Here are the first two rows of `primers.bed` from the QIAseq scheme included with LGE. `MN908947.3` is the SARS-CoV-2 reference genome, which is what a primer scheme for that virus is written against.

```text
MN908947.3	27	51	QIAseq_221_LEFT	1	+
MN908947.3	31	56	QIAseq_221-2_LEFT	1	+
```

The two numbers in each BED row, 27 and 51 in the first one, are where the two coordinate conventions in genomics part company. BED and bedGraph are zero-based and half-open. Zero-based means the first base of a sequence is numbered 0. Half-open means the end number is the first base left out rather than the last base included. GFF3, GTF, and VCF are one-based and inclusive, meaning the first base is numbered 1 and the end number is the last base included.

Work the first BED row above through the conversion. It reads 27 and 51. To get the one-based inclusive start, add 1 to the BED start, so 27 becomes 28. The one-based inclusive end is the BED end unchanged, so 51 stays 51. That primer therefore covers bases 28 through 51, and its length is 51 minus 27, which is 24 bases. Notice that subtracting the two BED numbers gives the length directly, which is the practical reason the format is written that way.

bedGraph is a four-column relative of BED whose fourth column is a numeric value per interval, used for coverage and signal tracks. LGE both reads and writes it.

LGE keeps each file in its own convention on disk and shows you one-based inclusive coordinates everywhere in the window. The names LGE writes itself follow the window, as the table shows. BED and bedGraph files, the `--start` and `--end` options in the table, the values a provenance record labels `0-based half-open`, and the normalized coordinates that a [primer analysis bundle](../../GLOSSARY.md#primer-analysis-bundle) stores count from 0, while every coordinate the window shows counts from 1. [Counting from one and from zero](../02-sequences/03-extracting-and-comparing.md#counting-from-one-and-from-zero) teaches the rule with examples.

| Where the coordinate appears | Convention | Example |
|---|---|---|
| The ruler, Go to Location, the table drawer, the status bar | One-based, inclusive | `NG_000007:70545-72152` |
| GFF3, GTF, and VCF files | One-based, inclusive | the start column of a GFF3 row |
| LGE's extraction headers, which say so in brackets | One-based, inclusive | `>NG_000007:70545-72152 [NG_000007:70545-72152, 1-based] [1608 bp]` |
| LGE's default names for extracted bundles | One-based, inclusive | `NG_000007_70545-72152` |
| LGE's ORF feature names | One-based, inclusive | `ORF_+1_70659_71060` |
| BED and bedGraph files | Zero-based, half-open | `27` and `51` for bases 28 to 51 |
| The `--start` and `--end` of `lungfish-cli sequence annotate-orfs` and `sequence add-annotation` | Zero-based, half-open | `--start 70544 --end 72152` for bases 70545 to 72152 |

So a coordinate you read on screen or in a name LGE wrote can be typed straight into a region box or a VCF query, and a coordinate copied out of a BED file needs 1 added to its start first. An extraction's provenance record keeps the internal count from 0 and labels those values `0-based half-open` beside them. [Sequence utilities](cli-reference.md#sequence-utilities) says which convention each command takes.

## Standard alignment formats

An alignment file records where each sequencing read landed on a reference. SAM is the human-readable text form, BAM is the same information packed into a compressed binary form, and CRAM is a further-compressed form that stores only the differences from the reference. A CRAM therefore cannot be read at all without the exact reference it was written against, down to the version, so keep that FASTA beside it. LGE refuses to open a CRAM whose reference it cannot find rather than opening it with the sequence missing.

LGE reads all three. In the window, importing sorts and indexes a copy inside the bundle, converting a SAM to a BAM with a `.bai` and keeping a CRAM as a CRAM with a `.crai`, the CRAM's index. On the command line, `import bam` pointed at a plain folder instead copies the file as it is, indexing it only when no index sits beside it, and pointed at an existing `.lungfishref` bundle it attaches the file the way the window does. A mapping run inside LGE always ends as a sorted, indexed BAM. Sorted means the records are ordered by position along the reference, which is what makes an index possible at all, since an index is a shortcut into an ordered file. LGE's mapping pipeline runs any tool that emits SAM through `samtools sort` and `samtools index` and then deletes the intermediate text file, so no SAM survives as a result. That is a choice LGE's mapping step makes rather than a limit on format support.

A `.bai` index lets a viewer jump to a region without scanning the file. CSI is the alternative index for a reference sequence longer than the roughly 512-megabase limit a `.bai` can point into. That limit is a property of the index format rather than something to judge your data by, and it matters only for a single chromosome longer than about half a gigabase, which no human chromosome is. LGE writes `.bai` for the BAMs it produces and reads a `.csi` that arrives beside an imported BAM.

The [Inspector](../../GLOSSARY.md#inspector)'s alignment summary shows the same figures the two commands below print, and [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md#reading-the-results) reads them. To get them at a prompt instead, run these two on the `HG002 minimap2` track in the Human Mapping and Variants (with results) demo project. The track lives in the reference bundle inside the mapping result, and its BAM is named `aln_` followed by eight characters LGE generated, which the `aln_*.bam` pattern matches without your typing them, the star standing for those eight characters. The folder name `minimap2-2026-09-25T00-00-00` and the `mapped/` folder belong to this demo project, so use the name your own run shows under `Analyses`, and leave out `mapped/` when your run keeps its BAM directly under `alignments/`, as [The reference bundle](#the-reference-bundle) explains.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants (with results).lungfish"
REF="$PROJECT/Analyses/minimap2-2026-09-25T00-00-00/GRCh38.chr20.10.0-10.5Mb.lungfishref"
"$SAMTOOLS" idxstats "$REF"/alignments/mapped/aln_*.bam
"$SAMTOOLS" flagstat "$REF"/alignments/mapped/aln_*.bam
```

The first prints one line per reference sequence giving the name, its length, the number of mapped reads, and the number of unmapped reads. An unmapped read whose [mate](../../GLOSSARY.md#mate), the other read of its pair, mapped is counted on its mate's row, which is why the 213 unmapped reads below sit on the chromosome row. The final row, whose name is `*`, counts reads with no placement at all.

```text
chr20_10.0-10.5Mb	500001	90990	213
*	0	0	0
```

The second summarizes the whole file. Its first lines on that same BAM read as follows.

```text
91203 + 0 in total (QC-passed reads + QC-failed reads)
91148 + 0 primary
0 + 0 secondary
55 + 0 supplementary
0 + 0 duplicates
```

Each line is written as two numbers joined by a plus sign. The first counts records that passed the instrument's own quality check and the second counts records that failed it, so a trailing `+ 0` means nothing failed. Primary counts one record per read, secondary counts extra places a read also matched, supplementary counts the pieces of a read split across two places, and duplicates counts reads flagged as PCR copies. Here 213 of the 91,203 records are unmapped, so about 99.8 percent mapped. What each category means in practice, and what a good mapping rate looks like, is read in [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md#reading-the-results).

## Standard variant formats

A variant is a position where a sample differs from the reference, and VCF is the format that records one. The header lines begin with `##` and declare the file version, the reference contigs, and the meaning of every field used below. A contig is one continuous stretch of reference sequence, which for a whole human genome means one chromosome and for this fixture means the single slice. The body has one variant per line. Here is the column header and the first rows of the HG002 [benchmark VCF](../../GLOSSARY.md#benchmark-vcf), a published answer key for that sample, from the `hg002-chr20` fixture. The ID, FILTER, and INFO columns hold a database identifier, the filters a row passed or failed, and `KEY=VALUE` facts about the row, as [The eight standard columns](../01-foundations/05-variants-and-vcf.md#the-eight-standard-columns-and-what-may-follow-them) explains. Each data row is cut at the right edge for space, which is why the FORMAT and sample columns the header names do not appear.

```text
##fileformat=VCFv4.2
#CHROM	POS	ID	REF	ALT	QUAL	FILTER	INFO	FORMAT	HG002
chr20_10.0-10.5Mb	2078	.	G	A	50	PASS	platforms=5;platformnames=Illumina,PacBio,10X,CG,Solid
chr20_10.0-10.5Mb	2162	.	A	T	50	PASS	platforms=5;platformnames=Illumina,PacBio,10X,CG,Solid
```

LGE rejects a file written in VCF version 3, which has to be converted with an outside tool such as `bcftools convert` before import. Any 4.x version is accepted. The `##fileformat` line at the top of the file, shown above, is where you read your own file's version.

A large VCF is normally stored bgzip-compressed as `.vcf.gz` with a tabix index as `.vcf.gz.tbi`. Bgzip is a form of gzip that compresses the file in separate blocks rather than as one continuous stream. That means a program can start reading in the middle of the file instead of decompressing everything before it, and tabix is the index that says which block holds which position. BCF is the binary form of VCF, which LGE reads with a `.csi` index beside it.

The rows appear on the **Variants** tab of the [table drawer](../../GLOSSARY.md#table-drawer), which [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md#what-it-is) covers. To get the rows at a prompt instead, run bcftools on the `HG002 bcftools` track in the Human Mapping and Variants (with results) demo project. Its file is named `vc-` followed by a long identifier LGE generated when it made the track, so list the `variants/` folder, or read the bundle's `manifest.json`, a text file that any text editor opens and that [What an LGE bundle is](#what-an-lge-bundle-is) shows how to reach, whose `variants` list gives each track's display name, the caller under `source`, and the file under `path`. Copy the name out of the Finder rather than typing it. The `-H` flag prints the data rows and suppresses the header.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants (with results).lungfish"
REF="$PROJECT/Analyses/minimap2-2026-09-25T00-00-00/GRCh38.chr20.10.0-10.5Mb.lungfishref"
ls "$REF/variants"
"$BCFTOOLS" view -H "$REF/variants/vc-<id>.vcf.gz"
```

Replace `vc-<id>` with the bcftools track's file name. Bcftools prints a warning line about the track's `MQ` field being declared under the wrong type before the rows appear. That is a wrinkle in the header the calling step wrote and not a sign anything failed. The first rows of the bcftools track print as follows, cut at the right edge.

```text
chr20_10.0-10.5Mb	2078	.	G	A	225.417	.	DP=63;AD=0,52;VDB=0.288208;SGB=-0.693147;MQSBZ=0
chr20_10.0-10.5Mb	2162	.	A	T	222.402	.	DP=57;AD=23,28;VDB=0.966753;SGB=-0.693054
```

`DP` is the read depth, meaning how many reads covered that position, and `AD` gives the reads supporting the reference base and then the alternate base. The other codes on the line are the caller's own internal statistics that you can skip. The sixth column is QUAL, the confidence of the [variant caller](../../GLOSSARY.md#variant-caller), the program that decided the sample differs there, on the Phred scale, where higher means more confident. The two blocks above show the same position twice with two different QUAL values, 50 in the benchmark file and 225.417 here, because two different programs wrote them, and each program estimates QUAL its own way, so compare QUAL only between rows from one program. [The eight standard columns](../01-foundations/05-variants-and-vcf.md#the-eight-standard-columns-and-what-may-follow-them) explains QUAL.

Variants produced inside LGE do not get a bundle of their own. A variant track lives inside the reference bundle it was called against, under that bundle's `variants/` folder, as a `.vcf.gz` with a `.vcf.gz.tbi` index and a `.db` file beside it, a small SQLite database (a database kept in one ordinary file) the Variants tab uses for fast filtering. After mapping, that bundle is the reference bundle inside the mapping result. Three routes are exceptions to that shape. The GATK HaplotypeCaller entries of the Call Variants dialog, which [HaplotypeCaller](../06-human-germline-variants/01-haplotype-caller.md) covers, write to `variants/gatk/<track-id>.vcf.gz` with a SQLite sidecar, a companion file kept beside it. An imported VCF is stored as its database alone, `variants/<track-id>.db`, and its manifest entry names that database as the track's file. `lungfish-cli bundle create --variant` writes a `.bcf` with a `.csi` index. Nothing in the window marks the difference, so it matters only when you look at the files yourself. To hand on a VCF from an imported track, send the file you imported, or write one with `lungfish-cli variants query`, which copies the matching rows of the bundle's first variant track into a new VCF, as [Reading the Variants Table](../05-variants/02-reading-the-variant-browser.md#on-the-command-line) shows. The Export button of the table drawer writes tables, never a VCF.

## Standard tree format

A phylogenetic tree is a diagram of how a set of sequences are related by descent, and Newick is the compact text notation for one. Nested parentheses group the sequences that share a common ancestor, a number after a colon gives a branch length, measured in substitutions per aligned position, and a semicolon ends the tree. Here is the whole tree LGE inferred from the five primate mitochondrial genomes with the settings [Building Trees](../02-sequences/05-building-trees.md) uses, read from `Analyses/Phylogenetic Trees/primate-mito.lungfishtree/tree/primary.nwk` in the Genes and Sequences demo project after that chapter. The file holds it as one unbroken line, and it is broken across lines here so you can see the nesting. A number right after a closing parenthesis, such as the `100/100` before `:0.4476367467`, is the support of that grouping, written as the [SH-aLRT](../../GLOSSARY.md#sh-alrt) value, a slash, and the ultrafast [bootstrap](../../GLOSSARY.md#bootstrap) value. SH-aLRT is a likelihood test, scored strong at 80 or more, and the bootstrap value is the percentage of resampled trees that kept the grouping, strong at 95 or more.

```text
(((Human_NC_012920.1:0.0601260596,
   Chimp_NC_001643.1:0.0589194438)99/100:0.0295567266,
  Gorilla_NC_011120.1:0.0739989243)100/100:0.4476367467,
 (RhesusMacaque_NC_005943.1:0.0650083364,
  CynomolgusMacaque_NC_012670.1:0.0298995923)100/100:0.4476367467);
```

This tree is rooted on the macaques, the [outgroup](../../GLOSSARY.md#outgroup) set when it was built, so its top split separates them from the apes and records which lineage branched off first. A tree built with no outgroup is unrooted and records only which sequences group together. LGE reads Newick produced by IQ-TREE, the tree program the phylogenetics [plugin pack](../../GLOSSARY.md#plugin-pack) installs, and stores it inside a `.lungfishtree` bundle described below.

## What an LGE bundle is

A bundle is a folder with a fixed extension that LGE treats as one object, and macOS Finder draws some kinds, such as a reference bundle, as a single icon, yet at a Terminal prompt every kind is an ordinary folder whose files you can open with any tool. To browse one, right-click it in LGE's sidebar and choose **Show Package Contents**, which opens the folder in a Finder window. The sidebar offers it for every kind it shows as one row, including the kinds the Finder draws as an ordinary folder. **Get Bundle Info** in the sidebar's menu shows the bundle's location and what its `manifest.json` names, such as the bundle's name and how many tracks it holds. Neither step is needed at a prompt, since every command in this appendix reaches inside a bundle directly.

LGE remembers how you left each item's view, such as the region a reference was showing and its display settings. It keeps that memory on your Mac, in `~/Library/Application Support/Lungfish/ViewMemory/`, and never inside a bundle or a project, so a bundle you copy to a colleague carries your data but not your place in it. A reference bundle, a mapping result or a genotype result opened outside any project keeps its view the same way, but most other kinds of item keep none.

Every bundle LGE writes, except a plain read dataset, carries a manifest at its root, and a manifest is a <a href="https://datatracker.ietf.org/doc/html/rfc8259" target="_blank" rel="noopener noreferrer">JSON</a> file, meaning a plain-text format that stores data as named values. Each name is called a key, and its value is a number, a string of text, a list, or an object, a nested set of named values that some manifests call a map. The manifest's shape is not shared across bundle kinds, so the practical rule is simple. Open the manifest and read it, rather than expecting a key you found in one bundle to appear in another.

The differences are mostly in how the key names are spelled. The reference bundle's manifest is `manifest.json` with snake_case keys such as `format_version`, meaning words joined by underscores. The alignment and tree bundles use `manifest.json` with camelCase keys such as `schemaVersion` and `bundleKind`, meaning words run together with each new word capitalized. The primer scheme's manifest uses `schema_version` and has no file map at all. The MHC amplicon reference does not use the name `manifest.json`, calling its manifest `mhc-reference.json` instead.

Most bundles also carry provenance, which is a record of the command that produced a file, described in its own section below.

Only three bundle extensions are known to the format registry by name, which are `.lungfishref`, `.lungfish12sref`, and `.lungfishmhcref`. Nothing about that is visible while you work, since the other bundle kinds are recognized by their own commands and viewports instead, so a missing registry row never means a bundle is unsupported.

The table below lists every bundle kind LGE writes. ONT stands for Oxford Nanopore Technologies, the maker of the long-read sequencers LGE's genotyping runs use. CZ ID is an outside classification service that reports which organisms a sample holds, and 12S is a short stretch of a mitochondrial gene widely used to tell species apart.

| Bundle kind | Extension | Manifest | Holds |
|---|---|---|---|
| Reference or assembly | `.lungfishref` | `manifest.json` | A genome sequence, its indexes, annotations, alignment tracks, and variant tracks |
| Read dataset | `.lungfishfastq` | None | One sample's reads, a file of read statistics, and its metadata |
| Multiple sequence alignment | `.lungfishmsa` | `manifest.json` | An aligned FASTA, per-row metadata, and a lookup index |
| Phylogenetic tree | `.lungfishtree` | `manifest.json` | A Newick tree, its normalized form, and the files IQ-TREE itself wrote |
| Primer scheme | `.lungfishprimers` | `manifest.json` | A primer BED, an optional primer FASTA, and a manifest |
| Primer design result | `.lungfishprimeranalysis` | `manifest.json` | One primer design run, with its stored inputs, the design program's own output files, and a list of every file with its checksum |
| Genotype result | `.lungfishgenotype` | `genotype-result.json` | MHC genotype calls, the review notes and settings kept apart from them, and an XLSX workbook |
| 12S amplicon result | `.lungfish12s` | `12s-result.json` | A 12S metabarcoding run's species table and its supporting files |
| 12S reference | `.lungfish12sref` | `12s-reference.json` | 12S amplicon reference sequences with their taxonomy metadata |
| MHC reference | `.lungfishmhcref` | `mhc-reference.json` | MHC amplicon reference sequences with allele and haplotype metadata |
| CZ ID taxonomy | `.lungfishtax` | `cz-id-manifest.json` | A CZ ID species list, rewritten into the shape LGE's own taxonomy viewport reads |
| RNA-seq result | `.lungfishrnaseq` | `rnaseq-result.json` | One bulk or single-cell count result, or a cell map made from a single-cell result |
| Workflow package | `.lungfishflowpkg` | `manifest.json` | An external pipeline file with a manifest describing it |
| Workflow run | `.lungfishrun` | `manifest.json` | A recorded pipeline execution with its configuration and provenance |

LGE no longer writes the `.lungfishflow` folders the retired Workflow Builder made, and [The workflow bundles](#the-workflow-bundles) says what happens to one it finds.

Where each of these lands inside a project is a separate question from what it holds, and the sections below name the folder for each, as [Where results land](../01-foundations/06-the-lungfish-project.md#where-results-land) does for the whole project. Note that results from the classifiers, meaning the programs that read a set of reads and report which organisms they came from, are not bundles. [Kraken 2](../../GLOSSARY.md#kraken2), [EsViritu](../../GLOSSARY.md#esviritu), [TaxTriage](../../GLOSSARY.md#taxtriage), [NAO-MGS](../../GLOSSARY.md#nao-mgs), and [NVD](../../GLOSSARY.md#nvd) each write a plain result folder holding a result JSON and the tool's own output files. The result JSON is `classification-result.json` for Kraken 2, `esviritu-result.json` for EsViritu, and `taxtriage-result.json` for TaxTriage, while NAO-MGS and NVD keep a `manifest.json` beside a `hits.sqlite` database. A classification run inside LGE writes its folder under `Analyses/`, and an imported Kraken 2, EsViritu, TaxTriage, NAO-MGS, or NVD result lands under `Analyses/` too. Only the CZ ID import produces a `.lungfishtax` bundle.

An EsViritu result folder, for example, holds `<sample>.detected_virus.info.tsv`, the detection table the viewport reads, the other tables and consensus FASTA EsViritu writes beside it, the BAM under a `bams/` subfolder, and the `esviritu-result.json` record that lets LGE reopen the result. A Kraken 2 folder holds `classification.kreport`, the per-taxon report, the per-read `classification.kraken.gz` with its index `classification.kraken.gz.idx.sqlite`, and `classification.bracken` when abundance estimates were requested.

### The project folder and a mapping run folder

Two folders hold files of their own beside the bundles:

- A project folder holds `.project.db`, a hidden database of the project's sequences and edit history, and `metadata.json`, the project's name, format version, and dates.
- A mapping run folder under `Analyses/` holds `mapping-result.json`, the run's summary, `<sample>.sorted.bam` with its `.bai`, the mapper's sorted BAM and index, `analysis-metadata.json` and `mapping-provenance.json`, the run's kind and the mapper's steps, `.lungfish-provenance.json`, its provenance record, and the reference bundle inside the mapping result.

## The reference bundle

An assembly and an imported reference are the same format kept in different places, which is why an assembly appears in every reference picker with no conversion step in between. A `.lungfishref` bundle holds a genome sequence together with everything built against it. Five routes create one, and each has its folder.

| Route | Folder |
|---|---|
| Import a reference from a file, or extract a set of contigs | `Reference Sequences/` |
| Fetch a record from NCBI, the US National Center for Biotechnology Information | `Downloads/` |
| Cut a region out of the viewport | `Extractions/` |
| Run an assembler, a program that reconstructs a genome from overlapping reads without a reference to guide it | The assembler's own run folder under `Analyses/` |
| Map reads | A copy of the reference in the mapping result's folder under `Analyses/` |

The mapping copy is where the alignment and variant tracks attach, and this manual calls it the reference bundle inside the mapping result. [Where results land](../01-foundations/06-the-lungfish-project.md#where-results-land) lists every destination.

Here is the layout of that copy in the Human Mapping and Variants (with results) demo project, `Analyses/minimap2-2026-09-25T00-00-00/GRCh38.chr20.10.0-10.5Mb.lungfishref`. Its reads were mapped with minimap2, variants were called on it twice, and the HG002 benchmark VCF was imported into it. The provenance sidecars are left out for room, since they have a section of their own below. The generated parts of each file name are written as `<id>`, because they differ in every copy.

```text
GRCh38.chr20.10.0-10.5Mb.lungfishref/
  manifest.json
  genome/
    sequence.fa.gz
    sequence.fa.gz.fai
    sequence.fa.gz.gzi
  alignments/
    mapped/
      aln_<id>.bam
      aln_<id>.bam.bai
      aln_<id>.stats.db
  variants/
    vc-<id>.vcf.gz
    vc-<id>.vcf.gz.tbi
    vc-<id>.db
    vc-<id>.vcf.gz
    vc-<id>.vcf.gz.tbi
    vc-<id>.db
    HG002.chr20.10.0-10.5Mb.benchmark.db
```

Several details there are worth naming. The sequence is stored bgzip-compressed rather than as a plain FASTA, so it carries two indexes rather than one. The `.fai` points to sequence positions, exactly as the FASTA index section above describes, and the `.gzi` is an extra index the compression itself needs, pointing to the compressed blocks. In this demo project the alignment track sits under `alignments/mapped/` with a `.bai` index and an `aln_<id>.stats.db` database of its read statistics, and a run made with today's LGE keeps the BAM directly under `alignments/` as `aln_<id>.sorted.bam`. Either way the manifest's `alignments` entry names the BAM under `source_path` and its index under `index_path`, so hand on those two files. The copy holds only the folders its manifest names, so it has no `annotations/`, `tracks/` (where a BigWig signal track would sit), or `metadata/` folder, where a bundle imported from a file has all three even when they are empty.

The two called tracks make the naming point. Both are named by a generated track identifier rather than by the caller that produced them, so the file names cannot tell you which of the two came from bcftools. The manifest can. Its `variants` list gives each track's display name, such as `HG002 bcftools`, the caller under `source`, and the file under `path`. The window shows the same thing, with each track's display name on the Variants tab of the table drawer and the recorded command in the Inspector's provenance. The imported benchmark is stored as its database alone.

The HBB bundle in the Genes and Sequences demo project, `Reference Sequences/NG_000007.3.lungfishref`, shows the other folders filled. Its `annotations/` holds a GFF3 and its SQLite index, and its `metadata/` holds a `genbank_records.sqlite` with the original GenBank record.

The manifest carries up to seventeen keys, and `genome` is the one worth reading, since it is where the actual sequence files are named. The others are `format_version`, `name`, `identifier`, `description`, `created_date`, `modified_date`, `annotations`, `alignments`, `tracks`, `variants`, `record_store`, `browser_summary`, `source`, `origin_bundle_path`, `metadata`, and `warnings`, and a key appears only when the bundle has something to put in it. `record_store` appears in a bundle made from a GenBank record, and `origin_bundle_path` in the reference bundle inside a mapping result, where it names the bundle under `Reference Sequences/` the copy was made from. The `genome` block names the sequence file, both index files, the total length, and one entry per chromosome. Here is that block from the HBB bundle's `manifest.json`, with its chromosome list left out.

```json
"genome": {
  "gzip_index_path": "genome/sequence.fa.gz.gzi",
  "index_path": "genome/sequence.fa.gz.fai",
  "path": "genome/sequence.fa.gz",
  "total_length": 81706
}
```

The friendlier way to read all of that is `lungfish-cli`, the command-line program that ships inside LGE and does most of what the window does. The window shows the same facts in the Inspector when the bundle is open.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Genes and Sequences.lungfish"
lungfish-cli bundle info "$PROJECT/Reference Sequences/NG_000007.3.lungfishref"
```

That prints the name, the identifier, the source record it was imported from, the genome block, a chromosome table, and a table of annotation tracks. On the HBB bundle its chromosome and annotation tables read as follows. Primary marks the sequences LGE treats as the reference proper, as against alternative sequences or patches, later corrections a large assembly such as the human genome ships beside its main chromosomes, and Mitochondrial marks the mitochondrial genome where one is present.

```text
Chromosomes
Name       Length (bp)  Primary  Mitochondrial
──────────────────────────────────────────────
NG_000007  81706        Yes      No

Annotation Tracks
ID                    Name                  Type  Features  Path
──────────────────────────────────────────────────────────────────────────
imported_annotations  Imported Annotations  gene  102       annotations/imported_annotations.gff3
```

Two more commands read a reference bundle the same way. `lungfish-cli bundle list` lists the files and tracks it holds. `lungfish-cli bundle validate` checks that `manifest.json` reads, that every file it names exists, and that the sequence and its index files can be read, and `--check-integrity` adds a slower check of the files themselves. All three commands take a `.lungfishref` bundle only.

### Bundle and contig names by route

A reference bundle has a name, which the sidebar shows, and every sequence inside it has a name of its own, the [contig](../../GLOSSARY.md#contig-reference) name that Go to Location, a BAM, and a VCF use. The two often differ, and which is which depends on how the bundle was made.

| Route | Bundle name | Sequence name inside it |
|---|---|---|
| Import Center or `lungfish-cli import fasta`, GenBank file `NG_000007.3.gb` | `NG_000007.3`, from the file name | `NG_000007`, from the record's LOCUS line |
| Import Center or `lungfish-cli import fasta`, FASTA file `GRCh38.chr20.10.0-10.5Mb.fasta` | `GRCh38.chr20.10.0-10.5Mb`, from the file name | `chr20_10.0-10.5Mb`, from the FASTA header line |
| Search NCBI dialog or `lungfish-cli fetch ncbi --bundle`, accession `NC_012920.1` | `NC_012920.1`, the accession with its version | `NC_012920.1`, with `NC_012920` from the LOCUS line accepted as a second name |
| `lungfish-cli fetch genome NC_012920.1` | `NC_012920.1` | `NC_012920.1`, from the FASTA header line |

`lungfish-cli import fasta --name` replaces only the bundle name. A second bundle of the same name gets a counter rather than overwriting the first, so a second `NC_012920.1` becomes `NC_012920.1_1` from the dialog and `NC_012920.1_2` from `import fasta`. In the table, the LOCUS line is the first line of a GenBank record, an [accession](../../GLOSSARY.md#accession) is its permanent identifier, and a second name is an alias for the same sequence. An extracted region takes the name you type in its sheet, which starts as the region written with an underscore, such as `NG_000007_70545-72152`, as [Extracting Sequences](../02-sequences/03-extracting-and-comparing.md) shows.

## The read dataset bundle

A `.lungfishfastq` bundle holds one sample's sequencing reads. It lands in the project's `Imports/` folder when you import files or fetch reads from the SRA, the Sequence Read Archive at NCBI, or the ENA, the European Nucleotide Archive that mirrors it. It lands under `Analyses/` when a read operation such as trimming, meaning cutting low-quality bases and leftover adapter sequence off the ends of reads, produces a new dataset. Here is the whole of `Imports/HG002.chr20.10.0-10.5Mb.lungfishfastq` from the Human Mapping and Variants (with results) demo project. The Finder hides `.lungfish-provenance.json` because its name starts with a dot, until you press Cmd-Shift-Period in its window.

```text
HG002.chr20.10.0-10.5Mb.lungfishfastq/
  HG002.chr20.10.0-10.5Mb.fastq.gz
  HG002.chr20.10.0-10.5Mb.fastq.gz.lungfish-meta.json
  .lungfish-provenance.json
  provenance/
    bundle.lungfish-provenance.json
    HG002.chr20.10.0-10.5Mb.fastq.gz.lungfish-provenance.json
    HG002.chr20.10.0-10.5Mb.fastq.gz.lungfish-meta.json.lungfish-provenance.json
```

LGE builds a provenance filename by appending `.lungfish-provenance.json` to the name of the file it describes, and `bundle.lungfish-provenance.json` describes the bundle as a whole. The other two names therefore end in two suffixes, `.gz.lungfish-provenance.json` and `.json.lungfish-provenance.json`, which is the pattern working as intended rather than a typo.

A paired-end import produces one interleaved file rather than two, and this bundle is one. Paired-end means the instrument read each DNA fragment from both ends, giving two reads per fragment. Interleaved means those two reads sit as consecutive records in a single file, and the `ingestion` block of the `.lungfish-meta.json` sidecar records `pairingMode: interleaved` so LGE knows to read them back that way, together with the two file names the pair arrived as. The Pairing setting in the import dialog controls how LGE reads your files in. Whatever it is set to, `lungfish-cli fastq deinterleave` can split the pairs back into two files, taking the bundle as input, as [the read processing chapter](../03-reads/08-read-processing.md) shows.

A file that holds pairs beside merged reads or reads whose mate is missing, such as an SRA run imported with its third file or the output of a merge recipe, which joins overlapping mates into one longer read, records `pairingMode: single_end`, since only some records have a mate, so no tool pairs its records by position. Beside it the sidecar's `readClassification` counts the reads by role, the two mates of each pair, the merged reads, and the reads without a mate. Every tool plans from those counts, so the pairs still reach each tool as pairs, and the Inspector's Pairing row names both kinds of read with their counts. Every importer and read operation follows this one rule, and a file of pairs alone records `interleaved`.

The `.lungfish-meta.json` sidecar is where the read statistics live. Its keys include `assemblyReadType`, naming the instrument class, and a `computedStatistics` block. That block holds `baseCount`, `gcContent`, `meanQuality`, `meanReadLength`, `medianReadLength`, `minReadLength`, `maxReadLength`, `n50ReadLength`, and a `perPositionQuality` array with one entry per read position. [N50](../../GLOSSARY.md#n50) is the length at which reads that long or longer hold half of all the bases, worked through for contigs in [When to Assemble](../07-assembly/01-when-to-assemble.md#what-the-numbers-mean). On the HG002 chromosome 20 reads that block opens as follows, with its later keys left out.

```json
"computedStatistics": {
  "baseCount": 22662846,
  "gcContent": 0.394,
  "maxReadLength": 250,
  "meanQuality": 25.3,
  "meanReadLength": 248.6
}
```

`meanQuality` is the error-probability mean the Mean Q card shows, which averages each base's chance of being wrong before converting back to a quality score, as [Quality Control for Reads](../03-reads/03-quality-control.md#mean-q-error-rate) explains, and 25.3 is about one wrong base in 340. `gcContent` is a fraction, so 0.394 means 39.4 percent G or C, stored with more decimal places than shown here.

Some read bundles are virtual. A bundle written by [demultiplexing](../../GLOSSARY.md#demultiplex), the splitting of a pooled run into per-sample files by [barcode](../../GLOSSARY.md#barcode), the short tag that marks each sample, records its parent and the recipe for its reads, with a preview FASTQ of about a thousand reads so the viewport has something to show. It is a [virtual bundle](../../GLOSSARY.md#virtual-bundle), which stores a recipe for its reads rather than a copy, as [Virtual bundles and materialization](../03-reads/06-subsetting-and-extraction.md#virtual-bundles) explains. The Orient operation of the FASTQ/FASTA Operations window writes one too, holding a table of which reads to flip and a preview. Every other read operation writes a bundle that holds its reads outright. On disk, a derived bundle's manifest names its payload, `demuxedVirtual` with a list of read identifiers and a preview for a demultiplexed barcode, `orientMap` for an oriented set, and `full` for a bundle that holds its reads. For paired reads the list of a demultiplexed barcode names both mates of each pair, and the preview keeps each pair's mates together.

A demultiplex also writes `demux-manifest.json` in its output folder, naming each barcode, its read count, and the bundle that holds it. For paired input it carries a `mateCalls` object, absent for single reads, that says how the mates of each fragment were called.

| Key | What it counts |
|---|---|
| `pairs` | Fragments with two mates |
| `bothMatesAgree` | Pairs whose mates were called the same barcode |
| `oneMateCalled` | Pairs with one mate called and the other unassigned, placed by the called mate |
| `matesDisagree` | Pairs whose mates were called different barcodes, sent to unassigned whole |
| `neitherMateCalled` | Pairs with neither mate called |
| `singleReads` | Merged reads and reads without a mate, each called on its own |

To write any read bundle, virtual or not, out as a plain FASTQ, choose **File > Export > FASTQ…** or the sidebar's **Export as FASTQ…**. The command-line route is this. For a bundle that already holds its reads, it copies the stored gzip-compressed file as it is, so name the output with a `.fastq.gz` ending.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants (with results).lungfish"
lungfish-cli fastq materialize "$PROJECT/Imports/HG002.chr20.10.0-10.5Mb.lungfishfastq" \
  --output "$HOME/Desktop/HG002.chr20.10.0-10.5Mb.fastq.gz"
```

Per-bundle sample metadata is stored as `metadata.csv` inside the bundle, which the Inspector's **Sample Metadata** section writes, and folder-level metadata as `samples.csv` in the folder of bundles, which **Save** in **Edit Folder Sample Metadata…** writes, as [Sample metadata for bundles, folders, and projects](../03-reads/01-importing-fastq.md#editing-sample-metadata) shows. Both follow the PHA4GE specification, a community standard from the Public Health Alliance for Genomic Epidemiology that fixes the field names for describing a pathogen sample. It settles what the columns are called and does not restrict what you type into them. The `lungfish-cli metadata` command reads and writes both files, and `lungfish-cli metadata export-biosample` turns a folder of them into a TSV file you can submit to NCBI's BioSample portal.

## The alignment and tree bundles

A `.lungfishmsa` bundle holds a multiple sequence alignment (MSA). An MSA is a set of sequences padded with gap characters, written as dashes, so that positions descended from the same ancestral base line up in the same column. These bundles land under `Analyses/Multiple Sequence Alignments/`. Here is the layout of `primate-mito.lungfishmsa`, which [Aligning Sequences](../02-sequences/04-aligning-sequences.md) writes into the Genes and Sequences demo project, with the bundle's own provenance sidecar and its hidden `.viewstate.json` left out for room. That file holds the starting view the bundle was made with, not your saved view, which stays on your Mac.

```text
primate-mito.lungfishmsa/
  manifest.json
  analysis-metadata.json
  alignment/
    primary.aligned.fasta
    input.unaligned.fasta
    source.original
  metadata/
    rows.json
    annotations.json
    annotations.sqlite
    coordinate-maps.json
    source-row-map.json
  cache/
    alignment-index.sqlite
```

The aligned FASTA is `alignment/primary.aligned.fasta`, in a singular `alignment/` folder, not the BAM folder `alignments/` of a reference bundle, and the bundle keeps the unaligned input beside it so you can rerun the alignment with different settings. LGE's primer design engines, the programs it runs to design primers, read `primary.aligned.fasta` with its gaps, which is why a primer design needs the bundle rather than an exported file. The file named `source.original` in this bundle and in the tree bundle below is the file exactly as it arrived, kept unchanged so nothing about the import is lost, and it carries no extension because its original format varies.

The manifest uses camelCase keys and records `bundleKind` as `multiple-sequence-alignment`, plus `alignedLength`, `rowCount`, `variableSiteCount`, `parsimonyInformativeSiteCount`, the computed `consensus` string, a `checksums` map, and a `fileSizes` map. On the primate alignment those counts are an aligned length of 17,247, five rows, 5,053 variable sites, and 2,709 parsimony-informative sites. A variable site is a column where the rows do not all agree, and a parsimony-informative site is a variable site where at least two different bases each appear in at least two rows, the kind of column that can group sequences on a tree.

A `.lungfishtree` bundle holds a phylogenetic tree and lands in `Analyses/Phylogenetic Trees/` when the tree was built in the window, and in a top-level `Phylogenetic Trees/` folder when it was imported or built by an earlier release. Here is `primate-mito.lungfishtree`, which [Building Trees](../02-sequences/05-building-trees.md) writes. Its layout is parallel to the alignment bundle, and the same two root files are left out again.

```text
primate-mito.lungfishtree/
  manifest.json
  tree/
    primary.nwk
    primary.normalized.json
    source.original
  artifacts/
    iqtree/
      input.aligned.fasta
      run.treefile
      run.iqtree
      run.log
      tip-map.tsv
  cache/
    tree-index.sqlite
```

The canonical tree is `tree/primary.nwk`. The `artifacts/iqtree/` folder keeps the inference tool's own output untouched, including its log and its full report, so you can read exactly what IQ-TREE decided rather than only LGE's summary of it. IQ-TREE sees each sequence under a short stand-in name, `t0001` and onward, and `tip-map.tsv` pairs each stand-in with its alignment row and row name, so the saved tree carries the alignment's own names. The tree manifest records `bundleKind` as `phylogenetic-tree`, plus `tipCount`, `internalNodeCount`, `treeCount`, `isRooted`, `sourceFormat`, and the same `checksums` and `fileSizes` maps the alignment manifest carries. A tree LGE built also records `supportLabels`, the support tests in the order IQ-TREE writes them, such as `SH-aLRT` then `UFBoot`, `branchLengthUnit` as `substitutions per site`, and an `inference` record with the model, seed, threads, outgroup, and log-likelihood that the Inspector's Inference section shows.

The primate tree reports five tips, four internal nodes, one tree, and `isRooted` true. A tip is one of the input sequences at the end of a branch, and an internal node is a branching point standing for a shared ancestor. The tree is rooted because the macaques were ticked as the outgroup, and the root is a node of its own. A tree built with no outgroup reports three internal nodes and `isRooted` false, since an unrooted tree of five tips has no separate node at the top. **Root on Selected Branch** turns such a tree into a rooted copy with four internal nodes.

## The primer scheme bundle

A `.lungfishprimers` bundle pairs primer coordinates with a description of the scheme, and project-local schemes live in the project's `Primer Schemes/` folder. The schemes included with LGE carry only three files.

```text
QIASeqDIRECT-SARS2.lungfishprimers/
  manifest.json
  primers.bed
  PROVENANCE.md
```

`PROVENANCE.md` is a plain Markdown note, ordinary text with light formatting marks, rather than the JSON sidecar every other bundle here carries, because the schemes included with LGE record where they came from as a citation for a person to read rather than as a machine record of a run.

A bundle saved in your own project adds an optional `primers.fasta` holding the primer sequences, an optional `attachments/` folder for vendor PDFs or lab notes, and a `provenance/` folder holding one machine-readable sidecar per file plus a `bundle.lungfish-provenance.json` for the import as a whole. The manifest names its version key `schema_version`. Apart from an `attachments` list of `{path, description}` entries for the files under `attachments/`, it does not list the bundle's filenames. The other names are fixed by convention, so renaming `primers.bed` breaks the bundle, and editing the manifest cannot repair it. The manifest's other keys include `attachments`, `name`, `display_name`, `description`, `organism`, `reference_accessions`, `primer_count`, `amplicon_count`, `source`, `source_url`, `version`, `created`, and `imported`. The `source` key says where the scheme came from. It reads `built-in` for a scheme that ships with LGE, `imported` for one brought in through the Import Center or `lungfish-cli primers import`, and `designed` for one saved from LGE's own primer design.

A designed scheme also carries `attachments/design-reference.fasta`, the [design reference](../../GLOSSARY.md#design-reference) its primer coordinates are written against. Reads must be mapped to that sequence before the scheme can trim them. **Save as Primer Scheme…** in the primer analysis viewer writes it, as [Reviewing and Ordering Primers](../10-primer-design/05-reviewing-and-ordering-primers.md) shows.

LGE ships 96 built-in schemes. [Shipped schemes](primer-schemes.md#shipped-schemes) lists the eight SARS-CoV-2 kit schemes among them and counts how many each tool can use.

Import a vendor or lab scheme of your own through **File > Import Center…**, which needs a project window open and frontmost, and the resulting bundle lands in `Primer Schemes/`. It is then offered by the Primer Trim dialog, which opens from the Inspector's Primer Trim tab with an alignment selected, as [Primer Trimming an Alignment](../04-alignments/03-primer-trimming.md) shows. See [Primer Scheme Bundles](primer-schemes.md) for the manifest field by field.

## The primer analysis bundle

A `.lungfishprimeranalysis` bundle holds one primer design run, the [primer analysis bundle](../../GLOSSARY.md#primer-analysis-bundle) every procedure in the Primer Design part writes under the project's `Analyses/` folder. It opens in the primer analysis viewer, which [Reviewing and Ordering Primers](../10-primer-design/05-reviewing-and-ordering-primers.md) covers. The folders inside depend on the engine that ran, but every one has the same frame.

| Item | What it holds |
|---|---|
| `manifest.json` | The run's identifiers, its inputs, its results, and an inventory of every other file |
| `inputs/` | The sequences the engine was given, written as FASTA |
| `source-inputs/` | A copy of what you selected, such as the whole `.lungfishmsa` alignment bundle |
| `native/` | The engine's own output files, left as the engine wrote them |
| `provenance/wrapper.json` | The provenance record of the run |

Engines add folders of their own beside these, such as `results/`, `annotations/`, and `execution-provenance/` for Primer3, or `logs/` for PrimalScheme.

The manifest uses camelCase keys, with `schemaVersion` 1, `analysisID`, `runID`, `grouping`, `inputs`, `results`, `artifacts`, `provenance`, and `publishedRootPath`. Each entry in `artifacts` names one file by its `relativePath` and records its `role`, its `format`, its SHA-256 [checksum](../../GLOSSARY.md#checksum), a fingerprint computed from the file's bytes, under `sha256`, and its `byteSize`, and `provenance` describes `provenance/wrapper.json` the same way. When LGE opens the bundle it recomputes every one of those checksums and sizes. A single file edited, replaced, or removed by hand stops the viewer with **Couldn’t Load Primer Analysis**, because a design whose files no longer match their record cannot be trusted for an order. Copy or zip the bundle whole, and never edit a file inside it.

## The result bundles

A `.lungfishgenotype` bundle holds one genotyping run of the MHC, the highly variable immune-system region the genotyping chapters cover, from either the MiSeq amplicon route or the full-length Oxford Nanopore route. A MiSeq run lands under `Analyses/Amplicon genotyping results/` and a full-length run under `Analyses/Full-length ONT MHC genotyping results/`. The example read here comes from the MHC MiSeq cohort project, a de-identified rhesus macaque amplicon cohort the genotyping chapters use and not included with this manual, so no fixture exists for it.

That bundle holds `genotype-result.json` as the machine-readable calls, an XLSX workbook named for the run as the shareable report, XLSX being the Excel spreadsheet format. Beside them sit a demultiplexed BAM with its `.bai` index, per-sample and per-genotype CSV tables, the error logs each tool the run invoked wrote as it went, an `artifacts/` folder holding workbooks and projections, meaning saved views of the result cut down to one question, and a `provenance/` folder with one sidecar per output file. The annotation layer, which keeps manual review decisions and review settings such as the dropout thresholds apart from the calls themselves, is written as `annotations.json`. It appears the first time someone annotates the result or changes one of those settings.

A `.lungfish12s` bundle holds a 12S metabarcoding run, meaning a run that identifies every species present in a mixed sample from one short marker sequence. It lands at `Analyses/12S amplicon results/<Result Name>.lungfish12s`, in a folder named for the category rather than for the time of the run. Its files include `12s-result.json`, the manifest, `reference.fa`, a copy of the reference sequences, `targets.tsv`, which names each target the run could match with its taxonomy, and `sample-target-counts.tsv`, the count for each target in each sample. Its counts are counts of fragments, so an unmerged pair whose mates agree counts once, as [Fragments and unmerged pairs](../06-classification/10-twelve-s-metabarcoding.md#fragments-and-unmerged-pairs) explains. `samples.tsv` holds one row per sample with 13 columns, `sample`, `sample_name`, `sample_id`, `display_name`, `input_reads`, `exact_match_reads`, `unresolved_reads`, `ambiguous_exact_reads`, `chimera_candidate_reads`, `exact_match_percent`, `unresolved_percent`, `reassigned_reads`, and `discordant_pairs`, the last counting the pairs left out because their mates disagree. `read-fate.json` holds the run's totals under `totalReads`, `exactMatchReads`, `unresolvedReads`, `ambiguousExactReads`, `chimeraCandidateReads`, `pairedFragments`, `discordantPairs`, and `discordantPairsByReason`. `pairedFragments` counts the unmerged pairs the run read, discordant ones included, and is 0 for merged or single reads alone, which is how the viewport knows to call its counts fragments. `discordantPairsByReason` maps each reason, `different_targets`, `different_candidates`, `one_mate_unresolved`, or `one_mate_ambiguous`, to its count. A result made before LGE counted fragments reads as 0 for the two counts and an empty map for the reasons. The `note` column of `unresolved-sequences.tsv` reads `unmerged pairs, R1 shown` for a cluster fed by pairs, or `merged reads and unmerged pairs` when merged reads share it, and is empty otherwise.

A `.lungfishtax` bundle holds a CZ ID species list rewritten into the shape LGE's own taxonomy viewport reads. It is the one classifier result that is a bundle, and both the app route and the command-line route write it to `Classifications/<sample>.lungfishtax`.

The 12S and MHC amplicon reference bundles are inputs rather than results. A `.lungfish12sref` holds 12S reference sequences with their species labels, with identical duplicates removed. A `.lungfishmhcref` holds MHC amplicon reference sequences with allele metadata, and its manifest is named `mhc-reference.json` rather than `manifest.json`. Reading the `MCM-MHC-miSeq-20260617.lungfishmhcref` included with LGE shows it also carries a `haplotypes/` folder and a `sources/` folder holding the spreadsheets and FASTAs it was built from. A haplotype is a set of alleles at linked positions that get inherited together as one block. Haplotype definitions are plain files inside that folder with the suffix `.lungfishhaplotypedef.json` rather than bundles of their own, so you move one by copying a file rather than by importing a bundle.

## The RNA-seq result bundle

A `.lungfishrnaseq` bundle holds one RNA-seq result. RNA-seq reads the RNA in a sample to measure how active each gene is, and its result is a [count matrix](../../GLOSSARY.md#count-matrix), a table with one row per gene and one column per sample or per cell. Its entries are counts in one stated unit, such as reads, read pairs, or [UMIs](../../GLOSSARY.md#umi), the random tags that mark each captured molecule. A bulk result counts each sample as a whole, and a single-cell result counts each cell of a sample on its own. Each count result holds the counts of one [counting route](../../GLOSSARY.md#counting-route), meaning the tool, its version, and every setting that changes counts, on one [reference set](../../GLOSSARY.md#reference-set), the genome, annotation, and extra sequences LGE keeps together under one id. A count run in LGE, an import of a tool's own files, and an [adopted](../../GLOSSARY.md#adopt) Linux run, meaning one whose returned files LGE checked and imported, all write the result under `Analyses/`, as [Counting Bulk RNA-seq Reads](../11-rna-seq/02-counting-bulk-reads.md) and [Single-Cell RNA-seq Counts](../11-rna-seq/04-single-cell-counts.md) show.

The layout below is drawn from the format rather than read off one result, and a result holds only the files its kind needs.

```text
<name>.lungfishrnaseq/
  rnaseq-result.json
  .lungfish-provenance.json
  provenance/
  samples.tsv
  genes.tsv
  counts/
    genes.counts.tsv
    transcripts.counts.tsv
  quality/
    samples.quality.tsv
  source/
    <sample id>/
  cells.sqlite
```

| Item | What it holds |
|---|---|
| `rnaseq-result.json` | The manifest, which names the modality, meaning the kind of result (`bulk`, `single-cell`, or `cell-map`), the route, the reference set, and the SHA-256 checksum of each data file |
| `samples.tsv` | One row per sample, with its id, animal, species, origin, group, and run accessions |
| `genes.tsv` | One row per gene, with its id, name, biotype (the kind of gene, such as protein-coding), and a flag for not-host sequences, such as a virus the reference set adds beside the host genome |
| `counts/` | Bulk only. The gene counts, and the transcript counts when the route gives them, plus a masked table, which counts the features a mask (such as ribosomal RNA genes) moves out of the default count, when the reference set masks some features |
| `quality/samples.quality.tsv` | The quality numbers the counting tool reported for each sample, such as how many reads it processed and the share it mapped |
| `source/` | The counting tool's own files for each sample, copied byte for byte, such as the `quant.sf` of salmon, a program that counts reads per transcript |
| `cells.sqlite` | Single-cell only. A summary of every cell, which the single-cell view reads its tables and plots from |

A single-cell result keeps each sample's matrix in `source/` exactly as the counting tool wrote it, in [Matrix Market](../../GLOSSARY.md#matrix-market) text, a format that lists only the non-zero entries of a mostly empty table. LGE checks each file against the checksum in the manifest before an export, a [pseudobulk](../../GLOSSARY.md#pseudobulk) (the summed counts of chosen cells), or `lungfish-cli rnaseq quality` reads the result, and it refuses a result whose files have changed. No step writes inside a result once LGE finishes writing it, so a new count always makes a new result. Copy or zip the bundle whole, and never edit a file inside it.

### The cell map

A [cell map](../../GLOSSARY.md#cell-map) is a `.lungfishrnaseq` result whose modality is `cell-map`. It holds one or more [embeddings](../../GLOSSARY.md#embedding) of one single-cell result, meaning placements of every cell as a point in two dimensions so that cells with similar expression land near one another, and sets of cell labels such as clusters. `lungfish-cli rnaseq cell-map import` and `rnaseq cell-map compute` write it beside that single-cell result, its parent, as [The Cell Map](../11-rna-seq/05-the-cell-map.md) shows.

```text
<name>.lungfishrnaseq/
  rnaseq-result.json
  .lungfish-provenance.json
  provenance/
  samples.tsv
  genes.tsv
  cellmap.sqlite
  labels/
    <set>.tsv
  source/
    <n>/<file name>
```

`cellmap.sqlite` holds every number the cell map view shows, the coordinates, the labels with their counts, and each gene's values, so the only number the view works out itself is how many cells you have selected. Each label set is also written as `labels/<set>.tsv`, a table with `sample`, `barcode`, and `label` columns that `lungfish-cli rnaseq pseudobulk --labels` reads. `source/` keeps the files an import read, numbered in the order the command named them, or the table a compute run wrote, and `samples.tsv` and `genes.tsv` are copies of the parent's. The manifest's `parent` key names the parent by its path and by the checksum of its manifest. The cell map writes nothing inside the parent, and its view never opens the parent, so a cell map still draws after its parent has moved. Only a [pseudobulk](../../GLOSSARY.md#pseudobulk) of selected cells, which sums their counts into one column per sample and label, needs the parent again.

### The RNA-seq export folder

**Tools > RNA-seq > Export Counts and Analysis Scripts…** and `lungfish-cli rnaseq export` write a new plain folder, not a bundle, for statistics packages outside LGE. A bulk export serves DESeq2, edgeR, and limma, R packages that test which genes differ between groups of samples. A single-cell result is exported on its own for Seurat and Scanpy, packages for single-cell analysis in R and in Python.

| File | Bulk export | Single-cell export |
|---|---|---|
| `counts.tsv` | Genes by samples, with the gene id in the first column | Not written |
| `counts.masked.tsv` | The masked counts, when every result holds them | Not written |
| `<sample>/` | Not written | One folder per sample with `matrix.mtx`, `features.tsv`, and `barcodes.tsv`, each exactly as imported |
| `genes.tsv` | The gene table with its `not_host` column | The same |
| `samples.tsv` | One row per sample, ending with `route` and `reference_set` | The same, with each sample's `folder` before those two |
| `deseq2.R`, `edger-limma-dream.R` | Scripts for DESeq2, and for edgeR with limma voom and dream | Not written |
| `seurat.R`, `scanpy.py` | Not written | Scripts that load the matrices into Seurat or Scanpy |
| `.lungfish-provenance.json` | The record of the export | The same |

An export joins only results of one counting route and one reference set, and it refuses any other mix in words that name the results, since counts made in different ways cannot share one table. Each R script keeps its settings in a block at the top and writes its results beside the script, in `deseq2-results/` or `edger-limma-dream-results/`. Each script's header comment says how to run it from inside the export folder, `Rscript --vanilla deseq2.R` for the R scripts and `python -I scanpy.py` for the Python one. `seurat.R` and `scanpy.py` write a table of cells, `seurat-cells.tsv` or `scanpy-cells.tsv`, and hold a function that writes `lge-cell-map.tsv` once your own analysis has made an embedding, a table that `lungfish-cli rnaseq cell-map import` reads back as a cell map. [Reading and Exporting Bulk RNA-seq Counts](../11-rna-seq/03-reading-and-exporting-bulk-counts.md#the-rna-seq-export-folder) and [Single-Cell RNA-seq Counts](../11-rna-seq/04-single-cell-counts.md#the-seurat-and-scanpy-export-folder) read both folders.

## The workflow bundles

Three formats cover workflows and they do different jobs. A `.lungfishflow` folder under a project's `Workflows/` folder is left over from the retired Workflow Builder. LGE leaves such folders in place and copies them between projects, but it no longer opens or runs them.

A `.lungfishflowpkg` package holds an external pipeline file, such as a Nextflow script. Nextflow is an outside system for describing a multi-step analysis, and an engine is the program that runs such a description. The package pairs that file with a `manifest.json` declaring its name, version, engine, inputs, and outputs. LGE builds the run form from those declarations, so a package that declares a reference and a reads input gets a reference picker and a reads picker.

A `.lungfishrun` bundle records one external pipeline execution. It holds `manifest.json` alongside `logs/`, `reports/`, and `outputs/` folders and its provenance record, as [Running External Workflows](../08-workflows/03-running-external-workflows.md) shows.

## The plan folder

A [plan folder](../../GLOSSARY.md#plan-folder) is a plain folder of ordinary files that LGE writes on the Mac so that a [Linux](../../GLOSSARY.md#linux) machine can run a step and send the results back. Linux is the operating system most shared research computers run. You copy the folder to that machine, run the commands in its `README.txt` there, and bring the results home. The folder holds one plan per sample, which fixes every setting and records every tool and file by its SHA-256 checksum so the run uses exactly those, and writing it runs and submits nothing. Four routes write one.

- The **Plan for a Linux Machine** card or `lungfish-cli import fastq --write-plan`, for storing reads.
- The **RNA-seq Plan for a Linux Machine** card or `lungfish-cli rnaseq quant --write-plan`, for bulk counting.
- The **Single-cell Plan for a Linux Machine** card or `lungfish-cli rnaseq solo-plan`, for single-cell counting with STARsolo, the single-cell mode of STAR.
- `lungfish-cli rnaseq index-plan`, for the index of STAR, a program that maps RNA-seq reads to a genome, which the STAR counting plans read.

| Item | What it holds |
|---|---|
| `README.txt` | The commands to run the batch, release a held job that the scheduler has set aside, and bring the results home, filled in with the plan's own names |
| `staging-files.json` | Every file the jobs read, with its size, its checksum, and its place in the staging folder, the folder on the Linux side that the jobs read their files from |
| `run.dag` and `sample.sub` | The batch for an [HTCondor](../../GLOSSARY.md#htcondor) pool, a scheduler that shares many computers among many users |
| `jobs.tsv` and `run-local.sh` | The batch for one Linux machine, with one row per sample in `jobs.tsv` |
| `lge-job.sh` | The small script each job starts with on either route |
| `logs/` | Each job's own output, empty when the plan is written |
| `<sample>/` | The sample's `plan.json`, its packed copy `plan.tar`, and `staging.json` |

Each job sends back a `result/` folder that holds its [run record](../../GLOSSARY.md#run-record), `run-record.json`, which lists what ran with the size and checksum of each returned file, and the returned files themselves. Copied back beside the sample's `plan.json` on the Mac, they are what the **Linux Run Result** and **RNA-seq Linux Run Result** cards [adopt](../../GLOSSARY.md#adopt), meaning import as ordinary results after checking every file against the record. An RNA-seq plan also pins the files of its reference set and its index, and an index built by `rnaseq index-plan` stays in the staging folder, where `rnaseq index-adopt` records it for later plans. [Running on a Linux Machine](../08-workflows/04-running-on-a-linux-machine.md#the-plan-folder-and-its-readme) reads every file.

## Provenance sidecars

A [provenance sidecar](../../GLOSSARY.md#provenance-sidecar) is a JSON file written next to a result recording exactly how that result was produced. LGE names each one by appending `.lungfish-provenance.json` to the name of the file it describes, so the sidecar for the `hbb-gene.fasta` that [Extracting Sequences](../02-sequences/03-extracting-and-comparing.md) writes on the command line is `hbb-gene.fasta.lungfish-provenance.json`. LGE gathers a bundle's sidecars under a `provenance/` folder and writes a bare `.lungfish-provenance.json` at the bundle root for the bundle as a whole. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows how to read one in the window. This section lists the fields.

### The full envelope

A sidecar written by a command-line operation carries the top-level keys below. This one was written by the `lungfish-cli extract sequence` command in [Extracting Sequences](../02-sequences/03-extracting-and-comparing.md), with the file paths shortened, the LGE version written as `<version>`, the keys put in reading order rather than the file's alphabetical order, and repeated entries cut where the `...` lines stand.

```json
{
  "schemaVersion": 2,
  "id": "AFD4B599-D22F-4F3D-9AF0-726B62054882",
  "createdAt": "2026-10-11T09:36:56Z",
  "workflowName": "lungfish extract sequence",
  "workflowVersion": "Lungfish <version>",
  "toolName": "lungfish extract sequence",
  "toolVersion": "<version>",
  "tool": { "kind": "cli", "name": "lungfish extract sequence", "version": "<version>" },
  "argv": ["lungfish-cli", "extract", "sequence", ".../genome/sequence.fa.gz", "NG_000007:70545-72152", "--output", ".../hbb-gene.fasta"],
  "durableReplayArgv": ["lungfish-cli", "extract", "sequence", ".../genome/sequence.fa.gz", "NG_000007:70545-72152", "--output", ".../hbb-gene.fasta"],
  "reproducibleCommand": "lungfish-cli extract sequence '.../genome/sequence.fa.gz' NG_000007:70545-72152 --output .../hbb-gene.fasta",
  "runtimeIdentity": {
    "appVersion": "Lungfish <version>",
    "architecture": "arm64",
    "dependencySet": "2026.2",
    "executablePath": "<external>/lungfish-cli",
    "managedToolLockSHA256": "9c102049...",
    "operatingSystemVersion": "macOS 26.7.1 (arm64)"
  },
  "options": {
    "explicit": { "region": { "type": "string", "value": "NG_000007:70545-72152" }, "...": "..." },
    "defaults": { "flank": { "type": "integer", "value": 0 }, "lineWidth": { "type": "integer", "value": 70 }, "...": "..." },
    "resolvedDefaults": { "coordinate_system": { "type": "string", "value": "0-based half-open" }, "...": "..." }
  },
  "files": [
    { "path": ".../genome/sequence.fa.gz", "role": "input", "format": "fasta",
      "checksumSHA256": "a3faac89...", "fileSize": 24227 },
    "..."
  ],
  "output": { "path": ".../hbb-gene.fasta", "role": "output", "format": "fasta", "...": "..." },
  "outputs": [ { "path": ".../hbb-gene.fasta", "role": "output", "format": "fasta", "...": "..." } ],
  "steps": [ { "id": "...", "toolName": "lungfish extract sequence", "argv": ["..."], "exitStatus": 0, "...": "..." } ],
  "status": "completed",
  "exitStatus": 0,
  "wallTimeSeconds": 0.11340498924255371,
  "signatures": []
}
```

Most readers need only four keys. Read `reproducibleCommand` for what was run, `files` for what went in, `outputs` for what came out, and `status` for whether it worked. `schemaVersion` is `2` and is written in [camelCase](../../GLOSSARY.md#camel-case), like every key of the envelope itself, so a search for `schema_version` finds nothing. The names inside `options` are each command's own, so `coordinate_system` keeps its underscore while `lineWidth` does not. The `options` block splits what you typed, under `explicit`, from what you left at its default, under `defaults`. `resolvedDefaults` holds the values the run worked out for itself, so a value LGE chose never reads as one you set. An extraction records its span there in LGE's internal count from 0 and labels it `coordinate_system` `0-based half-open`, so `effectiveStart`, one of the entries the block cuts, reads 70544 for a cut that starts at base 70545.

Three older shapes exist, and LGE reads all of them. Version 1 holds `schemaVersion` 1 and repeats 14 keys under an older spelling, such as `sha256` beside `checksumSHA256` with the same checksum, `sizeBytes` beside `fileSize`, and `appVersion` and `hostOS` beside `runtimeIdentity`, and LGE reads both spellings and writes each fact once. [The older shape](#the-older-shape) has no `schemaVersion`, and the third, plain JSON from a few early commands, has no fixed keys. `durableReplayArgv` holds the command as a list of separate words for a program, while `reproducibleCommand` holds it as one line you can paste into Terminal.

`signatures` is empty unless a signer, a key that signs the record so later changes show, is configured, which is off by default. `wallTimeSeconds` is recorded at full decimal precision, and only the leading digits mean anything. `runtimeIdentity.appVersion` and `workflowVersion` name the LGE that ran the command, and `executablePath` names its program as `<external>/` followed by the file name, never by the folder it was installed in. A step that ran an outside tool names that tool's version in its own `toolVersion`, and a tool that would not report its version leaves `unknown` or whatever it printed there, as [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) notes for LoFreq. The `runtimeIdentity.dependencySet` value, `2026.2` here, names the pinned tool set, whose versions [Tool Versions](tool-versions.md) lists, and `managedToolLockSHA256` is the checksum of the exact file that pins them.

### The older shape

Records written by earlier versions of LGE may use an older run shape. Its top-level keys are `id`, `name`, `appVersion`, `hostOS`, `startTime`, `endTime`, `status`, `runtime`, `parameters`, and `steps`, and the missing `schemaVersion` tells the two apart at a glance. LGE reads both.

Its `parameters` block records every setting, including the ones left at their defaults, each as an object with a `type` and a `value`. A setting written as the string `caller-default` is one the variant caller received no value for, so the tool applied its own default. The number the tool then used is not recorded, and recovering it means reading the `command` array in `steps` and the tool's own documentation.

### The steps array

Each entry in `steps` holds the fields below.

| Field | What it holds |
|---|---|
| `id` and `dependsOn` | The step's own name and the names of the steps that had to finish first |
| `argv` | The exact argument list, one word per entry. An older record also holds it as `command` |
| `reproducibleCommand` | The same command as one line |
| `startedAt`, `completedAt`, `wallTimeSeconds` | When the step ran and how long it took. An older record also holds `startTime`, `endTime` and `wallTime` |
| `exitStatus` | The number the tool returned, where 0 means success. An older record also holds it as `exitCode` |
| `toolName`, `toolVersion` | Which tool ran and which build of it |
| `resolvedOptions` | The settings the step ran with |
| `stderr` | The tool's [standard error](../../GLOSSARY.md#stderr) text, its progress notes and complaints |
| `inputs`, `outputs` | File entries, each with a `path`, a `role`, a `format`, a checksum, and a size |

A `toolVersion` from a managed tool names the version first, then the [conda](../../GLOSSARY.md#conda) environment, the executable, and the exact package, as in `1.24 (managed conda environment samtools; executable samtools; package bioconda::samtools=1.24=h36b3a25_1)`. In the package string, `bioconda` is the channel, `samtools` the package, `1.24` the version, and `h36b3a25_1` the build.

A step that pipes its output straight into the next one, without writing to disk, records that stream, the data passed between the two programs, as an entry whose `path` reads like `pipe:stdout:bcftools-mpileup`, with no checksum or size. A step field named `peakMemoryBytes` exists and is optional, so a missing peak-memory figure is normal.

### Inputs kept beside an export

An export from a viewer, such as a classifier table, a FASTA of contigs, or the genotype Excel report, runs as a `lungfish-cli` command on the [Operations Panel](../../GLOSSARY.md#operations-panel), and its record is a sidecar beside the output, `<file>.lungfish-provenance.json`. When the export depends on something that exists only in the window, such as which rows you selected, LGE saves it before the command starts. It goes into a [hidden](../../GLOSSARY.md#hidden-file) folder beside the output, `.lungfish-export-inputs/<id>/`, where `<id>` is a random name made for that one export. A hidden file or folder is one whose name begins with a dot, and the Finder shows such files when you press Cmd-Shift-Period in its window.

| File in the `<id>` folder | Written for |
|---|---|
| `selection.json` | An export of rows or annotations, naming what you selected, the filters in force, and any values edited in the view |
| `records.fa` and `selection.json` | A FASTA export of sequences the viewer already holds, such as contigs or alignment rows |
| `capture.json` and `request.json` | The genotype Excel report, holding the frozen view and the request for its record |

The command and its record name these files with their checksums, so keeping the folder keeps the export repeatable. Runs that copy or join reads before a tool reads them keep their copies the same way, in folders such as `.lungfish-classify-inputs` for Kraken 2, `.lungfish-esviritu-inputs`, and `.lungfish-taxtriage-inputs`. A pseudobulk of cells selected on a cell map keeps its selection in `Analyses/.lungfish-cell-map-inputs/<id>/selection.tsv`.

## Sharing and inspecting bundles

Because a bundle is a folder, a compressed archive is all it takes to send one to a colleague. The Finder does this without any command. Right-click the bundle, choose **Compress**, and macOS writes a `.zip` beside it. macOS also treats the bundle as one document, so dragging it into Mail attaches the whole thing.

The command-line equivalent, run from the folder holding the bundle, is one line. The `-r` flag tells zip to walk into the folder and include everything inside it rather than only the folder itself.

```bash
zip -r NG_000007.3.lungfishref.zip NG_000007.3.lungfishref
```

The recipient unzips it and drags the resulting folder into the LGE project window's sidebar, or copies it into the project folder in the Finder. Either route works.

A virtual read bundle stores a recipe and a preview rather than its reads, so export it as FASTQ first, as [The read dataset bundle](#the-read-dataset-bundle) shows, and send the FASTQ.

Someone without LGE needs the data file, with its index where the table names one, and a program that opens it. This table names both.

| Data | File to hand on | A free program that opens it |
|---|---|---|
| A reference sequence | `genome/sequence.fa.gz` and its two indexes | samtools, as in the last block below |
| Annotations | A GFF3 from **File > Export > Annotations (GFF3)…** | IGV |
| Mapped reads | The BAM and `.bai` that the manifest's `alignments` entry names | IGV |
| Variants | The `.vcf.gz` and `.tbi` that the manifest's `variants` entry names, or for an imported track the VCF you imported | IGV |
| A sample's reads | The `.fastq.gz` of the read bundle | A text editor, after unzipping |
| A multiple sequence alignment | `alignment/primary.aligned.fasta` | Jalview |
| A tree | `tree/primary.nwk` | FigTree |
| A genotype result | The `.xlsx` workbook | Excel, or the free LibreOffice Calc |
| An RNA-seq result | The export folder, not the bundle | R or Python, through its scripts |

`lungfish-cli bundle export --export-format container` writes a reference bundle as a deterministic OCI layout tarball. A tarball is a single file holding a whole folder tree, OCI layout is the standard folder shape container systems store their images in, where an image means a packaged snapshot of software and data rather than a picture, and deterministic means the same bundle exported twice gives byte-identical output. The tarball holds an `oci-layout` file, an `index.json` pointing at the image manifest, a config file, a manifest file, and one layer holding the bundle's contents, each named by its SHA-256 checksum, plus a provenance record for the export. Use it only when a container tool needs the bundle, and send a ZIP otherwise. [CLI Reference](cli-reference.md#bundle-export) lists its flags.

Ordinary command-line tools work on a bundle's contents without unpacking anything, since the files inside are ordinary files. The block below reads the HBB bundle in the Genes and Sequences demo project. The last line uses `python3`, and macOS may offer to install developer tools the first time, which you can decline and open `manifest.json` in a text editor instead.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Genes and Sequences.lungfish"
HBB="$PROJECT/Reference Sequences/NG_000007.3.lungfishref"
ls "$HBB"
"$SAMTOOLS" faidx "$HBB/genome/sequence.fa.gz" NG_000007:70545-70600
python3 -m json.tool "$HBB/manifest.json"
```

The `ls` line lists the bundle's files and folders, the `samtools faidx` line prints the 56 bases at `NG_000007:70545-70600`, which is one-based and inclusive, the convention the coordinate table under the annotation formats section sets out, and the last line prints the manifest in a readable layout.

## Finding a format by its extension

This list maps an extension you found on disk to the section that covers it.

| Extension | Section |
|---|---|
| `.fa`, `.fasta`, `.fna`, `.faa`, `.fq`, `.fastq`, `.gb`, `.gbk`, `.embl`, `.fai` | [Standard sequence formats](#standard-sequence-formats) |
| `.gff`, `.gff3`, `.gtf`, `.bed`, `.bedgraph` | [Standard annotation formats](#standard-annotation-formats) |
| `.sam`, `.bam`, `.cram`, `.bai`, `.crai`, `.csi` | [Standard alignment formats](#standard-alignment-formats) |
| `.vcf`, `.vcf.gz`, `.tbi`, `.bcf` | [Standard variant formats](#standard-variant-formats) |
| `.nwk` | [Standard tree format](#standard-tree-format) |
| `.gz`, `.gzi` | [The reference bundle](#the-reference-bundle), under the `genome/` folder |
| `.json`, `.db`, `.sqlite`, `.xlsx` | [What an LGE bundle is](#what-an-lge-bundle-is) for manifests, then the section of the bundle that holds the file |
| .gbz, .gfa, .gfa.gz, .gfa.bgz, .Rtab, .msVCF, cohort .vcf and .lungfishpan | [Pangenome Explorer](#pangenome-explorer-local-preview) |
| Any `.lungfish` ending | [What an LGE bundle is](#what-an-lge-bundle-is), then that bundle's own section |
| `counts.tsv`, `deseq2.R`, `seurat.R`, `matrix.mtx` | The RNA-seq result bundle, under [The RNA-seq export folder](#the-rna-seq-export-folder) |
| `plan.json`, `README.txt`, `run.dag`, `run-local.sh` | [The plan folder](#the-plan-folder) |
| `.lungfish-provenance.json` | [Provenance sidecars](#provenance-sidecars) |
| `.lungfish-export-inputs`, `.lungfish-classify-inputs` | [Provenance sidecars](#provenance-sidecars), under [Inputs kept beside an export](#inputs-kept-beside-an-export) |

## Next

See [CLI Reference](cli-reference.md) for the commands that read and write each of these formats. See [Power User Notes](power-user-notes.md) for the exact options LGE passes to the tools it wraps. See [Primer Scheme Bundles](primer-schemes.md) for the primer manifest in full.
