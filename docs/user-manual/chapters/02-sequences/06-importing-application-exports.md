---
title: Importing Exports from Other Apps
chapter_id: 02-sequences/06-importing-application-exports
audience: bench-scientist
prereqs: [01-foundations/06-the-lungfish-project, 02-sequences/01-importing-and-viewing]
estimated_reading_min: 14
task: Import a Geneious archive or another application's export folder as reference and annotation bundles.
tags: [import, geneious, application-export, reference, annotation, migration]
tools: []
parameters_refs: []
entry_points:
  - "File > Import Center… (Cmd-Shift-I) > Application Exports > Geneious Export"
  - "CLI: lungfish-cli import geneious"
  - "CLI: lungfish-cli import application-export"
shots:
  - id: application-export-card
    caption: "The Import Center on its Application Exports tab, showing the Geneious Export card."
  - id: application-export-result
    caption: "The sidebar after the command-line import of the application export fixture, with its collection open under Application Exports."
illustrations: []
glossary_refs: [bundle, project, fasta, genbank, embl, reference-bundle, annotation-track, fixture, refseqgene, vcf, csv, msa, gff, bam, fastq, required-setup-pack, import-center, operations-panel, sidebar, sequence-viewport, terminal, command-line-flag, json, provenance, checksum, variant-track]
features_refs: [import.application-export]
fixtures_refs: [application-export-hbb]
brand_reviewed: false
lead_approved: false
---

<!-- SCOPE: Importing a Geneious archive or another application's export folder as reference and annotation bundles. -->

## What it is

An application export is the file or folder a program creates when you export records or a project. For example, a `.geneious` archive is one file that contains documents exported from Geneious. CLC Workbench and Benchling can export folders of files. Lungfish Genome Explorer (LGE) puts the results of an import in a project collection, a folder in your [project](../../GLOSSARY.md#project). When LGE can convert a record, it writes a [bundle](../../GLOSSARY.md#bundle), a folder the app treats as one item.

A [FASTA](../../GLOSSARY.md#fasta) file lists sequence names and letters. A [GenBank](../../GLOSSARY.md#genbank) or [EMBL](../../GLOSSARY.md#embl) record can also list features, such as the location of a gene. Both importers can turn these files into [reference bundles](../../GLOSSARY.md#reference-bundle), the `.lungfishref` folders that contain the sequences and their tracks. If the record includes a feature table, LGE adds it as an [annotation track](../../GLOSSARY.md#annotation-track). The track groups the features so you can see them alongside the sequence.

The **Geneious Export** card runs `import geneious`. It reads nucleotide sequences and annotations from one kind of Geneious document, the sequence list. The general importer, `import application-export`, runs from the command line in [Terminal](../../GLOSSARY.md#terminal), the Mac app for entering commands. It also makes bundles from supported alignment and tree files.

An export can include files LGE doesn’t convert automatically, such as reads, variants, tables, or a file in the other app’s own format. Depending on the importer and its settings, LGE may keep one as a binary artifact, an unchanged copy even if the file is plain text. The import report summarizes the result. The inventory lists the files and shows what LGE converted, copied, or skipped. You read that inventory the same way in an existing collection of human records or a separate collection of SARS-CoV-2 records. Settings and workflows stored only in the other program stay there. [Which files LGE converts, copies, or skips](#what-an-export-import-keeps-and-leaves-out) explains what to expect from a Geneious archive.

## Why you would do this

If your lab annotated references in another program, an export lets you bring the sequences and annotations into LGE together. You can use the resulting references anywhere LGE asks for a reference bundle.

We’ll use the application-export-hbb [fixture](../../GLOSSARY.md#fixture). A script made this practice export using sequence from the public [RefSeqGene](../../GLOSSARY.md#refseqgene) record `NG_000007.3`, which covers the human beta-globin region on chromosome 11. The `hbb-sequence-library` folder contains three files. `HBB_region.gb` is a GenBank record of 3,000 bases with 42 features. HBB encodes the beta chain of adult hemoglobin. `HBB_region.vcf` is a [VCF](../../GLOSSARY.md#vcf), a table of variant calls. It records the sickle cell variant as an `A` to `T` change at position 614 of this reference. `index.csv` is a one-row library index in [CSV](../../GLOSSARY.md#csv), a text table with comma-separated fields. The zip archive includes the same three files.

Both importers turn the GenBank file into a reference bundle with all 42 features. The general importer copies the variant file and library index separately and reports a warning for each. The Geneious importer skips both by default and can copy them if requested.

## Choosing a tool

Use the Geneious importer for Geneious exports and the general importer for exports from the other programs listed below.

The **Geneious Export** card is on the **Application Exports** tab of the [Import Center](../../GLOSSARY.md#import-center). It runs `lungfish-cli import geneious`, which you can also run in Terminal. The importer accepts a `.geneious` archive, an export folder, or a single exported file. It reads nucleotide sequences and their annotations from native Geneious sequence lists and converts FASTA, GenBank, and EMBL files to reference bundles. By default it lists other items in the inventory without copying them. It keeps a copy of the original export only if you ask for one.

Use `lungfish-cli import application-export` for the other kinds of exports listed below. An export kind is a short name, such as `clc-workbench`, that you enter before the export path. The source can be a folder, a `.zip`, `.qza`, or `.qzv` archive, or a single file. In addition to reference bundles, this importer can make `.lungfishmsa` bundles from files with a [multiple sequence alignment](../../GLOSSARY.md#msa), and `.lungfishtree` bundles from tree files. In the usual mode it keeps a copy of the source and preserves unconverted files with one warning each. Run it from the command line.

| Tool | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| **Geneious Export** card, `import geneious` | `.geneious` archives and Geneious export folders | The export came from Geneious | The export came from another program |
| `import application-export` | Exports of the 9 kinds in the next table | The export came from CLC Workbench, Benchling, QIIME 2, or another program the table names | The export is a Geneious archive, whose sequences only the Geneious importer decodes |

The kind supplies a label for the collection and its report. LGE identifies files by type. For two of the nine kinds, `alignment-tree` and `phylogenetics-result-set`, it checks for alignments and trees first. With these kinds, LGE reads a FASTA as an alignment if it has at least two equal-length sequences and either contains a gap character, `-` or `.`, or has `align`, `msa`, `mafft`, or `muscle` in the file name. For these two kinds, LGE saves the converted bundles and skips the other data files. They report an import failure if a file recognized as an alignment or tree can’t be read.

| Kind | Meant for | Collection name ends with |
|---|---|---|
| `clc-workbench` | A CLC Workbench export | `CLC Workbench Import` |
| `dnastar-lasergene` | A DNASTAR Lasergene or GenVision export | `DNASTAR Lasergene Import` |
| `benchling-bulk` | A Benchling bulk export | `Benchling Bulk Import` |
| `sequence-design-library` | A sequence design library export | `Sequence Library Import` |
| `alignment-tree` | An alignment or tree export | `Alignment Tree Import` |
| `sequencing-platform-run-folder` | A sequencing run folder or a downloaded analysis export | `Sequencing Run Import` |
| `phylogenetics-result-set` | A phylogenetics result set | `Phylogenetics Import` |
| `qiime2-archive` | A QIIME 2 archive or exported folder | `QIIME 2 Import` |
| `igv-session-track-set` | An IGV session file or a folder of local tracks | `IGV Session Import` |

A run folder’s reads are kept as file copies. To bring them into LGE as read bundles, see [Importing Sequencing Reads](../03-reads/01-importing-fastq.md).

We’ll use `sequence-design-library` for the HBB practice folder. You can also use that folder with the **Geneious Export** card, which reads ordinary sequence files. For other exports, choose the kind listed for the program that wrote the files, or `alignment-tree` for an export made up of alignments and trees.

## Before you start

Open a writable project as described in [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure). If the window title says `(Read Only)`, use a writable project for the import. For the command-line procedure, start with a project you created in LGE using **File > New Project**. This gives the project a store that LGE can use when you open the result in the app. [On the command line](../01-foundations/06-the-lungfish-project.md#on-the-command-line) explains what `lungfish-cli` expects in a project folder.

The sequence imports use the same tools as the **Reference Sequences** card. Install the [Required Setup pack](../../GLOSSARY.md#required-setup-pack) as described in [Importing and Viewing a Sequence](01-importing-and-viewing.md#before-you-start). That’s the only pack this chapter needs.

In the [application-export-hbb](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/application-export-hbb) folder on GitHub, open `hbb-sequence-library.zip` and click **Download raw file**. Save it under `~/Desktop/lge-docs/` as described in [Fixture files](../01-foundations/06-the-lungfish-project.md#fixture-files). The `~` means your home folder. Create the `lge-docs` folder on your Desktop first if you need it. Double-click the zip in Finder to unpack the `hbb-sequence-library` folder. Keep both for practice, since the command-line importer accepts either. The fixture files total about 24 KB. The README in the GitHub folder gives the source, license, and citation.

## Procedure

### Import a Geneious archive or export folder {#import-a-geneious-archive-with-the-geneious-export-card}

Use the unpacked `hbb-sequence-library` folder for this exercise. The **Geneious Export** card also accepts your own `.geneious` archive or a folder of files exported from Geneious. [Importing and Exporting Data](https://manual.geneious.com/en/latest/ImportExport.html) in the Geneious manual shows how to make an export.

1. Choose **File > Import Center…** (Cmd-Shift-I), then click the **Application Exports** tab. The tab has one card, **Geneious Export**, with the hint `.geneious archive or Geneious export folder`. [The Import Center](../01-foundations/06-the-lungfish-project.md#the-import-center) describes the rest of the window.

    <!-- SHOT: application-export-card -->

2. Drag `hbb-sequence-library` from Finder onto the **Geneious Export** card. You can also click **Import…** on the card and choose the folder. Select one archive or one folder per import.

3. Choose **Operations > Show Operations Panel** (Cmd-Shift-P) to open the [Operations Panel](../../GLOSSARY.md#operations-panel). Look for **Geneious Import**. The detail line names the source. When the row finishes, it reads `Imported` followed by the collection name and, if applicable, a warning count. Click **Log** to read the warnings. While the import is running, **Cancel** stops it before LGE publishes the collection.

4. LGE selects the new collection under `Geneious Imports/` in the [sidebar](../../GLOSSARY.md#sidebar). Open its `LGE Bundles/` folder and click `HBB_region` to see the sequence and its features in the [sequence viewport](../../GLOSSARY.md#sequence-viewport).

The practice collection is `Geneious Imports/hbb-sequence-library Geneious Import/`. It contains one reference bundle, and the import reports no warnings. With its default settings, the card skips `HBB_region.vcf` and `index.csv`. See [Which files LGE converts, copies, or skips](#what-an-export-import-keeps-and-leaves-out) for what happens with other file types.

### Import an application export from Terminal {#import-another-applications-export-folder-with-import-application-export}

Use Terminal to import the same HBB folder as a sequence design library. [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block) explains how to read the lines below.

1. In LGE, choose **File > New Project**. Name it `Export Practice` and save it in `~/Desktop/lge-docs/`. LGE creates a folder named `Export Practice.lungfish`. Close its window before importing from Terminal.

2. Open Terminal from **Applications > Utilities** and enter the commands below. The first line sets `PROJECT` to the folder you just created. In these paths, `$HOME` is your home folder. The next command names the export kind, the source folder, and the project. The `--collection-name` [option](../../GLOSSARY.md#command-line-flag) gives the collection a name. The backslashes tell Terminal that the following lines are part of one command. If Terminal answers that it cannot find `lungfish-cli`, [Finding the program](../appendices/cli-reference.md#finding-the-program) shows how to fix that.

    ```bash
    PROJECT="$HOME/Desktop/lge-docs/Export Practice.lungfish"
    lungfish-cli import application-export sequence-design-library \
      "$HOME/Desktop/lge-docs/hbb-sequence-library" \
      --project "$PROJECT" --collection-name "HBB sequence library"
    ```

3. Look for two lines beginning with `Warning:`, one for `HBB_region.vcf` and one for `index.csv`. The importer keeps unchanged copies of these two files under `Binary Artifacts/`. The last line starts with `Imported` and gives the new collection’s path.

4. In LGE, reopen the project with **File > Open Recent** or **File > Open Project Folder…**. Look under `Application Exports/` in the sidebar for `HBB sequence library Sequence Library Import`.

## Settings

The **Geneious Export** card runs `import geneious` with its defaults. To change what it keeps or how it names the collection, use the command line. The two import commands have different defaults.

| What it controls | `import geneious` and the card | `import application-export` |
|---|---|---|
| The collection's name | The export's own name | The export's own name |
| A full copy of the export in `Source/` | Off, and `--preserve-raw-source` turns it on | On, and `--no-preserve-raw-source` turns it off |
| FASTA, GenBank, and EMBL files become reference bundles | On, and `--no-import-references` turns it off | On, and `--no-import-references` turns it off |
| Copies of the files it does not convert, in `Binary Artifacts/` | Off, and `--preserve-unsupported` turns it on | On, and `--no-preserve-unsupported` turns it off |

`--collection-name` sets the first part of the collection folder's name, which LGE completes with the kind's name and the word Import. The default is the export's own name, which is the folder's name or the archive's file name without its ending, `.geneious` for the Geneious importer and `.zip`, `.qza`, or `.qzv` for the general one, so each collection is easy to match to its source. Give a name when that one is unclear, and expect LGE to turn any character other than a letter, a digit, a space, a hyphen, or an underscore into a space.

`--preserve-raw-source` and `--no-preserve-raw-source` decide whether the collection gets a full copy of the export in its `Source` folder. `import geneious` and the card leave the copy out by default, and `import application-export` makes it, except for `alignment-tree` and `phylogenetics-result-set`, which never make it. Keep the copy when the original export is kept nowhere else, and leave it out when the export is large and safe where it is, since the copy duplicates every file of the export inside the project.

`--no-import-references` turns off conversion of standalone FASTA, GenBank, and EMBL files to reference bundles. Both commands convert those files by default. If you disable conversion and want to keep copies, leave artifact preservation enabled. With `import geneious`, add `--preserve-unsupported`. Sequences decoded from a Geneious sequence list still become reference bundles.

`--preserve-unsupported` and `--no-preserve-unsupported` decide whether every file the import does not convert, such as a VCF, an annotation file, or a report, is copied into the collection's `Binary Artifacts` folder with a warning that names it. `import geneious` and the card leave such files out by default, and `import application-export` copies them, except for the two alignment and tree kinds, which never copy them. Turn copies on, from the command line, for a Geneious export that holds files you mean to attach later, and turn them off for another program's export when you want only the bundles.

## Reading the results

### Where imported bundles and copies go {#the-project-collection-an-export-import-writes}

Each import has its own collection folder in the project. The Geneious card puts it under `Geneious Imports/`. The general importer puts it under `Application Exports/` and combines your collection name with the export kind, as in `HBB sequence library Sequence Library Import`. If that name is taken, LGE adds a number, as in `HBB sequence library Sequence Library Import 2`.

| Inside the collection | What it contains |
|---|---|
| `LGE Bundles/` | Reference bundles and any alignment or tree bundles made by `import application-export` |
| `Binary Artifacts/` | Original files copied as separate artifacts when the option to keep unsupported files is on |
| `Source/` | A copy of the submitted folder, archive, or file, when source copying is on |
| `import-report.md` | A summary of the files found, bundles made, copies kept, and warnings |
| `inventory.json` | One entry per file in [JSON](../../GLOSSARY.md#json), a structured text format, including where the importer put it |

The report and inventory appear in the sidebar beside `LGE Bundles/`. Select either file to preview it. To see the file on disk, right-click it and choose **Show in Finder**.

The collection’s [provenance](../../GLOSSARY.md#provenance) record gives the command, import settings, and file details. LGE saves it as `.lungfish-provenance.json` inside the collection folder and hides it in the sidebar. In Finder, press Cmd-Shift-Period to show hidden files.

<!-- SHOT: application-export-result -->

In `Application Exports/HBB sequence library Sequence Library Import/`, the command-line example makes a reference bundle named `HBB_region` under `LGE Bundles/`. It copies `HBB_region.vcf` and `index.csv` to `Binary Artifacts/`. It also copies the submitted `hbb-sequence-library` folder, with all 3 files, to `Source/`.

Open `HBB_region` to see the single 3,000-base sequence, also named `HBB_region`. **Imported Annotations** has 42 features, including the HBB gene at positions 545 through 2,152. [The table drawer](01-importing-and-viewing.md#the-table-drawer) shows where to find the count. Positions in this slice are 70,000 less than in `NG_000007.3`. The sickle cell codon reads `GAG` at 613 through 615 here and at 70,613 through 70,615 in [Importing and Viewing a Sequence](01-importing-and-viewing.md#go-to-a-position).

Open the report to see what LGE found and where each kind of output went.

| Part of `import-report.md` | What it says for the fixture |
|---|---|
| The opening lines | The source path, the source kind `folder` because you gave a folder, the application export `Sequence Library`, and `Items: 3`, the number of files |
| Counts | 1 file of each kind it recognized, `standaloneReferenceSequence` for `HBB_region.gb`, `variantTrack` for `HBB_region.vcf`, and `report` for `index.csv` |
| Native bundles | The path of `HBB_region.lungfishref` |
| Preserved artifacts | The paths of the copies of `HBB_region.vcf` and `index.csv` |
| Warnings | 1 line for each of those 2 files, saying it was recognized but not converted |

The Geneious report has the same sections. Its opening lines give the Geneious version if the export records it, or `unknown`.

In `inventory.json`, each entry records the file’s path within the export, its kind and size in bytes, and its SHA-256 [checksum](../../GLOSSARY.md#checksum) for checking its contents. The GenBank record is 19,739 bytes, the VCF is 296 bytes, and the index is 128 bytes. The field `lgeDestination` gives the path of the corresponding bundle or artifact within the collection. If the entry has no destination, check the full source copy if you kept one.

### Which files LGE converts, copies, or skips {#what-an-export-import-keeps-and-leaves-out}

The table compares what each importer does by default. The alignment-and-tree-only kinds follow their own rules. One Geneious data file in a `.geneious` archive or export folder can hold several documents.

| File in the export | `import geneious` and the card | `import application-export` |
|---|---|---|
| Nucleotide sequences in a Geneious sequence list | One reference bundle per data file with readable nucleotide sequence lists, with their annotations as a track | Copies the containing `.geneious` data file as a whole |
| A Geneious document other than a nucleotide sequence list, such as a protein list | Left out of the bundles | Copies the containing data file as a whole |
| A FASTA, GenBank, or EMBL file, compressed or not | A reference bundle | A reference bundle |
| An alignment file, such as `.aln`, `.phy`, or `.sto` | Left out | A `.lungfishmsa` bundle |
| A tree file, such as `.nwk`, `.tre`, or `.treefile` | Left out | A `.lungfishtree` bundle |
| A standalone annotation file, a table of features with no bases such as [GFF3](../../GLOSSARY.md#gff) or BED | Left out | Copied into `Binary Artifacts/` with a warning |
| A VCF, a [BAM](../../GLOSSARY.md#bam) file of aligned reads, [FASTQ](../../GLOSSARY.md#fastq) reads, a table, or a report | Left out | Copied into `Binary Artifacts/` with a warning |
| Another program's own project file, such as a `.clc` file | Left out | Copied, and not read |
| The export itself | Not copied | Copied into `Source/` |

The inventory also lists files that produced neither a bundle nor an artifact. With `--preserve-unsupported`, `import geneious` copies those unsupported files to `Binary Artifacts/` and adds a warning.

LGE puts the readable nucleotide lists from one Geneious data file into the same reference bundle. Open that bundle as [A FASTA file with several records](01-importing-and-viewing.md#a-fasta-file-with-several-records) describes. LGE names it after the first list or, if the list has no name, after the file. The name follows the rules for `--collection-name` in [Settings](#settings), and spaces become underscores in the folder name.

LGE reads the sequences, names, and annotations from Geneious sequence lists. Other documents, such as native Geneious alignments, assemblies, trees, or notes, remain in the original export. The report counts skipped documents by kind, for example `alignment (1), tree (1)`, even when those documents share a file with an imported sequence list. It leaves history records (`OperationRecordDocument`) out of the count. For a data file larger than 16 MiB, the report says when LGE read the sequence list without checking the rest of that file for other documents.

In `inventory.json`, check the `lgeDestination` field for each Geneious data file. A file with no `lgeDestination` has no separate output. If LGE made a reference bundle from the file, it lists that bundle once even when the file contained several sequences. The fields `geneiousDocumentName` and `geneiousDocumentClass` describe the first document, and `geneiousDocumentCounts` counts documents by class. The inventory’s top-level `documentClasses` lists the document classes found across the export. `DefaultSequenceListDocument` identifies sequence lists.

To use a standalone annotation file with its reference, attach the copy or original with the **Annotation Track** card. See [Attach a standalone annotation file](01-importing-and-viewing.md#attach-a-standalone-annotation-file). To add a VCF as a [variant track](../../GLOSSARY.md#variant-track), open its reference bundle and follow [Importing Existing VCFs](../05-variants/06-importing-existing-vcfs.md#open-the-bundle-the-variants-belong-to). For a BAM, see [Import an alignment somebody else made](../04-alignments/01-mapping-reads-to-a-reference.md#import-an-alignment-somebody-else-made). For read files, see [Importing Sequencing Reads](../03-reads/01-importing-fastq.md).

When LGE decodes a Geneious sequence, it carries over the annotations it can read, including their type, name, coordinates, strand, and qualifiers. Qualifiers are details attached to a feature, such as a name or note. If LGE can read the sequence but cannot translate its annotations, the report can warn you about that document.

## What good looks like

Open the collection and check what was imported before using it.

1. Look for `Imported` in the Operations Panel row or at the end of the command output. For this fixture, `import application-export` reports 2 warnings for the files it copied without converting. The Geneious card leaves those files in the source and lists them in the inventory without warnings.
2. In the report, `Items` should be 3 for this fixture. Hidden files whose names start with a dot do not count. A `.geneious` archive can contain both Geneious data files and `fileData` files. **Items** counts unpacked files, so several documents can be represented by one file.
3. Open the expected reference under `LGE Bundles/`. In the fixture, **Sequence > Go to Location…** (Cmd-L) at `HBB_region:613-615` shows `GAG`.
4. Find any files you still need in `Binary Artifacts/` or in the original export. A file copied as an artifact has no native bundle or attached track.

Importing the zip with `import application-export` gives the same bundle contents and 2 warnings. In this case, `Source/` holds the zip itself and `Binary Artifacts/` keeps the files’ paths within the archive.

A failed general import can leave a partial collection. The Geneious importer prepares the collection separately and publishes it only after that work succeeds. Check the run log and any report before deciding what to keep. If you no longer need a partial folder, right-click it and choose **Move to Trash**. You can also leave it in place and import again. A collection with an existing name receives a counter.

### Finding files the importer skipped {#when-the-import-leaves-out-more-than-you-expected}

For a Geneious item with no `lgeDestination`, check the original export. To keep unsupported files as separate copies in a new collection, repeat the import with `--preserve-unsupported`, as the fifth command in [On the command line](#on-the-command-line) shows.

If an `alignment-tree` or `phylogenetics-result-set` import cannot read an alignment or tree, it fails and leaves the report in the collection with the file named. A general kind such as `sequence-design-library` can continue and report the unreadable file as a warning. Check **Native bundles** in the report to see what LGE made.

## On the command line

The flags of both commands are listed under [`import geneious`](../appendices/cli-reference.md#import-geneious) and [`import application-export`](../appendices/cli-reference.md#import-application-export) in the CLI Reference. The block repeats both procedures on the fixture.

```bash
# 1. In LGE, File > New Project, name it Export Practice, save it in ~/Desktop/lge-docs, then close it.
PROJECT="$HOME/Desktop/lge-docs/Export Practice.lungfish"

# 2. The general importer on the folder, as in the procedure.
lungfish-cli import application-export sequence-design-library \
  "$HOME/Desktop/lge-docs/hbb-sequence-library" \
  --project "$PROJECT" --collection-name "HBB sequence library"

# 3. The same export as a zip, which gives the same bundle and the same 2 warnings.
lungfish-cli import application-export sequence-design-library \
  "$HOME/Desktop/lge-docs/hbb-sequence-library.zip" \
  --project "$PROJECT" --collection-name "HBB sequence library zip"

# 4. The Geneious importer on the same folder, as the Geneious Export card runs it.
lungfish-cli import geneious "$HOME/Desktop/lge-docs/hbb-sequence-library" \
  --project "$PROJECT"

# 5. The Geneious importer again, keeping copies of the VCF and the CSV. Put your own export's path where the folder's is.
lungfish-cli import geneious "$HOME/Desktop/lge-docs/hbb-sequence-library" \
  --project "$PROJECT" --preserve-unsupported
```

## Next

This is the last chapter in Sequences. Continue to [Importing Sequencing Reads](../03-reads/01-importing-fastq.md), the first chapter of Reads (FASTQ), which also takes the reads that came with an export. When you have no export to bring in, [Downloading from NCBI](02-downloading-from-ncbi.md) fetches a record from NCBI straight into the project, and to give the copied VCF a place in its bundle, see [Importing Existing VCFs](../05-variants/06-importing-existing-vcfs.md).
