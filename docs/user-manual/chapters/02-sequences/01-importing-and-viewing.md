---
title: Importing and Viewing a Sequence
chapter_id: 02-sequences/01-importing-and-viewing
audience: bench-scientist
prereqs: [01-foundations/01-what-is-a-genome, 01-foundations/06-the-lungfish-project]
estimated_reading_min: 18
task: Import a sequence file into a project, attach a standalone annotation file to the bundle it makes, and read, move around, translate, and annotate the record in the sequence viewport.
tags: [sequences, import, fasta, genbank, viewport, annotations, translation, hbb]
tools: []
parameters_refs: [import.reference, import.annotation-track]
entry_points:
  - File > Import Center… (Cmd-Shift-I)
  - Sequence > Go to Location… (Cmd-L)
  - Sequence > Go to Feature…
  - Sequence > Go to Gene… (Cmd-Opt-G)
  - Sequence > Add Annotation…
  - Sequence > Translate… (Cmd-Shift-T)
  - Sequence > Reverse Complement… (Cmd-Shift-R)
  - View > Show Drawer (Control-Cmd-B)
  - File > Export > Annotations (GFF3)…
  - Toolbar > Translate
  - "CLI: lungfish-cli import fasta"
  - "CLI: lungfish-cli sequence add-annotation"
  - "CLI: lungfish-cli sequence attach-track"
shots:
  - id: import-center-reference-card
    caption: "The Import Center with the Reference Sequences tab open and the Reference Sequences card ready to accept a dropped file."
  - id: import-center-annotation-track-alert
    caption: "The Import Annotation Track alert, showing the Reference popup above the Track Name and Track ID fields."
  - id: hbb-record-in-sequence-viewport
    caption: "The imported HBB gene record open in the sequence viewport, with its annotation features drawn below the bases."
  - id: go-to-location-hbb-codon
    caption: "The Go to Location dialog holding the coordinate that frames the sickle cell codon in the HBB gene record."
  - id: translation-tool-hbb-cds
    caption: "The translation tool opened from the window toolbar, with its Mode, Genetic Code, and Color Scheme controls above the Apply button."
  - id: fasta-collection-list
    caption: "The FASTA file of five primate mitochondrial genomes open as a list, with its summary cards above the Name, Length, Description, Annotations, and GC% columns."
  - id: hbb-annotation-context-menu
    caption: "The right-click menu on the HBB gene feature in the annotation lane, with the Copy submenu open."
illustrations:
  - id: viewport-lanes
    brief: "A single sequence viewport drawn as three stacked drawing lanes rather than three separate panes. Top lane is the numbered position ruler with ticks at 70600, 70613, 70620. Middle lane is a run of DNA letters reading GAG at the marked position. Bottom lane is a row of colored feature blocks of differing colors, labeled one color per feature type. Use Lungfish Creamsicle for the ruler and the lead lines, Deep Ink for the letters and labels, IBM Plex Mono for the numbers and bases."
glossary_refs: [reference-bundle, bundle, annotation-track, import-center, sequence-viewport, sidebar, inspector, table-drawer, fasta, genbank, gff, cds, exon, codon, reading-frame, reverse-complement, genetic-code, open-reading-frame, contig-reference, coordinate, refseqgene, provenance, required-setup-pack, samtools, operations-panel, phase, gc-content, accession, fixture, intron, embl, gtf, bed, csv, tsv, json, mapping, variant, fastq, iupac-ambiguity-code, command-line-flag, ncbi, fai]
features_refs: [sequence.translate, sequence.annotate, sequence.reverse-complement, annotation.export-gff3, view.layout]
fixtures_refs: [hbb-gene, primate-mito]
brand_reviewed: false
lead_approved: false
---

## What it is

When you open a reference in Lungfish Genome Explorer (LGE), you can read the bases, find their positions, and see where features such as genes begin and end. A [reference bundle](../../GLOSSARY.md#reference-bundle) contains the sequence and any tracks attached to it. A [bundle](../../GLOSSARY.md#bundle) is a folder the app treats as one item. When you import a sequence, LGE creates a `.lungfishref` bundle under the project’s `Reference Sequences/` folder and leaves the original file in place.

An annotation tells you where a feature is on the sequence and what kind of feature it is. A [CDS](../../GLOSSARY.md#cds), or coding sequence, marks the part of a gene translated into protein. An annotation can also indicate strand. In the standard view, a `+` strand feature follows the displayed reference from left to right. A `-` strand feature runs in the opposite direction. An [annotation track](../../GLOSSARY.md#annotation-track) is a named set of features that LGE draws together. A reference bundle can show several tracks.

The file format tells you what to expect, as [How a reference is stored](../01-foundations/01-what-is-a-genome.md#how-a-reference-is-stored) explains. A [FASTA](../../GLOSSARY.md#fasta) file lists sequence names and letters. A [GenBank](../../GLOSSARY.md#genbank) or [EMBL](../../GLOSSARY.md#embl) record can also include a feature table. LGE imports that table as an annotation track. To add annotations to a reference you already have, you can attach a [GFF3](../../GLOSSARY.md#gff), [GTF](../../GLOSSARY.md#gtf), or [BED](../../GLOSSARY.md#bed) file.

When LGE imports a nucleotide sequence, it stores T wherever the file uses U. In a protein sequence, LGE keeps U because it stands for selenocysteine. To display U in a nucleotide reference, choose **View > Show as RNA (U instead of T)**. This changes what you see on screen.

The [sequence viewport](../../GLOSSARY.md#sequence-viewport) shows the reference in the center of the window, with a numbered ruler above the bases and annotation lanes below. LGE uses the same display when you open an already annotated human reference or an already annotated SARS-CoV-2 reference.

Later chapters explain how reference bundles work with [mapping](../../GLOSSARY.md#mapping) and [variants](../../GLOSSARY.md#variant).

## Why you would do this

We’ll use `NG_000007.3`, a [RefSeqGene](../../GLOSSARY.md#refseqgene) record from the National Center for Biotechnology Information ([NCBI](../../GLOSSARY.md#ncbi)). The [accession](../../GLOSSARY.md#accession) is `NG_000007` and `.3` identifies the sequence version. The record spans 81,706 bases of chromosome 11, including HBB and the neighboring beta-globin genes. LGE lists 102 features. Among them are eight genes, five mRNAs, five coding sequences, and thirteen [exons](../../GLOSSARY.md#exon), the parts of a transcript that remain after splicing. Most of the other annotations are labeled `misc_feature`.

HBB encodes the beta chain of adult hemoglobin. The reference reads `GAG` at `NG_000007.3:70613-70615`. This is HBB’s seventh [codon](../../GLOSSARY.md#codon), a group of three bases, when you count the start codon as 1. The sickle cell variant changes the encoded amino acid from glutamate to valine. The name Glu6Val counts positions in the mature beta chain, after the cell removes the first methionine. [Finding the sickle cell codon in the HBB record](../01-foundations/01-what-is-a-genome.md#finding-the-sickle-cell-codon-on-paper) works out the position.

We’ll find those three bases in LGE, read the amino acid they encode, and add an annotation. The bundle is named `NG_000007.3`, and the sequence inside it is named `NG_000007`. [Go to a position](#go-to-a-position) explains which name to use when entering a coordinate.

## Before you start

Open a project as described in [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure). This chapter uses two [fixtures](../../GLOSSARY.md#fixture), the manual’s practice files. We’ll import `NG_000007.3.gb` from the [hbb-gene](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/hbb-gene) folder. Later, to see how LGE displays a FASTA file with more than one record, we’ll use `primate-mito.fasta`, which lists five primate mitochondrial genomes, from the [primate-mito](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/primate-mito) folder. Open each file on GitHub and click **Download raw file** to save it, as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains.

The Genes and Sequences demo project already contains the finished `NG_000007.3` bundle under **Reference Sequences** and both files under **Practice Data**. Open it with **Help > Demo Projects…**, as described in [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects). By default, LGE saves it in `LGE Demo Projects` inside Documents. To follow the import from the beginning, choose **File > New Project** and use the `NG_000007.3.gb` file you downloaded.

During import, LGE compresses the sequence and uses [samtools](../../GLOSSARY.md#samtools) to build its [index](../../GLOSSARY.md#fai). The index lets LGE look up a position in the sequence file and jump directly to a base such as 70613. Samtools comes with the [Required Setup pack](../../GLOSSARY.md#required-setup-pack) offered in the Welcome window. See [Plugin Packs](../01-foundations/07-plugin-packs.md#procedure) to check or install it. That’s the only pack this chapter needs.

## Procedure

### Import the record

1. Choose **File > Import Center…** (Cmd-Shift-I) and click **Reference Sequences**. See [The Import Center](../01-foundations/06-the-lungfish-project.md#the-import-center) for a tour of the [Import Center](../../GLOSSARY.md#import-center).

    <!-- SHOT: import-center-reference-card -->

2. Drag `NG_000007.3.gb` onto the **Reference Sequences** card. You can also click **Import…** on that card and choose the file.

3. LGE recognizes the GenBank file by its extension and starts the import. It compresses and indexes the sequence and puts it in a reference bundle. Choose **Operations > Show Operations Panel** (Cmd-Shift-P) to open the [Operations Panel](../../GLOSSARY.md#operations-panel). Wait for the **Reference Import** row to finish. While the import is running, **Cancel** stops it before it adds the bundle to the project. The row records `lungfish-cli import fasta`, the command that imports FASTA, GenBank, and EMBL files, as [On the command line](#on-the-command-line) explains.

4. In the [sidebar](../../GLOSSARY.md#sidebar), click `NG_000007.3` under **Reference Sequences**. The sequence opens in the viewport. LGE saves the features from the GenBank record as a track named **Imported Annotations**. You’ll see the features below the bases and in the [table drawer](../../GLOSSARY.md#table-drawer) at the bottom of the window.

    <!-- SHOT: hbb-record-in-sequence-viewport -->

### Attach a standalone annotation file

The HBB features came in with the GenBank record. If you have a separate GFF3, GTF, or BED file, import the reference sequence first, then attach the annotations to it. On the command line, `bundle create` can take a FASTA file and its annotation files together. See [Reference bundles](../appendices/cli-reference.md#reference-bundles).

In the Import Center’s **Reference Sequences** tab, drop the `.gff3`, `.gff`, `.gtf`, or `.bed` file onto the **Annotation Track** card. You can also click **Import…** on that card and select the file. In **Import Annotation Track**, choose the destination bundle under **Reference**, check **Track Name** and **Track ID**, and click **Import**. The new track appears alongside the bundle’s other tracks. The Operations Panel records `lungfish-cli sequence attach-track` under **Annotation Import**.

<!-- SHOT: import-center-annotation-track-alert -->

To attach several files at once, select them together and choose the bundle under **Reference**. LGE makes a track for each file and takes each track’s name and ID from its filename.

### Go to a position

A [coordinate](../../GLOSSARY.md#coordinate) gives a sequence name and a position, counting the first base as 1. A [contig](../../GLOSSARY.md#contig-reference) is a named sequence in the reference. The bundle is named `NG_000007.3` after the file. Its contig is named `NG_000007`, without the version suffix, from the GenBank record’s `LOCUS` line. Use that contig name in fields labeled **Chromosome**, in the `--chromosome` flag, and in place of `chr` in `chr:start-end`. [Bundle and contig names by route](../appendices/file-formats.md#bundle-and-contig-names-by-route) lists the names used by each import route.

To reach the sickle cell codon, choose **Sequence > Go to Location…** (Cmd-L), type `NG_000007:70613-70615`, and click **Go**.

<!-- SHOT: go-to-location-hbb-codon -->

The viewport shows `GAG`, the codon for glutamate, also called glutamic acid. The range includes both endpoints, so you see three bases. The sickle cell variant changes the middle `A` to `T`.

Enter one position to center the view on that base. You can also enter a range such as `NG_000007:70613..70615` with two dots. If the bundle has one contig, you can type just `70613-70615`. The box to the left of the ruler’s zoom buttons accepts the same coordinates. It shows the current range, such as `NG_000007:1-81,706`, or the hint `chr:start-end` when it’s empty.

To choose any annotation, use **Sequence > Go to Feature…**. The drawer opens with the search field ready. Type a name, choose a type such as exon or CDS, and select the matching row. A filter such as `type=exon` works for the types in your bundle. To match the stored ID attribute exactly, type `feature_id=` followed by its full value, including version and punctuation. IDs are case-sensitive. A shared symbol can identify many features. Check the type, coordinates and track before selecting a row.

To find the whole gene, choose **Sequence > Go to Gene…** (Cmd-Opt-G), type `HBB` in the box that says `e.g., BRCA1 or TP53`, and click **Go**. If several features share the name, LGE prefers a `gene` feature over an mRNA or CDS. If the bundle has no annotations to search, **Gene Not Found** appears with “No annotation matching” and the name you entered.

Swipe sideways to move along the sequence. To zoom, use the plus and minus buttons in the ruler, **View > Zoom In** (Cmd-plus) or **Zoom Out** (Cmd-minus), pinch the trackpad, or hold Cmd or Option while scrolling. **Zoom to Fit** (Cmd-0) shows the whole sequence again.

### Translate a sequence to protein

In translation, each group of three bases is a codon. The [genetic code](../../GLOSSARY.md#genetic-code) tells you which amino acid or stop each codon specifies. The genetic code used by human mitochondria differs from the standard code for a few codons. The [reading frame](../../GLOSSARY.md#reading-frame) tells you where to start counting in threes. There are three frames on the strand shown in the viewer, `+1`, `+2`, and `+3`. Read the opposite strand in its own direction to get the [reverse complement](../../GLOSSARY.md#reverse-complement) and its three frames, `-1`, `-2`, and `-3`.

To see the beginning of the beta-globin protein above its DNA sequence:

1. Click **Translate** in the toolbar.

    <!-- SHOT: translation-tool-hbb-cds -->

2. Leave **Mode** on **3 Forward** and **Genetic Code** on **Standard**, the code used for HBB. Click **Apply**. Each reading frame appears as its own row of amino acid letters.

3. Go to `NG_000007:70595-70686`, the first coding segment of HBB. The next base starts an [intron](../../GLOSSARY.md#intron), a stretch that splicing removes from the RNA before translation. Find the row with `M` at 70595 followed by `VHLTPEEK`. That’s the frame HBB uses in this segment.

4. Click **Translate**, then **Hide Translation** to clear the overlay.

To see the protein for the full coding sequence, choose **Sequence > Go to Gene…**, enter `HBB`, and click **Go**. Click the feature blocks until the [Inspector](../../GLOSSARY.md#inspector) shows **CDS** as the **Type**. Open **Translation** to read the protein. Click **Show in Viewer** to display it below the feature. LGE uses GenBank’s `/codon_start` or the GFF3 [phase](../../GLOSSARY.md#phase) to find where to start translating, and `/transl_table` gives the genetic code number when it’s present. If the record ends within the coding sequence, the track, Inspector, and hover text show how much was read, for example “Translation (20 of 30 bases read).”

To save a protein sequence as a file, choose **Sequence > Translate…** (Cmd-Shift-T). The **FASTQ/FASTA Operations** dialog opens with **Translate All Sequences** selected. The [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) section describes the same dialog for [FASTQ](../../GLOSSARY.md#fastq) reads. From the sequence viewer, the input is a single FASTA record built from the selected bases or, if nothing is selected, the bases in view. Click **Run** to write a protein FASTA. Translation starts from the first base of that input and uses frame 1. Find the output under `Analyses/` in the sidebar. **Sequence > Reverse Complement…** (Cmd-Shift-R) opens **Reverse Complement All Sequences** in the same dialog and saves the opposite strand in its own direction. Both tools use fixed settings.

### Add an annotation by hand

Go to `NG_000007:70613-70615` and drag across `GAG`. If the Inspector is hidden, choose **View > Show Inspector** (Cmd-Opt-I). In **Selected Region**, check that **Range** reads 70613-70615. Choose **Sequence > Add Annotation…**, enter `HBB codon 7` under **Name**, set **Type** to `region` and **Strand** to `+`, and click **Add**.

The Type menu starts on `gene` and also offers `CDS`, `exon`, `mRNA`, `region`, `misc_feature`, `promoter`, `primer`, and `restriction_site`. The Strand menu starts on `+`, the strand shown in the viewer. Choose `-` for a feature read from the opposite strand or `none` for a feature with no direction. Leaving the name blank gives you New Annotation. If you haven’t selected any bases, LGE says "Please select a region of the sequence first."

The new feature goes into the **Manual Annotations** track in the bundle. The Operations Panel lists **Add Annotation** and records `lungfish-cli sequence add-annotation`. To change the feature later, use its right-click menu, the Inspector, or **Sequence > Edit Annotation…** and **Sequence > Delete Annotation**. LGE saves those changes in the bundle.

An [open reading frame](../../GLOSSARY.md#open-reading-frame) is a stretch from a start codon to a stop codon that could encode a protein. [Mark open reading frames](03-extracting-and-comparing.md#mark-open-reading-frames) shows how **Sequence > Find ORFs…** marks them.

### Remove a track

Open the table drawer as described in [The table drawer](#the-table-drawer). Click **Tracks** beside the filter box, then point to a track name. Its submenu lists **Visible**, **Move Up**, **Move Down**, and **Delete Track…**. Choose **Delete Track…**, then click **Delete Track** in the confirmation alert. This permanently removes the track and its stored features from the bundle.

To hide a track and keep its features, choose **Visible** in the same submenu to clear its check mark.

### Export the sequence or the features

Choose **File > Export > Sequences (FASTA/GenBank)…** to save the sequence, as [Export sequences](03-extracting-and-comparing.md#export-sequences) explains. For the annotations, choose **File > Export > Annotations (GFF3)…**. The save panel tells you which reference LGE is exporting, either the bundle selected in the sidebar or the open record, and how many annotations it found. This export uses fixed settings. The Operations Panel lists Export Annotations as GFF3 and records `lungfish-cli bundle export-gff3`. Each coding feature keeps its phase, so other programs can read it in the same frame.

To export a table of features, open **Export** in the table drawer’s tab row. **All Matching Rows…** exports every row that matches the current filters. **Selected Rows (n)…** exports just the selected rows, where n is the number selected. Choose Excel, [CSV](../../GLOSSARY.md#csv) for comma-separated text, [TSV](../../GLOSSARY.md#tsv) for tab-separated text, or [JSON](../../GLOSSARY.md#json) for text with named fields. [Export the rows you kept](../05-variants/02-reading-the-variant-browser.md#export-the-rows-you-kept) describes the menu.

## Settings

### The Reference Sequences card

The Reference Sequences card opens a file picker and uses the file’s format to import it. It accepts FASTA, GenBank, and EMBL, including compressed files. The command line gives you more [options](../../GLOSSARY.md#command-line-flag), or switches you type after the command. Use `--name` for the bundle’s display name and `--output-dir` for the project whose `Reference Sequences/` folder receives it. To build the bundle in a folder you choose directly, use `--bundle-dir` on its own in place of `--output-dir`. See [`import fasta`](../appendices/cli-reference.md#import-fasta) for `--output-dir` and `--name`, or `lungfish-cli import fasta --help` for all options.

### The Annotation Track card

**Reference.** Choose the bundle whose sequence the annotation coordinates refer to. LGE defaults to the bundle open in the viewport, or the first reference bundle in the project when the viewport has none open. Change the selection if the annotation file describes a different reference.

**Track Name.** This name appears in the viewport and table drawer. LGE starts with the annotation filename. Use a name you’ll recognize if you have several tracks. On the command line, use `--track-name`.

**Track ID.** The bundle uses this ID to refer to the track. LGE builds it from the annotation filename, and each track in the same bundle needs its own ID. Check the **Track ID** column in the table drawer if you need to see which IDs are in use. On the command line, use `--track-id`.

### The translation overlay

Click **Translate** in the toolbar to open the tool used in [Translate a sequence to protein](#translate-a-sequence-to-protein). It has four controls. A fifth, **Frame**, appears when **Mode** is Single Frame. The overlay is a viewer feature. To write a protein file, use `lungfish-cli translate` or **Sequence > Translate…**.

**Mode.** Single Frame, 3 Forward, 3 Reverse, and All 6 Frames set which reading frames appear. The default, 3 Forward, shows the three frames on the strand drawn in the viewport. Choose All 6 Frames to compare both strands or Single Frame to show one known frame.

**Frame.** This control appears in Single Frame mode and starts at `+1`. If 3 Forward showed you the frame for your gene, choose that frame here.

**Genetic Code.** This is the lookup table for codons and amino acids. Standard is the default for nuclear genes in humans, macaques, and most other organisms. Choose Vertebrate Mitochondrial for human or macaque mitochondrial DNA, or Bacterial, Archaeal and Plant Plastid for a bacterial gene.

**Color Scheme.** Zappo, ClustalX, Taylor, and Hydrophobicity color the amino acids by different chemical properties. Zappo is the default. Choose a different scheme if you want to match a figure or a colleague’s view. All four use the same translation.

**Show Stop Codons.** This starts on and marks each location where a frame reaches a stop codon, one of the three codons that end a protein. The marks help you see long stretches without a stop. Turn them off if they crowd the overlay.

## Reading the results

### The bundle and the Inspector

For the files LGE saves inside a `.lungfishref` bundle, see [The reference bundle](../appendices/file-formats.md#the-reference-bundle).

Select the bundle in the sidebar. The Inspector shows **Total Length** as 81.7 Kb, rounded from 81,706 bases. Click an annotation to see its **Type**, **Start**, **End**, and **Strand**. Drag over the sequence to see **Selected Region**. Its **Range** gives the first and last selected positions, **Length** counts the selected bases, and **Sequence Length** gives the length of the whole sequence.

### The viewport

<!-- ILLUSTRATION: viewport-lanes -->

Read your position on the ruler at the top. Below it, the bases appear as letters when you zoom in. Zoom out and you’ll see colored blocks for the most common base in each stretch, then a plain line. The annotation lane draws features as colored blocks. The color shows the feature type, so two genes can have the same color.

### The table drawer

LGE opens the drawer when a bundle has an annotation or variant track. To toggle it, use **Drawer** in the toolbar or **View > Show Drawer** (Control-Cmd-B). When the drawer is open, the menu reads **Hide Drawer**. Its feature table has **Name**, **Track Name**, **Track ID**, **Type**, **Chromosome**, **Start**, **End**, **Size**, and **Strand** columns. **Chromosome** gives the name of the sequence the feature is on. The feature count shows 0 for a reference with no features. While LGE builds the annotation index, the drawer shows a message in place of the count.

**Start** and **End** count from 1 and include both ends, just as the ruler and **Go to Location…** do. The HBB gene starts at 70,545 and ends at 72,152. Subtract the start from the end and add 1 to get 1,608 bases. The drawer rounds that to 1.6 kb in **Size**. You can paste a start position from the drawer into **Go to Location…**.

File formats have their own coordinate rules. The sickle cell codon at 70613 through 70615 in the viewport has a BED start of 70612 and an end of 70615. BED counts from 0 and excludes the end coordinate. GFF3 counts from 1 and includes both ends, like the drawer. See [Counting from one and from zero](03-extracting-and-comparing.md#counting-from-one-and-from-zero).

### A FASTA file with several records

Click `primate-mito.fasta` under `Practice Data/primate-mito` to open the file as a list of records. If you import it with the **Reference Sequences** card, LGE creates a reference bundle. The bundle opens in the sequence viewport with a table of records to the right of the bases.

<!-- SHOT: fasta-collection-list -->

The summary shows 5 **Sequences**, a **Total Length** of 82.7 Kb across 82,674 bases, and 0 **Annotations**. The **Shortest** record is 16.4 Kb and the **Longest** is 16.6 Kb. For the [GC content](../../GLOSSARY.md#gc-content) of the collection, LGE adds up G and C across the nucleotide records and divides by the total count of A, C, G, and T. Longer records contribute more bases. The calculation leaves out U and ambiguity codes such as N. Click **Name**, **Length**, **Description**, **Annotations**, or **GC%** to sort the list.

A, C, G, T, U, and [IUPAC ambiguity codes](../../GLOSSARY.md#iupac-ambiguity-code) such as N and R can appear in nucleotide records. LGE treats records identified as protein, or those containing letters outside the nucleotide alphabet such as E or F, as protein records. The **GC%** column shows a dash when there’s no value to report. Point to the dash for the reason. If the collection contains protein records, **Protein records, not in GC Content** gives their count.

Double-click a record to open it in the sequence viewport. Click **All Sequences (5)** to return to the list with its filter, sort order, selection, and scroll position restored.

### Right-click actions

Right-click an annotation block and open **Copy** for the feature’s name, coordinates, sequence, complement, reverse complement, or FASTA text. For a coding sequence, the menu also offers **Copy Translation as FASTA**. The complement swaps A with T and C with G in place. The reverse complement also reverses their order, giving the opposite DNA strand in the 5′ to 3′ direction.

<!-- SHOT: hbb-annotation-context-menu -->

**Extract Sequence…** saves the feature’s sequence. See [Extracting Sequences](03-extracting-and-comparing.md). **Run FASTQ/FASTA Operation…** opens the operation dialog. **Zoom to Annotation** fits the feature in the view. **Show Annotation in Inspector** opens its details. **Edit Annotation…** changes the feature and **Delete Annotation** removes it.

Right-click the sequence and choose **Center View Here** to center the viewport on the position you clicked. With bases selected, the menu also offers **Copy Visible Region**, **Copy Visible Region as FASTA**, and **Extract Visible Region…**. With a selection on an alignment, it also offers **Extract Reads in Selected Region…** and **Zoom to Selected Region**.

**Copy Visible Region**, Cmd-C, and **Edit > Copy** copy selected bases as plain text. When there is no selection, Cmd-C and **Edit > Copy** copy the bases on screen. **Copy Visible Region as FASTA** copies what’s on screen, regardless of the selection. If there are no bases to copy, LGE shows an alert.

## What good looks like

Select the freshly imported HBB bundle. The Inspector’s **Total Length** should read 81.7 Kb. The GenBank record has 81,706 bases and 102 features besides its full-length `source` entry. Look for the annotations in the viewport. A FASTA import supplies the bases alone.

Go to `NG_000007:70613-70615` and look for `GAG`. In the drawer, look for the HBB row with **Type** set to **gene** and **Start** at 70,545. If the bases or coordinates differ, check the record name and version against the GenBank file.

The import’s [provenance](../../GLOSSARY.md#provenance) record should name the file you dropped. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows where to find it.

If the import looks wrong, open the source in TextEdit and check its first line. A FASTA header starts with `>`. A GenBank record starts with `LOCUS`. If a word processor saved the sequence as rich text, choose **Format > Make Plain Text** in TextEdit and save a copy. Check the first line of that copy before importing it.

## On the command line

The block below follows the convention in [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block), which also says how to open Terminal, and [Finding the program](../appendices/cli-reference.md#finding-the-program) shows how to make the name `lungfish-cli` work. Run the commands in order in one Terminal window, because the later ones use the `PROJECT` and `COPY` names from the first two lines. The flags are listed in [Importing into a project](../appendices/cli-reference.md#importing-into-a-project), [Sequence utilities](../appendices/cli-reference.md#sequence-utilities), and [Reference bundles](../appendices/cli-reference.md#reference-bundles).

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Genes and Sequences.lungfish"
COPY="$PROJECT/Reference Sequences/NG_000007.3_2.lungfishref"

# Import the practice record. The demo project already holds a bundle named
# NG_000007.3, so this copy is named NG_000007.3_2.
lungfish-cli import fasta "$PROJECT/Practice Data/hbb-gene/NG_000007.3.gb" \
  --output-dir "$PROJECT"

# Mark the sickle cell codon, bases 70613 to 70615, on the copy.
# --start counts from 0, so 70613 becomes 70612, and --end stays 70615.
lungfish-cli sequence add-annotation "$COPY" --chromosome NG_000007 \
  --start 70612 --end 70615 --name "HBB codon 7" --type region --strand +

# Write a protein FASTA of frame 1 of the whole record under the standard
# genetic code. The HBB coding sequence starts at base 70595, which is frame 2.
lungfish-cli translate \
  "$PROJECT/Reference Sequences/NG_000007.3.lungfishref/genome/sequence.fa.gz" \
  --frame 1 --table 1 -o "$HOME/Desktop/hbb-frame1.faa"

# Write the copy's features as GFF3, then delete its imported track, whose ID
# the Track ID column of the table drawer shows.
lungfish-cli bundle export-gff3 "$COPY" -o "$HOME/Desktop/hbb.gff3"
lungfish-cli sequence delete-annotation-track "$COPY" --track-id imported_annotations
```

`--output-dir` names the project, and the command adds `Reference Sequences/` itself, so the copy lands beside the original bundle, and LGE lists it in the sidebar when the import finishes. The import ends with a line containing `Reference import complete`, and `translate` with one containing `Wrote 1 translation(s)`. Check the other commands by their result.

These differences from the window change what you get. `sequence add-annotation` counts `--start` from 0 and leaves `--end` as the last base, where the window counts both from 1, and `sequence attach-track <bundle> <file>` attaches a GFF3, GTF, or BED file as the Annotation Track card does. The `translate` command reads FASTA only, so it takes the bundle's own `genome/sequence.fa.gz` and stops with `Unsupported format: gb (translate requires FASTA input)` if you hand it the downloaded file. It numbers frames 1 to 6, where 4 to 6 are the window's `-1` to `-3`, translates all six when you leave out `--frame`, and takes the genetic code as a number, 1 for the standard code and 2 for the vertebrate mitochondrial code.

## Next

Continue to [Downloading from NCBI](02-downloading-from-ncbi.md), which fetches a record by its accession straight into the project instead of importing a file you already have. To bring in sequences saved by Geneious or another application, see [Importing Exports from Other Apps](06-importing-application-exports.md).
