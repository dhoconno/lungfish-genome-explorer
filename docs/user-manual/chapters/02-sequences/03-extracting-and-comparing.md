---
title: Extracting Sequences
chapter_id: 02-sequences/03-extracting-and-comparing
audience: bench-scientist
prereqs: [02-sequences/01-importing-and-viewing]
estimated_reading_min: 16
task: Cut one region or one feature out of a reference bundle as a new bundle, a FASTA file, or clipboard text, mark candidate coding stretches with an ORF track, export a bundle's sequences to a file, and merge reference bundles into one.
tags: [sequences, extract, region, copy, fasta, orf, hbb, coordinates, export, merge]
tools: []
parameters_refs: [sequence.find-orfs, sequence.extract-region, export.sequences]
entry_points:
  - Sequence > Extract Visible Region… (Cmd-Shift-E)
  - Sequence > Copy Visible Region as FASTA (Cmd-Shift-C)
  - Sequence > Find ORFs…
  - Right-click a feature > Extract Sequence…
  - File > Export > Sequences (FASTA/GenBank)…
  - Sidebar context menu > Export Sequences…
  - Sidebar context menu > Merge Into New Bundle…
  - Selection > Sidebar Item > Merge Into New Bundle…
  - "CLI: lungfish-cli extract sequence, lungfish-cli bundle extract-annotations, lungfish-cli sequence annotate-orfs, lungfish-cli convert, lungfish-cli bundle merge"
shots:
  - id: extract-region-dialog
    caption: "The Extract Sequence sheet opened by Extract Visible Region, with its Action picker, its Source summary, the 5′ Flank and 3′ Flank fields with their preset buttons, the Options group with its Reverse Complement toggle, and the Extract button."
  - id: hbb-annotation-context-menu
    caption: "The right-click menu on the HBB gene feature in the annotation lane, with the Copy submenu open."
  - id: find-orfs-dialog
    caption: "The Find ORFs dialog with its Reading frames, Translation, Output, and Options groups above the Run button."
  - id: export-sequences-sheet
    caption: "The save panel of Export Sequences for the HBB record, with the Format and Compression popups at the foot of the panel."
illustrations:
  - id: extraction-header-anatomy
    brief: "An annotated breakdown of the FASTA header line '>NG_000007:70545-72152 [NG_000007:70545-72152, 1-based] [1608 bp]'. Three labeled parts, the leading region name, the bracketed coordinate token with its '1-based' label, and the bracketed length token, each with a lead line to a short explanation. Below it a second variant of the same header carrying an extra '[reverse complement]' token, labeled as the token that appears only when the extraction was flipped. Use IBM Plex Mono for the header text, Lungfish Creamsicle for the lead lines and labels, Deep Ink for the explanatory text."
glossary_refs: [annotation-track, bed, bundle, cds, codon, command-line-flag, coordinate, exon, extraction, fasta, fixture, genbank, genetic-code, half-open, inspector, intron, open-reading-frame, provenance, reading-frame, reference-bundle, required-setup-pack, reverse-complement, samtools, sequence-viewport, sidebar, strand, table-drawer, zero-based]
features_refs: [sequence.extract-region-bundle, sequence.extract-features, sequence.annotate, export.sequences, bundle.merge]
fixtures_refs: [hbb-gene]
brand_reviewed: false
lead_approved: false
---

## What it is

An [extraction](../../GLOSSARY.md#extraction) copies part of a sequence. Lungfish Genome Explorer (LGE) takes the bases from a [reference bundle](../../GLOSSARY.md#reference-bundle), where it stores the sequence and any annotations. A [bundle](../../GLOSSARY.md#bundle) is a folder LGE treats as one item, as [What bundle means](../01-foundations/06-the-lungfish-project.md#what-bundle-means) explains.

You can extract the region on screen in the [sequence viewport](../../GLOSSARY.md#sequence-viewport), the panel that shows the bases. You can also extract a feature, such as a gene, using the coordinates in its annotation. On the command line, you can extract all features of a chosen type, such as genes or exons, from one annotation track. Depending on how you extract the sequence, you can create a new bundle, write a [FASTA](../../GLOSSARY.md#fasta) file, or copy FASTA text to the clipboard. In FASTA, the line starting with `>` names the sequence, and the lines below give its bases.

**Find ORFs** scans for [open reading frames](../../GLOSSARY.md#open-reading-frame). By default, LGE looks for a start [codon](../../GLOSSARY.md#codon) and reads to the first stop codon in the same frame. A codon is a group of three bases that specifies an amino acid or signals a stop. The reading frame tells you where to start grouping those bases in threes. LGE marks the candidates on a new [annotation track](../../GLOSSARY.md#annotation-track) beside the existing features.

**Export Sequences** writes a bundle’s sequences to FASTA or [GenBank](../../GLOSSARY.md#genbank) for use in another program. **Merge Into New Bundle** copies the records from two or more bundles into one bundle.

## Why you would do this

We’ll work with `NG_000007`, the chromosome 11 sequence we opened in [Importing and Viewing a Sequence](01-importing-and-viewing.md). The record spans 81,706 bases and includes the human beta-globin cluster. Its annotations list eight genes. HBB, which encodes the beta chain of adult hemoglobin, spans positions 70545 through 72152. Count both endpoints and you get 1,608 bases, about two percent of the record.

To use HBB as its own mapping reference, extract the region marked by the gene annotation. If you want the sequence that encodes the protein, extract the [CDS](../../GLOSSARY.md#cds), or coding sequence. For HBB, LGE joins the coding parts of three exons in order. It includes `GAG`, the codon affected by the sickle cell variant, at 70613–70615 in the reference. [Finding the sickle cell codon in the HBB record](../01-foundations/01-what-is-a-genome.md#finding-the-sickle-cell-codon-on-paper) shows how we got those coordinates. You can export the entire annotated record as GenBank or collect it with the five primate mitochondrial records in one bundle.

We’ll also compare what **Find ORFs** reports with the curated HBB annotation. The scan looks at the genomic sequence, so it can report candidates that extend into introns. The curated coding sequence marks which parts of the exons the cell uses to make the protein.

## Before you start

Open a project as described in [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure). To follow along with the practice data, choose **Help > Demo Projects…** and open Genes and Sequences, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) shows. In the [sidebar](../../GLOSSARY.md#sidebar), click `NG_000007.3` under **Reference Sequences**. The merge also uses the `primate-mito` bundle beside it. Its source FASTA is in **Practice Data**.

To import your own copy of the HBB [fixture](../../GLOSSARY.md#fixture), get `NG_000007.3.gb` from the [hbb-gene fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/hbb-gene), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains. Then follow [Importing and Viewing a Sequence](01-importing-and-viewing.md). The bundle uses `NG_000007.3` as its name, and the sequence inside it uses `NG_000007`. The `.3` in the bundle name identifies the version of the source sequence.

LGE uses [samtools](../../GLOSSARY.md#samtools) to index the sequence in a new bundle so it can jump directly to a position. Samtools comes with the [Required Setup pack](../../GLOSSARY.md#required-setup-pack). To check the pack, open **Tools > Plugin Manager…** and choose **Packs**. That’s the only pack you need. Once the pack and demo project are on your Mac, you can work offline. With these practice files, most steps take a few seconds.

## Procedure

### Extract the region the viewport is showing

First, extract HBB by entering the gene’s coordinates in the viewport. The next procedure extracts the same gene from its annotation.

1. In the ruler, the numbered strip across the top of the viewport, click the location box in its top bar, just left of the zoom buttons at the right end. Press Cmd-A to select the text, enter `70545-72152`, and press Return. On a bundle holding one sequence you can leave the sequence name off, and **Sequence > Go to Location…** (Cmd-L) accepts the same text.

2. Check that the location box reads `NG_000007:70,545-72,152`. The sheet in the next step shows the same range without commas under **Source**, `NG_000007:70545-72152`. The cut is the view as it stands when you choose the menu item, not a mouse selection. A typed range is cut exactly, but moving the view changes the cut. Clicking the HBB gene row in the [table drawer](../../GLOSSARY.md#table-drawer) adds 1,000 bases on either side. **Zoom to Annotation** adds about 80 bases on either side. If you use either of those controls, enter the HBB range again before extracting it.

3. Choose **Sequence > Extract Visible Region…** (Cmd-Shift-E). A sheet titled Extract Sequence opens with a scissors icon and a Source group naming the region.

    <!-- SHOT: extract-region-dialog -->

4. Choose **New Bundle** under **Action**, enter `HBB-gene` under **Bundle Name**, and click **Extract**.

5. Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). Its row reads Extracting followed by the region's name, and its **Log** button shows under **Command** the typed command that LGE runs for you, `lungfish-cli extract sequence --bundle`. Cancel on the row stops the run before the bundle appears.

The new bundle appears in the project's `Extractions/` folder in the sidebar. If no project is open and the source sits outside any project, it writes to a folder named `Lungfish Extractions` in your Documents folder instead.

### Extract one annotated feature

Choose **Sequence > Go to Gene…** (Cmd-Opt-G), enter `HBB`, and click **Go**. Click the HBB feature below the bases and check for **Gene** in the Inspector’s **Type** row. If you selected a different type of feature, click the gene block. Right-click that block. On a trackpad with no second button, hold Control and click. Choose **Extract Sequence…**, and a sheet also titled Extract Sequence opens. The heading reads “1 selected” because the sheet will write one FASTA record for HBB. Under **Destination**, choose **Save as Bundle**. Leave **Name** as `HBB` and click **Create Bundle**.

<!-- SHOT: hbb-annotation-context-menu -->

Save as Bundle on this route imports the extracted FASTA the way any FASTA is imported, so the new bundle lands in the project's `Reference Sequences/` folder rather than in `Extractions/`, and its Operations Panel row reads Reference Import. A FASTA file holds no features, so this bundle has no annotation track.

The bases come from the feature's recorded coordinates rather than from the screen, and they come out in the feature's own reading direction. A feature on the minus [strand](../../GLOSSARY.md#strand), the DNA chain opposite the one LGE draws, comes out [reverse-complemented](../../GLOSSARY.md#reverse-complement), with each base swapped for its partner and the order flipped. A spliced CDS, mRNA, or transcript comes out with its [exons](../../GLOSSARY.md#exon), the pieces kept in the mature message, joined end to end and its [introns](../../GLOSSARY.md#intron), the pieces spliced out, left behind. For the full HBB span, choose the **Gene** block. For the joined coding segments, choose the **CDS** block. You can also choose an exon block to extract that exon alone.

The same menu's **Copy** submenu skips the sheet and puts text straight on the clipboard, as [Right-click actions](01-importing-and-viewing.md#right-click-actions) lists.

### Copy the visible region without a sheet

**Sequence > Copy Visible Region as FASTA** (Cmd-Shift-C) puts the bases the viewport is showing on the clipboard as FASTA text and opens nothing. It does what **Copy as FASTA** does in the sheet with both flanks at 0 and Reverse Complement off. Frame the region first, exactly as in the first procedure, and paste it into a text editor such as TextEdit, where the first line is the header.

### Mark open reading frames

A [reading frame](../../GLOSSARY.md#reading-frame) is the offset from which triplets are counted. Six exist. Frames +1, +2, and +3 start 0, 1, and 2 bases into the scanned range and read forward, and frames -1, -2, and -3 do the same on the [reverse complement](../../GLOSSARY.md#reverse-complement), the other strand read in its own direction. Human genes almost always start with `ATG`, the codon for methionine, and Settings names the rarer starts the codon tables also accept.

1. Decide what to scan. With no selection, Find ORFs scans the whole sequence. A single stray click in the bases leaves a one-base selection behind, so press Escape to clear it, and look in the Inspector, which shows a Selected Region view while one exists. To scan the HBB region, enter `70545-72152` in the location box, then drag across the bases from the left edge of the viewport to the right. In the next step, check the range the dialog received. The selected range can differ from 70545 by a few bases at the left end and from 72152 by 10 to 25 bases at the right end.

2. Choose **Sequence > Find ORFs…**. The dialog names the sequence and the range it will scan, counted from 1, so the whole record reads `NG_000007:1-81706`, and its foot holds the **Cancel** and **Run** buttons that [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) describes.

    <!-- SHOT: find-orfs-dialog -->

3. Under **Translation**, change **Minimum ORF length** from 100 to 300 for this example. Leave the other translation settings at their defaults. If you have run Find ORFs on this bundle before, also give **Track ID**, under Output, a new name, because a repeated ID stops the run.

4. Click **Run**, and watch the Find ORFs row in the Operations Panel.

When the row finishes, the viewport draws the new track beside the imported one. Click an ORF to select it and read its details in the [Inspector](../../GLOSSARY.md#inspector), which **View > Show Inspector** (Cmd-Opt-I) opens if it is hidden. Removing a whole track you no longer want is covered in [Remove a track](01-importing-and-viewing.md#remove-a-track).

### Export sequences

Export writes a bundle's sequences to an ordinary file, so a program outside LGE can read them. A GenBank file also carries the features.

1. Click the `NG_000007.3` bundle in the sidebar.

2. Choose **File > Export > Sequences (FASTA/GenBank)…**, or right-click the bundle and choose **Export Sequences…**. A save panel opens with **Format** and **Compression** popups at its foot.

    <!-- SHOT: export-sequences-sheet -->

3. Choose **GenBank** under **Format** and leave **Compression** on **None**. The suggested filename is `NG_000007.3.gbk`. Choose where to save it and click **Save**.

4. Watch the export's row in the Operations Panel, which records the `lungfish-cli convert` command it runs. The **Export Complete** alert reports one sequence for `NG_000007.3`. Click **Show in Finder** to see the exported file.

With several reference bundles selected, the menu item's label counts them, as in **Export 2 Sequences…**, and LGE asks for a folder and writes one file per bundle there.

### Merge reference bundles

Merging copies the sequences of two or more reference bundles into one new bundle and leaves the originals as they were. Do it when one later step should see all the sequences at once.

1. In the sidebar, click `NG_000007.3`, then Command-click `primate-mito` to select both reference bundles.

2. Right-click either one and choose **Merge Into New Bundle…**. With the sidebar active, **Selection > Sidebar Item > Merge Into New Bundle…** does the same.

3. In **Merge into New Bundle**, use the suggested name `NG_000007.3 merged` and click **Merge**.

Both source bundles are under `Reference Sequences/`, so the merged bundle appears there too. Its row in the Operations Panel records the `lungfish-cli bundle merge` command, and Cancel on the row stops the merge before the bundle appears.

## Settings

### The Extract Visible Region sheet

The sheet from **Sequence > Extract Visible Region…** holds the controls below. Each flank field carries preset buttons reading 100, 500, 1000, and 5000 that fill the field.

**Action.** Chooses what Extract does with the bases, from a picker reading Copy as FASTA and New Bundle. Copy as FASTA is preselected, because a quick paste is the commonest use. Pick New Bundle when the piece will feed another LGE operation. On the command line, New Bundle is `--bundle` with an `-o` name that ends in `.lungfishref`, and Copy as FASTA is the command's plain FASTA output.

**Bundle Name.** Names the new bundle and appears only when Action is New Bundle. The suggested name uses the region’s coordinates with an underscore in place of the colon. For this example, change `NG_000007_70545-72152` to `HBB-gene`.

**5' Flank.** Adds this many extra bases at the left end of the region, its 5′ side on the plus strand even when Reverse Complement is on, so the extraction carries context the framing left out. The default is 0, because the usual request is the region and nothing more. Raise it when the piece needs its surroundings, for example the promoter just upstream of a plus-strand gene. On the command line this is `--flank-5`.

**3' Flank.** Adds this many extra bases after the region, on its 3′ side. The default is 0, for the same reason. Raise it together with 5′ Flank when you want equal padding on both ends. On the command line this is `--flank-3`.

**Reverse Complement.** Writes the extraction as its reverse complement. It starts off, because a framed region has no strand of its own and reads along the plus strand. Turn it on when the gene you framed sits on the minus strand and you want it in its coding direction. On the command line this is `--reverse-complement`.

**Concatenate Exons (remove introns).** Joins a spliced feature's exons into one sequence with the introns dropped, and starts on when it appears. The sheet draws it only for a spliced feature, and the window opens this sheet only for a framed region, so no sheet in the window shows it. The right-click route does the same joining for you on a spliced CDS, mRNA, or transcript. On the command line this is `--concatenate-exons`, which works only with `--feature-name`.

### The Extract Sequence sheet from a right-click

**Destination.** Chooses where the extracted sequence goes, from four choices reading **Save as Bundle**, **Save to File…** for a FASTA file, **Copy to Clipboard** for FASTA text, and **Share…** for the macOS share sheet. **Save as Bundle** is preselected, because a bundle is the form another LGE operation can use. Pick **Save to File…** or **Share…** when the sequence is leaving the app, and **Copy to Clipboard** for a quick paste. This setting has no command-line flag.

**Name.** Names the new bundle or file. It arrives holding the feature's own name, such as `HBB`, and hides for Copy to Clipboard and Share…, which need no name. Change it when the feature's name will not tell this extraction apart from the next one. For Save as Bundle, this is `--name` of `lungfish-cli import fasta`. The other destinations have no flag.

**Create Bundle / Save / Copy / Share.** Runs the extraction, under whichever label matches the destination you picked. It has no default, because it is a button rather than a value. Click it once the destination and the name read the way you want. This setting has no command-line flag.

### The Find ORFs dialog

**+1, +2, +3, -1, -2, -3.** Chooses which reading frames the scan covers, with one checkbox per frame under Reading frames. All six start selected, because a stretch nobody has annotated could code on either strand in any frame. Clear frames you know are empty, such as the three minus frames when you scan a CDS you extracted yourself. On the command line this is `--frames`.

**Codon table.** Chooses the [genetic code](../../GLOSSARY.md#genetic-code), the table that maps each codon to an amino acid and lists which codons may start a protein. The default is `1 - Standard`, the code of human nuclear genes, which fits the HBB record. Switch to `2 - Vertebrate Mitochondrial` for human or macaque mitochondrial DNA, or to `11 - Bacterial, Archaeal and Plant Plastid` for bacteria, whose table already lists `GTG` and `TTG` as starts. On the command line this is `--table`.

**Minimum ORF length.** Discards any ORF shorter than this many nucleotides, counted from the first base of the start codon to the last base of the stop codon. The default is 100, about 33 codons, which is lenient, since random DNA has a stop codon about once in every 21 codons, so short ORFs arise by chance, while a real human coding sequence usually runs from a few hundred to a few thousand bases and the HBB CDS is 444. Raise it to 300 or more on a sequence of tens of thousands of bases to trim chance matches, and lower it only when you are looking for a known short peptide. On the command line this is `--min-length`.

**Track name.** Sets the label the new track shows in the viewport and the table drawer. It arrives filled with the sequence name followed by ` ORFs`, so on this record it reads `NG_000007 ORFs`. Change it when one bundle will hold several ORF tracks, for example one per codon table. On the command line this is `--track-name`.

**Track ID.** Sets the internal identifier the bundle stores for the track, which may use only letters, numbers, underscores, and hyphens. It arrives filled with `orfs_` and the sequence name in lower case, so on this record it reads `orfs_ng_000007`. Change it before a second run on the same bundle, because a run whose ID is already taken stops with an "Annotation track already exists" error. On the command line this is `--track-id`.

**Include partial ORFs.** Also keeps an ORF that has a start codon but reaches the end of the scanned range before any stop. It starts off, because such a stretch has no known end and its length is only a lower bound. Turn it on when you scan a fragment or a selection that may cut a real gene short. On the command line this is `--include-partial`.

**Allow alternative starts.** Adds `GTG`, `TTG`, and `CTG` to the codons that may open an ORF, on top of the starts the codon table already lists. It starts off, which is enough for human sequence because LGE's `1 - Standard` table already accepts `ATG`, `TTG`, and `CTG` as starts, so turning it on adds only `GTG`. Turn it on only when a gene you expect is missing and may open with one of the three under the table you chose, for example a `GTG` start under `1 - Standard`. On the command line this is `--allow-alternative-starts`.

### The Export Sequences save panel

**Format.** Chooses the file format, between FASTA and GenBank. FASTA holds names and bases only, and GenBank also holds the annotations, the features drawn on the sequence. The default is FASTA, which every sequence program reads. Choose GenBank when the annotations must travel with the sequence. On the command line this is `--to-format`.

**Compression.** Writes the file compressed with gzip or zstd, two compression formats, and adds the matching extension, offering None, gzip (.gz), and zstd (.zst). The default is None, so the file opens in any text editor. Choose gzip for a file of several megabytes or more that you will share, since most programs on any system read gzip. On the command line this is `--compress`.

### The Merge into New Bundle alert

**(bundle name).** Names the merged bundle, through the one unlabeled field of the alert. It arrives holding the first selected bundle's name followed by merged, so the new bundle sorts beside its source. For these two references, you could use `HBB and primate mito`. On the command line this is `--name`.

## Reading the results

### Counting from one and from zero {#counting-from-one-and-from-zero}

The ruler labels the first base 1 on both the human HBB record and a SARS-CoV-2 reference.

!!! note "The counting rule"
    The viewer counts the first base as 1 and includes both ends of a range. [BED](../../GLOSSARY.md#bed) counts the first base as 0 and excludes the end coordinate. The [flags](../../GLOSSARY.md#command-line-flag) `--start` and `--end` of `lungfish-cli sequence annotate-orfs` and `lungfish-cli sequence add-annotation` use the BED convention. To bring BED coordinates into **Go to Location…**, add 1 to the start and keep the end. To use coordinates from the viewer with either command, subtract 1 from the start and keep the end.

Both rows describe the first three bases. The BED notation `0-3` includes positions 0, 1, and 2. See [Coordinate](../../GLOSSARY.md#coordinate), [zero-based](../../GLOSSARY.md#zero-based), and [half-open](../../GLOSSARY.md#half-open) for the terms.

| Counting habit | Where you meet it | First three bases |
|---|---|---|
| From 1, both ends included | The record, the ruler, Go to Location, the table drawer, extraction headers, default bundle names, ORF names, `extract sequence` | `1-3` |
| From 0, end left out | BED files, the `--start` and `--end` of `sequence annotate-orfs` and `sequence add-annotation` | `0-3` (BED) |

The HBB codon at 70613 through 70615 in the viewer starts at 70612 in BED and keeps 70615 as the end. To get the length from BED, subtract the start from the end. In the viewer, add 1 to that difference because both positions count. [Standard annotation formats](../appendices/file-formats.md#standard-annotation-formats) works through another BED row.

### The FASTA header

The FASTA header gives the extraction name, the coordinates on the source sequence, and the number of bases in the extracted sequence. A feature extraction can also list its type, strand, and how LGE assembled the bases.

```text
>NAME [SEQUENCE:START-END, 1-based] [TYPE] [strand: +] [reverse complement] [exons concatenated] [feature orientation] [LENGTH bp]
```

For the visible HBB span, the header gives the name, coordinates, and length. The `1-based` label tells you where counting starts. In these headers, both ends are included.

```text
>NG_000007:70545-72152 [NG_000007:70545-72152, 1-based] [1608 bp]
```

<!-- ILLUSTRATION: extraction-header-anatomy -->

A right-click extraction can start with a feature name such as `HBB` and give its type, such as `gene` or `CDS`, and its strand. `[reverse complement]` means the bases are written in the opposite orientation to the displayed reference. `[exons concatenated]` means LGE joined the annotated blocks without the intervening sequence. In a spliced CDS these blocks are the coding parts of the exons. `[feature orientation]` means the sequence reads 5′ to 3′ along the feature’s strand.

For a visible-region extraction, the default name gives the requested range. The bracketed coordinates give the span LGE extracted, including any flanking bases. Both use the same counting as **Go to Location…**. The HBB gene span contains 1608 bases because 72152 minus 70545 plus 1 is 1608. With **100** bases on each side of the three-base sickle cell codon, the default name still shows 70613 to 70615. The extracted sequence covers 70513 through 70715, for 203 bases.

```text
>NG_000007:70613-70615 [NG_000007:70513-70715, 1-based] [203 bp]
```

### The new bundle

A visible-region extraction saved as a reference bundle carries across annotations and variants from that span of the source bundle. In `HBB-gene`, look for the HBB gene block below the bases.

### The ORF track

In a complete open reading frame (ORF), the scan finds a start codon and reads in triplets up to a stop codon in the same frame. The track puts the frame and coordinates in the feature name. The details give the nucleotide and amino acid lengths, the codon table, the predicted translation, and whether the ORF is partial.

The command-line example scans HBB positions 70545 through 72152 and finds one ORF at a minimum length of 300 nucleotides. Its name, `ORF_+1_70659_71060`, gives its frame and source coordinates in the viewer’s convention. The span contains 402 nucleotides, or 134 codons including the stop codon. Its predicted translation starts `MKLVVRPWAGWYQGYKTGL`. The frame is relative to the start of the scan. Moving the start by a base or two can change the frame label for the same genomic span to +2 or +3.

The GenBank record gives the annotated HBB coding sequence as `join(70595..70686,70817..71039,71890..72018)`. Each range includes both endpoints and gives the coding part of one exon. The three intervals contribute 444 bases in all. They contain 147 amino-acid codons and one stop codon.

The predicted ORF starts within the first exon and reads through the first intron before reaching a stop. The annotated CDS joins three coding intervals and skips the introns. A long stretch between start and stop codons gives you a candidate coding sequence. The curated track shows which bases are joined in the HBB transcript.

### The exported file and the merged bundle

A GenBank export includes the feature table, which lists annotations with their types and ranges. See [the file formats appendix](../appendices/file-formats.md) for what each format preserves.

The merged bundle has six sequences, one from the HBB record and five from the mitochondrial collection. Each imported annotation track keeps its own name based on the bundle it came from.

### Every feature of one type

The Terminal example in [On the command line](#on-the-command-line) exports all the features of type `gene` from the imported track. It produces a bundle with eight sequences. The `source=` field gives the original coordinates, counted from 1, and the `strand=` field gives the feature’s orientation.

```text
>OR51AB1P source=NG_000007:5265-6149 strand=+
>HBE1 source=NG_000007:27671-29271 strand=+
>HBG2 source=NG_000007:42835-44428 strand=+
>HBG1 source=NG_000007:47759-49344 strand=+
>BGLT3 source=NG_000007:52070-53062 strand=+
>HBBP1 source=NG_000007:54024-55662 strand=+
>HBD source=NG_000007:63133-64778 strand=+
>HBB source=NG_000007:70545-72152 strand=+
```

The HBB header gives the same span as the gene annotation. The record also includes `OR51AB1P` and `HBBP1` as gene features. Both are annotated as pseudogenes, sequences related to protein-coding genes that have lost their protein-coding function.

## What good looks like

The HBB genomic span should give a FASTA header with 1608 bases. Before saving a new bundle, check the **Source** range in the sheet. You can use **Copy as FASTA** and read the header in TextEdit. If the length differs, check the viewport range and the flank fields. An extraction from the HBB gene block uses the annotated span.

In the extracted bundle, the first base of the extracted sequence is at position 1. Type `1-21` into the location box or look at the start of the pasted sequence in TextEdit. The HBB genomic span starts `ACATTTGCTTCTGACACAACT`. The spliced HBB coding sequence starts `ATG GTG CAT CTG ACT CCT GAG GAG` when written in triplets. The seventh triplet is the sickle cell codon.

Check that the extraction’s [provenance](../../GLOSSARY.md#provenance) record names the source bundle you intended. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows where to look.

For the human ORF example, check the span in the dialog and count the ORF rows in the drawer. With the default minimum of 100 nucleotides, the 1,608-base HBB span gives 11 ORFs. If the count differs, compare the range and settings with the example. A single click can leave a one-base selection while the viewport still shows the full span.

Check the sequence count in **Export Complete**. For the HBB record it should be 1. If the input is empty, the **Could not export the sequences** alert identifies the source. If a merge stops, read the alert. LGE rejects a merge if a source contains a variant, signal, or alignment track, or if two sources use the same sequence name.

## On the command line

You can skip this section. The block below follows the convention in [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block), which also explains Terminal. The basic flags of `convert` and `extract sequence` are in [Sequence utilities](../appendices/cli-reference.md#sequence-utilities), those of `bundle extract-annotations` and `sequence annotate-orfs` are in [Reference bundles](../appendices/cli-reference.md#reference-bundles), and `--help` after a command's name lists all of them.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Genes and Sequences.lungfish"
HBB="$PROJECT/Reference Sequences/NG_000007.3.lungfishref"

# Cut the HBB gene span into a new bundle, as New Bundle does, keeping its tracks.
lungfish-cli extract sequence "$HBB" NG_000007:70545-72152 --bundle \
  -o "$PROJECT/Extractions/HBB-gene-cli.lungfishref"

# Pull every gene feature out of the imported track as its own record.
lungfish-cli bundle extract-annotations \
  --bundle "$HBB" --track imported_annotations --feature-type gene \
  --output-bundle "$PROJECT/Reference Sequences/hbb-genes.lungfishref"

# Scan the HBB gene span for ORFs. --start counts from 0, so 70545 becomes 70544.
lungfish-cli sequence annotate-orfs "$HBB" \
  --sequence NG_000007 --start 70544 --end 72152 \
  --min-length 300 --track-name "HBB ORFs" --track-id hbb_orfs

# Export the record as GenBank, then merge it with the primate genomes.
lungfish-cli convert "$HBB" --to "$HOME/Desktop/NG_000007.3.gb" \
  --to-format genbank --include-annotations
lungfish-cli bundle merge "$HBB" "$PROJECT/Reference Sequences/primate-mito.lungfishref" \
  --name "NG_000007.3 merged"
```

Two differences change results. First, `extract sequence` cuts exactly the range you name, counted from 1 with both ends included, whatever the window shows. Without `--bundle` it reads a FASTA file and writes the same `[NG_000007:70545-72152, 1-based]` header the window does. Second, `sequence annotate-orfs` counts `--start` and `--end` from 0 with the end left out, as the counting rule says, yet still names the ORF `ORF_+1_70659_71060`, counted from 1. `bundle extract-annotations` writes a feature of several blocks as its blocks joined in order, and a minus-strand feature as the reverse complement of that join, as the right-click route does for a CDS. With `--feature-type CDS` the HBB CDS is the 444 bases of its three exons, 70595-70686, 70817-71039 and 71890-72018, and its header lists the three ranges, `source=NG_000007:70595-70686,70817-71039,71890-72018 strand=+`. A feature of one block, such as a gene, keeps its whole span in one range.

## Next

Continue to [Aligning Sequences](04-aligning-sequences.md), which lines several sequences up column by column so the differences between them become visible. It uses five primate mitochondrial genomes, one of them the human record from [Downloading from NCBI](02-downloading-from-ncbi.md).
