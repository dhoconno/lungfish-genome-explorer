---
title: Downloading from NCBI
chapter_id: 02-sequences/02-downloading-from-ncbi
audience: bench-scientist
prereqs: [01-foundations/06-the-lungfish-project, 02-sequences/01-importing-and-viewing]
estimated_reading_min: 17
task: Search a public sequence database by accession and download the record into the project as a reference bundle.
tags: [sequences, ncbi, download, fasta, gff3, genbank, accession, pathoplexus, sra]
tools: []
parameters_refs: [fetch.ncbi, fetch.pathoplexus]
entry_points:
  - File > Search Online Databases > Search NCBI…
  - File > Search Online Databases > Search SRA…
  - File > Search Online Databases > Search Pathoplexus…
  - "CLI: lungfish-cli fetch ncbi <accession> --bundle"
  - "CLI: lungfish-cli fetch search <query>"
  - "CLI: lungfish-cli fetch genome <accession>"
  - "CLI: lungfish-cli fetch pathoplexus <accession> --organism <id>"
shots:
  - id: ncbi-search-dialog
    caption: "The database search dialog on its GenBank & Genomes pane, with the Mode picker on Nucleotide, the RefSeq Only and Include GFF3 Annotations checkboxes below it, the accession typed into the query field, and the matching record listed under Results."
  - id: ncbi-advanced-filters
    caption: "The Advanced Search Filters panel expanded under the query field, showing the Organism, Location, Gene, Author, and Journal fields alongside the Molecule Type, Sequence Length, Publication Date, and Sequence Properties controls."
  - id: ncbi-results-download-selected
    caption: "The results list with the NC_012920.1 record selected and the primary button reading Download Selected instead of Search."
  - id: ncbi-bundle-in-sidebar
    caption: "The downloaded NC_012920.1 reference bundle under the project's Downloads folder, open with its NCBI GFF3 Annotations track drawn below the bases."
  - id: pathoplexus-pane
    caption: "The Pathoplexus pane after the access and benefit sharing notice is accepted, showing the organism chips above the shared query field."
illustrations:
  - id: ncbi-accession-anatomy
    caption: "How an NCBI accession breaks into prefix, number, and version, with what each part selects and a note that the pattern helps choose the fetch path."
glossary_refs: [accession, reference-genome, reference-bundle, gff, refseq, mitochondrial-genome, assembly, required-setup-pack, inspector, provenance, insdc, pathoplexus, sra, contig-reference, samtools, genbank, fixture, csv, tsv, primer-scheme, command-line-flag]
features_refs: [fetch.ncbi, database.pathoplexus]
fixtures_refs: [human-mito]
brand_reviewed: false
lead_approved: false
---

## What it is

The National Center for Biotechnology Information (NCBI) makes sequence records publicly available. An [accession](../../GLOSSARY.md#accession) identifies the record, and the number after the dot identifies the <a href="https://www.ncbi.nlm.nih.gov/genbank/sequenceids/" target="_blank" rel="noopener noreferrer">version of its sequence</a>. In the human mitochondrial record `NC_012920.1`, the accession is `NC_012920` and the version is `1`. If you already have a SARS-CoV-2 reference open, you can read the accession and version the same way.

When you report a position on a [reference genome](../../GLOSSARY.md#reference-genome), include the accession and version so someone else can find the same base. You can search NCBI from Lungfish Genome Explorer (LGE). In the human example below, LGE saves the sequence, its index, and any downloaded annotations in a [reference bundle](../../GLOSSARY.md#reference-bundle), a folder ending in `.lungfishref`. The index tells LGE where to look in the sequence file when you jump to a region.

An annotation marks a feature such as a gene or a coding sequence on the reference. NCBI provides annotations in formats including [GFF](../../GLOSSARY.md#gff) version 3, or <a href="https://github.com/The-Sequence-Ontology/Specifications/blob/master/gff3.md" target="_blank" rel="noopener noreferrer">GFF3</a>. GFF3 gives feature coordinates in rows with tabs between the columns. A feature can span more than one row. LGE draws the imported annotations below the bases, so you can see whether a sequence difference falls inside a gene or a coding region.

The same dialog also searches two other collections. The Sequence Read Archive holds raw reads, the short stretches a sequencing machine produces, and [Pathoplexus](../../GLOSSARY.md#pathoplexus) holds pathogen genomes that may never have reached NCBI.

## Why you would do this

We’ll use the human mitochondrial reference, `NC_012920.1`. In humans, the [mitochondrial genome](../../GLOSSARY.md#mitochondrial-genome) is a small circular DNA molecule. It’s found in mitochondria, the structures that help supply a cell with energy. This reference is 16,569 bases long, compared with roughly 3.1 billion in one copy of the human nuclear genome.

The record is the revised Cambridge Reference Sequence, or rCRS. It’s a standard reference for reporting the positions of differences in human mitochondrial DNA. NCBI annotates 13 protein-coding genes, 22 transfer RNA genes, and 2 ribosomal RNA genes across the reference. You can see several features close together in the annotation track.

The `NC_` prefix on this record identifies it as part of [RefSeq](../../GLOSSARY.md#refseq), NCBI’s collection of reference sequences. [GenBank](../../GLOSSARY.md#genbank) is an archive of submitted sequences. It can have many records for the same gene. Use the accession and version to identify the exact sequence. NCBI can update annotations while leaving that sequence version unchanged.

We’ll see this reference again. It’s the human sequence in the primate alignment in [Aligning Sequences](04-aligning-sequences.md), the reference in [Nanopore Variant Calling](../05-variants/04-nanopore-variant-calling.md), and the sequence the assembly chapters use to check the mitochondrial assemblies.

## Before you start

Open a project as described in [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure). Without one, LGE shows **No Project Open** and says “Open or create a project before downloading GenBank records.”

The manual’s human-mito [fixture](../../GLOSSARY.md#fixture) includes a saved copy of the human mitochondrial sequence, `NC_012920.1.fasta`. You can use it to check the live download from NCBI. It’s in [the human-mito folder on GitHub](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/human-mito), and [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) describes the practice files.

The Genes and Sequences demo project includes the same file under `Practice Data/human-mito`. Open it from **Help > Demo Projects…** as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) shows. The next two chapters use bundles already in that demo project, so you can work through this download in any project.

You’ll need an internet connection and the [Required Setup pack](../../GLOSSARY.md#required-setup-pack), which includes [samtools](../../GLOSSARY.md#samtools) for indexing the sequence. To check the pack, open **Tools > Plugin Manager…**, choose **Packs**, and look under **Required Setup**. This human reference usually downloads in under a minute.

For the example here, use the full `NC_012920.1`. If you leave off the version, NCBI returns the latest sequence for that accession. That sequence may differ from the one someone else used.

## Procedure

1. Choose **File > Search Online Databases > Search NCBI…**. In **GenBank & Genomes**, keep **Mode** on **Nucleotide** and leave **Include GFF3 Annotations** checked.

    <!-- SHOT: ncbi-search-dialog -->

2. Enter `NC_012920.1` in the search field and click **Search**. Leave the menu beside the field on **All Fields**. NCBI recognizes the accession with its version. Look for the human mitochondrial reference under **Results**. If **Results** reads "No results matched the current search.", look for a typo in the accession, and if the status line at the bottom of the dialog shows an error, check your connection and search again. The Advanced Search Filters panel under the field stays closed until you click **Show**, and you do not need it when you already hold the accession. The picture below shows it open, for reference only.

    <!-- SHOT: ncbi-advanced-filters -->

3. Each row shows the accession, its length in base pairs (bp), the title, and the organism. Select `NC_012920.1`, the 16,569-base-pair record titled “Homo sapiens mitochondrion, complete genome.” Click the row again to clear the selection. The dialog's primary button changes from **Search** to **Download Selected**. To take every record the list shows, click **Select all** beside the **Results** heading instead, and click it again, now reading **Deselect all**, to clear the choice.

    <!-- SHOT: ncbi-results-download-selected -->

4. Click **Download Selected**. The dialog closes and the download carries on in the background. Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). The row records the `lungfish-cli fetch ncbi` command it runs, the typed-command form of this same download, so **Copy CLI Command** in its right-click menu copies it, though you never need it here.

5. When the download finishes, LGE selects `NC_012920.1` in the sidebar under the project’s `Downloads/` folder. The reference sequence opens in the viewport, with its annotations below the bases.

    <!-- SHOT: ncbi-bundle-in-sidebar -->

There is no separate import step, because the download builds the bundle itself. Selecting more than 50 records raises a confirmation with **Download All** and **Cancel** before anything starts, so a large batch never begins by accident.

To download a list of records, such as the accessions in a paper's supplementary table, click **Import Accessions**, a button above **Mode** that shows only in Nucleotide mode, and choose a plain text file with one accession per line or a [CSV](../../GLOSSARY.md#csv) or [TSV](../../GLOSSARY.md#tsv) table whose accession column has a header such as `Accession`. LGE puts the accessions in the query field with their versions kept, sets the search scope to Accession, and searches. The filters do not apply to an imported list, and a value that is not a nucleotide accession stops the import with an alert.

## Settings

The query field and its scope popup are shared by every pane of the dialog, and the Advanced Search Filters panel below them changes with the pane and, on the GenBank & Genomes pane, with **Mode**. The entries are grouped by pane. Organism, Host, and Sequence Length appear on both panes and have an entry in each group, while the scope popup acts on the GenBank & Genomes pane and has no effect on the Pathoplexus pane, so it has one entry.

The procedure touches only **Mode**, **Include GFF3 Annotations**, the scope popup, and the query field, so read the first four entries now and the filters when a search returns too much. Four settings have a command-line counterpart, a typed option called a [flag](../../GLOSSARY.md#command-line-flag), named in the last sentence of each entry, and every other setting exists only in the dialog. You can skip those sentences, as [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block) explains.

### The GenBank & Genomes pane

**Mode.** Chooses which NCBI collection the search reads, where Nucleotide holds single records, Genome holds whole [assemblies](../../GLOSSARY.md#assembly) with every chromosome of an organism, and Virus reaches NCBI's virus collection with filters of its own. The default is Nucleotide, the collection that holds single-molecule records such as this chapter's mitochondrial genome. Switch to Genome for a whole human or macaque reference, such as the human assembly `GCF_000001405.40`, which holds billions of bases against this chapter's 16,569 bases and so takes far longer to download, and to Virus for viral records. On the command line this is `--db` on `fetch search`, which offers nucleotide and genome but no virus choice.

**RefSeq Only.** Keeps only RefSeq records, the reviewed subset, and appears only in Nucleotide and Virus modes. The default is off, so every deposited record comes back. Turn it on when you want one reviewed record for each sequence, and leave it off when you are after one submitter's sequence, which RefSeq will not hold.

**Include GFF3 Annotations.** Fetches the record's GFF3 feature table and builds the bundle's annotation track from it, and like RefSeq Only it appears only in Nucleotide and Virus modes. The default is on, because the GFF3 table is NCBI's standard feature set and a bundle with annotations works everywhere a bare one does. Turn it off when you want the features exactly as the GenBank record lists them, for instance when a paper's feature table was written from that record, since LGE then builds the track from the record's own feature table and still builds the bundle. On the command line this is `--no-gff3` on `fetch ncbi`, which turns it off.

**(search scope).** In Nucleotide and Genome modes, chooses which field of each record the query text is matched against, through the popup at the left end of the query field, which has no label and shows the current choice, among All Fields, Accession, Organism, Title, BioProject (NCBI's identifier for one study), and Author. The default is All Fields, which sends the text with no field limit and so suits a search word whose place in the record you do not yet know. Choose Organism, Title, BioProject, or Author when you want the text matched in that field alone, and leave an accession on All Fields, because Accession sends the same text with no field limit and NCBI recognizes an accession as typed.

**Organism.** In Nucleotide and Genome modes, adds an organism name to the query so that only records from that species or group come back. The default is empty, because most searches start from an accession or a title. Fill it with a name such as `Homo sapiens` when your query word, a gene name for instance, occurs in many species. On the command line this is `--organism` on `fetch search`.

**Location.** Adds a place name to the query, matching where the sample was collected. The default is empty, because references are rarely found by collection site. Fill it when you are gathering sequences from one region.

**Gene.** Adds a gene symbol to the query, so that only records annotated with that gene come back. The default is empty, which lets whole genomes and single genes come back together. Fill it, for example with `MT-CO1`, when you want one gene rather than whole genomes.

**Author.** Adds an author name to the query, matching the people credited on the submission. The default is empty, since a record's authors are rarely how you find it. Fill it when you want the sequences behind one paper.

**Journal.** Adds a journal name to the query, matching where the record was published. The default is empty, for the same reason as Author. Fill it together with Author to pin down one publication.

**Molecule Type.** Keeps only records of one molecule type, such as Genomic DNA or mRNA, where mRNA is the spliced RNA copy a cell makes from a gene. The default is Any, so nothing is excluded before you have seen what came back. Choose mRNA for a gene's spliced transcript, or Genomic DNA for the gene as it sits in the genome with its introns.

**Sequence Length.** On this pane, keeps only records whose length in bases falls between the Min and Max you type. Both boxes start empty, so no length limit applies. Type a Min of 16000 bases to keep complete human mitochondrial genomes and drop the many partial ones.

**Publication Date.** Keeps only records published between the From and To dates you type. Both boxes start empty, so the whole history of the database is searched. Set From to leave out older records that newer ones have replaced.

**Sequence Properties.** Keeps only records carrying every feature type you select, among Has CDS, Has Gene, Has Source, Has tRNA, and Has rRNA, where CDS is a protein-coding stretch and Source is the record's description of its sample. Nothing is selected by default, so records without annotations still appear. Select Has CDS when you need protein-coding regions and a bare sequence is no use to you.

The next five filters replace all nine filters above when **Mode** is set to Virus, and the query text is then read as the name of a virus whatever the scope popup says.

**Host.** In Virus mode, keeps only records whose sample came from that host, such as `Homo sapiens`. The default is empty, so isolates from every host come back. Fill it to separate human isolates from animal ones for a virus that crosses between species.

**Geographic Location.** In Virus mode, keeps only records collected in that place. The default is empty, so every place is included. Fill it when you are building a regional set of viral genomes.

**Completeness.** In Virus mode, keeps only complete genomes or only partial ones, offering Any, Complete, and Partial. The default is Any, which returns both kinds. Choose Complete when partial sequences would leave gaps in an alignment.

**Released Since.** In Virus mode, keeps only records released on or after the date you type, written as year, month, and day (`YYYY-MM-DD`). The default is empty, so the whole collection is searched. Fill it when you are adding new records to a set you downloaded earlier.

**Annotated Only.** In Virus mode, keeps only records that carry gene annotations. The default is off, so records without annotations still appear. Turn it on when later steps need gene positions rather than sequence alone.

### The Pathoplexus pane

**Organism.** On this pane, the row of organism buttons above the query field chooses which pathogen's collection is searched. The default is Mpox virus, and choosing another organism clears the current results because Pathoplexus keeps one collection per organism. Change it whenever you move to a different pathogen, since one search cannot span them all. On the command line this is `--organism` on `fetch pathoplexus`, which takes the organism's id, such as `mpox`, rather than its name.

**Country.** Keeps only records whose sample was collected in that country. The default is empty, so every country is included. Fill it when you are building a national or regional set.

**Host.** On this pane, keeps only records whose sample came from that host species. The default is empty, so every host is included. Fill it to separate human cases from animal samples.

**Clade.** Keeps only records assigned to that clade, a named branch of the pathogen's family tree. The default is empty, so every branch is included. Fill it when one clade is your subject and the rest are background.

**Lineage.** Keeps only records assigned to that lineage, a finer division inside a clade. The default is empty, so every lineage is included. Fill it when you are following one descendant group.

**Nucleotide Mutations.** Keeps only records carrying every base change you list, each written as reference base, position, and new base, such as `C180T`, with commas between entries. The default is empty, so no mutation filter applies. Fill it when you are following one defining change through a population.

**Amino Acid Mutations.** Keeps only records carrying every protein change you list, each written as a gene name, a colon, the position, and the amino acid found there, such as `GP:440G` for glycine at position 440 of the protein made from the gene GP, with commas between entries. The default is empty, so no protein filter applies. Fill it when the change you care about is in a protein rather than in the genome's bases.

**Collection Date.** Keeps only records whose sample was collected between the From and To dates, which is the sampling date and not the publication date. Both boxes start empty, so every date is included. Set it when you are studying one season or one outbreak.

**Sequence Length.** On this pane, keeps only records whose length in bases falls between the Min and Max you type. Both boxes start empty, so no length limit applies. Set a Min to drop fragments too short to be worth aligning.

**INSDC Source.** Keeps records by whether they also sit in [INSDC](../../GLOSSARY.md#insdc), the shared system of the American, European, and Japanese sequence databases, offering Any, INSDC Only, and Non-INSDC Only. The default is Any, which mixes both kinds. Choose Non-INSDC Only for records deposited to Pathoplexus alone, which no NCBI search can find.

## Reading the results

LGE names the new bundle and the sequence inside it `NC_012920.1`. The `.1` is the NCBI sequence version. LGE also accepts `NC_012920`, the name on the GenBank record’s LOCUS line, as an alias for the same sequence. You can use either name in [Go to Location](01-importing-and-viewing.md#go-to-a-position). The alias also lets LGE match files that use the unversioned accession as the sequence name.

If you download the same version again into the same project folder, LGE saves a separate bundle folder, `NC_012920.1_1`. The `_1` is LGE’s copy counter. The sequence inside is still `NC_012920.1`. See [Bundle and contig names by route](../appendices/file-formats.md#bundle-and-contig-names-by-route).

Look for the annotation track below the bases. **NCBI GFF3 Annotations** means LGE built the track from NCBI’s GFF3 feature table. When the GFF3 table can’t be downloaded or converted, or contains no usable features, LGE uses the GenBank record’s feature table if it has features. That track is named **NCBI GenBank Annotations**. LGE also uses that table if you clear **Include GFF3 Annotations**. The two sources can describe the same feature differently. LGE saves the original GenBank record with either track. For what the file contains, see [What it is](01-importing-and-viewing.md#what-it-is) in Importing and Viewing a Sequence.

Select the bundle and open the [Inspector](../../GLOSSARY.md#inspector) with **View > Show Inspector** (Cmd-Opt-I) if it is hidden. On the **Bundle** tab, **Source** describes the download and **Record** shows fields copied from the GenBank record.

| Group | Row | What it shows | This record |
|---|---|---|---|
| Source | Accession | The versioned accession NCBI returned | `NC_012920.1` |
| Source | Database | Where the download came from | NCBI |
| Source | Downloaded | The date LGE downloaded the record | The day you ran the download |
| Genome | Total Length | The sequence length rounded for display | 16.6 Kb, from 16,569 bases |
| Genome | Chromosomes | The number of separate sequences in the bundle | 1 |
| Genome | Annotations | The track count and, when available, the feature count | 1 track, with its feature count |
| Record | Accession | The identifiers on the GenBank ACCESSION line | `NC_012920 AC_000021` |
| Record | Version | The versioned accession on the GenBank VERSION line | `NC_012920.1` |
| Record | Topology | The molecule’s shape, from the GenBank LOCUS line | circular |

## What good looks like

Check **Record > Version** for `NC_012920.1` and **Genome > Total Length** for 16.6 Kb. If the returned accession or version differs, see the next section. A minimum of 16000 bases in **Sequence Length** can narrow a broad search. Use the versioned accession and the exact length of 16,569 bases to confirm you have the complete human mitochondrial reference.

**Record > Topology** should read **circular**. LGE draws the sequence as a line from base 1 to base 16,569. On the circular molecule, the last base and the first base are next to each other.

The viewport should show features below the bases, and **Genome > Annotations** should show one track. Read its name to see whether the features came from GFF3 or GenBank.

Look for the bundle in the project’s `Downloads/` folder. If it’s missing, open the download row in the Operations Panel. A red status icon marks a failed run. [Start here, at the failed row](../appendices/troubleshooting.md#start-here-at-the-failed-row) explains what to copy from it.

In the Inspector’s **Provenance** tab, open **Invocation & Options**. The download’s [provenance](../../GLOSSARY.md#provenance) records the accession you requested as `requestedAccession` and the accession NCBI returned as `resolvedAccession`. The run timestamps tell you when you downloaded it. See [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results).

## When a download returns a different accession

NCBI keeps two collections that matter here. The nucleotide collection holds one record per molecule, such as `NC_012920.1`. The assembly collection holds whole genomes, and its accessions begin with `GCF_` for RefSeq assemblies or `GCA_` for GenBank ones. The assembly collection has no record for a single nucleotide accession. Ask it for one anyway and it returns the assembly that contains that sequence, which may name the sequence differently. In the app you meet this only in Genome mode, with a nucleotide accession typed in.

The bases then match, but the name does not, and anything that finds a sequence by its name fails against a bundle that looks entirely healthy. The best-known case is a SARS-CoV-2 genome that comes back under its RefSeq accession, `NC_045512.2` in place of `MN908947.3`. The [primer schemes](../../GLOSSARY.md#primer-scheme) that ship with LGE, which list where each primer binds, name both accessions, as [Primer Trimming an Alignment](../04-alignments/03-primer-trimming.md) notes, so they find the sequence under either name. A scheme you imported yourself names only the accessions you gave it, so it misses a sequence named the other way, as do other tools that match a sequence by its name. [Primer Scheme Bundles](../appendices/primer-schemes.md) covers how a scheme names its reference.

![How an NCBI accession decomposes into prefix, number, and version](../../assets/illustrations-imagegen/02-sequences/02-downloading-from-ncbi/ncbi-accession-anatomy.png)

LGE keeps each kind of accession on the collection that holds it. The dialog's Nucleotide mode runs `lungfish-cli fetch ncbi --bundle`, which always reads the nucleotide collection. On the command line, `lungfish-cli fetch genome` reads the accession's prefix first. It sends `GCF_` and `GCA_` accessions to the assembly collection and every other accession to the nucleotide collection. Both paths return the record you asked for.

The exception is the dialog's Genome mode, which searches assemblies, so a nucleotide accession typed there lists the assembly that contains it, under that assembly's own `GCF_` or `GCA_` accession. That listing is your warning. Switch **Mode** back to Nucleotide when you want one record, and compare the Version row in the Inspector with the accession you asked for every time.

## Searching Pathoplexus

Pathoplexus is an open database for pathogen genomes. Choose **File > Search Online Databases > Search Pathoplexus…** to open the same dialog on its Pathoplexus pane. It is viral by design, and LGE offers ten of its pathogens, which are Crimean-Congo hemorrhagic fever, Sudan ebolavirus, Zaire ebolavirus, Human metapneumovirus, Marburg virus, Measles virus, Mpox virus, RSV-A, RSV-B, and West Nile virus. Reach for it when a genome has not reached NCBI, or when you want the surveillance details Pathoplexus keeps, such as clade and collection date.

The first time you open the pane it shows a notice titled Pathoplexus Access and Benefit Sharing, and nothing else on the pane works until you click **I Understand and Agree**. LGE remembers your answer. The notice exists because submitters share these genomes on stated terms. It asks you to follow those terms, to respect what the submitters contributed, and to cite the source records and the people who generated the data.

<!-- SHOT: pathoplexus-pane -->

Mpox virus is already chosen when the pane opens, so pick a different organism button first if you need one. The filters in the Advanced Search Filters panel combine, so each one you fill in narrows the results. LGE retrieves only records marked OPEN, a status the submitter sets, so restricted sequences never appear. [Pathoplexus's open-data terms](https://pathoplexus.org/about/terms-of-use/open-data) allow any use of open data, including publications, and recommend that you acknowledge the data generators. On this pane the query field takes a Pathoplexus accession, written like `PP_0012345`, and an empty field lists the chosen organism's open records. Select a row and click **Download Selected** as before.

What arrives is a `.lungfishref` bundle in the project's `Downloads/` folder, like the one this chapter's procedure produced. When a record also carries an INSDC accession, LGE downloads the GenBank record for it and adds the Pathoplexus details to the bundle. When that download fails, or the record has no INSDC accession, LGE builds the bundle from the Pathoplexus sequence alone. The download runs `lungfish-cli fetch pathoplexus`, which needs `--organism` beside the accessions, because a Pathoplexus accession does not say which organism's collection holds it.

## Searching SRA

**File > Search Online Databases > Search SRA…** opens the same dialog on its SRA Runs pane, which [Downloading Reads from the SRA](../03-reads/02-downloading-from-sra.md) covers in full.

## On the command line

The block below follows the convention in [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block), and you can skip it and still follow the manual. `lungfish-cli fetch ncbi --help` prints every flag of the command, including `--bundle`, `--output-dir`, and `--no-gff3`, and [Downloading records](../appendices/cli-reference.md#downloading-records) in the CLI Reference lists `fetch search` and `fetch genome`. The block builds a reference bundle for the same record under the project's `Downloads/` folder. Set `PROJECT` to your own project's folder if you downloaded into another project.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Genes and Sequences.lungfish"
lungfish-cli fetch ncbi NC_012920.1 --bundle --output-dir "$PROJECT/Downloads"
```

This is the command the download's row records, without the `--format json` flag the row adds so that LGE can read its progress, so it builds the same bundle, named `NC_012920.1` with a sequence of the same name, and it falls back to the GenBank feature table when the GFF3 fetch fails. Add `--no-gff3` to build the track from the GenBank record from the start, as clearing **Include GFF3 Annotations** does. For a whole assembly, `lungfish-cli fetch genome` takes the `GCF_` or `GCA_` accession, as Genome mode does.

## Next

Continue to [Extracting Sequences](03-extracting-and-comparing.md), which returns to the HBB record from [Importing and Viewing a Sequence](01-importing-and-viewing.md) and cuts one gene out of it. The mitochondrial record you just downloaded comes back as the human row in [Aligning Sequences](04-aligning-sequences.md).
