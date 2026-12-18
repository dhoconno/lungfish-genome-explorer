---
title: Plugin Packs
chapter_id: 01-foundations/07-plugin-packs
audience: bench-scientist
prereqs: [01-foundations/06-the-lungfish-project]
estimated_reading_min: 26
task: Install and verify Lungfish Genome Explorer plugin packs, experimental features, specialized workflows, container prerequisites, and reference databases, and choose where they are stored.
tags: [foundations, plugin-pack, installation, databases, experimental, specialized-workflows, workflow-library, containers, docker, offline, storage, rna-seq, single-cell]
tools: []
parameters_refs: [classify.install-database]
entry_points:
  - Tools > Plugin Manager… (Cmd-Shift-B)
  - Tools > Workflows > Workflow Library…
  - Settings… (Cmd-,) > Advanced
  - Settings… (Cmd-,) > Storage
  - "CLI: lungfish-cli conda packs"
  - "CLI: lungfish-cli conda db list"
  - "CLI: lungfish-cli tools update"
  - "CLI: lungfish-cli storage info"
  - "CLI: lungfish-cli storage dedupe"
  - "CLI: lungfish-cli debug container"
shots:
  - id: plugin-manager-window
    caption: "The Plugin Manager on the Packs tab, with the Required Setup section above the Optional Tools section and the Read Mapping card showing its three mappers."
  - id: settings-advanced-experimental
    caption: "The Advanced tab of Settings, showing the Show Experimental Features toggle and the warning printed beside it."
  - id: plugin-manager-wastewater-pack
    caption: "With Show Experimental Features turned on, the Plugin Manager Packs tab shows the experimental Wastewater Surveillance card, its Install All button, and the five tools it installs."
  - id: plugin-manager-offline-commands
    caption: "The offline strip at the foot of one pack card, showing the two grayed command lines and the Copy button beside them."
  - id: plugin-manager-installed-tab
    caption: "The Installed tab with one environment row expanded to list the packages and versions inside it, and the Check for Tool Updates button above the list."
  - id: settings-storage-tab
    caption: "The Storage tab of Settings, showing the storage folder with its badge, the Change Location and Reveal in Finder buttons, and the Shared Space section with its Reclaim Duplicate Space button."
  - id: plugin-manager-databases-tab
    caption: "The Databases tab, with installed databases beside ones offering a Download button, the recommended-database banner at the top, and the total storage readout at the foot."
illustrations: []
glossary_refs: [plugin-pack, conda, micromamba, required-setup-pack, managed-environment, post-install-hook, container, docker, workflow-library, offline-pack, experimental-features, apfs-clone, symlink, terminal, exit-status, twelve-s, mhc, absolute-path, dependency-set]
features_refs: [plugins.manage, plugins.rna-seq-pack, plugins.single-cell-pack, tools.provision, storage.managed-roots, workflow.library]
fixtures_refs: []
brand_reviewed: false
lead_approved: false
---

## What it is

Lungfish Genome Explorer (LGE) keeps the app download smaller by installing analysis tools separately. A [plugin pack](../../GLOSSARY.md#plugin-pack) groups related tools that you can install from the Plugin Manager. The `read-mapping` pack installs three programs that align sequencing reads to a reference. A fourth mapper, BBMap, comes with the required pack. LGE starts these programs when an analysis needs them.

The Plugin Manager shows this pack as **Read Mapping**. Its ID is `read-mapping`. [The packs, and what is in them](#the-packs-and-what-is-in-them) lists the IDs beside the names you see on screen.

**Third-Party Tools** is the [Required Setup pack](../../GLOSSARY.md#required-setup-pack). You can open projects in the built-in viewers before installing it. Analyses need the tools in the pack. It comes with 19 tools, listed with their versions in [Tool Versions](../appendices/tool-versions.md#tools-installed-with-every-copy-of-lge). The tools include `samtools` for alignment files, `bcftools` for variant files, `fastp` for trimming reads, and `Deacon` for removing human reads. The **BBTools** entry includes BBMap. Nextflow runs multi-step pipelines. With `zstd` and `xz`, LGE can read `.zst` and `.xz` files and write zstd files. On first launch, click **Install** on the Third-Party Tools card in the Welcome window. You can also install the pack later from the Plugin Manager. If you choose another storage folder in the Welcome window, LGE installs the pack there.

A [conda](../../GLOSSARY.md#conda) package can contain a program or one of the libraries it needs. LGE uses [micromamba](../../GLOSSARY.md#micromamba), a <a href="https://mamba.readthedocs.io/en/latest/user_guide/micromamba.html" target="_blank" rel="noopener noreferrer">conda-compatible package manager</a>, to install them. Most tools get their own [managed environment](../../GLOSSARY.md#managed-environment). That folder keeps the tool and the versions of the libraries it uses together. The four Single-Cell Analysis tools share one environment. LGE puts tools under `conda` and databases under `databases` in its storage folder. By default Stable uses `~/.lungfish-stable` and Preview uses `~/.lungfish`, where `~` means your home folder. All projects in a release channel use that channel’s storage folder. [Release channels](06-the-lungfish-project.md#release-channels) explains the two installations.

Stable and Preview have separate environments and can share space on disk. When LGE’s storage and the shared package cache are on the same volume, each app can link files from `~/.lungfish-shared/conda/pkgs` into its own environments. On another volume, LGE keeps a package cache under its storage folder. Stable and Preview can also share disk space for a database through an APFS clone. APFS stands for Apple File System. A clone starts out sharing the original files’ disk space, and changes to either copy take up additional space. If you use [Terminal](../../GLOSSARY.md#terminal), the `lungfish-cli` bundled with each app uses that app’s storage folder.

The Plugin Manager’s **Databases** tab lists reference databases. Classification tools compare reads against databases built from known sequences. Database downloads are separate from the tool packs. Some pipelines need Docker Desktop, which you install separately. The Workflow Library is where you turn on specialized workflows. One example is [12S](../../GLOSSARY.md#twelve-s) amplicon matching, which uses a short region of a mitochondrial gene to identify vertebrate species.

## Why you would do this

If LGE says an analysis needs a tool you haven’t installed, open the Plugin Manager to check its pack. The task chapter’s **Before you start** section names the pack you need. The same check applies to read mapping, assembly, and other analyses.

Check the download size before choosing a reference database. Some are under 9 GB, and the largest listed here is about 77 GB.

## Before you start

You can open the Plugin Manager without a project. The tools install on your Mac, and you can follow along without practice data. You’ll need an internet connection to download the tools. At 100 megabits per second, a gigabyte takes about 80 seconds to download.

Check [System requirements](06-the-lungfish-project.md#system-requirements) for memory and disk space. LGE recommends 100 GB of free disk space for tools, databases, and projects, though you can start with less. Here’s how the storage estimates add up. Third-Party Tools takes about 2.7 GB, Human Read Removal Data about 3.3 GB, Metagenomics about 1.2 GB, and the Viral database about 0.54 GB. That’s about 7.7 GB in all, so allow about 10 GB free. Standard-16 adds about 17 GB, so allow about 30 GB if you need both databases. [Running Kraken 2](../06-classification/02-running-kraken2.md) describes those database options.

If your startup disk is short of space, choose a storage folder before installing. In the Welcome window, click **Need more space? Choose another storage location…** under Third-Party Tools, then **Choose Folder…**. Pick a folder whose path has no spaces and click **Use This Location**. LGE installs Third-Party Tools there. If a database download runs out of space, LGE reports the error and removes the partially unpacked folder.

## Procedure

1. Open the Plugin Manager with **Tools > Plugin Manager…** (Cmd-Shift-B). Three tabs run across the top. **Installed** lists the managed environments LGE has built. **Packs** holds the packs you can install. **Databases** holds the reference databases that classification tools read, and the RNA-seq reference sets.

2. Look at the **Packs** tab. The **Required Setup** section holds the Third-Party Tools pack described above. The **Optional Tools** section below it holds one card per optional pack.

    <!-- SHOT: plugin-manager-window -->

3. Read the tools listed on a pack card. Every tool shows one of four status labels. **Ready** means installed and working. **Needs install** means not installed yet. **Needs reinstall** means installed but failing its integrity check, a test that the installed files are complete and undamaged, which running the install again repairs. **Storage unavailable** means the external drive the install lives on is unplugged. Two rows on the Third-Party Tools card are reference data rather than programs. They read **Needs download** when no copy is on disk and **Needs refresh** when a copy is there but not ready, and the card's **Install** button fetches them. A pack is ready when every row inside it reads Ready.

4. Click **Install All** on the Metagenomics card, the pack a first classification run needs. If the Third-Party Tools card still says **Install**, click that first. It says **Install** because it installs as one unit, and a card whose tools need repair says **Reinstall**. A card that is already fully installed shows no install button. A pack installs whole, with no way to skip one of its tools. Every card installs the same way except Pangenomics, which also [needs a copy of vg from you](#install-pangenomics-with-your-own-copy-of-vg). Progress appears in the card as LGE downloads the tools and builds their environments. Keep the Mac awake until the card finishes, because a sleeping Mac pauses the download. There is no need to restart LGE afterwards. You can click **Install All** on a second card while the first runs, but LGE lets only one install write at a time, so the second waits.

5. Open the **Databases** tab, find **Viral** under the **Kraken2 Databases** heading, and click **Download**. Viral, about 540 MB, is the smallest Kraken 2 database and reports viruses only, so it suits a first run on viral reads. The row shows a progress bar with a **Cancel** button until the download finishes.

The Metagenomics pack should now read Ready on every tool, and the Viral row should read **Installed**. Each pack install also appears as a row in the [Operations Panel](06-the-lungfish-project.md#the-operations-panel), and the row shows the command it ran, `lungfish-cli conda install --pack` with the pack id, or the same with `--reinstall` for a Reinstall. You do not need to type it. LGE runs the integrity check again when you install or remove a pack and when a pack's files change, so a pack that no longer passes shows **Reinstall** again. An installed optional pack shows **Remove All** where Install was. It asks nothing, removes the pack's environments, and the card then offers **Install All** again. The downloaded files stay in the package cache, so it may free less disk space than the card lists. For GATK Core, Variant Phasing, and Single-Cell Analysis it removes nothing and shows no message, so remove their environments with **Remove** on the **Installed** tab, as the [known defect](../appendices/troubleshooting.md#defect-pack-remove-all) explains. The Third-Party Tools pack has no Remove All, since LGE needs it to run.

### Install Pangenomics with your own copy of vg

The Pangenomics pack maps reads to a pangenome graph with vg Giraffe. LGE does not include or download vg, so this card shows **Choose vg…** in place of **Install All**. There is no ready-made vg download for LGE yet. **How to get vg** on the card opens [a build recipe](https://github.com/dhoconno/lungfish-genome-explorer/tree/main/scripts/pangenomics/vg-native). Someone with software building experience must use it to make vg 1.79.0 for Apple Silicon. You can browse graphs and open saved read mappings without this pack.

1. Ask for the complete `dist` folder from the build. It holds `bin/vg`, `lib` and `manifest.json`. LGE runs the program you choose, so accept a build only from someone you trust.
2. On the **Packs** tab, find **Pangenomics** and click **Choose vg…**.
3. Select the file named `vg` in the `dist/bin` folder and click **Install Pangenomics**. LGE copies vg with its libraries, checks them, and downloads gfatools, minigraph and odgi.
4. Wait until all four tools read **Ready**.

The other three tools need an internet connection. If one of them fails to install, the whole pack stops and vg is not kept. Check the connection and try again with the same `dist` folder. **Reinstall** and a new install after **Remove All** can ask for the file again, so keep that folder.

In Terminal, add `--vg-binary` with the path to your copy. This example expects the `dist` folder in the folder where Terminal is working.

```bash
lungfish-cli conda install --pack pangenomics --vg-binary ./dist/bin/vg
```

Next, see [Map Reads to a Pangenome Graph](../12-pangenomes/05-map-reads.md).

### Experimental packs and features

A few parts of LGE are marked experimental, which means they are still being tested and may change between releases. They stay hidden until you turn them on, so nobody meets one by accident. In practice, a result from an experimental pack deserves a second check before it goes into a report, and a command or setting it offers may be renamed in a later release.

To turn them on, choose **Settings…** (Cmd-,) from the application menu, the menu named after the app at the left of the menu bar, and click the **Advanced** tab. Turn on **Show Experimental Features**. The warning beside it says experimental features may be incomplete and are not intended for production scientific work.

<!-- SHOT: settings-advanced-experimental -->

Reopen the Plugin Manager. The three experimental packs, GATK Core, Variant Phasing, and Wastewater Surveillance, now appear as cards in the Optional Tools section, and they install with **Install All** like any other pack.

<!-- SHOT: plugin-manager-wastewater-pack -->

Turning the switch off again hides the experimental packs from the Plugin Manager, but it does not remove any you installed.

Install an experimental pack from the Plugin Manager. The command line's `lungfish-cli conda install --pack` accepts only the packs that show without the switch, and answers "Unknown tool pack" for the three experimental ids. The offline export in [Install a pack without internet access](#install-a-pack-without-internet-access) does accept them, so an experimental pack already installed on one Mac can be carried to another.

### Turning on a specialized workflow

A specialized workflow is a multi-step analysis built for one kind of study, such as genotyping the immune genes of the major histocompatibility complex ([MHC](../../GLOSSARY.md#mhc)), or 12S amplicon matching. LGE lists them in the Workflow Library, and all but one start switched off, because each needs outside programs from one or more packs. A switched-off workflow appears in its **Tools** submenu with Enable before its name, such as **Enable 12S Amplicon Matching…**, and choosing it offers to open the Workflow Library. Nothing is broken when you see that item.

1. Choose **Tools > Workflows > Workflow Library…**. The window lists Core Tools first and Specialized Workflows below them, grouped by kind of work. A Core Tools card reads Enabled and needs no switch.
2. Find the workflow's card under **Specialized Workflows**. Each card carries a Specialized badge, a one-line description, and one dependency row for each pack the workflow needs, reading **Ready** or **Needs install**.
3. If any row reads Needs install, click **Install Dependencies** on the card. LGE installs the missing packs and then switches the workflow on.
4. If every row reads Ready, turn on the card's **Enabled** switch instead.

The workflow's menu item now reads its plain name and opens its dialog. Three specialized workflows ship with LGE. MiSeq Amplicon MHC Genotyping is on from the start. Full-Length ONT MHC Genotyping and 12S Amplicon Matching start switched off. The two MHC workflows sit under **Tools > Genotyping** and 12S Amplicon Matching under **Tools > Classification**. Turning a switch off puts Enable before the workflow's name again without removing any pack. Workflow packages you link yourself appear under User Workflows in the same window, as [Running External Workflows](../08-workflows/03-running-external-workflows.md) shows.

### Tools that run in containers

A [container](../../GLOSSARY.md#container) is a packaged copy of a program together with everything it needs to run, so the program behaves the same on every machine. A few published pipelines run each of their steps inside containers, and LGE runs those containers through [Docker](../../GLOSSARY.md#docker) Desktop, a separate application from Docker, Inc. The Plugin Manager does not install Docker Desktop. Download it from the Docker website, docker.com, and install it like any other Mac application.

Two pipelines in this manual need it, the Viral Recon SARS-CoV-2 pipeline and the TaxTriage classification pipeline. Their chapters say so in their Before you start sections. Workflows you add from the Workflow Library may need it too, and the Workflow Library shows which ones do.

Start Docker Desktop before you click Run on one of these pipelines. It is running when its whale icon sits in the menu bar at the top right of the screen, and clicking the whale shows its status. TaxTriage tries to start Docker Desktop itself and waits up to 90 seconds for it. A run that still cannot reach Docker stops with a message saying Docker Desktop is not running, and [Containers and pipelines will not start](../appendices/troubleshooting.md#containers-and-pipelines-will-not-start) covers what to check next.

macOS 26 also has a container system of Apple's own, Apple Containerization. LGE's pipelines do not use it, and LGE never counts it when it checks whether a pipeline can run. The TaxTriage dialog's prerequisite row names Docker Desktop followed by Running, Not running, or Not installed, and only Running lets the run start.

The TaxTriage dialog reports the same thing, so this check is optional. In Terminal, `lungfish-cli debug container` reports whether the Docker program and the Docker background service, called the daemon, are reachable, with their versions, and lists Apple Containerization separately as not used by pipelines. It ends with [exit status](../../GLOSSARY.md#exit-status) 65, the number a command hands back to say how it ended, when Docker cannot be reached, the code the [CLI Reference](../appendices/cli-reference.md#exit-status) lists for a container problem.

When Docker is running, the command prints lines like these:

```text
Docker (used by pipelines)
✓ Docker daemon reachable
```

### Install a pack without internet access

A Mac kept off the network, or one behind rules that block outside downloads as many hospital networks are, cannot reach the servers packs come from. LGE lets you carry a pack across by hand. Every pack card except Pangenomics carries two grayed command lines and a **Copy** button that puts both on the clipboard. Pangenomics cannot be carried across this way, because each Mac needs its own copy of vg.

<!-- SHOT: plugin-manager-offline-commands -->

Both commands are typed into the Terminal application, as [Reading an On the command line block](06-the-lungfish-project.md#reading-a-command-line-block) explains. Run the first on a Mac with internet access that already has the pack installed, to pack its tools into one archive file. Move the archive to the offline Mac and run the second there to install from it. In these lines `./` means the folder Terminal is working in, so the first command writes the archive there and the second must run from the folder that holds it. The Copy button fills in the pack id of the card you took it from.

```bash
lungfish-cli conda export-pack --pack read-mapping --output ./read-mapping-conda-offline-pack.tgz
lungfish-cli conda install --offline --from-bundle ./read-mapping-conda-offline-pack.tgz
```

Each command has a second name that does the same job, and older notes and scripts may use either. `lungfish-cli conda offline-export` runs the same export as `conda export-pack`, and `lungfish-cli conda offline-install <folder>`, where a word in angle brackets stands for what you type in its place, runs the same install as `conda install --offline --from-bundle`. The export writes a folder, or a single archive when the output name ends in `.tar`, `.tgz`, or `.tar.gz`. Add `--overwrite` to the install to replace environments that already exist.

### Manage installed environments

Open the **Installed** tab to see the environments LGE has built. An environment is a folder containing a tool and the packages it runs with. Most tools have their own folder. The four Single-Cell Analysis tools share one. Expand a row to see its packages and their versions. The **Remove** button on that row deletes the environment.

<!-- SHOT: plugin-manager-installed-tab -->

After updating LGE, click **Check for Tool Updates…**. Each version of LGE expects a specific list of tool and required database versions, called a [dependency set](../../GLOSSARY.md#dependency-set). When everything matches, the alert says “Tools are up to date” and shows the set’s name in parentheses. If there’s work to do, the **Update Tools** sheet lists what LGE plans to install, reinstall, update, or remove. You can clear the checkboxes for optional items. Required items stay selected. The Operations Panel records the run as one row with `lungfish-cli tools update --apply --yes` and an `--only` flag for each named item. A run with no named items uses `--required-only`.

Some environments have long strings of letters and numbers for names and don’t match any of LGE’s packs. If LGE finds any, the **Orphaned Environments** row shows the count and example names. Use **Remove** on that row if those environments are left over from installs you no longer need.

### Move or share the storage folder

Open **Settings…** (Cmd-,) and choose **Storage** to see where LGE keeps its tools and databases.

<!-- SHOT: settings-storage-tab -->

In **Storage Location**, **Recommended** marks the default folder and **Custom** marks a folder you chose. Click **Change Location...** and choose a folder with enough free space for your tools and databases. The full path must have no spaces. An external drive named `LabDisk` works. Rename `Lab Disk` before choosing it.

LGE copies **Human Read Removal Data** and **Ribosomal RNA Removal Data** to the new folder, checks the copies, and switches to that folder. Reinstall the packs you use and download the databases you need from the **Databases** tab. On a different drive, LGE downloads the tool packages again when you reinstall the packs. **Use Default Location** switches back through the same steps. **Reveal in Finder** opens the current folder.

Before clicking **Remove old local copies...**, check that the tools you use show **Ready** in the new location. The confirmation names the old folder. LGE removes its tools folder once the new location has all the old environments. If any are missing, the confirmation lists what’s missing and LGE keeps the whole old tools folder. Cleanup removes database files that also exist in the new location and keeps files found only in the old folder.

In **Shared Space**, Preview, Stable, and Debug each have their own storage folder. When identical files are on the same APFS volume, clones let the files share disk space until one changes. Folders set up before LGE started sharing space can still hold full copies. Click **Reclaim Duplicate Space...** to scan for duplicates and see how much space they take. If there’s space to reclaim, LGE asks before replacing duplicates with verified clones. Files open in another program stay in place. During an install, the scan reports “A managed install is in progress. Try again when it finishes.”

In Terminal, `lungfish-cli storage info` lists the storage folders the command line uses. `lungfish-cli storage dedupe` scans for duplicates and reports how much space you can reclaim. Add `--apply` to reclaim it.

## Settings

The Databases tab downloads, updates, and removes reference databases, and its five controls follow. Two of the databases, SILVA and Greengenes, are built on your own Mac from downloaded source sequences rather than fetched ready-made, which [The Databases tab](#the-databases-tab) explains.

**Download.** The button on a row you have not installed fetches that database and unpacks it into LGE's storage folder, saving the compressed download in the Mac's temporary folder first, so for a while both sit on disk. Nothing is downloaded until you ask, because the databases run from under 100 MB to about 77 GB. Download the one your work needs, and read the banner's recommendation with care, since it counts your Mac's memory and not your free disk. On the command line this is `lungfish-cli conda db download <name>`.

**Remove.** Deletes an installed database and frees its disk space, after a confirmation sheet that names it. Nothing is removed unless you ask, since a removed database has to be downloaded again from scratch. Remove one you no longer use, because the large collections take tens of gigabytes. On the command line this is `lungfish-cli conda db remove <name> --delete-files`.

**Update.** The button that appears beside **Remove** on a row marked Update available replaces that database with the version named in LGE's pinned list, as a row in the Operations Panel. Nothing is updated unless you ask, and SILVA and Greengenes, which are built locally, are reported as skipped. Update when you want your results to match the current pinned version. On the command line this is `lungfish-cli conda db update <name> --yes`.

**Refresh.** The button at the top right of the tab reads the database list and the installed set again, so a database that arrived some other way shows up. The list loads once when you open the tab, which is why it can fall out of date while the window stays open. Use it when a download you started from Terminal has finished and the list still looks unchanged. On the command line this is `lungfish-cli conda db list`.

**Storage Settings....** The button in the foot of the Databases tab opens the Storage tab of Settings, described in [Move or share the storage folder](#move-or-share-the-storage-folder), while the foot itself shows the storage folder's path and the total space the databases use. The folder is `~/.lungfish-stable` for a Stable copy of LGE and `~/.lungfish` for a Preview copy by default. Change it when the startup disk is too small for a large database and you want to keep databases on an external drive, which the Storage tab does for good, while `tools update --storage-root` and the conda commands' `--conda-root` point one command at another folder for a single run.

## Reading the results

### The packs, and what is in them

Fourteen optional packs can be installed from the Plugin Manager. Eleven show all the time. The other three, GATK Core, Variant Phasing, and Wastewater Surveillance, are experimental, and their cards appear only after you turn experimental features on, as [Experimental packs and features](#experimental-packs-and-features) shows.

| Pack id | Shown as | Approximate size | Tools |
|---|---|---|---|
| `read-mapping` | Read Mapping | 260 MB | minimap2, BWA-MEM2, Bowtie2 |
| `pangenomics` | Pangenomics | 350 MB | vg, gfatools, minigraph, odgi |
| `variant-calling` | Variant Calling | 260 MB | LoFreq, iVar, Medaka, Clair3 |
| `assembly` | Genome Assembly | 950 MB | SPAdes, MEGAHIT, SKESA, Flye, hifiasm |
| `metagenomics` | Metagenomics | 1.2 GB | Kraken 2, Bracken, EsViritu, RiboDetector |
| `full-length-mhc-genotyping` | Full-length MHC Genotyping | 650 MB | Savont, NCBI BLAST+ |
| `pcr-primer-design` | PCR Primer Design | 2.8 GB | Primer3, PrimalScheme, Olivar, varVAMP |
| `multiple-sequence-alignment` | Multiple Sequence Alignment | 120 MB | MAFFT |
| `phylogenetics` | Phylogenetics | 180 MB | IQ-TREE |
| `rna-seq` | RNA-Seq Analysis | 30 MB | Salmon, gffread |
| `single-cell` | Single-Cell Analysis | 765 MB | Scanpy, python-igraph, leidenalg, umap-learn |
| `gatk-core` | GATK Core | 600 MB | GATK4 |
| `phasing` | Variant Phasing | 180 MB | WhatsHap |
| `wastewater-surveillance` | Wastewater Surveillance | 1.5 GB | Freyja, iVar, Pangolin, Nextclade, minimap2 |

PrimalScheme on the PCR Primer Design card is an LGE build of PrimalScheme 3, the third version of the program. The four Single-Cell Analysis tools share one environment, so its card installs them together.

All fourteen optional packs together come to about 9.8 GB, on top of the 2.7 GB Third-Party Tools pack. The PCR Primer Design pack alone is about 2.8 GB, because Olivar and varVAMP each install into a separate environment with its own supporting libraries.

### What each pack is for

Most packs hold more than one tool for the same kind of job, because no single tool suits every kind of data. The table says what each pack's tools do and names the chapter that helps you pick among them, usually in a section called Choosing a tool.

| Pack | What its tools do | Where to choose among them |
|---|---|---|
| Read Mapping | Place each read where it best matches a reference genome, with three mappers here and BBMap from the Required Setup pack, four in all | [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md#choosing-a-tool) |
| Pangenomics | Map reads to a GBZ pangenome graph with vg Giraffe. The pack also installs gfatools, minigraph and odgi, which mapping does not use | [Map Reads to a Pangenome Graph](../12-pangenomes/05-map-reads.md) |
| Variant Calling | List the positions where a sample's reads differ from the reference, with LoFreq and iVar for Illumina reads and Medaka and Clair3 for Nanopore reads. bcftools, which calls genotypes in human samples, comes with the Required Setup pack instead | [Calling Variants](../05-variants/01-calling-variants-from-amplicons.md#choosing-a-tool) and [Nanopore Variant Calling](../05-variants/04-nanopore-variant-calling.md#choosing-a-tool) |
| Genome Assembly | Rebuild a genome from reads alone, with SPAdes, MEGAHIT, and SKESA for short reads and Flye and hifiasm for long reads | [When to Assemble](../07-assembly/01-when-to-assemble.md#choosing-a-tool) |
| Metagenomics | Name the organisms in a mixed sample with Kraken 2 and Bracken or, for viruses, EsViritu. RiboDetector is also installed, and only the command-line `fastq ribodetector` runs it, since the app's ribosomal RNA removal uses Deacon from the Third-Party Tools pack, as [Decontaminating Sequencing Reads](../03-reads/05-decontamination.md#choosing-a-tool) explains | [Read Classification](../06-classification/01-what-is-classification.md#choosing-a-tool) |
| Full-length MHC Genotyping | Cluster long MHC reads into consensus alleles with Savont and search unmatched ones against the allele library with BLAST+ | [What Is MHC Genotyping](../09-genotyping/01-what-is-mhc-genotyping.md#choosing-a-tool) |
| PCR Primer Design | Design PCR primers, with Primer3 for a single assay and PrimalScheme, Olivar, and varVAMP for tiled schemes that cover a whole target, varVAMP also designing single and qPCR assays | [What Is Primer Design](../10-primer-design/01-what-is-primer-design.md#choosing-a-tool) |
| Multiple Sequence Alignment | Line up related sequences column by column with MAFFT, which offers six strategies | [Aligning Sequences](../02-sequences/04-aligning-sequences.md#choosing-a-tool) |
| Phylogenetics | Build maximum-likelihood family trees from an alignment with IQ-TREE | [Building Trees](../02-sequences/05-building-trees.md#choosing-a-tool) |
| RNA-Seq Analysis | Count the reads from each transcript, one RNA copy of a gene, with Salmon, and pull transcript sequences out of a genome and its annotation with gffread, for **Tools > RNA-seq > Count Reads per Gene…** and the RNA-seq reference sets on the Databases tab | [Counting Bulk RNA-seq Reads](../11-rna-seq/02-counting-bulk-reads.md) |
| Single-Cell Analysis | Compute a two-dimensional cell map and clusters of similar cells from a single-cell result, used only by `lungfish-cli rnaseq cell-map compute` | [The Cell Map](../11-rna-seq/05-the-cell-map.md) |
| GATK Core | Call inherited variants in human samples with GATK4 | [HaplotypeCaller](../06-human-germline-variants/01-haplotype-caller.md#choosing-a-tool) |
| Variant Phasing | Work out which nearby variants sit on the same copy of a chromosome with WhatsHap | [HaplotypeCaller](../06-human-germline-variants/01-haplotype-caller.md#choosing-a-tool) |
| Wastewater Surveillance | Estimate the mix of SARS-CoV-2 lineages in a wastewater sample with Freyja, with iVar, Pangolin, Nextclade, and minimap2 alongside | [Read Classification](../06-classification/01-what-is-classification.md#choosing-a-tool) |

A pack with a single tool, such as Phylogenetics, still leaves choices inside that tool, and its chapter covers them the same way.

Most projects need only a few packs on top of the required one. A phylogeny of finished sequences, such as macaque mitochondrial genomes downloaded from NCBI, needs Multiple Sequence Alignment to line them up and Phylogenetics to build the tree. A bulk RNA-seq study of human samples needs RNA-Seq Analysis, and Single-Cell Analysis only when you compute a cell map yourself.

Some packs finish with extra work after the tools land. LGE calls these [post-install hooks](../../GLOSSARY.md#post-install-hook), small follow-up commands a pack declares for itself, such as fetching the list of named virus lineages Freyja compares a sample against. A pack that has hooks shows how many on its card, and resting the pointer on the count lists what they do.

### The Databases tab

<!-- SHOT: plugin-manager-databases-tab -->

The Databases tab groups its rows by the tool that reads them. Each row gives the database's size, the memory it needs while it runs, a one-line description, and a line with the install date, the version, and whether it is up to date or has an update available. An installed row reads **Installed** with **Remove** beside it, and one you have not downloaded shows a **Download** button in that place instead. A banner at the top reads "Recommended for your system" with your Mac's memory, and names one general-purpose Kraken 2 database that fits it. The banner counts memory only, never your free disk, so on a Mac with little free disk its pick, at least 8.6 GB, may not fit, and it never names Viral. Any database that needs more memory than your Mac has reads "(exceeds system RAM)" beside its memory figure, so you do not choose one by mistake.

Thirteen databases are listed. Kraken 2, the classifier that reports which organism each read most likely came from, reads eleven of them. In the table, Size is the download, so compare it with your free disk, and Memory is the RAM, your Mac's working memory, that the database needs while it runs. A database can take more room unpacked than it does to download, as the EsViritu Viral DB does at about 420 MB to download and about 5.4 GB on disk. The sizes below are the estimates in LGE's built-in database list, its catalog, rounded from what the tab prints for a database you have not downloaded. The two columns use slightly different gigabytes, which is why Standard reads about 72 GB beside 67 GB RAM.

| Database | Size | Memory | What it covers |
|---|---|---|---|
| Standard | about 72 GB | 67 GB | Archaea, bacteria, viruses, plasmids, human, and vector sequence, the DNA used to carry inserts in the lab |
| Standard-8 and Standard-16 | about 8.6 GB and 17 GB | 8 GB and 16 GB | The same collection as Standard, reduced to fit smaller Macs |
| PlusPF | about 77 GB | 72 GB | Standard plus protozoa and fungi |
| PlusPF-8 and PlusPF-16 | about 8.6 GB and 17 GB | 8 GB and 16 GB | PlusPF reduced the same way |
| Viral | about 540 MB | 512 MB | RefSeq viral genomes only |
| MinusB | about 12 GB | 11 GB | Standard with the bacteria taken out, for a sample where bacteria would swamp what you want to find |
| EuPathDB46 | about 37 GB | 34 GB | Eukaryotic pathogens such as *Plasmodium* and *Toxoplasma*, with 46 being the release number |
| SILVA | about 13 GB | 24 GB | Ribosomal RNA genes from the SILVA collection, used to identify bacteria and archaea |
| Greengenes | about 8.6 GB | 18 GB | Ribosomal RNA genes from the Greengenes collection |
| EsViritu Viral DB | about 420 MB | 8 GB | A curated set of viral genomes read by EsViritu rather than Kraken 2 |
| NCBI Taxonomy | about 66 MB | 256 MB | The table that turns numeric taxon identifiers into names, which LGE reads, if it is installed, when you check a hit with BLAST |

The reduced databases fit a smaller Mac at some cost in sensitivity. They keep fewer reference fragments, so a read the full Standard would have assigned to a species is probably more often left unassigned or reported only to its genus. On a 16 GB Mac that trade is the price of running the analysis at all.

SILVA and Greengenes are built on your Mac rather than downloaded ready-made, which the same **Download** button does after fetching their source sequences. Both come from collections of ribosomal RNA genes, the genes most often used to identify bacteria by sequence. Choose SILVA for the broader reference, and Greengenes when you are comparing results with earlier work that used it. Because they are built locally, Update skips them. Rebuild one by removing it and downloading it again.

Choose the EsViritu Viral DB when viruses are the whole question and you want its curated viral reports, the Kraken 2 Viral database when you want Kraken 2's report limited to viruses, and Standard when you want viruses reported alongside everything else Kraken 2 covers.

Below the metagenomics databases, the **RNA-seq Reference Sets** section offers human, mouse, rhesus macaque and cynomolgus macaque, each row showing the disk space the set uses once installed. Each **Download** fetches the genome, its genes and the salmon index that **Tools > RNA-seq > Count Reads per Gene…** counts on, and the row then reads **Installed**. It needs the RNA-Seq Analysis pack, and [Install a reference set in Plugin Manager](../11-rna-seq/02-counting-bulk-reads.md#install-a-reference-set-in-plugin-manager) gives its sizes and steps.

A database whose files LGE has not checked against a catalog build, such as a download an older copy of LGE made before it recorded its downloads, reads **Unverified** where its version would be. Resting the pointer on that line says "LGE has not checked these files against a catalog build, so their version is not known. Update the database to replace them with a checked copy." SILVA and Greengenes show only the first of those sentences, since they cannot be updated in place. Update or download an Unverified database again before you cite its version.

LGE refuses a database archive that holds a [symbolic link](../../GLOSSARY.md#symlink), a file that only points at another file, when the link points outside the database folder or names an [absolute path](../../GLOSSARY.md#absolute-path), a full address from the top of the disk. The message names the link and says "Nothing was installed.", then suggests downloading the archive again from its official source. If you see it after clicking **Download**, click **Download** again. Archive imports elsewhere in LGE refuse such a link the same way.

Two more reference sets handle human and ribosomal sequence, and they do not appear on this tab. The Human Read Removal Data, about 3.3 GB, and the Ribosomal RNA Removal Data, about 10 MB, are prebuilt indexes that Deacon uses to remove human reads and ribosomal RNA reads. They are the two reference-data rows on the Third-Party Tools card. The Ribosomal RNA Removal Data downloads the first time an operation needs it, and `lungfish-cli conda db install-managed` fetches either one ahead of time, as `deacon-panhuman` for the human data or `deacon-ribokmers` for the ribosomal data.

### What a missing tool looks like

When LGE stops an operation because a required tool is missing, the error names the tool and tells you how to install it. For example, LGE reports “minimap2 is not installed. Install the Read Mapping plugin pack from the Plugin Manager, or run `lungfish-cli conda install --pack read-mapping`.” In the Plugin Manager, open **Packs**, install **Read Mapping**, and try the operation again. When `lungfish-cli` reports a missing required tool, it names the tool and exits with status 126.

If you expected the tool to be installed, check its status on the pack’s card. For **Needs install**, click the card’s **Install All** or **Install** button. Pangenomics shows **Choose vg…** there instead. For **Needs reinstall**, click **Reinstall**. On **Installed**, a package count of zero or a row that stays on “Loading packages...” can be a sign of an incomplete installation. Try **Reinstall** on the pack card. You can also click **Remove** on the affected environment row and install the pack again. If **Orphaned Environments** lists leftovers from an interrupted installation, click **Remove** in that section to clear them. **Check for Tool Updates…** compares the installed tools with the versions your copy of LGE expects. For network problems and Terminal options, see [Tools and databases are missing](../appendices/troubleshooting.md#tools-and-databases-are-missing).

### Disk usage

The Third-Party Tools pack uses about 2.7 GB, and Human Read Removal Data uses about 3.3 GB. All fourteen optional packs add about 9.8 GB, for roughly 16 GB altogether. One database download can be much larger. Standard is about 72 GB and PlusPF is about 77 GB.

To free space, open **Databases** and click **Remove** on the row for a database you no longer use. If another copy of LGE shares that database’s disk space through APFS clones, the space you get back can be smaller than the listed size. LGE keeps tools and databases in the storage folder, outside individual projects.

## What good looks like

On **Packs**, each tool you need should show **Ready**. On **Installed**, expand an environment to see its packages and versions. The four Single-Cell Analysis tools appear in one environment. **Check for Tool Updates…** tells you whether your installed tool versions match this copy of LGE.

On **Databases**, look for an install date and a version for each database you downloaded. **Unverified** means LGE has yet to check the files against a version in its catalog. **(exceeds system RAM)** appears when the database’s memory requirement is higher than the RAM on your Mac.

If the tools or databases you expect are missing, check **Storage Location** on the **Storage** tab in **Settings**. **Recommended** marks the default folder, while **Custom** marks a folder you chose. If the folder is on an external drive, check that the drive is connected. If you added a database outside the Plugin Manager, click **Refresh** on **Databases** to update the list.

## On the command line

The block below does what the procedure did, checks the Mac against the pinned list, prints the database recommended for this Mac, and downloads the small Viral database as an example. It works on your Mac rather than on a project, so it needs no `PROJECT` line. The commands and their flags are listed in [Tool packs, databases, and managed tools](../appendices/cli-reference.md#tool-packs-databases-and-managed-tools) in the CLI Reference, and [Reading an On the command line block](06-the-lungfish-project.md#reading-a-command-line-block) explains the notation.

```bash
lungfish-cli conda packs
lungfish-cli conda install --pack metagenomics
lungfish-cli conda envs
lungfish-cli tools update --plan
lungfish-cli conda db recommend
lungfish-cli conda db download Viral
lungfish-cli storage info
lungfish-cli storage dedupe
```

`tools update --plan` exits with status 10 when work is pending and 0 when the Mac matches the pinned list. `storage dedupe` without `--apply` only reports what it would reclaim.

## Next

Continue to [Provenance and Reproducibility](08-provenance-and-reproducibility.md) to learn how LGE records every operation it runs, including which tool versions were installed at the time.
