---
title: The Lungfish Genome Explorer Project
chapter_id: 01-foundations/06-the-lungfish-project
audience: bench-scientist
prereqs: []
estimated_reading_min: 46
task: Get Lungfish Genome Explorer, open a demo project, and learn the project window and its menus, where results land, the Tools menu, the Import Center, operation dialogs, the Inspector, the Operations Panel, the alerts LGE shows, and how the manual's command-line blocks are written.
tags: [foundations, installation, release-channels, project, demo-projects, sidebar, inspector, operations-panel, bundle, import-center, operation-dialogs, tools-menu, fixtures, command-line, ui]
tools: []
parameters_refs: [project.demo-projects, viewer.export-image, window.set-size]
entry_points:
  - Application menu > Check for Updates…
  - File > New Project (Cmd-N)
  - File > Open Project Folder… (Cmd-O)
  - File > Import Center… (Cmd-Shift-I)
  - File > Export > Image (PNG)…
  - File > Manage Project Storage…
  - Help > Demo Projects…
  - View > Show Sidebar (Ctrl-Cmd-S)
  - View > Show Inspector (Cmd-Opt-I)
  - View > Document Inspector
  - Selection > Sidebar Item
  - Operations > Show Operations Panel (Cmd-Shift-P)
  - Window > Move & Resize > Set Size…
shots:
  - id: welcome-window
    caption: "The Lungfish Genome Explorer Welcome window, with the Create Project and Open Project cards, the Recent Projects sidebar item, and the Third-Party Tools card, marked Needs Attention, with its Install button below the cards."
  - id: empty-project-window
    caption: "The Human Mapping and Variants (with results) demo project just opened, with the sidebar on the left, an empty viewport in the center, and the Inspector on the right."
  - id: sidebar-folder-conventions
    caption: "The sidebar of the Human Mapping and Variants (with results) demo project, showing the Analyses group with the minimap2 mapping result above the Imports, Practice Data, and Reference Sequences folders."
  - id: file-export-menu
    caption: "The File > Export submenu open, showing the sequence, annotation, FASTQ, and metadata items, the 12S Result and Distance Matrix items, and the two image items above the Provenance submenu."
  - id: image-export-sheet
    caption: "The save sheet that Image (PNG) opens for the reference bundle inside the mapping result, with the Scope, Format, and Bitmap Scale menus at its foot."
  - id: inspector-fastq-selected
    caption: "The HG002.chr20.10.0-10.5Mb read bundle selected in the sidebar, the FASTQ operations view filling the viewport, and the Inspector showing dataset statistics and sample metadata."
  - id: inspector-fastq-detail
    caption: "The Inspector in close-up for the same read bundle, showing read counts, length and quality statistics, the Ingestion group with the pairing and the two original file names, and the start of the editable metadata fields."
  - id: operations-panel-row
    caption: "A completed human-read trimming operation with its latest log line under the title, its Log button clicked so it reads Hide Log, the Results button beside it, the details pane below the list showing the command and the log output, and the time the run took."
  - id: operations-panel-right-click-menu
    caption: "The right-click menu on a completed trim operation, showing Reveal Output Files, Copy CLI Command, Copy Log, View Log, Reveal Log in Finder, and Clear."
  - id: no-project-open-alert
    caption: "The No Project Open alert that Kraken2 shows when no project is open, asking you to open or create a project first."
  - id: failure-alert-details
    caption: "A failure alert whose title names the step that failed, with its details area open to the error text LGE received."
illustrations:
  - id: mapping-result-layout
    brief: "Two folder trees side by side inside one project folder. On the left, Reference Sequences/ holds GRCh38.chr20.10.0-10.5Mb.lungfishref with only its sequence, labeled 'untouched'. On the right, Analyses/minimap2-<timestamp>/ holds the run's records and a copy of the same reference bundle, and inside that copy an alignments folder with the HG002 minimap2 track and a variants folder with the HG002 bcftools and HG002 LoFreq tracks. An arrow from the left bundle to the copy is labeled 'copied at mapping time'. A caption line names the copy 'the reference bundle inside the mapping result'. Lungfish Creamsicle for folders, Peach for the tracks, Deep Ink for labels and arrows, white background."
  - id: where-derived-references-land
    brief: "Four labeled project folders in a row, each holding one example .lungfishref bundle and a one-line note of how it got there. Reference Sequences/ holds GRCh38.chr20.10.0-10.5Mb (imported by you) and contig_1 (extracted from an assembly). Downloads/ holds NC_012920.1 (fetched from NCBI). Extractions/ holds a region cut out of a reference. Analyses/ holds the reference copy inside a mapping result and a primer-design export bundle. A footer line reads 'Any of these works wherever a dialog asks for a reference.' Lungfish Creamsicle for folders, Deep Ink for text, white background."
glossary_refs: [project, project-store, bundle, reference-bundle, track, alignment-track, variant-track, primer-scheme, extraction, project-lock, inspector, operations-panel, sidebar, provenance, provenance-sidecar, checksum, import-center, plugin-pack, required-setup-pack, metagenomics, paired-end, phred-score, fixture, terminal, shell, command-line-flag, path, home-folder, fastq, bam, vcf, mate, docker]
features_refs: [project.demo-projects, app.welcome, view.layout, window.set-size, sidebar.item-actions, sidebar.copy-name, sidebar.copy-path, project.copy-item, project.storage, viewer.export-image, operations.panel, help.menu]
fixtures_refs: [hg002-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

A Lungfish Genome Explorer (LGE) [project](../../GLOSSARY.md#project) is a folder for your data and the results you make from it. New project folders end in `.lungfish`. You can browse the folder in Finder. To open it in LGE, choose **File > Open Project Folder…**.

Inside the project folder, the hidden `.project.db` is the [project store](../../GLOSSARY.md#project-store). It catalogs sequences and keeps track of edits. The `metadata.json` file records the project’s name and format version.

LGE writes a [provenance](../../GLOSSARY.md#provenance) record with a result so you can see how it was made. The record lists the command, tool version, and details about the files. You can compare a file’s recorded [checksum](../../GLOSSARY.md#checksum) with the checksum of your copy. [Provenance and Reproducibility](08-provenance-and-reproducibility.md#reading-the-results) shows where to read it.

Open a project and you’ll see three panes. The [sidebar](../../GLOSSARY.md#sidebar) lists the project’s contents on the left. Click an item and the viewport in the center shows it, whether it’s a sequence, an alignment, or a result. The [Inspector](../../GLOSSARY.md#inspector) on the right shows details and actions for the item you selected. The [Operations Panel](../../GLOSSARY.md#operations-panel) opens in a separate window. It shows operations for that project and app-wide work such as tool installs.

The rest of the manual uses menu shortcuts as described in [How a shortcut is written here](../appendices/keyboard-shortcuts.md#how-a-shortcut-is-written-here).

## Why you would do this

When a later chapter says to find something under `Imports/`, `Reference Sequences/`, or `Analyses/`, look for that group in the sidebar. Those groups correspond to folders on disk. `Imports/` is where you’ll find files brought in from your Mac. `Downloads/` lists items LGE obtained from public archives such as the National Center for Biotechnology Information (NCBI). A [provenance sidecar](../../GLOSSARY.md#provenance-sidecar) records where and when the item was downloaded.

We’ll open the Human Mapping and Variants (with results) demo project. It contains reads from the <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> sample HG002, a half-megabase region of human chromosome 20, and the finished mapping and variant tracks. The same sidebar and Inspector display an existing human reference or an existing SARS-CoV-2 reference. The reference itself appears in the center pane, and its details appear on the right.

## Before you start

You’ll need a Mac that meets the [System requirements](#system-requirements) and an internet connection for the demo project download, which is about 26 MB. You can open and browse the demo before installing a [plugin pack](../../GLOSSARY.md#plugin-pack). Later task chapters use the [Required Setup pack](../../GLOSSARY.md#required-setup-pack), which includes the read-trimming tool `fastp`. [First launch and the Welcome window](#first-launch-and-the-welcome-window) shows how to install it. [Docker](../../GLOSSARY.md#docker) Desktop runs some pipelines in containers. You can follow this chapter before installing it.

## Installing and updating LGE {#getting-lge}

LGE is free for Apple Silicon Macs.

### System requirements

LGE requires macOS 26 Tahoe or later, an Apple Silicon Mac, and at least 16 GB of memory. It recommends 32 GB for [metagenomics](../../GLOSSARY.md#metagenomics) and assembly, and 100 GB of free disk space for tools, databases, and projects. Metagenomics studies genetic material from a mixed sample. A classifier such as Kraken 2 may need extra memory to work with a large reference database. You can find these requirements in **About Lungfish Genome Explorer**, the first item in the application menu beside the Apple menu.

Check your processor and memory in **Apple menu > About This Mac** and your available disk space in **System Settings > General > Storage**.

### Stable and Preview channels {#release-channels}

LGE has two release channels you can install side by side. Use Stable for your own work. Preview gets new features first and changes more often, so some features can be incomplete or change between releases.

| Channel | Application | Named on screen | Storage folder |
|---|---|---|---|
| Stable | `Lungfish.app` | Lungfish Genome Explorer | `~/.lungfish-stable` |
| Preview | `Lungfish Preview.app` | Lungfish Genome Explorer Preview | `~/.lungfish` |

Download either channel from the [LGE website](https://dhoconno.github.io/lungfish-genome-explorer/) or the GitHub [releases page](https://github.com/dhoconno/lungfish-genome-explorer/releases), where Preview versions are marked as pre-releases. The download is a disk image, a file ending in `.dmg`. Double-click it, then drag the app into Applications. The app is signed and carries Apple notarization.

Each channel has its own storage folder. [Where LGE keeps its tools](#where-lge-keeps-its-tools) explains which one each app uses.

### The Welcome window and required tools {#first-launch-and-the-welcome-window}

Open LGE from Applications. If no project is open, you’ll see the Welcome window.

<!-- SHOT: welcome-window -->

Use **Create Project** to make an empty project where you want it, or **Open Project** to open one you already have. **Recent Projects** lists up to ten recent projects. Click one to reopen it. You can also find that list under **File > Open Recent**.

The **Third-Party Tools** card below them is the [Required Setup pack](../../GLOSSARY.md#required-setup-pack). It includes `samtools`, `bcftools`, and other tools used in the task chapters. The card offers **Install** on first launch or **Reinstall** if the tools need repair. The download is about 2.7 GB, as [Plugin Packs](07-plugin-packs.md#before-you-start) explains. You can keep reading or open a project while it installs. If you need to use a larger drive, click **Need more space? Choose another storage location…** before installing. [Plugin Packs](07-plugin-packs.md) covers this pack and the optional ones.

The built-in viewers work before you install the pack. If an action needs a tool you haven’t installed, LGE names the pack to install.

### Updating LGE

Choose **Check for Updates…** in the application menu. LGE looks for an update in the channel you installed, downloads it, and restarts the app after you agree to install it.

Each release expects a particular set of tools. When the new release needs different versions, the **Update tools to** sheet names the new tool set and shows what will change and how much will download. Click **Update** to fetch them.

### Where LGE keeps its tools

LGE stores tools and reference databases outside your project, in a hidden folder in your home folder. The `~` in a path means your home folder. By default Stable uses `~/.lungfish-stable` and Preview uses `~/.lungfish`. In each storage folder, tools go under `conda` and databases under `databases`. Projects you open in the same copy of LGE use that copy’s installed packs. [Plugin Packs](07-plugin-packs.md) shows how to move the storage folder to another drive.

## Procedure

1. Launch LGE with no project open. The Welcome window appears, as [First launch and the Welcome window](#first-launch-and-the-welcome-window) describes.

2. Read the Third-Party Tools card below the Create Project and Open Project cards. Click **Install** if it offers one and you plan to follow the task chapters, or leave it for later. Nothing in this chapter needs it.

3. Choose **Help > Demo Projects…**. A sheet lists the demo projects with their sizes. Click **Download & Open** beside Human Mapping and Variants (with results). LGE downloads it, checks it, unpacks it into `~/Documents/LGE Demo Projects`, and opens it in a new window.

4. Look at the window that opens. The window title shows the project name. The sidebar on the left shows the folder tree with four groups, `Analyses`, `Imports`, `Practice Data`, and `Reference Sequences`, and a `README.md` file. The viewport in the center and the Inspector on the right stay empty until you select something.

    <!-- SHOT: empty-project-window -->

5. Open the Operations Panel with **Operations > Show Operations Panel** (Cmd-Shift-P). It opens in a separate window and lists the demo download, along with any other app-wide operations such as tool installs. You can read how the demo’s finished results were made in their provenance records. Leave the panel open while you read the rest of this chapter.

To make an empty project of your own, click **Create Project** in the Welcome window, pick a folder, type a name, and click **Save**. From an open window, **File > New Project** (Cmd-N) and **File > Open Project Folder…** (Cmd-O) do the same two jobs. A new project shows fewer folders. Most appear when LGE first puts data in them.

These chapters take you from installing LGE to exporting your first result.

1. Install LGE and its Required Setup pack, as [Getting LGE](#getting-lge) describes.
2. Open a demo project, as steps 1 to 4 above do. The [Human Reads demo project](#demo-projects) suits practice with an import and a first operation.
3. Bring in your own read files with the [Import Center](#the-import-center), as [Importing Sequencing Reads](../03-reads/01-importing-fastq.md#procedure) shows.
4. Run one operation from the [Tools menu](#the-tools-menu) and follow it in the [Operations Panel](#the-operations-panel), as [Trimming and Filtering Reads](../03-reads/04-trimming-and-filtering.md#procedure) does for a first trim.
5. Find the result with the row's **Results** button, as [Where results land](#where-results-land) says, then export a table or an image, as [Saving and exporting](#saving-and-exporting) describes.

## Arranging the window

If you can’t see a pane, look in the **View** menu. It also controls the viewport zoom and the size of the text. The table lists the menu items, and [the keyboard shortcuts appendix](../appendices/keyboard-shortcuts.md) lists the shortcuts.

| View menu item | What it does |
|---|---|
| **Show Sidebar** (Ctrl-Cmd-S), **Show Inspector** (Cmd-Opt-I) | Shows a hidden side pane. Each item reads Hide while its pane is showing |
| **Focus Viewer** (Cmd-Opt-F), **Restore Side Panes** (Ctrl-Cmd-Opt-F) | Hides both side panes so a wide result gets the whole window, then brings them back |
| **Document Inspector**, **Provenance Inspector** (Cmd-Opt-V) | Opens the Inspector on the Bundle tab for descriptive information about the selection, or on the Provenance tab |
| **Show Drawer** (Ctrl-Cmd-B), **Make Drawer Taller**, **Make Drawer Shorter** | Shows the table drawer under the viewport and changes its height |
| **Content Text Size** | Its **Larger**, **Smaller**, and **Default** items change the size of text across LGE, apart from the viewport's zoom |
| **Zoom In**, **Zoom Out**, **Zoom to Fit**, **Zoom Reset (10kb)** | Change the scale of the viewport |
| **Show as RNA (U instead of T)** (Cmd-Shift-U) | Displays U in place of T in the sequences on screen |
| **Reset View** | Restores the current view’s original annotation height, spacing, visibility, and filters. The menu item dims when the view is already at its starting settings |
| **Enter Full Screen** (Ctrl-Cmd-F) | Fills the screen with the window |

**Window > New Window for Current Project** (Cmd-Opt-N) opens another window on the same project. For an exact window size, choose **Window > Move & Resize > Set Size…**. Enter the **Width** and **Height** in points, the units macOS uses for the screen, and click **Set**. [Settings](#settings) describes both fields.

## A tour of the sidebar

The sidebar lists the project’s contents. You’ll see some folders as soon as you create the project. Others appear after the first import or result that uses them. To see the files on disk, open the project folder in Finder.

<!-- SHOT: sidebar-folder-conventions -->

| Folder | What lands there |
|---|---|
| `Imports/` | Files you brought in from your own disk, such as [FASTQ](../../GLOSSARY.md#fastq) files, the text files a sequencer writes its reads into, and reads fetched from the Sequence Read Archive (SRA) |
| `Downloads/` | Reference records LGE fetched from NCBI, each with a provenance sidecar |
| `Reference Sequences/` | Imported or saved reference bundles ending in `.lungfishref` |
| `Primer Schemes/` | Primer-scheme bundles ending in `.lungfishprimers`, which list where each short PCR primer binds on a target. The folder appears when you save the first scheme |
| `Extractions/` | Reads and reference regions pulled out into new bundles by an extraction |
| `Haplotype Definitions/` | Files listing which alleles travel together on one chromosome, used by the MHC genotyping chapters |
| `Reference allele databases/` | Allele libraries for MHC genotyping, each ending in `.lungfishmhcref` |
| `Phylogenetic Trees/` | Imported tree bundles ending in `.lungfishtree`, and trees built by earlier releases of LGE |
| `Classifications/` | Classification results imported from the CZ ID service |
| `Geneious Imports/`, `Application Exports/` | Collections imported from Geneious and other sequence applications, one folder for each import, as [Importing Exports from Other Apps](../02-sequences/06-importing-application-exports.md) shows |
| `Practice Data/` | In a demo project only, copies of the fixture files the chapters ask you to import or read |
| `Analyses/` | Every analysis result, described in [Where results land](#where-results-land) |

After the first finished analysis, the sidebar shows an **Analyses** group. Each row takes its name from the result folder and usually shows the run’s date and time below it. A Kraken 2, EsViritu, or CZ ID row shows the kind of result there instead.

### Sidebar commands

Right-click an item in the sidebar to see the commands for it. With the sidebar active, you can also open **Selection > Sidebar Item**. The **Selection** menu sits between **Sequence** and **Tools**.

| Command | What it does | Shortcut |
|---|---|---|
| **New Folder…** | Creates a folder. Right-click an empty part of the sidebar to create it at the top level of the project | Cmd-Shift-N |
| **Rename…**, **Duplicate**, **Move to Trash** | Rename the selected item, copy it, or move it to the Trash, as in Finder. The Trash question lists any results stored inside the item, such as the downsampled reads of a sample or the barcodes of a demultiplex run, because they go to the Trash with it. It shows the first 10 and counts the rest. Items elsewhere in the project that depend on the item get their own list, and **Move Selected Only** leaves them in place | Cmd-D for Duplicate, Cmd-Delete for Move to Trash |
| **Select Siblings** | Selects every item in the same folder as the selected one | Cmd-Shift-A |
| **Show in Finder**, **Copy Name**, **Copy Path** | Show the item on disk, or copy its name or full path. Copying several items gives one line per item | **Edit > Copy** (Cmd-C) copies names when the sidebar is active |
| **Show in Inspector** | Opens the selected item’s details. Find this command directly under **Selection** | Cmd-Opt-S |

Some commands appear only for certain items. For example, a read bundle has **Export as FASTQ…**, which names each file of a batch after its sample or run, as [Exporting reads as a FASTQ file](../03-reads/06-subsetting-and-extraction.md#exporting-reads-as-a-fastq-file) describes, and a derived read bundle has **Save Independent Copy…** and, when it is virtual, **Materialize in Place**. For a selected row in a results table, open **Selection > Table Row**.

### Where to find analysis results {#where-results-land}

Look under `Analyses/` for most results. Some operations save a new [track](../../GLOSSARY.md#track) in a reference bundle. A track holds data such as an alignment that LGE displays alongside the reference sequence. The table below shows which operations use each location. The command-line `lungfish-cli markdup` writes its marked copy beside the input BAM unless you pass `--in-place`, which overwrites it.

While a run is in progress, follow it in the [Operations Panel](#the-operations-panel). Its folder is already on disk. The sidebar lists the result after the run completes. When the row reads **Completed**, click **Results** to select the result, usually in the `Analyses` group. Completed runs with warnings appear there too. Failed, canceled, and interrupted runs stay out of the sidebar. The same rules apply to runs started from `lungfish-cli`.

A run by a named tool, such as a mapper, an assembler, or a classifier, gets its own folder named `<tool>-<timestamp>`. The angle brackets show which parts LGE fills in. In the human mapping demo, `minimap2-2026-09-25T00-00-00` gives the tool, the date, and the 24-hour time after the `T`. A batch run adds the word `batch`, and a second run in the same second adds a counter such as `-2`. You never type these names yourself.

A read operation of Decontamination or Read Processing, such as removing human reads, writes one new read bundle straight into `Analyses/`. Its name combines the input and the operation, a second run on the same input gets a `-2` so both results stay in the project, and two selected bundles that share a name get the same treatment. A Search & Subsetting or Trimming & Filtering operation on one sample writes its result inside that sample instead, as `derivatives/<operation>.lungfishfastq`, with `-2` when the name is taken, and the sidebar lists it beneath the sample. The fastp result for the `HG002.chr20.10.0-10.5Mb` reads is `fastpTrim.lungfishfastq` in that folder. The same operations on several samples at once, and every result made before this change, stay in `Analyses/` under names such as `HG002.chr20.10.0-10.5Mb-fastpTrim`.

In the human demo, click `minimap2-2026-09-25T00-00-00` under **Analyses** to open the alignment. The mapping folder, `Analyses/minimap2-<timestamp>/`, holds the run’s records and a copy of the reference bundle. The alignment is a track in that copy. In this manual, **the reference bundle inside the mapping result** means that copy. Later tracks, such as variant calls based on the alignment, go there too. To open the original reference, look in `Reference Sequences/`. [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) covers the run itself.

<!-- ILLUSTRATION: mapping-result-layout -->

Use this table to look up where each kind of result appears.

| Operation | Where the result lands |
|---|---|
| Map reads | `Analyses/<mapper>-<timestamp>/`, holding the reference bundle inside the mapping result |
| Call Variants, or primer-trim, filter, or mark duplicates on an alignment | A new track inside the reference bundle that is open, which after mapping is the reference bundle inside the mapping result. Duplicate marking keeps the original tracks, renamed with `[unmarked]`, and adds copies named with `[dup-marked]` |
| Create Deduplicated Bundle | A new sibling bundle ending in `-deduplicated.lungfishref`, with the source untouched |
| Extract reads from an alignment | `alignment-read-extractions/` inside the mapping result's folder |
| **Extract Visible Region…** saved as a new bundle, or reads from a classification result | `Extractions/` |
| **Extract Sequence…** saved as a bundle, or Extract Contigs from an assembly | `Reference Sequences/` |
| Multiple sequence alignment | `Analyses/Multiple Sequence Alignments/` |
| Tree built with IQ-TREE, or derived from one by rerooting or extracting a subtree | `Analyses/Phylogenetic Trees/` |
| Classification run (Kraken 2, EsViritu, TaxTriage) | `Analyses/<tool>-<timestamp>/` |
| Imported Kraken 2, EsViritu, TaxTriage, NVD, or NAO-MGS results | `Analyses/`, in a folder named `classification-`, `esviritu-`, `taxtriage-`, `nvd-`, or `naomgs-` followed by a name taken from what you imported, as [Where results open and what they display](../06-classification/01-what-is-classification.md#comparing-the-result-views) lists |
| RNA-seq counts, counted in LGE or imported | `Analyses/`, in a result folder ending in `.lungfishrnaseq` |
| Demultiplex Barcodes | A `demux/` folder inside the source read bundle, one read bundle per barcode. A rerun writes `demux-2/`, then `demux-3/`, and keeps the earlier runs |

A CZ ID import, a saved primer scheme, and an imported tree land in the folders that the table at the start of [A tour of the sidebar](#a-tour-of-the-sidebar) names. An Oxford Nanopore run folder lands in `Imports/<run name>/`, one read bundle per barcode, and primer design results land in `Analyses/`.

### Bundles and tracks {#what-bundle-means}

A [bundle](../../GLOSSARY.md#bundle) is a folder that LGE opens as one item. The filename extension identifies its contents. Reference bundles use `.lungfishref`, read bundles use `.lungfishfastq`, multiple sequence alignments use `.lungfishmsa`, and trees use `.lungfishtree`. In Finder, reference, alignment, and tree bundles appear as packages. You can open the project folder and read bundles as ordinary folders.

In the human demo, open the reference bundle inside the mapping result. **HG002 minimap2** is a [BAM](../../GLOSSARY.md#bam) file that LGE displays as an [alignment track](../../GLOSSARY.md#alignment-track). **HG002 bcftools** and **HG002 LoFreq** show calls from [VCF](../../GLOSSARY.md#vcf) files, one [variant track](../../GLOSSARY.md#variant-track) for each caller. All three tracks appear alongside the same reference sequence.

On import, LGE takes the bundle name from the FASTA filename and the sequence names from the FASTA headers. The file `GRCh38.chr20.10.0-10.5Mb.fasta` becomes the bundle `GRCh38.chr20.10.0-10.5Mb`. It contains one sequence, `chr20_10.0-10.5Mb`. Look for that sequence name in the viewer’s coordinate box and in sequence pickers.

A [reference bundle](../../GLOSSARY.md#reference-bundle) can sit in four places in a project. `Reference Sequences/` holds the references you keep on purpose, whether you imported them or made them from a result, such as contigs extracted from an assembly. `Downloads/` holds records fetched from NCBI. `Extractions/` holds regions cut out of another reference. `Analyses/` holds what a run produced, including the reference bundle inside a mapping result and the bundles a primer design exports. A reference bundle works wherever a dialog asks for a reference, whichever folder it sits in, and the folder only tells you how it got there.

<!-- ILLUSTRATION: where-derived-references-land -->

Copy the whole `.lungfishref` bundle to take its sequence, index, annotations, tracks, and provenance with it. [The reference bundle](../appendices/file-formats.md#the-reference-bundle) and the sections that follow list the files inside each kind of bundle.

### Copying items between projects

Any bundle or analysis result can be copied from one project into another. Open both projects, each in its own window, and drag the item from one sidebar onto the other, or from Finder into a project window. LGE copies the item whole and keeps the folder it had in the old project, or uses the folder its kind belongs in, so a reference bundle lands under `Reference Sequences/`, a read bundle under `Imports/`, and a Kraken 2 or mapping result under `Analyses/`. If the new project already holds an item of the same name, the copy gets a counter and nothing is overwritten. Each copy runs `lungfish-cli project copy-item` behind an Operations Panel row, which offers **Cancel**, and a canceled copy leaves no partial item in the project. The item's provenance records which project it came from and when.

You can also drag a ZIP containing one LGE bundle onto the sidebar. LGE unpacks the bundle into the project. If the import fails, the sheet titled “Could not import” gives the filename and the reason.

A result remembers the data it was made from, such as the reads a classifier ran on or the reference a mapper aligned to. Those links can point at files that exist only in the old project. That never blocks the copy or the view, because the result opens from its own files. A strip above a copied Kraken 2 table says which source data is not in this project, and the Inspector lists each missing item under the heading Source Data Not In This Project. Actions that need the missing data, such as **Extract Reads…** or **Verify with BLAST…**, are switched off, and hovering over them explains why. Copy the source reads into the same project first, and the links that can be found there are repaired when the result is copied.

## The Tools menu

Almost every analysis starts from the **Tools** menu. Its submenus follow the order of the work, and separators split them into four groups. The first prepares reads, the second analyzes them, the third works with sequences and alignments, and the last runs workflows and plug-ins. The table maps each submenu or item to the chapter that covers it. Read it as an index when you meet a menu item and want its chapter. **File > Search Online Databases** holds Search NCBI…, Search SRA…, and Search Pathoplexus…, which [Downloading from NCBI](../02-sequences/02-downloading-from-ncbi.md) and [Downloading Reads from the SRA](../03-reads/02-downloading-from-sra.md) cover.

| Tools submenu or item | What it holds | Chapter |
|---|---|---|
| QC & Reporting | Refresh QC Summary… | [Quality Control for Reads](../03-reads/03-quality-control.md) |
| Demultiplexing | Demultiplex Barcodes…, ONT Fluidigm Sample Split… | [Demultiplexing by Barcode](../03-reads/09-demultiplexing-barcodes.md) and [Oxford Nanopore Runs](../03-reads/07-ont-runs.md) |
| Trimming & Filtering | fastp Adapter & Quality Trim…, which is the everyday first trim, and seven more trimming and filtering items | [Trimming and Filtering Reads](../03-reads/04-trimming-and-filtering.md), with Remove Low-Complexity Reads… and Remove Duplicate Reads… in [Decontaminating Sequencing Reads](../03-reads/05-decontamination.md) |
| Decontamination | Remove Human Reads…, Remove Ribosomal RNA Reads…, Remove Contaminants… | [Decontaminating Sequencing Reads](../03-reads/05-decontamination.md) |
| Read Processing | Merge Overlapping Pairs…, Repair Paired-End Files…, and four more | [Read Processing](../03-reads/08-read-processing.md) |
| Search & Subsetting | Subsample by Proportion…, Subsample by Count…, and three extraction items | [Subsetting and Extracting Reads](../03-reads/06-subsetting-and-extraction.md) |
| Mapping | minimap2…, BWA-MEM2…, Bowtie2…, BBMap… | [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) |
| Variant Calling | Call Variants…, Viral Recon (SARS-CoV-2)… | [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md) and [The Viral Recon Wizard](../04-alignments/05-viral-recon-wizard.md) |
| Assembly | SPAdes…, MEGAHIT…, SKESA…, Flye…, Hifiasm… | [Short-Read Assembly (SPAdes, MEGAHIT, SKESA)](../07-assembly/02-running-spades.md) and [Long-Read Assembly (Flye, hifiasm)](../07-assembly/03-running-flye-or-hifiasm.md) |
| Clustering | Savont Clustering…, pbAA Amplicon Clustering… | [Running Amplicon MHC Genotyping](../09-genotyping/02-running-genotyping.md) |
| Classification | Kraken2…, EsViritu…, TaxTriage…, 12S Amplicon Matching… | [Read Classification](../06-classification/01-what-is-classification.md) and [12S Amplicon Metabarcoding](../06-classification/10-twelve-s-metabarcoding.md) |
| Genotyping | MiSeq Amplicon MHC Genotyping…, Full-Length ONT MHC Genotyping…, MHC Haplotype Definitions… | [Running Amplicon MHC Genotyping](../09-genotyping/02-running-genotyping.md) |
| RNA-seq | Count Reads per Gene…, Export Counts and Analysis Scripts…, Pseudobulk RNA-seq Cells…, Import Embedding… | [RNA-seq menus and results](../11-rna-seq/01-what-is-rna-seq.md#where-the-rna-seq-tools-live) |
| Alignment & Phylogenetics | MAFFT…, Build Tree with IQ-TREE… | [Aligning Sequences](../02-sequences/04-aligning-sequences.md) and [Building Trees](../02-sequences/05-building-trees.md) |
| PCR Primer Design | Primer3…, PrimalScheme…, Olivar…, varVAMP… | [What Is Primer Design](../10-primer-design/01-what-is-primer-design.md) and the rest of the Primer Design part |
| Workflows | One item for each workflow package you link, then Workflow Library… | [Running External Workflows](../08-workflows/03-running-external-workflows.md) |
| Plugin Manager… | The window that installs tool packs and databases | [Plugin Packs](07-plugin-packs.md) |

A workflow that is switched off reads Enable before its name, such as Enable 12S Amplicon Matching… in the Classification submenu. Choosing it offers to open the Workflow Library, where [Turning on a specialized workflow](07-plugin-packs.md#turning-on-a-specialized-workflow) shows the switch. MHC Haplotype Definitions… stays grayed out until a workflow that uses haplotype definitions is switched on, which MiSeq Amplicon MHC Genotyping is from the start.

## The Import Center

The [Import Center](../../GLOSSARY.md#import-center) is the window that brings files into the open project. Open it with **File > Import Center…** (Cmd-Shift-I). A list of six tabs runs down its left side, and the right side shows one card per kind of file. Every card has an **Import…** button and is also a drop target, so dragging files from Finder onto a card imports them the same way. Most cards open a file chooser. The NAO-MGS Results, NVD Results, CZ-ID Results, and Primer Scheme cards open a short setup sheet first, which their chapters describe. A note at the foot of the tab list reads "Imports are routed into the current project."

For your lab's FASTQ files, open the Sequencing Reads tab and click **Import…** on the **Sequencing Read Files** card, the everyday card for reads. A paired-end run gives two files per sample, an R1 file and an R2 file, which hold the first and second [mate](../../GLOSSARY.md#mate) of each fragment. Choose both in the file chooser by clicking one and Command-clicking the other, then click **Open**, or drag both onto the card. LGE pairs them by name, as [How LGE recognizes paired reads](../03-reads/01-importing-fastq.md#how-lge-decides-two-files-are-a-pair) explains.

| Tab | Cards on it |
|---|---|
| Sequencing Reads | **Sequencing Read Files**, FASTQ Sample Sheet, ONT Run Folder, Plan for a Linux Machine, Linux Run Result, Existing Bulk RNA-seq Counts, Existing Single-cell Counts, RNA-seq Plan for a Linux Machine, Single-cell Plan for a Linux Machine, RNA-seq Linux Run Result |
| Alignments | BAM/CRAM Alignments, Multiple Sequence Alignments, Phylogenetic Trees |
| Variants | VCF Variants |
| Classification Results | NAO-MGS Results, Kraken2 Results, EsViritu Results, TaxTriage Results, NVD Results, CZ-ID Results |
| Reference Sequences | Reference Sequences, Annotation Track, Primer Scheme |
| Application Exports | Geneious Export |

Each card is explained in the chapter that uses what it imports. Reads are covered in [Importing Sequencing Reads](../03-reads/01-importing-fastq.md), and references and annotation tracks in [Importing and Viewing a Sequence](../02-sequences/01-importing-and-viewing.md). The Linux Machine and Linux Run Result cards prepare a run on a Linux computer and bring its result back, as [Running on a Linux Machine](../08-workflows/04-running-on-a-linux-machine.md) shows. The five RNA-seq cards bring in counts or plan a count, as [Counting Bulk RNA-seq Reads](../11-rna-seq/02-counting-bulk-reads.md) and [Single-Cell RNA-seq Counts](../11-rna-seq/04-single-cell-counts.md) show. Most imported files land under `Imports/`, and [Where results land](#where-results-land) lists the exceptions.

## Operation dialogs

Most analyses in LGE start from one dialog layout, so learning it once covers the mapping, trimming, assembly, classification, and alignment chapters. Choose an operation from a submenu of the **Tools** menu, such as **Tools > Trimming & Filtering**, or click a FASTQ or FASTA bundle and use the operations list the viewport shows beside it, as the first figure in [The Inspector](#the-inspector) shows. [Trimming and Filtering Reads](../03-reads/04-trimming-and-filtering.md#procedure) runs a first trim on the default settings. Either way the FASTQ/FASTA Operations dialog opens with that operation already chosen. Workflows that combine several tools, such as the 12S amplicon workflow, open the Workflow Operations dialog, which has the same layout.

In FASTQ/FASTA Operations, look at the line just below the title on the left. It shows the path to the selected bundle or a count such as 2 FASTQ datasets. The operation cards are below it. An unavailable card gives the reason on the right, such as a missing pack. The selected operation’s settings are on the right side of the dialog. The readiness line along the bottom tells you whether you can run it. That’s also where you’ll find **Cancel** and **Run**.

For the read operations, such as trimming, filtering, and subsampling, the settings side is divided into sections in this order:

1. **Inputs**, the bundles the operation will read, plus any second input it needs, such as a reference or a primer scheme. When an operation needs a barcode definition file, this section also offers a **Project File** menu of the definition files already in the project.
2. **Primary settings**, the operation's own controls, which each chapter explains in its `## Settings` section. An operation with no primary controls has no **Primary settings** section.
3. **Advanced settings**, the less common controls of the same operation. An operation with no advanced controls has no **Advanced settings** section.
4. **Output**, holding the **Output Strategy** control when the operation offers a choice.

Mapping, assembly, classification, and the other multi-step tools show their own settings panes in the same place, and each chapter walks through its own. A slider in any of these dialogs has a box beside it where you can type an exact value.

The **Run** button stays grayed out until nothing is missing. Read the readiness line when Run will not respond, because it names the missing input or setting, such as "Select at least one FASTQ dataset." Once everything is in place it reads "Ready to configure output," which means nothing is missing and **Run** is available. Some actions refuse to begin while another run is changing the same bundle, and say so in an alert titled **Operation in Progress** or **Bundle Busy**. Wait for the first run to finish in the Operations Panel, then try again.

Three settings appear in many operation dialogs and work the same way in all of them. Each task chapter carries the full entry for its own dialog, with the tool's name and default filled in, so only the idea behind each is given here.

**Output Strategy.** Chooses **Per Input**, which saves each selected bundle's output as a result of its own, or **Grouped Result**, which keeps the outputs of all the selected bundles together in one result folder. Either way the tool runs once on each bundle, so reads from different bundles are never pooled, and a grouped demultiplex holds one sub-folder for each input. Keep **Per Input** unless you want the outputs of a batch kept together in one place.

**Threads.** Sets how many of the Mac's processor cores, its independent calculating units, the tool uses at once. Leave it unless you want to keep cores free for other work, and the chapter for each operation names its default.

**Extra arguments.** Takes command-line options for the tool that the dialog has no controls for.

The **Output** section is absent when an operation can only produce one kind of output. A classification, for example, always writes one batch result for every selected sample, and the readiness line then reads "Output is fixed for this tool."

## Practice data for this manual

A [fixture](../../GLOSSARY.md#fixture) is one of the small, public data sets used in the manual’s exercises. Open a demo project when you want the files already imported. Use the fixture files from GitHub when you want to practice importing them yourself.

### Demo projects

LGE offers ten demo projects, each built for a group of chapters. Choose **Help > Demo Projects…** to open a sheet that lists them with their size, whether you already have a copy, and links to the chapters each one serves. Click **Download & Open** beside a project. While it downloads, its row shows how much has arrived, then "Verifying size and SHA-256…", "Unpacking…", and "Installing…". LGE checks that the download's size and its SHA-256 [checksum](../../GLOSSARY.md#checksum), a fingerprint computed from the file's exact bytes, match the published values before it unpacks anything, then opens the project. The download also appears in the Operations Panel as a `lungfish-cli demo fetch` row, and canceling it there leaves no half-unpacked folder behind. Once a project is on your Mac, its button reads **Open** instead.

The **Save to** line at the top of the sheet names the folder projects download into, `~/Documents/LGE Demo Projects` unless you change it, which means the `LGE Demo Projects` folder inside your Documents folder. [Settings](#settings) explains how to change it. **Reveal in Finder** shows a downloaded project's folder. After you have worked in a demo project, **Replace with a Fresh Copy…** downloads it again and moves your old copy, with every change you made, to the Trash once the new copy has passed its checks.

Nine demo projects start with the inputs from each chapter’s `## Before you start` section. You make the results as you follow the exercises. Human Mapping and Variants (with results) also includes finished results for the chapters that teach you how to read them. Each project’s `README.md` lists the files, where they came from, and how to cite them.

| Demo project | What it holds | Chapters it covers |
|---|---|---|
| Genes and Sequences | The human beta-globin (HBB) region and five primate mitochondrial genomes | [What Is a Genome](01-what-is-a-genome.md), then the Sequences part from [Importing and Viewing a Sequence](../02-sequences/01-importing-and-viewing.md) to [Building Trees](../02-sequences/05-building-trees.md) |
| **Human Reads** | HG002 Illumina reads from the chromosome 20 slice, HG002 Oxford Nanopore mitochondrial reads with the human mitochondrial reference, and the SARS-CoV-2 amplicon run SRR36291587 | [Sequencing Reads](02-sequencing-reads.md), [Importing Sequencing Reads](../03-reads/01-importing-fastq.md), [Quality Control for Reads](../03-reads/03-quality-control.md), [Trimming and Filtering Reads](../03-reads/04-trimming-and-filtering.md), and the other read-preparation chapters through [Read Processing](../03-reads/08-read-processing.md) |
| Human Mapping and Variants | HG002 reads, the chromosome 20 reference slice, the benchmark variant file, and reads from HG002's parents, HG003 and HG004 | [Alignment Files](04-alignment-files.md), [Variants and VCF Files](05-variants-and-vcf.md), [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md), [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md), and the Human Germline Variants (Experimental) part |
| Human Mapping and Variants (with results) | The same HG002 inputs plus a finished minimap2 mapping and bcftools, LoFreq, and benchmark variant tracks | [The Lungfish Genome Explorer Project](06-the-lungfish-project.md), [Provenance and Reproducibility](08-provenance-and-reproducibility.md), [Exporting as Nextflow or Snakemake](../08-workflows/02-exporting-as-nextflow-or-snakemake.md), [File Formats](../appendices/file-formats.md), [Shared Projects and Bundle Migration](../appendices/shared-projects.md), [The AI Assistant](../appendices/ai-assistant.md) |
| Long Reads and Assembly | HG002 mitochondrial reads from three instruments with the human mitochondrial reference, and a barcoded Oxford Nanopore run | [Oxford Nanopore Runs](../03-reads/07-ont-runs.md), [Nanopore Variant Calling](../05-variants/04-nanopore-variant-calling.md), and the Assembly part from [When to Assemble](../07-assembly/01-when-to-assemble.md) to [Extracting Contigs](../07-assembly/04-extracting-contigs.md) |
| SARS-CoV-2 Amplicons | The amplicon run SRR36291587 and the SARS-CoV-2 reference | [Decontaminating Sequencing Reads](../03-reads/05-decontamination.md), [Primer Trimming an Alignment](../04-alignments/03-primer-trimming.md), [The Viral Recon Wizard](../04-alignments/05-viral-recon-wizard.md), [Running EsViritu](../06-classification/03-running-esviritu.md), [Running Freyja](../06-classification/07-running-freyja.md) |
| Pathogen Detection | Two corneal tissue metagenomes and result files from NVD, NAO-MGS, and CZ ID | [Read Classification](../06-classification/01-what-is-classification.md), [Running Kraken 2](../06-classification/02-running-kraken2.md), [Running TaxTriage](../06-classification/04-running-taxtriage.md), and the BLAST, CZ ID, NAO-MGS, and NVD chapters of the Classification part |
| MHC Genotyping | Two simulated macaque MHC amplicon samples, their allele library, and a small haplotype definition set | [What Is MHC Genotyping](../09-genotyping/01-what-is-mhc-genotyping.md) and the rest of the Genotyping part |
| 12S Metabarcoding | Human 12S amplicon reads, a simulated human and macaque 12S mixture, and a primate 12S reference | [12S Amplicon Metabarcoding](../06-classification/10-twelve-s-metabarcoding.md) |
| Primer Design | Rhesus macaque Mamu-A1 alleles, the Mamu-A1\*001 lineage, and its near relatives and paralogs | [What Is Primer Design](../10-primer-design/01-what-is-primer-design.md) and the rest of the Primer Design part |

Most projects are small, from under a megabyte to about 50 MB. Pathogen Detection is the exception at about 244 MB, because it carries two corneal tissue runs of several million read pairs each. On a 100-megabit connection that is about 20 seconds, by the arithmetic in [Plugin Packs](07-plugin-packs.md#before-you-start).

Human Reads is the project to open for practicing an import and a first operation. Its `Practice Data` folder holds the read files that [Importing Sequencing Reads](../03-reads/01-importing-fastq.md#procedure) imports, and its reads are the ones the trimming chapter trims.

Without the menu, download a project as a zip file from the [demo-projects release page](https://github.com/dhoconno/lungfish-genome-explorer/releases/tag/demo-projects). Double-click the zip to unpack it, then open the `.lungfish` folder inside with **File > Open Project Folder…**. This route skips the checksum test the menu runs for you. From [Terminal](../../GLOSSARY.md#terminal), which [Reading an On the command line block](#reading-a-command-line-block) introduces, `lungfish-cli demo list` lists the projects and `lungfish-cli demo fetch <id>` downloads and checks one, as [Demo projects](../appendices/cli-reference.md#demo-projects) in the CLI Reference shows.

### Fixture files

The fixtures are in the LGE repository on GitHub. You can download them without a GitHub account.

| Fixture | What it is | Folder |
|---|---|---|
| `hbb-gene` | The human beta-globin (HBB) gene region as one GenBank record | [hbb-gene](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/hbb-gene) |
| `human-mito` | The human mitochondrial reference and paired Illumina reads from the Genome in a Bottle sample HG002 | [human-mito](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/human-mito) |
| `hg002-chr20` | A 500,001-base region of human chromosome 20 with matching HG002 reads and a benchmark variant file | [hg002-chr20](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20) |
| `giab-trio-chr20` | Benchmark variant files for HG002’s father HG003 and mother HG004 over the same region. Their reads are in the Human Mapping and Variants demo project | [giab-trio-chr20](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/giab-trio-chr20) |
| `hg002-long-reads` | HG002 mitochondrial reads from PacBio HiFi and Oxford Nanopore instruments | [hg002-long-reads](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-long-reads) |
| `nrg1-ont-barcoded` | A small barcoded Oxford Nanopore run folder and its barcode sheet | [nrg1-ont-barcoded](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/nrg1-ont-barcoded) |
| `primate-mito` | Mitochondrial genomes of human, chimpanzee, gorilla, and two macaques | [primate-mito](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/primate-mito) |
| `primate-12s` | A human 12S ribosomal RNA amplicon read set, a simulated human and macaque 12S mixture, and a primate reference table | [primate-12s](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/primate-12s) |
| `mhc-simulated` | Simulated MHC amplicon reads, references, and a small haplotype definition set for the genotyping chapters | [mhc-simulated](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/mhc-simulated) |
| `mhc-primer-design` | Rhesus macaque Mamu-A1 allele sets for the primer design chapters | [mhc-primer-design](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/mhc-primer-design) |
| `sarscov2-srr36291587` | The SARS-CoV-2 reference and expected results for the viral chapters, whose reads come from SRA | [sarscov2-srr36291587](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.40/Tests/Fixtures/sarscov2-srr36291587) |
| `kraken-protocol-cornea` | Notes on two public human corneal tissue runs for the Kraken 2, TaxTriage, and BLAST chapters, whose reads come from SRA | [kraken-protocol-cornea](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/kraken-protocol-cornea) |
| `naomgs` | A sample NAO-MGS results set for the NAO-MGS import chapter | [naomgs](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.52/Tests/Fixtures/naomgs) |
| `czid` | A sample CZ ID taxon report for the CZ ID import chapter | [czid](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.52/Tests/Fixtures/czid) |
| `nvd-demo` | A sample results table and contig files from the NVD viral discovery pipeline | [nvd-demo](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.70/docs/user-manual/fixtures/nvd-demo) |
| `application-export-hbb` | The HBB region as a sequence library application exports it | [application-export-hbb](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/application-export-hbb) |
| `rnaseq-bulk` | Salmon count folders for six libraries of two public reference samples, three of each, with their sample sheet | [rnaseq-bulk](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/rnaseq-bulk) |
| `rnaseq-single-cell` | Single-cell count tables of 200 cells from one public 10x Genomics blood sample, with checked numbers for the cell map | [rnaseq-single-cell](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/docs/user-manual/fixtures/rnaseq-single-cell) |

Each chapter's `## Before you start` names its fixture and the files it needs. To download one file, open the fixture's folder link, click the file's name, and click the **Download raw file** button at the right of the gray bar above the file's contents. Save the files into one folder you will remember, such as `~/Documents`, which the On the command line block at the end of this chapter uses. Leave a file ending in `.gz` compressed, because LGE reads compressed files directly.

To get a whole fixture folder at once, open the repository at the version its link names, click the green **Code** button, choose **Download ZIP**, and double-click the downloaded file to unpack it. The fixture folders are under `docs/user-manual/fixtures/`, or under `Tests/Fixtures/` for `sarscov2-srr36291587`, `naomgs`, and `czid`. That archive holds the whole repository, so it is much larger than one fixture.

Click the link beside the name you need and ignore the version in it. Each link names a fixed version of the repository, called a tag, so the files you download match the numbers in the chapters even after the repository moves on. The tag says nothing about which LGE you run. The `hg002-chr20` and `hg002-long-reads` links name v2026.9.39, the last version that still holds their large read files, and the links that name `main`, the repository's current state, point at fixtures no earlier tag holds. Mixing versions breaks nothing, since a fixture is only data.

The reads for `sarscov2-srr36291587` and `kraken-protocol-cornea` are not stored on GitHub. They are fetched from the Sequence Read Archive inside LGE, as [Downloading Reads from the SRA](../03-reads/02-downloading-from-sra.md) shows.

## Sharing, moving, and migrating a project {#sharing-a-project-and-moving-it-forward}

When you open a project on a shared drive, LGE checks for another session’s write lock. If it finds one, choose **Open Read-Only** to browse while the other session keeps editing. The window title then shows “(Read Only)”. [Shared Projects and Bundle Migration](../appendices/shared-projects.md#reading-the-windows-read-only-state) explains what the window shows.

If you move or rename an open project in Finder, the sidebar shows “Project unavailable.” and offers **Retry** and **Locate…**. Click **Retry** when the drive reconnects or the folder is back in its original location. Choose **Locate…** if the original folder now has a different name or location. [When an open project's folder moves](../appendices/shared-projects.md#when-an-open-projects-folder-moves) explains how LGE checks that you chose the same folder.

An older project database can trigger **Project Migration Required**. Choose **Migrate and Open** to update the database. LGE keeps the original database files and the migration’s provenance record in `.lungfish/migrations` inside the project. **Keep Browsing Files** leaves the project open read only. [Migrating older bundles](../appendices/shared-projects.md#migrating-older-bundles) explains the difference between the alert and the `project migrate` report.

## Saving, project storage, and exports {#saving-and-exporting}

LGE saves imports and most edits when the operation finishes. Check the Operations Panel to see whether a job is still running or has failed. Some editors, including the manual haplotype editor, keep a draft and ask what to do when you leave. Sample metadata in the Inspector saves half a second after you stop typing. See **File > About Saving…**.

You can keep a project on an ExFAT or FAT32 drive or on an SMB network share. If a drive disconnects while LGE is replacing a project record or bundle manifest, reopen the project after reconnecting. LGE can restore a missing or empty file when it finds a saved copy.

Choose **File > Manage Project Storage…** to see how much space the project uses. Checkboxes mark files LGE can move to the Trash, such as temporary files no running job needs. **Reveal Receipt** shows what was moved. To reclaim the space, empty the Trash.

<!-- SHOT: file-export-menu -->

An export writes a separate output. In **File > Export**, choose **Sequences (FASTA/GenBank)…**, **Annotations (GFF3)…**, **FASTQ…**, or **Project Sample Metadata (CSV)…**. **12S Result…** and **Distance Matrix (TSV)…** are available when the corresponding viewer is active. The same menu has **Image (PNG)…**, **Image (PDF)…**, and **Provenance**. For an export that takes a data item, LGE uses the sidebar selection or, when there is none, the item open in the viewport. If you select several sources for an annotation export, LGE asks you to choose one. To hand a run to someone else as a script or a workflow, see [Exporting as Nextflow or Snakemake](../08-workflows/02-exporting-as-nextflow-or-snakemake.md#procedure).

For most results tables, use the export control in the viewer. A classification viewer for Kraken 2, EsViritu, or TaxTriage has an **Export** button in the action bar along the bottom, and its menu offers **Export as CSV…** and **Export as TSV…**, as [The action bar and the provenance popover](../06-classification/02-running-kraken2.md#the-action-bar-and-the-provenance-popover) describes. The variant table has a square button with an arrow at the right of the drawer's tab row, with the tooltip "Export table data", and its menus write Excel Workbook, CSV, TSV, or JSON files, as [Export the rows you kept](../05-variants/02-reading-the-variant-browser.md#export-the-rows-you-kept) describes. Both controls open a save sheet where you name the file and choose a folder. Spreadsheet apps can open CSV and TSV files, which use commas or tabs between columns.

These exports appear in the Operations Panel with the `lungfish-cli` command they ran. If an export fails, an alert gives the reason. A variant table export also saves the selection it used in a hidden `.lungfish-export-inputs` folder beside the output. The recorded command uses that selection when you run it again.

### Exporting an image

**Image (PNG)…** and **Image (PDF)…** save an image of the viewport.

1. Show the picture you want in the viewport. For a sequence, select its reference bundle in the sidebar and move to the region you want. For a table, select the result and set its filters and sort order first.
2. Choose **File > Export > Image (PNG)…**, or **Image (PDF)…** for a PDF.
3. At the foot of the save sheet, set **Scope**, **Format**, and **Bitmap Scale**, which [Settings](#settings) explains. For a view such as a classification result, **Scope** offers **Full Viewer Pane** alone.
4. Type a file name and pick a folder in the sheet.
5. Click **Save**.

<!-- SHOT: image-export-sheet -->

For a reference bundle, LGE renders the image from the bundle’s files. The Operations Panel row records the `lungfish-cli bundle export-graphic` command, and the image has a provenance record. For other views, such as result tables, LGE captures what the viewport displays.

## Searching the project

Start typing in the search field at the top of the sidebar. LGE searches across the project, including datasets, references, annotations, variant tracks, classification results, and analyses. A newly imported item appears in the search after the import finishes. During a search, the field shows “Searching project…” below it. Clear the field to see the folder tree again.

To find one kind of classification result, type `type:` followed by the tool, such as `type:kraken2` or `type:nao-mgs`. Capital letters and hyphens do not matter.

Click the filter button to the right of the field to open **Advanced Search**. **Scope** narrows the search to a type of data. You can also filter by keyword, organism name, sample, read counts, or date range. **Apply** runs the search. **Clear** empties the field and closes the popover.

## The Inspector

The Inspector shows details for the item you select in the sidebar or viewport. Open the [Inspector](../../GLOSSARY.md#inspector) with **View > Show Inspector** (Cmd-Opt-I). **Selection > Show in Inspector** (Cmd-Opt-S) opens the details for the selected sidebar item or table row.

<!-- SHOT: inspector-fastq-selected -->

Select the `HG002.chr20.10.0-10.5Mb` read bundle under `Imports/` in the demo project and the Inspector shows the read count, the mean read length, a quality summary, and buttons that start an analysis on those reads. A [paired-end](../../GLOSSARY.md#paired-end) run reads each fragment from both ends, and LGE stores the two mates of a sample together in one bundle. The quality summary reports [Phred scores](../../GLOSSARY.md#phred-score). For a base scored Q20, the estimated chance of an incorrect call is one in a hundred. At Q30, it is one in a thousand.

Select the mapping result under `Analyses/` to see its inputs, settings, and alignment statistics. Select a table row to see the details for that row. Each data chapter explains what to look for in its Inspector.

<!-- SHOT: inspector-fastq-detail -->

The read-bundle Inspector shows the item’s name and size above its summary statistics and import settings. Editable sample metadata is at the bottom. Open **Provenance** to see the steps that produced the dataset, including each recorded tool, command, and run time.

On the **Bundle** tab, look for details such as the source, organism, and assembly. **View > Document Inspector** opens the Inspector directly on that tab.

## The Operations Panel

Open the Operations Panel with **Operations > Show Operations Panel** (Cmd-Shift-P). It opens in its own window and lists background jobs such as downloads, mapping runs, variant calls, and classifications.

Each job gets a row with its title, a detail line, and the latest line of its log. A status symbol and a word give its state, such as **Running**, **Waiting**, **Completed**, **Completed with Warnings**, **Failed**, **Cancelled**, or **Interrupted**. **Completed with Warnings** means the run finished and recorded a warning. Read the detail line and log to see what the warning affects. An example is a merge of amplicon read pairs that drops the pairs whose mates do not overlap, as [Importing Sequencing Reads](../03-reads/01-importing-fastq.md#processing-recipes) describes. A progress bar appears only when LGE can measure progress, and the time reads Elapsed while the job runs, Took once it completes, and Ran after it fails or stops. A running job also shows an estimate of the time left when LGE can make one.

Buttons at the right of a row act on it. **Results** selects what the job made in the sidebar of its project window, such as a mapping result under `Analyses`, a finished Call Variants run, or a BLAST search, and stays grayed out until the job has saved something LGE can show. A failed row offers **Issue** and an interrupted row may offer **Remove…**.

**To stop one job**, click **Cancel** on its row when available. If the panel offers **Cancel All Pending**, it targets every listed job you can cancel, including a BLAST search waiting at NCBI. **Operations > Cancel All Operations** reaches running jobs across all projects. If you opened either confirmation by mistake, choose **Keep Running**.

If LGE warns you when you close a project window, choose **Don't Close** to keep jobs running. **Cancel Operations and Close** can stop work in another window of the same project. Both the close warning and the project’s panel can include app-wide jobs, such as tool installs. A saved BLAST search can keep running at NCBI after you close the window.

Click **Log** on a row to see the details below the list. For a job that runs through `lungfish-cli`, **Command** shows what LGE ran. **Follow latest** keeps the newest log line in view. Use **A−** or **A+** to change the text size. Scrolling back pauses the live view. **Resume live log** returns to the latest output, and **Hide Log** closes the details.

<!-- SHOT: operations-panel-row -->

When you reopen a project, the panel shows its saved rows, including finished jobs. A saved **Completed** row tells you how the job ended. Before using the result, inspect the files and check the provenance record against the inputs you intended to use. Seeing a row in the current session does not confirm that LGE saved it. Check the bottom of the project’s panel for a warning if the project is read-only or LGE couldn’t save the list. Jobs outside a project, such as tool installs, stay only for this session. LGE keeps the 20 most recent finished rows for those jobs.

**If you use Stable 2026.11.27 or 2026.12.7**, choose **File > Open Project Folder…** or **File > Open Recent** to open another project in a separate window. Let jobs finish before you close the first project. If you have several windows for that project, close the ones marked **(Read Only)** first.

These versions can miss a recently finished job and its log when a new project replaces the first in the same window. This can also happen if you close the last writable window while a read-only copy stays open.

**If a job is missing**, reopen the project and choose **Operations > Show Operations Panel**. Look for the output in the project or the folder you chose. Keep the files and check that they belong to the intended run. A missing row alone does not mean the job failed. Don’t repeat a job just to replace the row or log.

Reopening a project does not restart an **Interrupted** analysis. A BLAST search that NCBI is still holding keeps its row after you quit and reopen LGE, as [Follow a search that NCBI holds](../06-classification/06-blast-verification.md#follow-a-search-that-ncbi-holds) explains.

Check **Log** before clearing a row. Long logs can omit entries. **Clear Completed** at the foot of the panel or in the **Operations** menu removes finished rows, including failures. Rows linked to partial output stay while that output is on disk. In a writable project, clearing a saved row also removes its saved log. Clearing a row leaves the result’s provenance record in place.

Right-click a row to see the actions available for that job and status. You can also use **Actions** in the details pane or **Operations > Selected Operation**. The shortcuts are Cmd-Opt-C for **Copy CLI Command**, Cmd-Opt-L for **View Log**, and Cmd-Opt-O for **Reveal Output Files**.

<!-- SHOT: operations-panel-right-click-menu -->

**Reveal Output Files** comes first on a row whose job wrote files, and shows them in Finder. **Run Again…** follows it when LGE still holds enough of the original request to repeat it, which is true for runs started from the Workflow Operations dialog. **Copy CLI Command** copies the recorded `lungfish-cli` command for use in Terminal or a bug report. The action is available for jobs with a recorded `lungfish-cli` command. While a run from the FASTQ/FASTA Operations dialog is going, its command shows `<derived>` where the output path belongs, and a Grouped Result keeps it, because its outputs have no single command. **Copy Log** puts the log text on the clipboard, **View Log** opens it, and **Reveal Log in Finder** opens the folder that holds it. At the bottom, a running row offers **Cancel** and a finished one offers **Clear**.

**Cancel** asks the job to stop. You may see **Cancelling**, then **Cancelled**. If a worker stops responding, LGE can mark the job **Cancelled** while the worker is still running. Check **Log** for a warning. If you’re unsure whether the job stopped, leave its files alone. If you close the project during cancellation, you may see **Interrupted** with “Stopped when the project closed” when you reopen it.

An unfinished analysis can leave a partial folder hidden from the sidebar. When you open the project, look for an **Interrupted** row in the panel. A Kraken2 or EsViritu run that failed or that you canceled is listed the same way, as a Failed run or a Cancelled run, because LGE keeps its folder and its record for review. The row names the analysis, the date and time it started, and how much disk space its partial output takes, which includes the temporary files the run left in the project's hidden `.tmp` folder and can be far larger than the result folder itself. LGE never deletes that output by itself. Click **Remove…** on the row, or right-click it and choose **Remove Partial Output…**, and confirm to delete the folder together with those temporary files. Temporary files that a job still running is using are never removed. **Reveal in Finder** shows the folder instead. A run started on another Mac never gets such a row, because LGE cannot tell whether it is still running.

On a failed row, read the error in the detail line first. **Copy Failure Report** copies the job title, command, error, and log together. **Open GitHub Issue** and the row’s **Issue** button open a draft in the browser for you to review and submit. **Reveal Failure Report in Finder** opens the location of the saved report. [Start here, at the failed row](../appendices/troubleshooting.md#start-here-at-the-failed-row) explains what to copy.

## Alerts and status messages {#alerts-and-messages}

With no project open, an item of the **Tools** menu shows an alert titled **No Project Open** in place of its dialog. For Kraken2 it reads "Open or create a project before running Kraken2. LGE saves its results in the project's Analyses folder." Imports and primer design show an alert with the same title and a message of their own. Nothing has started, so open or create a project and choose the item again.

<!-- SHOT: no-project-open-alert -->

When a step fails outside the Operations Panel, such as an import, an export, opening a project, or saving an annotation edit, LGE shows a failure alert. A title such as “Could not import the Kraken2 database” names the step that failed. The message explains what happened. Click **Show Details** to read the error text LGE received, which you can select and copy into a bug report, and **Hide Details** to fold it away.

<!-- SHOT: failure-alert-details -->

Look at the bottom of the viewport for short status messages, including why LGE could not open a file. Hover over a message that is cut off to read it in full.

## Finding help and reporting issues {#finding-this-manual-inside-the-app}

Choose **Help > Lungfish Genome Explorer Help** to read the built-in manual in macOS Help Viewer. LGE uses its own help window if Help Viewer is unavailable. The same menu has **Getting Started**, **Demo Projects…**, described in [Demo projects](#demo-projects), and the **VCF Variants Guide** and **AI Assistant Guide**. **Documentation** and **Release Notes** open the web versions. **Help > Report an Issue…** opens a draft with your version of LGE. For a failed operation, use **Open GitHub Issue** on the row if you want the command and log included.

For a bug report, copy the version and build number from **About Lungfish Genome Explorer**. That window also shows system requirements and a link to **Third-Party Licenses**.

## Settings

These settings appear in the Demo Projects sheet, the image export save sheet, and the Set Window Size panel.

**Save to.** Sets the destination for each demo project, which is a folder named for the project and ending in `.lungfish`. The default is `~/Documents/LGE Demo Projects`, the path used in the manual’s command-line examples. Click **Change…** to select a different folder or **Use Default** to switch back. On the command line this is `--dest`.

**Scope.** Chooses how much of the view the image holds. The default is **Tracks**, which leaves out the coordinate ruler, or **Full Viewer Pane** for a view that offers only that, such as a classification result. Choose **Ruler and Tracks** when a reader of the figure needs the coordinates, or **Selected Region**, which appears only after you select a region yourself, to draw only that stretch. On the command line this is `--include-ruler`.

**Format.** Chooses the image file type, where PDF is a vector format, drawn from shapes so it stays sharp at any size, and PNG, JPEG, and TIFF are bitmaps made of pixels. **Image (PNG)…** starts on PNG and offers all four, while **Image (PDF)…** offers PDF alone. Choose PDF for a figure in a paper or a poster and PNG for a slide or a web page. On the command line this is `--output-format`.

**Bitmap Scale.** Sets how many image pixels LGE draws per point on screen. The default is 2x, so a view 1,000 points wide becomes a 2,000-pixel image. At 4x it is four times as wide and four times as tall in pixels as at 1x. The control is grayed out for PDF. On the command line this is `--scale`.

**Width.** Sets the width of the window’s content area in points. It starts with the window’s current width. If you enter a value below the minimum, LGE uses the minimum. This setting has no command-line flag.

**Height.** Sets the height of the content area in points, keeping the top edge in place. It starts at the current height, and a value below the minimum is raised to the minimum. Set **Width** and **Height** together when screenshots need to match. This setting has no command-line flag.

## Reading an On the command line block {#reading-a-command-line-block}

Use **On the command line** to repeat a task in Terminal or run it on several samples. The main procedure uses the app.

Open Terminal in **Applications > Utilities**, type a command, and press Return to run it. LGE’s command-line program is `lungfish-cli`, included with the app. [Finding the program](../appendices/cli-reference.md#finding-the-program) explains how to call it from Terminal for your release channel. A long command may wrap across several lines in the manual. A backslash, `\`, at the end of each line except the last tells the shell to read them as one command.

An argument is a value you pass to a program. A named option such as `--project` is a [flag](../../GLOSSARY.md#command-line-flag) and may take a value after it. A [path](../../GLOSSARY.md#path) names a file or folder, with `/` between folder names. Put paths that include spaces in double quotation marks so the shell reads the whole path as one argument. In a quoted path, `$HOME` stands for your home folder. Outside quotes, `~` can stand for it too.

Most examples set a variable named `PROJECT` to the path of a demo project. The shell keeps that value for the current Terminal session. In later commands it replaces `$PROJECT` with the saved path.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants (with results).lungfish"
ls "$PROJECT/Reference Sequences"
```

The first line sets `PROJECT` to the folder from **Help > Demo Projects…**. The second uses the macOS command `ls` to list what is inside its Reference Sequences folder. If your project is elsewhere, put its path in the first line.

Lines beginning with `#` explain the commands. In an interactive zsh [shell](../../GLOSSARY.md#shell) with comments disabled, a standalone comment can produce `command not found: #`. A comment after a command can be passed to the program as extra arguments. Paste only the command lines, or type `setopt interactive_comments` once in that Terminal window to let zsh skip the comments.

## What good looks like

Start with the project name in the window title. If you plan to make changes, check for “(Read Only)”. In the sidebar, folders appear as items arrive, so a project may have no Downloads folder until the first download. A downloaded reference goes under `Downloads/`, while an imported file goes under `Imports/`. When an operation finishes, look for its row in the Operations Panel and its output under `Analyses/` or in the bundle where it added a track.

If something is missing, check that you opened the intended project folder. If the title shows “(Read Only)” unexpectedly, check any alert LGE showed when you opened the project.

## On the command line

This section is optional, and you can skip it without losing anything the app's windows teach. It builds a project of your own with the same inputs the demo project holds, following the convention in [Reading an On the command line block](#reading-a-command-line-block). The commands and their flags are listed in [Importing into a project](../appendices/cli-reference.md#importing-into-a-project) in the CLI Reference.

If you run the block, two things must come first. The first happens in LGE, because only LGE itself creates the project store. **File > New Project** creates it, and so does the Create Project card on the Welcome window, but `lungfish-cli` never does. A folder built only from the command line therefore has no store, and LGE opens it as a read-only view with "(Read Only)" after the project name in the window title. So choose **File > New Project**, name the project `MyProject`, save it in your Documents folder, and close its window. The second is to download the fixture files into `~/Documents`, as [Fixture files](#fixture-files) shows. The block then fills the project with them.

```bash
PROJECT="$HOME/Documents/MyProject.lungfish"
lungfish-cli import fasta "$HOME/Documents/GRCh38.chr20.10.0-10.5Mb.fasta" \
  --output-dir "$PROJECT"

lungfish-cli import fastq \
  "$HOME/Documents/HG002.chr20.10.0-10.5Mb_R1.fastq.gz" \
  "$HOME/Documents/HG002.chr20.10.0-10.5Mb_R2.fastq.gz" \
  --project "$PROJECT"
```

The two import commands name the project with different flags, `--output-dir` for `import fasta` and `--project` for `import fastq`. That is how the program is built rather than a mistake here. The command line refuses a `--project` path that does not end in `.lungfish`. The reference lands as the bundle `GRCh38.chr20.10.0-10.5Mb` under `Reference Sequences/` and the reads as `HG002.chr20.10.0-10.5Mb` under `Imports/`, the same names the demo project uses.

## Next

Continue to [What Is a Genome](01-what-is-a-genome.md), the first of five chapters that teach the ideas behind the data you just opened, starting with what a reference genome is and how positions on it are counted.
