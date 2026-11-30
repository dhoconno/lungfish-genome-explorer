---
title: Aligning Sequences
chapter_id: 02-sequences/04-aligning-sequences
audience: bench-scientist
prereqs: [01-foundations/01-what-is-a-genome, 02-sequences/01-importing-and-viewing]
estimated_reading_min: 32
task: Align a set of related sequences with MAFFT, read the alignment and its distance matrix in the alignment viewport, and export the result or import an alignment made elsewhere.
tags: [sequences, msa, mafft, alignment, conservation, distance-matrix, export, import]
tools: [mafft]
parameters_refs: [msa.mafft, msa.view, msa.export, import.msa]
entry_points:
  - Tools > Alignment & Phylogenetics > MAFFT…
  - Right-click two or more records of a FASTA file > Align with MAFFT…
  - File > Import Center… > Alignments > Multiple Sequence Alignments
  - Right-click in the alignment > Export Alignment…
  - Sidebar context menu > Export Alignment…
  - Selection > Sidebar Item > Export Alignment…
  - View > Show Distance Matrix
  - File > Export > Distance Matrix (TSV)…
  - "CLI: lungfish-cli align mafft, lungfish-cli import msa, lungfish-cli msa export, lungfish-cli msa extract, lungfish-cli msa distance"
shots:
  - id: mafft-dialog
    caption: "The MAFFT pane of the FASTQ/FASTA Operations dialog, with the scope line and the Strategy popup under Primary settings and the collapsed Advanced Options group under Advanced settings."
  - id: alignment-viewport-primate-mito
    caption: "The primate mitochondrial alignment open in the alignment viewport, showing the resizable name gutter, the pinned comparison row above the five sequences, the column header, the conservation overview strip, and the Distances tab of the pane under the alignment."
  - id: export-alignment-sheet
    caption: "The Export Alignment sheet, with its Destination choices above the Sequences gap choice and the Format popup."
illustrations:
  - id: msa-column-homology
    caption: "Three sequences before and after alignment, showing how MAFFT inserts gaps so homologous bases share a column."
  - id: mafft-progressive-alignment
    brief: "How a progressive aligner builds an alignment, in three panels read left to right. Panel 1 is a guide tree over three short DNA sequences labeled A, B, and C, with A and B joined first because they look most alike. Panel 2 shows A and B aligned as a pair with one gap placed in B, then C added to that fixed pair, so C must fit around the gap already there. Panel 3 shows one round of iterative refinement, the alignment split into the group A and B against C, realigned, and kept because it scores better, with a caption noting that plain progressive alignment would never have moved the early gap. Use IBM Plex Mono for the bases, Deep Ink for letters and labels, Lungfish Creamsicle for the tree branches and the moved gap, Warm Grey for the discarded arrangement."
glossary_refs: [msa, mafft, guide-tree, progressive-alignment, iterative-refinement, local-alignment, alignment-column, gap, conservation, consensus-sequence, homologous, fasta, accession, mitochondrial-genome, p-distance, percent-identity, iupac-ambiguity-code, jukes-cantor, kimura-two-parameter, transition-transversion-ratio, saturation, upgma, plugin-pack, provenance, checksum, bundle, sidebar, inspector, operations-panel, import-center, variable-site, reverse-complement, primer, mhc, allele, intron, fixture, reference-bundle, command-line-flag, refseq, thread, blast, class-i-mhc, fastq, iqtree]
features_refs: [msa.align, msa.actions, msa.inspection.distance-matrix]
fixtures_refs: [primate-mito]
brand_reviewed: false
lead_approved: false
---

## What it is

A [multiple sequence alignment](../../GLOSSARY.md#msa), or MSA, takes a set of related sequences and lines them up so that positions descended from the same ancestral position sit in the same column. Two positions that share an ancestor this way are [homologous](../../GLOSSARY.md#homologous). The result is a rectangle. Each row is one input sequence, and each column is one inferred homologous position. The inputs are finished sequences, such as genomes, genes, or alleles downloaded from NCBI or assembled earlier. Lining raw sequencing reads up against a reference genome is a different job called mapping, which [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) covers.

Sequences of the same gene are rarely the same length. One lineage gains bases that another never had, and one lineage loses bases the other kept. To keep the rectangle square, the aligner writes a [gap](../../GLOSSARY.md#gap) character, the `-` symbol, into a row that has nothing to put in that column. A row's length in the alignment is therefore its own length plus the gaps added to it.

![Three short sequences before and after gap insertion so homologous bases share columns](../../assets/illustrations-imagegen/02-sequences/04-aligning-sequences/msa-column-homology.png)

Once the rectangle exists, a column is something you can count. A residue is one unit of the sequence, a single base in DNA or a single amino acid in a protein. Take a column of five rows where four read `A` and one reads `G`. Four of the five agree, so that column scores 4 divided by 5, or 0.8. That number is [conservation](../../GLOSSARY.md#conservation), the share of the non-gap rows that carry the column's most common residue. A column where every row reads `A` scores 1 and is fully conserved. The disagreement in the other columns is the signal that later analyses read.

Lungfish Genome Explorer (LGE) aligns with [MAFFT](../../GLOSSARY.md#mafft), a widely used alignment program, and stores the result as a `.lungfishmsa` [bundle](../../GLOSSARY.md#bundle). A bundle is a folder that the Finder shows as one file, so you can copy, move, and back it up like any other file. The alignment bundle holds the aligned sequences, the unaligned input they came from, and a record of how the run was made. In practice, build the alignment first, check its columns, and only then hand it to whatever comes next.

A [consensus sequence](../../GLOSSARY.md#consensus-sequence) is one sequence built from the alignment by writing down each column's most common residue. Where the rows agree too weakly, it writes a mask character such as `N` instead of a base. LGE draws the consensus as a row pinned above the sequences, so you can see at a glance where each row departs from the majority. This is the consensus of an alignment of finished sequences. A consensus built from reads stacked on a reference is a different thing, which [Extracting a Consensus Sequence](../05-variants/05-consensus-and-lineage.md) covers.

## Why you would do this

This chapter aligns five primate [mitochondrial genomes](../../GLOSSARY.md#mitochondrial-genome). The mitochondrial genome is the small circular DNA inside the mitochondrion, separate from the chromosomes in the nucleus. It is a common choice for comparing species because every cell carries many copies of it, it is short enough to sequence whole, and it changes faster than most nuclear DNA.

The five are human, chimpanzee, gorilla, rhesus macaque, and cynomolgus macaque. All five sit one after another in the one fixture file, `primate-mito.fasta`. The table lists the label each record carries in the file, its [accession](../../GLOSSARY.md#accession) (the stable identifier NCBI gives a record), and its length.

| Label in the file | Accession | Species | Length in bases |
|---|---|---|---|
| `Human_NC_012920.1` | `NC_012920.1` | Human | 16,569 |
| `Chimp_NC_001643.1` | `NC_001643.1` | Chimpanzee | 16,554 |
| `Gorilla_NC_011120.1` | `NC_011120.1` | Gorilla | 16,412 |
| `RhesusMacaque_NC_005943.1` | `NC_005943.1` | Rhesus macaque | 16,564 |
| `CynomolgusMacaque_NC_012670.1` | `NC_012670.1` | Cynomolgus macaque | 16,575 |

The human row is the same record, `NC_012920.1`, that [Downloading from NCBI](02-downloading-from-ncbi.md) fetched into the project, here under a label that also names the species.

The gorilla is the shortest at 16,412 bases and the cynomolgus macaque the longest at 16,575, a spread of 163 bases. No two are the same length, so none of them can be compared position by position until they are aligned. Their relationships are settled science, which makes them a good teaching set. You know before you start that the two macaques should look most alike, and that the human and the chimpanzee should look more alike than either looks to a macaque. An alignment that says otherwise is telling you something went wrong with the run, not something new about primates.

Alignment is also the step most later work depends on. Column-by-column conservation is how you find a stretch steady enough for a [primer](../../GLOSSARY.md#primer), the short DNA strand that starts a PCR copy, which [Designing on an alignment](../10-primer-design/01-what-is-primer-design.md#designing-on-an-alignment) builds on. Column-by-column disagreement is what tree building reads. A pairwise identity matrix, which asks how similar every pair of sequences is, is computed straight off the aligned columns. None of those questions can be asked of unaligned sequences.

## Choosing a tool

If you hold raw reads rather than finished sequences, this is not your chapter, and [Know your reads before you choose a tool](../01-foundations/02-sequencing-reads.md#know-your-reads-before-you-choose-a-tool) shows how to tell. MAFFT is the only aligner in LGE, so the choice is among its six strategies. How many sequences you have, whether they share the same start and end, and whether long stretches in some have no counterpart in the others decide it.

Every MAFFT strategy starts the same way. It builds a [guide tree](../../GLOSSARY.md#guide-tree), a quick sketch of which sequences look most alike, and then aligns in the tree's order, joining the two most similar sequences first and adding the rest one group at a time. That is called [progressive alignment](../../GLOSSARY.md#progressive-alignment). It is fast, but a gap placed early is never moved, even when a sequence added later shows the gap belongs elsewhere. [Iterative refinement](../../GLOSSARY.md#iterative-refinement) repairs some of this by repeatedly splitting the alignment in two, realigning the halves, and keeping any change that scores better. In this simplified picture, a score rewards matching bases and charges a penalty for each gap.

<!-- ILLUSTRATION: mafft-progressive-alignment -->

The three strategies whose names end in INS-i, which are L-INS-i, G-INS-i, and E-INS-i, also compare every pair of sequences in full before aligning. A global pairwise alignment lines up two sequences from first base to last, so `TTGC` set against `ACGTTGCA` becomes `---TTGC-`, padded with gaps at both ends. A [local pairwise alignment](../../GLOSSARY.md#local-alignment) keeps only the best matching stretch, the shared `TTGC`, and ignores the unmatched ends. Scoring every pair makes these three strategies accurate and slow. MAFFT's manual recommends them for fewer than about 200 sequences, which is what "a small set" means in the rest of this section.

**Automatic** hands the choice to MAFFT's own automatic setting, which looks only at how many sequences there are and how long the longest is. In MAFFT 7.526, fewer than 100 sequences whose longest is under 3,000 bases get L-INS-i, and most sets of fewer than 500 sequences whose longest is under 10,000 bases get FFT-NS-i, a middle strategy with two refinement rounds that is not in the Strategy menu. Larger inputs get FFT-NS-2 or a faster variant. Automatic cannot see ragged ends, meaning ends where some sequences start or stop sooner than others, and MAFFT's log in the run's row of the [Operations Panel](../../GLOSSARY.md#operations-panel), the list of LGE's running and finished jobs, names the strategy it picked.

**L-INS-i** uses local pairwise alignments and full refinement, meaning up to 1,000 rounds of that repair. It suits a small set that shares one alignable region but differs at the ends, such as macaque [MHC](../../GLOSSARY.md#mhc) [allele](../../GLOSSARY.md#allele) sequences, meaning named versions of the immune genes that vary most between animals, where some records are complete and others stop short. Its authors call it probably the most accurate of the six. The twelve Mamu-A1 alleles of the `mamu-a1-panel` that [Designing a PCR Assay](../10-primer-design/02-designing-a-pcr-assay.md) aligns are such a set, and Automatic already picks L-INS-i for them, because there are fewer than 100 and none reaches 3,000 bases.

**G-INS-i** uses global pairwise alignments and full refinement. It assumes every sequence covers the same region end to end, as complete mitochondrial genomes do, and it handles ragged ends badly. On sequences thousands of bases long, expect far longer run times and heavier memory use than Automatic.

**E-INS-i** scores gaps so that long unalignable stretches between conserved blocks cost little. It suits genomic copies of a gene whose [introns](../../GLOSSARY.md#intron) differ in length, introns being the stretches cut out of the RNA before it is read into protein.

The last two strategies, FFT-NS-2 and PartTree, skip the all-pairs comparison to stay fast on large sets, and the table covers them. FFT-NS-2 finds similar segments with a fast Fourier transform, a mathematical shortcut, and builds its guide tree twice.

| Strategy | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| Automatic | Any set, sized by MAFFT | It is a first run | Gaps land scattered one or two at a time, or the ends differ |
| L-INS-i | A small set with ragged ends | Records share one core region but start or stop in different places | You have hundreds of sequences or more |
| G-INS-i | A small set aligned end to end | Every record covers the same full region | Some records are partial |
| E-INS-i | A small set with long unalignable stretches | Conserved blocks sit between regions of very different length | The sequences line up along their whole length |
| FFT-NS-2 | Hundreds to thousands of sequences, no refinement | Speed matters more than the last few gaps | A small set can afford L-INS-i or G-INS-i |
| PartTree | Tens of thousands of sequences, guide tree without all pairs | Nothing slower will finish | A subsample of a few thousand would answer the question |

This chapter leaves Strategy on Automatic. Each primate genome is longer than 10,000 bases, so MAFFT runs FFT-NS-2. The five complete genomes are the textbook case for G-INS-i, and it is worth knowing what it costs. On a 14-core Apple M4 Pro Mac, Automatic finished in about 8 seconds and G-INS-i in about 43. The G-INS-i alignment came out 2 columns narrower, and its pairwise identities put the pairs in the same order, the two macaques first at 0.925. Automatic is kept because it already recovers the known relationships in a fifth of the time. Choose G-INS-i for complete genomes when a methods section calls for the careful method. For several dozen macaque MHC [class I](../../GLOSSARY.md#class-i-mhc) genomic sequences, meaning gene copies with their introns that cover the same locus end to end, try G-INS-i, or E-INS-i when intron lengths differ a lot. For complete alleles mixed with partial records, use L-INS-i. For thousands of human mitochondrial genomes, leave Automatic on. MAFFT itself is cited in the [Tool Bibliography](../appendices/bibliography.md#tools-installed-by-a-plugin-pack), and the papers describing its FFT, INS-i, and PartTree methods are listed under [Method papers](../appendices/bibliography.md#method-papers).

## Before you start

Both routes below need a project open, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows.

Open the Genes and Sequences demo project with **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. It already holds the five genomes as the `primate-mito` [reference bundle](../../GLOSSARY.md#reference-bundle), the bundle a sequence file becomes when it is imported, so only the plugin pack remains. To import the file yourself instead, also follow the parts marked for the import route.

This chapter uses the primate-mito [fixture](../../GLOSSARY.md#fixture), a practice data set made for this manual. [FASTA](../../GLOSSARY.md#fasta) is the plain-text sequence format in which each record is a `>` name line followed by its bases. For the import route, download `primate-mito.fasta` from [primate-mito](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/primate-mito), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains.

For both routes, install the `multiple-sequence-alignment` [plugin pack](../../GLOSSARY.md#plugin-pack), a themed group of tools LGE installs on request, as [Plugin Packs](../01-foundations/07-plugin-packs.md#procedure) shows. Choose **Tools > Plugin Manager…** (Cmd-Shift-B), open the **Packs** tab, and click **Install All** on the **Multiple Sequence Alignment** card in the Optional Tools section. The pack ships MAFFT 7.526, the version that produced the numbers in this chapter. Docker Desktop, a separate app that a few other LGE pipelines use, is not needed. The alignment itself takes well under a minute on a current Mac.

For the import route, choose **File > Import Center…** (Cmd-Shift-I), click the **Reference Sequences** tab, and drop `primate-mito.fasta` on the **Reference Sequences** card, as [Importing and Viewing a Sequence](01-importing-and-viewing.md#procedure) describes for a GenBank file, so the five records sit in the project as one `.lungfishref` reference bundle.

## Procedure

### Align the five genomes

1. Click `primate-mito` under `Reference Sequences` in the [sidebar](../../GLOSSARY.md#sidebar), the project list on the left of the window. The bundle opens with a table of its five records, which has Sequence, Length, and Role columns. The **Tools** menu runs on the bundle selected in the sidebar, so all five records go into the alignment.
2. Choose **Tools > Alignment & Phylogenetics > MAFFT…**. The FASTQ/FASTA Operations dialog opens on the MAFFT pane. Its name refers to the two file types its tools work on, [FASTQ](../../GLOSSARY.md#fastq) for sequencing reads and FASTA for finished sequences, and [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) describes its layout.
3. Read the first line under **Primary settings**. It reads "Aligning all 5 sequences." A **Sequences to align** choice takes its place only when you open the dialog with **Align with MAFFT…** on some but not all of a FASTA file's records, as the paragraph after these steps describes.
4. Leave **Strategy** on **Automatic** and the **Advanced Options** group collapsed. [Choosing a tool](#choosing-a-tool) explains when another strategy is the better choice. When the line at the foot of the dialog reads "Output is fixed for this tool.", click **Run**, at the right end of that line. A different line names what is missing, such as "Open or create a project before aligning with MAFFT.", and **Run** stays grayed out until you fix it.

    <!-- SHOT: mafft-dialog -->

5. Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). The row is named Align Sequences (MAFFT), and when it finishes its detail reads `MAFFT complete: 5 rows, 17247 columns`. Click the new bundle under `Analyses/Multiple Sequence Alignments/` to open the alignment viewport, and read [What good looks like](#what-good-looks-like) before you export anything.

The bundle is named after the input, so this run writes `Analyses/Multiple Sequence Alignments/primate-mito.lungfishmsa`. Run it again and LGE adds a counter, giving `primate-mito-2.lungfishmsa`, so the first result is never overwritten. The dialog has no Output Strategy choice, because MAFFT always writes one alignment.

A FASTA file opened from the sidebar, such as `primate-mito.fasta` under `Practice Data/primate-mito`, also lists its records as table rows. Use this route when only some of the records belong in the alignment. Select two or more rows, right-click them, and choose **Align with MAFFT…** to open the same dialog. When you selected some but not all of the file's records, the pane shows the **Sequences to align** choice, set to the records you selected. The alignment viewport does not offer that item, because realigning sequences that already carry gaps is a different job from aligning raw sequences. When a run's input already contains gaps, LGE records a warning that the result is unreliable and that the gaps should be removed first. Each warning of a run shows under **Warnings** on the **Bundle** tab of the [Inspector](../../GLOSSARY.md#inspector), the panel of details beside the viewport, and in the run's **Log**.

### Export the alignment {#exporting-an-alignment}

Export the alignment when another program, such as a labmate's tree program, needs it as a file. Ask the labmate which format that program reads, since only its own manual settles that. [IQ-TREE](../../GLOSSARY.md#iqtree), a program that builds trees from alignments, lists PHYLIP, FASTA, NEXUS, CLUSTAL, and MSF in its Command Reference, and RAxML-NG lists FASTA, PHYLIP, and CATG on its input-data page.

1. In the sidebar, right-click the alignment bundle, such as `primate-mito` under `Analyses/Multiple Sequence Alignments/`, and choose **Export Alignment…** (or use **Selection > Sidebar Item** with the sidebar focused). This route always exports every row.
2. In the **Export Alignment** sheet, leave **Destination** on **Save to File…** and **Sequences** on **Aligned FASTA (keep gaps)**, since the gaps keep the columns lined up in another program.
3. Open the **Format** popup and pick the format the program reads, such as `phylip`. The **Sequences** choice says FASTA, but **Format** sets the file type.
4. If you opened the sheet from the right-click menu inside the alignment instead, it shows **Scope** only when part of the alignment is selected and then starts on **Selected subalignment**, so choose **Entire alignment (5)**. A newly opened alignment has nothing selected, so it shows no **Scope** and exports every row.
5. Click **Save**. A save dialog opens and proposes `primate-mito.phy` for PHYLIP or `primate-mito.fasta` for aligned FASTA. Choose a folder and click **Save** again, and LGE runs the export as an **Export Alignment** row in the Operations Panel.

The figure under [Acting on a selection](#acting-on-a-selection) shows the sheet, and [Export Alignment sheet](#export-alignment-sheet) in Settings describes every control. Use the sidebar route after the Distances check, because a click in the Distances grid leaves two rows selected. A PHYLIP file starts with the counts, `5 17247` here, and then holds one line per row, the name, one space, and the whole row. LGE writes names in full, so a 29-character label such as `CynomolgusMacaque_NC_012670.1` survives, but the PHYLIP documentation describes an original layout that allots 10 characters to a name, so a program that reads only that layout will misread it, and LGE cannot shorten names.

Remove the gaps only for a tool that expects plain sequences, such as a [BLAST](../../GLOSSARY.md#blast) search, which looks for similar sequences in a database. LGE's own primer design engines read the `.lungfishmsa` bundle directly, gaps and all, as [Designing on an alignment](../10-primer-design/01-what-is-primer-design.md#designing-on-an-alignment) explains, so a primer design in LGE needs no export at all.

### Import an alignment built elsewhere

An alignment made by another program can come in as a `.lungfishmsa` bundle and use every viewport control in this chapter. Open the [Import Center](../../GLOSSARY.md#import-center) with **File > Import Center…** (Cmd-Shift-I), which [The Import Center](../01-foundations/06-the-lungfish-project.md#the-import-center) describes. On the **Alignments** tab, click **Import…** on the Multiple Sequence Alignments card and choose one or more files, or drop the files on the card. The card reads seven text formats that other alignment and tree programs write. The card accepts only the extensions in the table and tells the formats apart by them. The command behind the card, described next, can also read a file under another extension by how it begins, which works for aligned FASTA, Clustal, NEXUS, and Stockholm files but not PHYLIP, a2m, or a3m files, as the table shows:

| Format | Extensions | The file begins with |
|---|---|---|
| Aligned FASTA | `.fa`, `.fasta`, `.fas`, `.fna`, `.faa` | A `>` name line |
| Clustal | `.aln`, `.clustal`, `.clw` | The word `CLUSTAL` |
| PHYLIP | `.phy`, `.phylip` | Two counts, the rows and the columns |
| NEXUS | `.nex`, `.nexus` | `#NEXUS` |
| Stockholm | `.sto`, `.stockholm` | `# STOCKHOLM` |
| a2m and a3m | `.a2m`, `.a3m` | A `>` name line |

Each file runs `lungfish-cli import msa`, a command LGE runs for you, as its own row in the Operations Panel and becomes one bundle in the project's top-level `Multiple Sequence Alignments` folder, not under `Analyses`. A nucleotide alignment written with U, as RNA is, is stored with T, and a protein alignment keeps its U, which in a protein stands for selenocysteine, a rare amino acid.

## Settings

The MAFFT pane holds eleven settings. The first five below sit under **Primary settings**, though a bundle chosen from the Tools menu shows only Strategy, Sequence Type, and Output Order there. The last six, from Direction Adjustment through MAFFT Parameters, sit under **Advanced settings** inside the collapsed **Advanced Options** group, which opens when you click its triangle. Where a setting has a [command-line flag](../../GLOSSARY.md#command-line-flag), an option typed after a `lungfish-cli` command in a terminal, the window where you type commands, its entry names it, and you can skip those sentences if you work in the app's windows. The Multiple Sequence Alignments import card has no settings.

**Sequences to align.** Chooses whether the run covers every record in the source file or only the records you selected, with the count in each label, such as All sequences (5) and Selected sequences (3). It appears only when you open the dialog with **Align with MAFFT…** on some but not all of a file's records, and it then starts on Selected sequences, because selecting them is how you reached the dialog. Choose All sequences when the selection was only for looking and every record belongs in the alignment. On the command line this is `--sequence`.

**Run Mode.** States that every input file is pooled into one alignment, because an alignment has no meaning file by file. The default and only choice is Combine all inputs, run once (1 result), and the Run separately per bundle row stays grayed out with the reason "Alignment requires all sequences in one run". There is nothing to change, and the group shows only when you give the dialog two or more files. This setting has no command-line flag.

**Strategy.** Picks how hard MAFFT works to place gaps, from Automatic, L-INS-i, G-INS-i, E-INS-i, FFT-NS-2, and PartTree. The default is Automatic, which lets MAFFT choose from the number and length of your sequences and suits this chapter's five genomes. Move to L-INS-i, a slower and more careful method, when you have a small set and the automatic result leaves ragged gap columns, meaning gaps scattered one or two at a time instead of falling into clean blocks. The overview strip draws those as many thin orange columns in place of a few wide bands, and LGE prints no count of thin columns, so rerun and compare the two strips. See [Choosing a tool](#choosing-a-tool) for the other four. On the command line this is `--strategy`.

**Sequence Type.** Tells MAFFT whether the letters are DNA or amino acids, which decides how it scores a match, and offers Auto, Nucleotide, and Protein. The default is Auto, which guesses from the letters and is reliable on a full mitochondrial genome. Set it by hand when a short or unusual sequence makes the guess wrong, which probably shows up as scattered gaps and uncolored letters in the viewport. On the command line this is `--sequence-type`.

**Output Order.** Chooses the order of rows in the finished alignment, either Input Order or Aligned Order. The default is Input Order, which keeps the order of your source file so the primate rows stay where the FASTA lists them. Switch to Aligned Order when you want similar sequences next to each other, so shared differences line up on screen. On the command line this is `--output-order`.

**Direction Adjustment.** Lets MAFFT [reverse-complement](../../GLOSSARY.md#reverse-complement) a sequence submitted on the wrong strand, that is, read it backwards along the other strand of the DNA, offering Off, Adjust Direction, which is the fast choice, and Adjust Direction Accurately, which is the more careful one. The default is Off, which trusts the strand you gave, and the five [RefSeq](../../GLOSSARY.md#refseq) records, NCBI's reviewed reference records, all come on the same strand. Turn it on when inputs came from a source that does not fix the strand and one row of the alignment is nearly all gaps. On the command line this is `--adjust-direction`.

**Symbol Policy.** Decides what MAFFT does with letters outside the standard DNA or protein alphabet, offering Strict Alphabet and Allow Any Symbol. The default is Strict Alphabet, which adds no option to the MAFFT run, so MAFFT's own rules apply, and the manual page that ships with MAFFT 7.526 does not say whether `N` or another ambiguity letter counts as outside the alphabet. Choose Allow Any Symbol, which adds MAFFT's `--anysymbol` option, when protein sequences carry stop codons or rare amino acids such as selenocysteine. On the command line this is `--symbols`.

**Threads.** Sets how many [threads](../../GLOSSARY.md#thread), parallel streams of work on the processor's cores, MAFFT runs at once. The default is blank, which lets MAFFT choose a count for your Mac, and a typed value must be a whole number of 1 or more. Enter a small number such as `2` to keep the Mac responsive during a long run. On the command line this is `--threads`.

**Deterministic threading.** Keeps MAFFT's final refinement pass on one thread so that the same input always gives the same alignment. The default is on, because a result you cannot reproduce is hard to defend in a methods section. Clear it only when a large alignment is too slow and a few shifted gaps between reruns do not matter. On the command line this is `--allow-nondeterministic-threads`, which turns it off.

**Treat FASTQ records as assembled or consensus sequences.** Lets MAFFT take FASTQ files, the format sequencers write, by converting each record to FASTA first. A read bundle of several files then gives MAFFT every record of every file, and both mates, the two reads taken from the two ends of one DNA fragment, count in All sequences. The default is off, and the dialog then refuses FASTQ input, because aligning raw sequencing reads to each other is almost never what anyone wants. Tick it when the FASTQ holds finished assembled or consensus sequences rather than raw reads. On the command line this is `--allow-fastq-assembly-inputs`.

**MAFFT Parameters.** Passes text straight to MAFFT after the chosen strategy. The default is empty, which is right for almost every run, and the dialog will not run until the text reads as valid command-line options. Use it only for a MAFFT option the dialog does not show, such as a custom gap-opening penalty, the score cost of starting a new gap, after reading MAFFT's own documentation. On the command line this is `--extra-mafft-options`.

### Viewport display controls

These nine controls change what you see and never change the bundle on disk. The **View** tab of the Inspector holds Coordinate Numbering, then Low support, High gap, and Mask under **Consensus**, then Reference and Display under **Reference Differences**. Open the Inspector with **View > Show Inspector** (Cmd-Opt-I) if it is hidden. The two-part controls **All Sites / Variable Sites** and **Nucleotide / Conservation** sit on the viewport's toolbar, and the name gutter on its left edge.

**All Sites / Variable Sites.** Chooses whether the viewport draws every column or only the [variable sites](../../GLOSSARY.md#variable-site), the columns where the rows disagree, not counting a gap as a disagreement. The default is All Sites, which shows the conserved stretches as well as the differences. Switch to Variable Sites on a long alignment of close relatives, where differences would otherwise be thousands of columns apart. This setting has no command-line flag.

**Nucleotide / Conservation.** Chooses how residues are colored. The default is Nucleotide, which gives each base its own color so you read the letters directly. Switch to Conservation, which shades each column by how many rows share its most common residue, when you care about which regions stay constant. This setting has no command-line flag.

**Coordinate Numbering.** Chooses which positions the column header labels, from Alignment + Source, Alignment Columns, Source Coordinates, and Hidden. The default is Alignment + Source, which shows both, because an alignment column counts gaps while a source coordinate counts only the bases of the original sequence, so the two drift apart wherever a gap sits. Choose Source Coordinates when you need a position you can look up in the original record, and Hidden when the numbers crowd a narrow window. This setting has no command-line flag.

**Low support (of non-gap residues).** Sets the share of a column's non-gap residues that must agree before the consensus row shows a base there, and below it the position is masked. It is a slider from 0 to 100 percent in steps of 5 with a typed number field beside it, and the default is 50, a simple majority. Raise it when you want a consensus that only shows positions where the sequences strongly agree. This setting has no command-line flag.

**High gap.** Sets the share of rows that may be gaps before the consensus masks that column. It is a slider from 0 to 100 percent in steps of 5 with a typed number field beside it, and the default is 50, so a column with half or more of its rows gapped is masked. Lower it when partial sequences are letting mostly empty columns into the consensus. This setting has no command-line flag.

**Mask.** Picks the character that stands in for a masked consensus position, from Auto, N, and X. The default is Auto, which writes `X`, the protein code for any amino acid, in protein alignments and `N`, the DNA code for any base, everywhere else. Set it by hand when the automatic choice picks the wrong letter for your alphabet. This setting has no command-line flag.

**Reference.** Names the row every other row is compared against. The default is the alignment's first row, `Human_NC_012920.1` here, although the pinned row reads Consensus until Display is set to Dots to Reference. Choose Consensus, a sequence LGE computes from each column's most common residue, which favors none of your inputs, or pick another named row when you want every difference reported relative to that sequence, and either choice also switches Display to the matching dots mode. This setting has no command-line flag.

**Display.** Chooses whether matching residues are spelled out or replaced by dots, from Letters, Dots to Consensus, and Dots to Reference. The default is Letters, and Dots to Reference is grayed out only while Reference is set to Consensus. Switch to a dots mode when the alignment is mostly identical, so the differences are the only letters left on screen. This setting has no command-line flag.

**Name gutter width.** Sets how much room the sequence names get on the left, changed by dragging the handle between the names and the residues. The default is the shipped width, and LGE remembers your width between sessions within a range of 160 to 640 points, the unit macOS measures screen widths in. Widen it when a long label such as `CynomolgusMacaque_NC_012670.1` is cut off. This setting has no command-line flag.

### Export Alignment sheet

**Destination.** Chooses where the export goes, from Save as Bundle, Save to File…, and Copy to Clipboard. The default is Save to File…, which writes a plain file anywhere on disk. Choose Save as Bundle when the result feeds another LGE step, and Copy to Clipboard for a quick paste into a message or notebook. This setting has no command-line flag.

**Sequences.** Decides whether the export keeps the gap characters, from Aligned FASTA (keep gaps) and Unaligned FASTA (remove gaps), and for Save as Bundle it also decides the kind of bundle, a `.lungfishmsa` alignment with gaps or a `.lungfishref` reference without them. The default keeps gaps, so the receiving program sees the same columns you did. Remove gaps when the destination wants plain sequences at their original lengths, such as a BLAST search or an outside tool that expects plain sequences, never for LGE's own primer design, which reads the alignment bundle directly. On the command line this is `--output-format` on `msa export` for a file, and `--output-kind` on `msa extract` for a bundle.

**Format.** Picks the file format of a file export, from `aligned-fasta`, `phylip`, `nexus`, `clustal`, `stockholm`, `a2m`, and `a3m`, and appears only for Save to File… with gaps kept, where it sets the real file type whatever the **Sequences** label says. The default is `aligned-fasta`, which is FASTA with gaps, a format that the documentation of both IQ-TREE and RAxML-NG lists as an input. Change it to the format your program's manual lists, and ask the labmate which that is, since a program that reads only PHYLIP will refuse a FASTA file. On the command line this is `--output-format`.

**Scope.** Chooses whether the export covers the whole alignment or only the rows and columns you selected, and appears only when you open the sheet from the right-click menu inside the alignment with fewer rows selected than the alignment holds or a range of columns selected. A newly opened alignment has nothing selected, so it shows no Scope and exports every row. Selecting a residue or a range, or a click in the Distances grid, makes it appear. The default is then Selected subalignment, with live counts in the labels such as Selected subalignment (3 rows) and Entire alignment (5). Switch to Entire alignment when the selection was only for looking and you want every row. On the command line this is `--rows` and `--columns`.

**Bundle name.** Names the new bundle and appears only for Save as Bundle, under a line that says which kind of bundle it creates. The default is the alignment bundle's own name, such as `primate-mito`, and the **Create Bundle** button stays grayed out while the field is blank. Change it whenever the export is a subset, so the name says what the subset is. On the command line this is `--name` on `msa extract`.

### Distances pane

The controls above the matrix on the **Distances** tab change what the matrix measures and how it looks, and never change the bundle on disk. LGE keeps them for every alignment and between sessions, not bundle by bundle.

**Model.** Chooses what each cell measures, from Identity, p-distance, Jukes-Cantor (JC69), and Kimura 2-parameter (K2P) for a DNA alignment, or Identity, p-distance, and Poisson for a protein alignment, so the popup lists only the models that fit. The default is Identity, the share of compared positions that agree, which reads directly as similarity, and [p-distance](../../GLOSSARY.md#p-distance) is the share that differ. Choose a corrected distance for distant pairs, such as the ape-to-monkey pairs here, because over long spans of time one position can change more than once and a correction estimates the changes a plain count misses. A DNA alignment lists two, with [Jukes-Cantor](../../GLOSSARY.md#jukes-cantor) treating every base change as equally likely and [Kimura 2-parameter](../../GLOSSARY.md#kimura-two-parameter) letting [transitions](../../GLOSSARY.md#transition-transversion-ratio) run at a different rate from transversions, and a protein alignment lists one, Poisson, which applies the same kind of correction to amino acids. For these five genomes, Identity serves the check below and Kimura 2-parameter a distance. On the command line this is `--model`.

**Gaps.** Chooses which positions each pair compares, from Pairwise deletion and Complete deletion. The default is Pairwise deletion, which skips a position only for a pair in which one of the two rows has a gap or an [ambiguity code](../../GLOSSARY.md#iupac-ambiguity-code), a letter such as `N` that stands for more than one base, so each pair uses as much of the alignment as it can. Choose Complete deletion, which drops every column where any row has a gap or an ambiguity code, when all pairs must be measured over the same columns, and expect an error when every column holds a gap or an ambiguity code somewhere. On the command line this is `--gaps`.

**Order.** Chooses the order of the rows and columns, from Alignment order and Average linkage (UPGMA). The default is Alignment order, the order of the rows above, so the matrix reads in the same order as the alignment. Choose Average linkage, where [UPGMA](../../GLOSSARY.md#upgma) joins the most alike sequences step by step on their p-distance, to place close relatives next to each other so that with Identity the groups show as blocks of the strongest indigo, knowing that it only reorders the matrix and saves no tree. On the command line this is `--order`.

**Fixed 0-1.** Stretches the color scale from 0 to 1 instead of from the lowest to the highest value in the matrix, and stays grayed out for the corrected distances, which have no upper limit. The default is off, which spends the whole scale on the values present, so small differences between close relatives still show. Turn it on to compare the colors of two alignments by eye. This setting has no command-line flag.

**Show Values.** Prints each cell's value inside it. The default is on. Turn it off to shrink the cells to small squares, so a large matrix fits on screen as a pattern of color, and read a value by clicking its cell. This setting has no command-line flag.

## Reading the results

<!-- SHOT: alignment-viewport-primate-mito -->

### The shape of the viewport

Four regions surround the residues. On the left, the name gutter lists every sequence in alignment order. Click a name to select that row, Command-click to add rows, and Shift-click for a range. Across the top, a column header carries the numbering, and below it an overview strip draws one colored block for each column, orange where any row has a gap, purple where no row has a gap but the rows disagree, and green where every row carries the same residue. Above the sequence rows sits the pinned comparison row, which stays put while the rows below it scroll and shows the consensus, or the Reference row when Display is Dots to Reference. Under the residues, a pane with **Annotations** and **Distances** tabs holds the annotation table and the distance matrix, which [Pairwise identity](#pairwise-identity) covers.

The residues fill the middle, colored by the Nucleotide scheme unless you chose Conservation. An annotation is a labeled feature over a stretch of sequence, such as a gene, and any annotations the source sequences carried draw as tracks over the alignment. The plain FASTA fixture carries none, so nothing extra is drawn here.

The toolbar holds the working controls. The `Find sequence or column` field matches a sequence name, and a bare number jumps to that column, switching back to All Sites first if Variable Sites was hiding it. **Previous Variable** and **Next Variable** step between variable columns, and they gray out on an alignment with none. Icon buttons zoom in, zoom out, and fit the columns to the window.

### The numbers on this alignment

The primate alignment is 5 rows by 17,247 columns. Every row is now 17,247 characters wide, so 17,247 minus a record's original length, from the Length column of the table in step 1, is the number of gaps it received. The cynomolgus macaque, at 16,575 bases, received 672 gaps, and the gorilla, at 16,412, received 835. A column count close to the longest input is what related sequences should give. As a rough rule with no published limit behind it, up to about 10 percent above the longest input is normal for sequences this closely related, and 17,247 is about 4 percent above 16,575. A column count several times the longest input means the aligner found little shared structure, and the usual cause is an input that is not what you thought it was.

Of those 17,247 columns, 5,053 are variable, meaning they hold more than one distinct non-gap residue. A gap is not a residue, so a column holding a gap and one residue is not variable. That is 5,053 divided by 17,247, or about 29 percent, which is what species separated by tens of millions of years look like in mitochondrial DNA. Under a few percent means the sequences are nearly identical and the alignment will struggle to tell them apart. Over about half means they may be too distantly related for column-by-column comparison to mean much.

The consensus row is 17,247 characters long, and at the default thresholds 1,056 of those positions, about 6 percent, are masked as `N`. A masked position is one where the rows did not agree strongly enough or where half or more of the rows hold a gap. LGE prints no masked count, so that figure was computed from this alignment outside the app, and what you can see is the `N` characters in the pinned consensus row, which change as you move **Low support** and **High gap** in the Inspector. A row that is mostly bases with stretches of `N` is what closely related sequences give.

### Pairwise identity

The clearest single check is a pairwise identity matrix, which reports for every pair of rows the fraction of compared positions at which they agree. It is the same arithmetic as [percent identity](../../GLOSSARY.md#percent-identity), taken across the whole alignment. A position where either row has a gap is left out of that pair's count, and so is a position where either row has an ambiguity code such as `N`, because neither one says which base is really there.

The matrix lives on the **Distances** tab of the pane under the alignment. When you open an alignment bundle the pane is open on that tab, unless you hid it earlier, and LGE computes the matrix in the background while keyboard focus stays on the alignment. To hide the pane, choose **View > Hide Distance Matrix** (Ctrl-Cmd-M), click the **Distance matrix** button, a small grid icon, on the alignment's toolbar, or choose **View > Hide Drawer** (Ctrl-Cmd-B). LGE remembers that choice, the pane's height, and the tab you picked between sessions. A pane you hid stays hidden on alignments you have not opened before until you show it again, while one you opened before returns with the pane open or hidden, and on the tab, as you left it.

1. With the alignment open, look under the alignment for the pane on its Distances tab. If you hid it earlier, choose **View > Show Distance Matrix** (Ctrl-Cmd-M) or click the **Distance matrix** button to bring it back, and LGE computes the matrix.
2. Leave the first popup above the grid on **Identity**. Every row of the alignment appears once down the left and once across the top, so each cell is one pair. The diagonal compares each sequence with itself and is drawn without color. Elsewhere a higher value draws as a stronger indigo, meaning one further from the pane's background, deeper in Light Mode and brighter in Dark Mode, and every cell also prints its value to four decimal places.
3. Click a cell. The line under the grid names the pair and gives its value, the number of positions compared, how many of those differ, and how many were skipped for a gap or an ambiguity code. The two sequences are selected in the alignment above.
4. Press Return, or double-click the cell, to scroll the alignment so both rows of the pair show at the column you last selected.
5. Click **Copy Matrix** to put the whole matrix on the clipboard as tab-separated text, or **Export…** to write it to a file. Export suggests a name such as `primate-mito-identity.tsv` in the project's `Analyses` folder and then runs `lungfish-cli msa distance` through the Operations Panel, so the file comes with a [provenance](../../GLOSSARY.md#provenance) record, the note of what made it. Both give the same table `msa distance` writes for the same choices.

A cell reads `n/a` when the pair shares no position to compare, and `∞` when a corrected distance has no answer because the pair differs at as many positions as unrelated sequences would, a state called [saturation](../../GLOSSARY.md#saturation). The written table spells these `nan`, short for not a number, and `inf`, short for infinity.

Click a cell first, so that the grid has the keyboard focus, and then these keys work:

- The arrow keys move between cells, and Shift with an arrow extends the selection.
- Space adds or removes the focused cell.
- Cmd-A selects every cell, and Cmd-C copies the selected block with its sequence names.
- Clicking a name in either header selects that sequence in the alignment.

VoiceOver, the macOS screen reader, reads each cell as its row name, its column name, its value, and the number of sites compared. **View > Distance Matrix** repeats the cell commands in the menu bar as **Reveal Pair in Alignment**, **Select Row's Sequences**, **Copy Matrix**, and **Export Matrix as TSV…**, and **File > Export > Distance Matrix (TSV)…** exports even while the pane is closed, opening it first. **View > Show Drawer** (Ctrl-Cmd-B) opens the same pane on whichever tab was last showing, and its other tab, **Annotations**, holds the annotation table.

The Inspector's **Bundle** tab keeps a short **Pairwise Distance** section, collapsed until you click its triangle. Its **Show Distance Matrix** button opens the pane, and once you click a cell it lists the same counts as the line under the grid and a few more, one per row. An alignment of more than 200 sequences shows a message instead of the grid, and its export still writes the full matrix.

The two macaques come out at 0.926, or 92.6 percent identical, the highest pair off the diagonal. Human and chimpanzee come out at 0.913, and human and gorilla at 0.894. Human against either macaque falls to about 0.789. The Distances pane marks no identity as too low, since identity depends on how far apart the species are, so check the order of the pairs first.

Those numbers are the finding. The pair within one genus is most alike, human and chimpanzee come next, gorilla sits a little further from both, and the ape-to-monkey pairs are lowest. That ordering is the known primate relationship recovered from the alignment alone, which tells you the run worked. A matrix where the two macaques were not the closest pair would point to a mislabeled input, not a discovery.

### Acting on a selection

Select rows by clicking their names in the gutter, and select columns by dragging across the residues from the first column you want to the last. The two together define a block. Right-click inside the alignment, or Control-click on a trackpad, for the items that act on that block.

**Copy Subalignment** puts the block on the clipboard as FASTA. **Extract Selection to New Bundle…** writes the block, with gaps removed, as a new `.lungfishref` reference bundle, and **Export Selected Residues…** writes it, gaps kept, as a FASTA file with no choice of format. **Export Alignment…** opens the export sheet described in Settings, the one to use when the file must be PHYLIP, NEXUS, or another format. **Extract Sequence…** opens the extraction sheet on the selected rows with their gaps removed, and **Run Operation…** opens the FASTQ/FASTA Operations dialog on them.

<!-- SHOT: export-alignment-sheet -->

**Use as Reference** makes the row you right-clicked the pinned comparison row and switches Display to Dots to Reference, and **Use Consensus** puts the consensus back with Display on Dots to Consensus. Either way every matching position collapses to a dot, so only the differences stay as letters. Set Display back to Letters in the Inspector to see every residue again.

**Add Annotation from Selection…** records a named feature over the selected columns of one row, so it needs one row and at least one column selected. **Apply Annotation to Selected Rows** copies an existing annotation onto the other selected rows, and it works only when more than one row is selected and the selected columns cover an existing annotation. **Build Tree with IQ-TREE…** opens the same dialog as **Tools > Alignment & Phylogenetics > Build Tree with IQ-TREE…**, and the next chapter covers it.

Copy to Clipboard on the export sheet grays itself out, with an explanation when you point at it, when the alignment text would exceed 5 MB, rather than failing after you commit. The five primate rows come to under 90 KB.

## What good looks like

Four checks are worth running before you trust an alignment.

Confirm the row count matches your input. Five sequences in should give five rows out. The names stay unchanged unless a name held a space or any other character besides letters, digits, periods, hyphens, and underscores, which LGE turns into an underscore, or repeated an earlier name, which gets a number such as `_2` added. LGE lists each change under **Warnings** in the Inspector. A missing row means an input was excluded, and the run's **Log** in the Operations Panel holds the reason.

As a rough rule with no published limit behind it, confirm the column count sits within about 10 percent of the longest input, as 17,247 does against 16,575 here. A count far above that means the aligner found little shared structure.

Confirm the overview strip is mostly green. The strip colors a column green only when every row carries the same residue and none has a gap, so 11,207 of the 17,247 columns here, about 65 percent, draw green, with 4,647 purple and 1,393 orange. These three counts add up to 17,247 but differ from the 5,053 variable columns, because the strip tests for a gap first. The variable columns are the 4,647 purple ones plus 406 that hold a gap and so draw orange. Another 987 columns hold a gap and otherwise one residue, so they are not variable but also draw orange, which makes the 1,393. The strip also prints its own tally at its right end, which reads 17247 columns, 5053 variable, 1393 gap-bearing here. A strip with little green and mostly purple or orange means the rows are not meaningfully aligned, and LGE marks no share of green as a failed run, so compare with this fixture's 65 percent.

Confirm the pairwise identities put the pairs in the order biology predicts. On the Distances tab under the alignment, with **Identity** chosen, the cell with the strongest indigo off the diagonal is the most alike pair, and here that is the two macaques at 0.926. When they do not lead, suspect the inputs before the aligner.

The alignment's provenance record, which [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows how to read, names the MAFFT version and the strategy MAFFT reported.

When a run does go wrong, the input is usually the cause. Sequences in mixed orientation often align as though unrelated, and **Direction Adjustment** can fix that. Sequences from different genes, or of wildly different lengths, often give mostly-gap alignments, so check a few names and lengths before blaming the run. Very distantly related sequences sit at the edge of what Automatic handles well, and **L-INS-i** buys accuracy at the cost of time. If none of that explains it, click **Log** on the run's row in the Operations Panel, which opens MAFFT's own log.

## On the command line

You can skip this section and still follow the manual in the app's windows. The block below follows the convention in [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block), and every flag of these commands is listed in [Multiple sequence alignments and trees](../appendices/cli-reference.md#multiple-sequence-alignments-and-trees) in the CLI Reference. It aligns the fixture, writes the identity matrix quoted above, exports the alignment for a tree program, and imports that file back as a second alignment bundle.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Genes and Sequences.lungfish"
MSA="$PROJECT/Analyses/Multiple Sequence Alignments/primate-mito.lungfishmsa"

# Align the five genomes into the project.
lungfish-cli align mafft "$PROJECT/Practice Data/primate-mito/primate-mito.fasta" \
  --project "$PROJECT" --name primate-mito --strategy auto

# Write the pairwise identity matrix as a table.
lungfish-cli msa distance "$MSA" --output "$HOME/Desktop/primate-mito-identity.tsv"

# Write a Kimura 2-parameter distance matrix with similar rows grouped together.
lungfish-cli msa distance "$MSA" --model k2p --order average-linkage \
  --output "$HOME/Desktop/primate-mito-k2p.tsv"

# Export the alignment as PHYLIP for a tree program.
lungfish-cli msa export "$MSA" \
  --output-format phylip --output "$HOME/Desktop/primate-mito.phy"

# Import the PHYLIP file as a second alignment bundle, as the import card does.
lungfish-cli import msa "$HOME/Desktop/primate-mito.phy" \
  --project "$PROJECT" --name primate-mito-phylip
```

When a pair comes out `nan` or `inf`, `msa distance` prints a warning saying how many pairs did, and its provenance record counts them as well. One default differs from the app. The export sheet keeps gaps by default, but `msa export` defaults to plain `fasta`, which strips them, so an aligned FASTA export on the command line needs `--output-format aligned-fasta` written out. For `import msa`, `--source-format` names the format when a file's extension does not.

The other `msa` commands act on a `.lungfishmsa` bundle in the same way, apart from `msa discriminating-sites`, which [Testing the lineage assay for specificity](../10-primer-design/04-designing-qpcr-and-dpcr-assays.md#testing-the-lineage-assay-for-specificity) covers:

| Command | What it does |
|---|---|
| `msa actions`, `msa describe` | Lists the alignment actions LGE registers, or describes one by its id, such as `msa.alignment.mafft` |
| `msa annotate add`, `edit`, `delete`, `project` | Adds, changes, removes, or copies a column annotation. **Add Annotation from Selection…** runs `add`, and **Apply Annotation to Selected Rows** runs `project` |
| `msa extract` | Writes chosen rows and columns as FASTA or as a new bundle, which Save as Bundle on the export sheet runs |
| `msa consensus` | Writes the consensus as FASTA or as a `.lungfishref` bundle, with a `--threshold` default of 0.6 rather than the viewport's 50% |
| `msa mask columns` | Writes a new bundle in which chosen columns are masked but kept, such as columns with too many gaps |
| `msa trim columns` | Writes a new bundle with chosen columns removed, such as columns that are a gap in every row |

## Next

Continue to [Building Trees](05-building-trees.md), which takes this alignment and infers a family tree of the five primates from it with IQ-TREE. The Primer Design part returns to alignments, and designs primers directly on one in [What Is Primer Design](../10-primer-design/01-what-is-primer-design.md).
