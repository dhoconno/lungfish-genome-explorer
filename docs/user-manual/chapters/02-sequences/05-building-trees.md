---
title: Building Trees
chapter_id: 02-sequences/05-building-trees
audience: analyst
prereqs: [01-foundations/01-what-is-a-genome, 02-sequences/04-aligning-sequences]
estimated_reading_min: 25
task: Infer a maximum-likelihood tree from an alignment with IQ-TREE, rooted on an outgroup, read it and its support values in the tree viewport and the Inspector, re-root it, extract or export a clade from it, relabel it, or import a tree built elsewhere.
tags: [sequences, phylogenetics, iqtree, tree, newick, bootstrap, sh-alrt, outgroup]
tools: [iqtree]
parameters_refs: [tree.iqtree, tree.reroot, tree.extract-subtree, import.tree]
entry_points:
  - Tools > Alignment & Phylogenetics > Build Tree with IQ-TREE…
  - Right-click in the alignment viewport > Build Tree with IQ-TREE…
  - Selection > Tree Node > Root on Selected Branch
  - File > Import Center… > Alignments > Phylogenetic Trees
  - "CLI: lungfish-cli tree infer iqtree"
  - "CLI: lungfish-cli tree reroot"
  - "CLI: lungfish-cli tree extract-subtree"
  - "CLI: lungfish-cli tree export subtree"
  - "CLI: lungfish-cli tree relabel"
  - "CLI: lungfish-cli import tree"
shots:
  - id: iqtree-dialog
    caption: "The Build Tree with IQ-TREE dialog on the primate alignment, with the Inputs, Model, Branch support, Rooting, Output and Run groups, both macaques ticked as the outgroup, and the Advanced group collapsed."
  - id: tree-viewport-primate-mito
    caption: "The primate mitochondrial tree rooted on the macaques, with the summary line, the support pairs on the canvas, the Phylogram and Cladogram control, and the Nodes drawer with its SH-aLRT and UFBoot columns."
illustrations:
  - id: tree-anatomy
    caption: "Anatomy of a rectangular phylogram, showing tips, internal nodes, branch lengths, and support values."
  - id: tree-unrooted-to-rooted
    brief: "The five-tip primate tree drawn twice, side by side. Left panel, unrooted, as IQ-TREE returns it: human and chimpanzee meeting at one internal node, gorilla joining next, and the two macaques (rhesus and cynomolgus) joined to the rest by one long branch, with no root marked. Right panel, the same tree rooted on the branch to the macaque clade, as Root on Selected Branch draws it: a new root point placed at the midpoint of that long branch, the two macaques as one clade on one side of the root, and the three apes as the other clade with human and chimpanzee paired inside it. Label the long branch 0.8982 in the left panel and its two halves 0.4491 each in the right panel, and mark the root with a small filled circle. Use Deep Ink for branches and labels, Lungfish Creamsicle for the root marker and the split branch, IBM Plex Mono for the numbers and tip names."
glossary_refs: [upgma, jukes-cantor, iqtree, modelfinder, phylogram, cladogram, clade, newick, support-value, sh-alrt, bootstrap, maximum-likelihood, substitution-model, tip, internal-node, branch-length, topology, rooting, outgroup, msa, alignment-column, codon, genetic-code, thread, mitochondrial-genome, accession, plugin-pack, provenance, checksum, bundle, sidebar, inspector, operations-panel, import-center, p-distance, project, demo-project, reference-bundle, fixture, fasta, tsv, command-line-flag]
features_refs: [tree.infer, viewport.phylogenetic-tree, tree.transform]
fixtures_refs: [primate-mito]
brand_reviewed: false
lead_approved: false
---

## What it is

A phylogenetic tree shows how sequences may be related through common ancestry. Each input sequence appears at a [tip](../../GLOSSARY.md#tip), at the end of a branch. An [internal node](../../GLOSSARY.md#internal-node) is a point where branches meet. In a rooted tree, that point marks an inferred common ancestor of the lineages that descend from it. The pattern of branch connections is the tree’s [topology](../../GLOSSARY.md#topology).

In the default Lungfish Genome Explorer (LGE) view, the horizontal span of each branch is proportional to its [branch length](../../GLOSSARY.md#branch-length). A tree drawn to that scale is a [phylogram](../../GLOSSARY.md#phylogram). In the tree we’ll build, branch lengths are estimated substitutions per site. A site is one [alignment column](../../GLOSSARY.md#alignment-column) in the [multiple sequence alignment](../../GLOSSARY.md#msa). A length of 0.06 means the model estimates an average of six substitutions per hundred sites along that branch.

![Rectangular phylogram with tips, internal nodes, branch lengths, and support values](../../assets/illustrations-imagegen/02-sequences/05-building-trees/tree-anatomy.png)

The labels at the tips identify the sequences in the primate tree and in a separate, already-drawn SARS-CoV-2 tree. For either display, check the scale and the labels to tell branch lengths from support values.

For the primate example, LGE uses [IQ-TREE](../../GLOSSARY.md#iqtree) version 3. IQ-TREE uses [maximum likelihood](../../GLOSSARY.md#maximum-likelihood) to search for the tree that gives the observed alignment the highest probability under a [substitution model](../../GLOSSARY.md#substitution-model). The model describes the rates at which different bases replace one another. IQ-TREE can also compare models and select one for the analysis.

A [support value](../../GLOSSARY.md#support-value) indicates how strongly a test supports dividing the tips into the two groups on either side of a branch. By default, LGE asks IQ-TREE for two measures. The [ultrafast bootstrap](../../GLOSSARY.md#bootstrap), or UFBoot, estimates how often that split reappears when alignment columns are resampled. [SH-aLRT](../../GLOSSARY.md#sh-alrt) tests how well the data support the branch compared with alternative ways to join the neighboring groups. Both report values on a scale from 0 to 100.

[Newick](../../GLOSSARY.md#newick) is a text format that <a href="https://evolution.genetics.washington.edu/phylip/newicktree.html" target="_blank" rel="noopener noreferrer">uses parentheses</a> to describe how the branches connect. It can also record tip labels, support values, and branch lengths. Many tree programs read it. The tree depends on how the sequences were lined up, so check the alignment first as [Aligning Sequences](04-aligning-sequences.md) describes. Then read the branching pattern alongside its support values.

## Why you would do this

We’ll build a tree from the five primate [mitochondrial genomes](../../GLOSSARY.md#mitochondrial-genome) we aligned in the previous chapter. They come from human, chimpanzee, gorilla, rhesus macaque, and cynomolgus macaque. The **Distances** tab showed how similar each pair of sequences was. The rooted tree suggests which lineages share more recent common ancestors.

In this example, look for the two macaques to meet at the same internal node. Tips that meet this way are called sister tips. We expect human and chimpanzee to form a pair within the three apes, and the two macaques to form their own group. If the tree looks surprising, check which sequences you used and how they aligned before interpreting it.

IQ-TREE gives us an unrooted tree for this example. You can see how the sequences group, and [rooting](../../GLOSSARY.md#rooting) sets the point from which you read the branches in order, from ancestor to descendants. An [outgroup](../../GLOSSARY.md#outgroup) is a lineage known to fall outside the group you’re studying. Here the two macaques are the outgroup for the three apes, so the root goes on the branch between the groups. Each side then forms a [clade](../../GLOSSARY.md#clade), an ancestor and all its descendants. Moving the root changes the branching order you read from that point. The splits in the unrooted tree stay the same.

## Choosing a tool

A tree starts from an alignment of finished sequences, never from raw reads, and [Know your reads before you choose a tool](../01-foundations/02-sequencing-reads.md#know-your-reads-before-you-choose-a-tool) shows how to tell which you hold. LGE builds trees one way, by maximum likelihood with IQ-TREE 3. The choices left to you are which substitution model to use and how to measure support, and the size of the alignment and what you will claim from the tree decide both.

Tree-building methods fall into four families, and only maximum likelihood runs inside LGE, so the other three are background you can skip. Distance methods, such as neighbor joining and [UPGMA](../../GLOSSARY.md#upgma), reduce the alignment to one number per pair of sequences and join the closest pairs step by step. If human and chimpanzee differ at ten columns, a distance method keeps the number ten and forgets which ten, so it cannot notice that the gorilla shares some of those changes with one of them. Parsimony methods choose the tree that needs the fewest base changes, but they can group two fast-changing lineages only because both changed a lot. Maximum likelihood keeps every column and models unequal rates of change. Bayesian methods, such as MrBayes and BEAST, use the same models but return many trees weighted by probability, at far greater computing cost. For very large sets, FastTree and VeryFastTree approximate maximum likelihood quickly, and UShER places new SARS-CoV-2 genomes onto an existing tree of millions.

**IQ-TREE with ModelFinder** is the default. With the Model pop-up left at Find best model (ModelFinder), which is `MFP` on the command line, the optional typed route that [On the command line](#on-the-command-line) describes, IQ-TREE first runs [ModelFinder](../../GLOSSARY.md#modelfinder). It fits many substitution models and keeps the one that balances fit against the number of rates it has to estimate, judged by a score called BIC, short for Bayesian information criterion, where the lowest value wins. The simplest DNA model, [Jukes-Cantor](../../GLOSSARY.md#jukes-cantor) (`JC` in the pop-up), uses one rate for every kind of change, while GTR estimates six, one for each pair of bases, so GTR is chosen only when it fits clearly better. IQ-TREE then searches for the tree under that model. It suits almost any alignment from a handful of sequences to a few thousand, and its cost is the time model testing adds.

**IQ-TREE with a fixed model** skips model testing and uses the model you pick from the pop-up, such as `GTR+F+I+G4`, or one you type under Custom…. It suits a replication of a published analysis, or a large alignment where testing takes too long. A model poorly matched to your data can shorten long branches and misplace fast-changing lineages. Each part after a plus sign adds a feature to the base model. `F` counts base frequencies from the alignment, `I` lets a share of sites never change, and `G4` or `R4` lets the rate of change vary across sites in four classes.

**A pairwise distance matrix**, on the Distances tab under the alignment or from `lungfish-cli msa distance`, a typed command that ships with LGE, reports for every pair of rows the share of positions that agree (identity), the share that differ ([p-distance](../../GLOSSARY.md#p-distance)), or a corrected distance, Jukes-Cantor or Kimura 2-parameter for DNA and Poisson for protein. It checks that the alignment behaves as biology predicts, but it is not a tree. Its Average linkage (UPGMA) order puts similar rows next to each other, yet that order is only a way of sorting the matrix, and LGE saves no tree from it and has no command that turns the matrix into one.

| Option | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| IQ-TREE with ModelFinder | Most alignments, up to a few thousand sequences | You want a defensible tree without choosing a model | A published method fixes the model, or testing is too slow |
| IQ-TREE with a fixed model | Replicating a stated method, or very large alignments | You must match a model someone else used | You have no reason to prefer one model |
| `msa distance` matrix | A quick similarity check | You only need to know which pairs are closest | You need branching order or support values |

Support is the second choice, and both tests are on when the dialog opens, each at 1000 replicates, meaning 1000 resampled copies of the alignment. That pair is IQ-TREE's own recommendation. For the branch that pairs human with chimpanzee, SH-aLRT compares it with the two alternatives, pairing human with gorilla or chimpanzee with gorilla. The dialog's caption gives the guidance IQ-TREE's documentation uses, that UFBoot 95 or higher and SH-aLRT 80 or higher indicate a well-supported clade. Leave both on for any tree you will interpret. Each internal node then carries two numbers, which LGE shows in two columns.

This chapter's alignment has five sequences, so the default settings run in a few seconds, and that is what the Procedure uses. Keep them for human or macaque alignments of up to a few thousand sequences. For tens of thousands, build the tree from a representative subsample, or export the alignment as PHYLIP from the [Export Alignment sheet](04-aligning-sequences.md#export-alignment-sheet) for a faster program. Citations for IQ-TREE 3, ModelFinder, UFBoot, and SH-aLRT are in the [Tool Bibliography](../appendices/bibliography.md#tools-installed-by-a-plugin-pack) and its [Method papers](../appendices/bibliography.md#method-papers).

## Before you start

You need a [project](../../GLOSSARY.md#project) open, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows.

Open the Genes and Sequences [demo project](../../GLOSSARY.md#demo-project) with **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. It holds the `primate-mito` [reference bundle](../../GLOSSARY.md#reference-bundle) but no alignment, so run [Aligning Sequences](04-aligning-sequences.md) in it first, and once you have, skip to the plugin pack paragraph. To import the [FASTA](../../GLOSSARY.md#fasta) file yourself for that chapter instead, follow the rest of this section.

This chapter uses the primate-mito [fixture](../../GLOSSARY.md#fixture), a practice data set kept with this manual. Download `primate-mito.fasta` from [primate-mito](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/primate-mito), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains.

The FASTA file is the input to the previous chapter, not to this one. This chapter starts from the `.lungfishmsa` [bundle](../../GLOSSARY.md#bundle) that [Aligning Sequences](04-aligning-sequences.md) leaves under `Analyses/Multiple Sequence Alignments/`, so work through that chapter first.

Install the `phylogenetics` [plugin pack](../../GLOSSARY.md#plugin-pack), a themed group of tools LGE installs on request, as [Plugin Packs](../01-foundations/07-plugin-packs.md#procedure) shows. The pack provides IQ-TREE 3.1.3, the version that produced this chapter's tree. Once the pack is installed, a run needs no internet connection and no container, the sealed software environment that some other tools run inside.

## Procedure

### Build the primate tree with IQ-TREE {#infer-the-tree}

1. Open `primate-mito.lungfishmsa` from the [sidebar](../../GLOSSARY.md#sidebar). With the alignment in view, choose **Tools > Alignment & Phylogenetics > Build Tree with IQ-TREE…**. The item acts on the alignment in the viewport, or on one alignment selected in the sidebar, and stays grayed out with neither. You can also right-click inside the alignment and choose **Build Tree with IQ-TREE…** there, which opens the same dialog.

2. The **Build Tree with IQ-TREE** dialog opens in the layout [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) describes. Look for `primate-mito` above the tool card on the left. Under **Inputs** on the right, **Alignment** shows where the bundle sits in the project. Check that **Build from** reads `Whole alignment (5 sequences, 17247 columns)`. If you see **Selected rows and columns** as a second choice, choose **Whole alignment** for this example.

3. Leave **Model** on **Find best model (ModelFinder)** and **Sequence type** on **Detect automatically**. Under **Branch support**, leave **Ultrafast bootstrap (UFBoot)** and **SH-aLRT test** checked and both replicate counts at 1000.

    <!-- SHOT: iqtree-dialog -->

4. Under **Rooting**, check `RhesusMacaque_NC_005943.1` and `CynomolgusMacaque_NC_012670.1` in **Outgroup**.

5. Leave **Name** as `primate-mito`. Under **Run**, enter `1` for **Seed** and leave **Threads** at 1. The seed sets the starting point for IQ-TREE’s random choices, including the resampling it uses to estimate support. Keep one [thread](../../GLOSSARY.md#thread) and seed 1 to reproduce the example with the same alignment, settings, and IQ-TREE version. A different seed can shift the support values. When the dialog reads `Ready to build a tree.`, click **Build Tree**.

Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). Look for the **Build Tree with IQ-TREE** row. Before IQ-TREE starts, the log for this run reads `Seed 1 was set in the dialog.` and `IQ-TREE runs with 1 thread.`. When the row finishes, the new bundle appears in the sidebar under `Analyses/Phylogenetic Trees/`. That folder sits next to `Analyses/Multiple Sequence Alignments/`, and LGE creates it the first time it writes a tree, as [Where results land](../01-foundations/06-the-lungfish-project.md#where-results-land) describes. A tree you import goes to a top-level `Phylogenetic Trees/` folder instead, as Import a tree built elsewhere explains. Click the bundle to open the tree viewport.

With the Seed field left blank, LGE draws a random seed before the run, logs it as `Random seed N was drawn for this run and recorded in the command.`, and records it, so any run can be repeated later with the seed from its row or its [Inspector](../../GLOSSARY.md#inspector).

### Root the tree on the branch leading to the macaques {#root-a-finished-tree-on-another-branch}

The outgroup boxes root the tree as it is built. A tree built with no outgroup ticked, or one imported from another program, can be rooted afterward. Build a second tree with the same settings, clear both **Outgroup** checkboxes, and set **Name** to `primate-mito-unrooted`. Open that bundle and look for `Unrooted (drawn root is arbitrary)` at the end of its summary line.

Find the two macaque tips by their labels and follow their branches to the dot where they meet. That dot is an internal node, with a support pair such as `100/100` beside it. Click the dot. A ring marks the selected node, and the detail line below the tree shows `2 descendant tips` and a branch length of about 0.8982. Then right-click the node and choose **Root on Selected Branch**, or choose **Selection > Tree Node > Root on Selected Branch**. No dialog opens. A **Re-root Tree** row in the Operations Panel runs `lungfish-cli tree reroot`, and a new bundle named `primate-mito-unrooted-rerooted` appears under `Analyses/Phylogenetic Trees/`, leaving the original tree as it was.

LGE places the new root on the branch above the node you chose, halfway along it. On this tree, that’s the long branch separating the macaques from the apes. The two macaques form the outgroup on one side of the new root. The human, chimpanzee, and gorilla are on the other. Branch lengths and support values are kept, and the two halves of the split branch add back up to its old length.

<!-- ILLUSTRATION: tree-unrooted-to-rooted -->

Compare the long branch before and after rooting. It measures 0.8982 in the unrooted tree and becomes two branches of 0.4491 in the rerooted copy. The Newick example rounds branch lengths to four decimal places. Each pair of parentheses groups tips or smaller clades. The label after a closing parenthesis gives the support for that group, with SH-aLRT before the slash and UFBoot after it.

```text
((RhesusMacaque_NC_005943.1:0.0650,CynomolgusMacaque_NC_012670.1:0.0299)100/100:0.4491,(Gorilla_NC_011120.1:0.0740,(Human_NC_012920.1:0.0601,Chimp_NC_001643.1:0.0589)100/100:0.0296)100/100:0.4491);
```

The same sequences group together here and in the tree rooted in the Build Tree dialog. They came from separate IQ-TREE runs, so their branch lengths can differ in the third or fourth decimal place. A pair such as 100/100 or 99/100 meets the rule under Support values, so judge support by that rule and not by a small difference between pairs. Choosing a single tip instead roots the tree on that tip's own branch, which makes one sequence the outgroup.

### Extract the macaque clade

A clade is an internal node together with everything descended from it. Return to the rooted `primate-mito` tree. Click the dot where the two macaque branches meet and check the detail line for `2 descendant tips`. Right-click the node and choose **Extract Subtree as New Bundle…**. No dialog opens. An **Extract Subtree** row runs `lungfish-cli tree extract-subtree`, and a new two-tip bundle appears under `Analyses/Phylogenetic Trees/`, named from the clade's tips joined by `-` with `-subtree` added, so this one is `RhesusMacaque_NC_005943.1-CynomolgusMacaque_NC_012670.1-subtree`. A clade of more than three tips is named after its first tip and a count, as in `<first tip>-3-more-subtree` for a clade of four tips. LGE also shortens long tip labels in the name so it stays within the macOS limit of 255 bytes per file name. The new bundle keeps the support values but has no Inference section in the Inspector, because the model, seed and log-likelihood describe the whole tree IQ-TREE built and not the clade on its own.

To hand the clade to a figure program instead, select the macaque node, right-click it, and choose **Export Subtree…**. The save panel starts from the node's own label, here its support pair, so type a name of your own, such as `macaques.nwk`, and click **Save**. An **Export Subtree** row runs `lungfish-cli tree export subtree`, which writes a plain `.nwk` Newick file and, beside it, a [provenance](../../GLOSSARY.md#provenance) record ending in `.lungfish-provenance.json` that names the tree and the node the file came from. The panel is set to plain text, so check in the Finder that macOS did not add `.txt`.

Open `macaques.nwk` in a text editor. The export is one line. This example rounds the branch lengths to four decimal places.

```text
(RhesusMacaque_NC_005943.1:0.0650,CynomolgusMacaque_NC_012670.1:0.0299)100/100:0.4476;
```

Inside the parentheses, each macaque’s name is followed by a colon and the length of its branch. After the closing parenthesis, `100/100` gives the clade’s support. The number after the next colon, `0.4476`, is the length of the branch that joined this clade to the rest of the tree. FigTree and iTOL, two programs that draw trees, both read Newick, and they need only the `.nwk` file. The provenance record is a separate JSON file for your own records, so keep it beside the `.nwk`. LGE can also save the tree as a picture. With the tree open, choose **File > Export > Image (PDF)…** or **Image (PNG)…** to save the whole viewer pane as it looks on screen, so fit the tree to the window first. **Scope** offers only Full Viewer Pane here, so to picture the macaques alone, open the extracted two-tip bundle and export there.

### Import a tree file {#import-a-tree-built-elsewhere}

A tree made by another program can come in as a `.lungfishtree` bundle and use every viewport control in this chapter. Open the [Import Center](../../GLOSSARY.md#import-center) with **File > Import Center…** (Cmd-Shift-I), which [The Import Center](../01-foundations/06-the-lungfish-project.md#the-import-center) describes. On the Alignments tab, click **Import…** on the Phylogenetic Trees card, or drop the files onto the card. It accepts Newick and Nexus files, Nexus being a structured text format that can wrap a Newick tree, with the endings `.nwk`, `.newick`, `.tree`, `.tre`, `.treefile`, `.contree`, `.nex`, and `.nexus`. That covers IQ-TREE outputs and results from RAxML-NG and FastTree. Each file runs `lungfish-cli import tree` as its own **Tree Import** row in the Operations Panel and becomes one bundle, named after the file, in the project's top-level `Phylogenetic Trees/` folder. LGE reads a rooting mark in the file first, `[&R]` for rooted or `[&U]` for unrooted, and without a mark counts the tree as rooted when its outermost brackets hold exactly two groups, so the top of the tree splits into two branches.

## Settings

The Build Tree with IQ-TREE dialog holds seventeen settings in seven groups, Inputs, Model, Branch support, Rooting, Output, Run, and Advanced. Two of them, Custom model and Genetic code, appear only when another choice calls for them. The four Advanced settings sit inside the collapsed Advanced group. Rooting and subtree extraction show no dialog, so their settings are fixed by the node you select before you right-click. The Phylogenetic Trees import card has no settings at all.

### Build Tree with IQ-TREE

**Build from.** Chooses which sequences and columns IQ-TREE sees. Whole alignment is the only choice when nothing is selected, and its label gives the sequence and column counts. Selected rows and columns appears when the alignment has a selection, and it is the default when the dialog opens from a selection of 3 or more rows. IQ-TREE needs at least 3 sequences, so a smaller scope blocks Build Tree, and with fewer than 4 sequences the Branch support group turns off with the caption `Bootstrap and SH-aLRT need at least 4 sequences.` Choose Selected rows and columns to build a tree from one region or a subset of samples. On the command line this is `--rows` and `--columns`, which a whole-alignment run leaves out.

**Model.** Chooses the substitution model. The default is Find best model (ModelFinder), which tests many models and uses the best fit by BIC. Below it the pop-up lists fixed models for the alignment's alphabet, `JC`, `HKY+F+G4`, `GTR+F+I+G4`, and `GTR+F+R4` for DNA, or `LG+G4`, `WAG+G4`, `JTT+G4`, and `LG+F+R4` for protein, and then Custom…, while the Codon sequence type leaves only ModelFinder and Custom…. Pick a fixed model when a published method names it or when model testing takes too long on a large alignment. On the command line this is `--model`, where ModelFinder is `MFP`.

**Custom model.** Takes any model string IQ-TREE accepts, and appears only when Model is Custom…. The default is empty, with `GTR+F+I+G4` shown as an example. `MF`, `TESTONLY`, and other strings ending in `ONLY` are refused, because they choose a model and then stop without building a tree. Use it for a model the pop-up does not list, such as a [codon](../../GLOSSARY.md#codon) model. On the command line this is also `--model`.

**Sequence type.** Tells IQ-TREE what the alignment characters are. The default is Detect automatically, which is right for this alignment. A nucleotide alignment also offers DNA and Codon, and a protein alignment offers Protein. Codon reads each block of three columns as one codon, so the number of columns in scope must be a multiple of 3, and choose it only for an in-frame coding alignment. Binary, morphological, and translated runs are available only on the command line. On the command line this is `--sequence-type`.

**Genetic code.** Chooses the codon table, the [genetic code](../../GLOSSARY.md#genetic-code) that maps codons to amino acids, and appears only when Sequence type is Codon. The default is Standard. Choose Vertebrate mitochondrial for the coding genes of a human or macaque mitochondrial genome, whose code reads some codons differently. On the command line Standard is `--sequence-type CODON1` and Vertebrate mitochondrial is `CODON2`.

**Ultrafast bootstrap (UFBoot).** Turns on ultrafast bootstrap support for every internal branch. The default is on. A value of 95 or higher marks a well-supported clade. Turn it off only for a quick look at the topology, since a tree without support cannot be read for confidence. On the command line this is `--bootstrap`, which takes the replicate count.

**UFBoot replicates.** Sets how many bootstrap replicates IQ-TREE builds, in a whole-number field with a stepper that moves in steps of 1000. The default is 1000, and the caption beneath it reads `IQ-TREE requires at least 1000.` The field is grayed out while its box is unticked. Raise it only when your support values move between runs, since more replicates give steadier values but take longer. On the command line this is the number given to `--bootstrap`.

**SH-aLRT test.** Turns on the SH-aLRT test for every internal branch. The default is on, because IQ-TREE recommends reading SH-aLRT and UFBoot together. A value of 80 or higher marks a well-supported clade. On the command line this is `--alrt`.

**SH-aLRT replicates.** Sets how many replicates the SH-aLRT test uses. The default is 1000, and any whole number of 1 or more is accepted, though its stepper also moves in steps of 1000. The field is grayed out while its box is unticked. Change it only when your support values move between runs, since more replicates give steadier values but take longer. On the command line this is the number given to `--alrt`.

**Outgroup.** Lists every sequence in scope with a box beside it. The default is none ticked, which leaves the tree unrooted. Tick the sequences known to sit outside the group you study, such as the two macaques for a tree of apes, and the saved tree is rooted on them. The caption reads `The outgroup sets where the tree is rooted. It does not change the inferred relationships.` At least one sequence must stay outside the outgroup. If the ticked sequences do not form one group on the finished tree, which happens when no single branch separates them from the rest, such as one macaque grouping with the apes, LGE keeps the tree unrooted and records a warning in the Inspector. On the command line this is `--outgroup`.

**Name.** Names the `.lungfishtree` bundle the run writes into `Analyses/Phylogenetic Trees/`, and Build Tree stays disabled while the field is empty. The default is the alignment's name, and if a bundle of that name already exists LGE adds `-2`, `-3`, and so on rather than overwrite it. Change it when you build several trees from one alignment and want names that say how they differ. On the command line this is `--name`.

**Seed.** Fixes the starting point of the random choices IQ-TREE makes, so the same alignment, settings, and seed give the same tree. The default is blank, shown as `Random`, and the caption reads `A random seed is drawn and recorded in the command.` Type a whole number, such as 1, to repeat an earlier run or to match a published tree. Text that is not a whole number blocks Build Tree. On the command line this is `--seed`, from 1 to 2147483647.

**Threads.** Sets how many processor cores IQ-TREE uses at once, each running one thread. The default is 1, and the caption explains why. `One thread gives the same tree on every run. More threads can be faster on large alignments, but IQ-TREE then gives slightly different branch lengths each run.` Raise it only for a large alignment when speed matters more than an exact rerun. LGE always records the count, and on the command line this is `--threads`.

**Safe numerical mode.** Makes IQ-TREE use slower arithmetic that avoids numerical underflow, a failure in which multiplied probabilities become too small for the computer to hold. The default is off, because the slower arithmetic is wasted on runs that do not need it. Turn it on after IQ-TREE reports numerical underflow, which happens most often on very long alignments. On the command line this is `--safe`.

**Keep identical sequences.** Keeps every copy of an identical sequence in the search. The default is off, and the caption explains what IQ-TREE does then. `When off, IQ-TREE drops third and later identical copies from the search and adds them back as zero-length tips.` Turn it on when every copy must take part in the search. On the command line this is `--keep-identical`.

**IQ-TREE executable.** Points the run at a specific IQ-TREE program file instead of the one LGE manages. The default is empty, shown as `Bundled iqtree3`, meaning the `iqtree3` program from the `phylogenetics` pack. Set it only when you must reproduce a result with a particular IQ-TREE version. On the command line this is `--iqtree-path`.

**Additional IQ-TREE parameters.** Passes text directly to IQ-TREE after the options above. The default is empty, which is right for almost every run. A [flag](../../GLOSSARY.md#command-line-flag) is an option word that starts with a dash, and a flag that one of the controls above already sets, such as `-m`, `-T`, `-B`, `--alrt`, `-o`, or `--seed`, blocks Build Tree with a message such as `Remove -T from the additional parameters. Use Threads instead.` Use the field only for an IQ-TREE option the dialog does not show, such as the standard bootstrap `-b`, after reading IQ-TREE's own documentation. A tree built with `-b` or `--lbp` records no support labels, because LGE cannot tell which value on a node belongs to which test, and a caption under the field says so. On the command line this is `--extra-args`, and [Multiple sequence alignments and trees](../appendices/cli-reference.md#multiple-sequence-alignments-and-trees) in the CLI Reference lists every refused flag.

### Root on Selected Branch

**Node to root on.** Sets the node whose branch carries the new root, which LGE places halfway along the branch between that node and its parent, so the tree reads as descent running outward from the root. The default is the selected node, since rooting has no dialog, and the item is unavailable on the root itself, which has no branch above it. Select the outgroup before you right-click, such as the macaque clade when the question is about the apes. On the command line this is `--on`.

**Output bundle name.** Names the new `.lungfishtree` bundle written into `Analyses/Phylogenetic Trees/`, leaving the original tree untouched. The default is the source bundle's name with `-rerooted` added, and a repeat run adds `-2`, `-3`, and so on. The viewport offers no field for it, so rename the bundle afterward with **Rename…** in the sidebar's right-click menu, or give the path yourself on the command line. On the command line this is `--output`.

### Extract subtree

**Node to extract.** Chooses the clade that becomes the new tree, meaning that node and everything descended from it. The default is the selected node, which must be an internal node because the item is unavailable on a tip, and everything outside the clade is left behind. Pick the node whose descendants form the group you want to study on its own, such as one well supported lineage inside a large tree. On the command line this is `--node`.

**Output bundle name.** Names the bundle that **Extract Subtree as New Bundle…** writes into `Analyses/Phylogenetic Trees/`. The default joins the clade's tip labels with `-` and adds `-subtree`, naming a clade of more than three tips after its first tip and a count, and a repeat run adds `-2`, `-3`, and so on. The viewport offers no field for it, so rename the bundle afterward with **Rename…** in the sidebar's right-click menu, or give the name on the command line. On the command line this is `--output`.

**Export file name.** Names the plain Newick file that **Export Subtree…** writes through a save panel, and the provenance record beside it takes the same name with `.lungfish-provenance.json` added. The default is the node's label with `.nwk` added and each slash or colon turned into an underscore, so a node labeled by its support pair `100/100` is probably offered as `100_100.nwk`. Type a name of your own in the save panel, such as `macaques.nwk`, and check in the Finder that it kept the `.nwk` ending. On the command line this is `--output` on `tree export subtree`.

## Reading the results

<!-- SHOT: tree-viewport-primate-mito -->

### Tree viewport and node details {#the-shape-of-the-viewport}

The line above the toolbar gives the bundle name, the number of tips and internal nodes, and the rooting. Each tip represents an input sequence. Internal nodes are the junctions where branches meet. The recorded run made with the chapter’s outgroup setting reads `primate-mito   5 tips   4 internal nodes   Rooted`. The screenshot and the checked-in primate tree file show the five tips in an unrooted tree with three internal nodes. That example has no support labels. The Newick and support values below come from the recorded rooted run.

The canvas shows a rectangular phylogram. The horizontal length of each branch follows the scale bar, in substitutions per site. LGE prints support at the internal nodes as IQ-TREE wrote it, such as `99/100`. The line below the canvas describes the selected node. The `Nodes` drawer lists every tip and internal node in `Node`, `Type`, `Tips`, and `Branch`, followed by one column per support test, here `SH-aLRT` and `UFBoot`. Select a node in either place and LGE selects it in the other. Scroll the drawer to see more rows. It stays open on tree views, even when you use **View > Show Drawer**.

Use `Phylogram` to read branch lengths. A [cladogram](../../GLOSSARY.md#cladogram) draws the branching pattern without scaling branches by substitutions per site. Choose `Cladogram` when you want to focus on how the tips are grouped. The other segmented control colors node dots by `None`, `Support`, or `Branch`. The tip-label menu starts on `Original` and offers any columns from the bundle’s `metadata.tsv`, a [tab-separated](../../GLOSSARY.md#tsv) table of tip details. The menu is unavailable if the bundle has no such file. In `Find tip or node`, enter part of a label or metadata value and press Return to center the first match. The four icon buttons zoom out, zoom in, fit the tree to the window, and reset the view.

LGE remembers how you left each tree. When you open the bundle again, the drawing, the color mode, the tip labels, the zoom, the find text, and any collapsed clades come back, and so do the selected node and the scroll position as long as the tree file has not changed.

Open the Inspector with **View > Show Inspector** (Cmd-Opt-I) if it is hidden. Select a node to see its **Selected Item** details. `Node` and `Type` identify what you clicked. `Descendant Tips` counts the tips below the node in the drawing. For a tip, the count is 1. `Branch Length` gives the recorded length of the branch that links the node to its parent. `Cumulative Divergence` adds the branch lengths along the path from the displayed root to the selected node, starting at 0. For a node with support, `Support` gives the values and `Support Type` names the tests, here `SH-aLRT/UFBoot`.

### Reading the primate tree {#the-numbers-on-this-tree}

The recorded tree has five input sequences at its tips and four internal nodes, including the root. Each internal node has two branches leading away from it. The support values describe how much evidence the analysis found for the splits.

This Newick uses parentheses to group branches. The lengths are rounded to four decimal places. The recorded run used ModelFinder, 1000 replicates for each support test, the two macaques as its outgroup, Seed 1, and one thread. The support pairs list SH-aLRT first. To compare the example with your own Newick, right-click the root at the left of the canvas, choose **Copy Subtree as Newick**, and paste into TextEdit. The copied text keeps more decimals.

```text
(((Human_NC_012920.1:0.0601,Chimp_NC_001643.1:0.0589)99/100:0.0296,Gorilla_NC_011120.1:0.0740)100/100:0.4476,(RhesusMacaque_NC_005943.1:0.0650,CynomolgusMacaque_NC_012670.1:0.0299)100/100:0.4476);
```

Support can vary between runs when Seed is blank. Other runs of this alignment reported 99.2/100 or 99.3/100 for the human and chimpanzee split with the same branching pattern.

ModelFinder picked `TPM2u+F+I` for this alignment. The `+F` uses the base frequencies observed in the alignment. The `+I` allows a fraction of sites to stay unchanged. On a 14-core Apple M4 Pro Mac, the run took a few seconds, including model selection and both support tests. The **Time** column in the Operations Panel shows how long your run took.

Follow the branches away from the root. The two macaques form one clade, a group that includes a common ancestor and all of its descendants in the tree. The three apes form the other clade. Within the apes, one branch leads to gorilla and the other leads to a node shared by human and chimpanzee. Those two are sister tips because they join at that node. The junctions give the relationships even when the tip labels appear in a different order.

A branch length estimates substitutions per site along that branch. The model allows more than one change at a site, even if you can see only the current bases in the alignment. The macaque tip branches measure 0.0650 and 0.0299. LGE placed the root halfway along the branch separating the apes and macaques. The two halves each display about 0.4476. Using their unrounded values, the total is about 0.8953, roughly 12 times the gorilla tip branch of 0.0740.

Select the cynomolgus macaque and `Cumulative Divergence` reads about 0.478. For human it reads about 0.537. Both values give the path length from the root in substitutions per site. Converting those lengths to ages would require a time calibration.

### Branch support values {#support-values}

A support label belongs to the branch above its node. `SH-aLRT` is the SH-like approximate likelihood ratio test. It compares the branch with nearby alternatives in the tree. `UFBoot`, short for ultrafast bootstrap, estimates how often the same split appears when the analysis resamples the alignment’s columns. The human–chimpanzee branch reads 99 and 100. The ape and macaque clades both show 100 and 100 because the root divides one branch in two. Both labels describe the same split. The root itself has no support label. IQ-TREE gives 80 for SH-aLRT and 95 for UFBoot as guides to strong support on single-gene trees. The values in this example exceed both guides.

Switch to `Support` to color the dots. With UFBoot values available, blue means 95 or higher, orange means lower, and gray means no value. The color follows UFBoot, so read the first number or the `SH-aLRT` column for the other test. In Support mode the legend labels the dots `Strong`, `Weaker`, and `No value`, and reads `Color shows UFBoot (95 or higher strong). SH-aLRT 80 or higher also indicates strong support.`

A run with one test selected gives one support column. If the source tree has support values without labels for the tests, LGE keeps a single `Support` column. The Inspector’s `Support Type` can show `unknown` when the numbers alone do not identify the test.

### Rooted and unrooted trees {#rooted-and-unrooted}

The summary line ends in `Rooted` for the recorded run. LGE took IQ-TREE’s unrooted inference and placed the root on the branch separating the macaque outgroup from the apes. Read the branching order away from the root. The summary and the Inspector label an unrooted tree `Unrooted (drawn root is arbitrary)`. Its branches still show the splits among tips. The leftmost junction is a starting point for the drawing, so the order of divergence is unresolved. Extracting a clade or relabeling tips keeps the source tree’s rooting. **Root on Selected Branch** gives the tree a root in a new bundle.

### The Inference section

A tree LGE built carries an Inference section on the Inspector's **Bundle** tab, above the Tree Summary section. It records how the tree was made, one row per fact, and every value can be selected and copied. The recorded rooted run shows these values.

| Row | Value |
|---|---|
| Program | IQ-TREE 3.1.3 |
| Model requested | MFP (ModelFinder) |
| Best-fit model | TPM2u+F+I (BIC) |
| Substitution model | TPM2u+F+I |
| Sequence type | Detected automatically |
| Branch support | SH-aLRT 1000, UFBoot 1000. Node labels read SH-aLRT/UFBoot. |
| Outgroup | RhesusMacaque_NC_005943.1, CynomolgusMacaque_NC_012670.1 |
| Seed | 1 |
| Threads | 1 |
| Input | primate-mito, 5 of 5 sequences, all columns |
| Log-likelihood | -47913.8807 (s.e. 246.1459) |
| Branch lengths | substitutions per site |

**Best-fit model** gives ModelFinder’s choice and the criterion it used. BIC is the Bayesian information criterion, which weighs the fit against the number of model parameters. For a fixed model, read **Model requested** and **Substitution model**. If the selected outgroup did not form one group and the tree stayed unrooted, look for **Outgroup warning**. A higher **Log-likelihood** means a closer fit to the same alignment. The standard error appears beside it when IQ-TREE reports one. **IQ-TREE Report** and **IQ-TREE Log** reveal their files in the Finder. The report includes the ModelFinder table and the counts of constant and parsimony-informative sites.

Rerooted and relabeled copies keep the Inference section without the IQ-TREE Report and IQ-TREE Log rows, since LGE does not copy IQ-TREE's files into them. In a rerooted copy the Outgroup row reads None, since the root came from a later step, and in a relabeled copy it gives the new names. An extracted clade has no Inference section, because IQ-TREE never saw that clade on its own.

### Tip names

Tips carry the alignment's row names exactly, even names with spaces or brackets. LGE hands IQ-TREE short stand-in names and maps them back afterward, and the file `artifacts/iqtree/tip-map.tsv` inside the bundle pairs each stand-in with its row. When two input rows have the same name, LGE’s Build Tree dialog reports both rows and stops the run.

### Acting on a node

Right-click the canvas or the Nodes drawer for ten items that act on the selected node, so click the node first. The same ten sit under **Selection > Tree Node** in the menu bar, where they work while the canvas or the Nodes drawer has focus and a node is selected. VoiceOver offers them as actions on each node of the canvas. **Show in Inspector**, **Copy Name**, and **Center Node** do what their names say. **Copy Subtree as Newick** puts that clade's Newick text on the clipboard. **Root on Selected Branch**, **Extract Subtree as New Bundle…**, and **Export Subtree…** are the operations in the Procedure.

**Collapse Clade** marks an internal node with a pale halo around its dot and leaves its descendants on the canvas, and the same item then reads **Expand Clade** to undo it. It changes the drawing only, never the saved tree, it is still collapsed when you reopen the tree, and it is unavailable on a tip. To copy several names, click a tip, Shift-click more tips, and choose **Copy Selected Tip Names**, which puts one name per line on the clipboard.

**Reveal Provenance** shows the bundle's `.lungfish-provenance.json` file in the Finder, which the provenance check in What good looks like reads.

### Relabeling tips from metadata

Tip labels come from the alignment's row names, which often carry an [accession](../../GLOSSARY.md#accession), the database identifier of each record. To show friendlier names, add a tab-separated file named `metadata.tsv` inside the tree bundle. A bundle looks like one file in the Finder but is really a folder, so right-click it in the Finder, choose Show Package Contents, and save the file at the top level. In TextEdit, choose **Format > Make Plain Text** first, press Tab between columns, and when saving name the file `metadata.tsv` and untick the option to add `.txt`. Name the identifier column `id`, `sample`, `sample_id`, `name`, or `tip`, written in lowercase, and every other column becomes a labeling choice.

```tsv
id	species
Human_NC_012920.1	Human
Chimp_NC_001643.1	Chimpanzee
Gorilla_NC_011120.1	Gorilla
RhesusMacaque_NC_005943.1	Rhesus macaque
CynomolgusMacaque_NC_012670.1	Cynomolgus macaque
```

Reopen the bundle and pick `species` from the pop-up menu that reads `Original`. This changes only what is drawn, and LGE keeps the choice for the next time you open the tree. To write a new bundle whose Newick carries the new names, run `tree relabel` in Terminal, as the last section shows and [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block) explains, because the window has no control for it. It copies `metadata.tsv` into the new bundle and keeps the source tree's rooting. In the relabeled Newick, names containing a space are wrapped in single quotes, such as `'Rhesus macaque'`.

## What good looks like

Count the tips and check their names against the alignment. In this example there are five. An extracted macaque clade has two.

Read the rooting in the summary line. The run with the macaques selected as its outgroup should read `Rooted`, with the macaques on one side of the root and the apes on the other. If you expected a root and see `Unrooted (drawn root is arbitrary)`, look for **Outgroup warning** in the Inspector and check which tip names you selected.

Follow the branch junctions. The macaques should be sisters, as should human and chimpanzee. The long branch separates the apes from the macaques. If the groups differ from the example, check that you opened the intended alignment and that its sequence names match the inputs.

For this run, read both support columns at the internal nodes below the root. Compare the two tests for each split, even when the dot is blue. Remember that the labels on both sides of this root summarize the same split.

Check the model, both replicate counts, the outgroup, the seed, and the thread count in **Inference** and the tree’s provenance record. **Reveal Provenance** shows the file in the Finder. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) explains how to use it to compare runs.

The branch between apes and monkeys totals about 0.8953 in this example. That split is consistent with the **Distances** tab of the alignment, where both macaques are farther from each ape than the apes are from one another. The tree’s length comes from its substitution model, so compare the pattern across the two displays without expecting the same numbers.

In the IQ-TREE report, a parsimony-informative site is a column where at least two different bases each occur in at least two sequences. This alignment has 2,709 such sites out of 17,247, about 16 percent. Read the count alongside the individual branch support values. If the run failed, find its red row in the Operations Panel and read IQ-TREE’s output for the error. [Start here, at the failed row](../appendices/troubleshooting.md#start-here-at-the-failed-row) shows what to copy.

## On the command line

The block below follows the convention in [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block), and every flag of the `tree` commands is listed in [Multiple sequence alignments and trees](../appendices/cli-reference.md#multiple-sequence-alignments-and-trees) in the CLI Reference. It reproduces the Procedure on the alignment from the previous chapter and adds `tree relabel`, which has no window equivalent.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Genes and Sequences.lungfish"
MSA="$PROJECT/Analyses/Multiple Sequence Alignments/primate-mito.lungfishmsa"
TREES="$PROJECT/Analyses/Phylogenetic Trees"

# Infer the tree rooted on the macaques, with both support tests,
# a fixed seed, and one thread so a rerun gives the same tree.
lungfish-cli tree infer iqtree "$MSA" \
  --project "$PROJECT" \
  --output "$TREES/primate-mito.lungfishtree" \
  --name primate-mito --model MFP \
  --bootstrap 1000 --alrt 1000 \
  --seed 1 --threads 1 \
  --outgroup RhesusMacaque_NC_005943.1,CynomolgusMacaque_NC_012670.1

# The same run with no outgroup gives an unrooted tree.
lungfish-cli tree infer iqtree "$MSA" \
  --project "$PROJECT" \
  --output "$TREES/primate-mito-unrooted.lungfishtree" \
  --name primate-mito-unrooted --model MFP \
  --bootstrap 1000 --alrt 1000 \
  --seed 1 --threads 1

# Internal nodes have no unique name, so select them by node ID.
# The app does not show node IDs. In the Finder, right-click the tree bundle,
# choose Show Package Contents, and open tree/primary.normalized.json in TextEdit.
# Find the entry whose displayLabel is RhesusMacaque_NC_005943.1 and copy its
# parentID, which is the ID of the node where the two macaques join.
# The file lists each entry's keys in alphabetical order, so the rhesus entry holds
# "displayLabel" : "RhesusMacaque_NC_005943.1" and, a few lines below it,
# "parentID" : "node-xxxxxxxxxxxxxxxx". Copy the node- text from the second line.
MACAQUE_NODE=node-xxxxxxxxxxxxxxxx

# Root the unrooted tree on the branch above the macaque clade.
lungfish-cli tree reroot \
  --bundle "$TREES/primate-mito-unrooted.lungfishtree" \
  --on "$MACAQUE_NODE" \
  --output "$TREES/primate-mito-unrooted-rerooted.lungfishtree"

# Extract the macaque clade as its own bundle.
lungfish-cli tree extract-subtree \
  --bundle "$TREES/primate-mito-unrooted.lungfishtree" \
  --node "$MACAQUE_NODE" \
  --output "$TREES/macaques.lungfishtree"

# Write the same clade as a plain Newick file, as Export Subtree… does.
lungfish-cli tree export subtree "$TREES/primate-mito-unrooted.lungfishtree" \
  --node "$MACAQUE_NODE" \
  --output "$HOME/Desktop/macaques.nwk"

# Write a new bundle with tips relabeled from metadata.tsv.
lungfish-cli tree relabel \
  --bundle "$TREES/primate-mito.lungfishtree" \
  --column species \
  --output "$TREES/primate-mito-species.lungfishtree"

# Bring a tree built elsewhere into the project.
lungfish-cli import tree "$HOME/Desktop/my-tree.nwk" --project "$PROJECT"
```

The window records this same command in the Operations Panel, always with `--threads` and `--seed`, so a run made with a blank Seed field still names the seed it drew. A whole-alignment run passes no `--rows` or `--columns`, and a run on Selected rows and columns passes `--rows` for the selected rows and `--columns` for the selected columns. Without `--seed` the command lets IQ-TREE draw a seed, and the provenance records it as `effectiveSeed`. The window passes the outgroup as row IDs, and the provenance records the matching sequence names as `outgroupNames`. Without `--threads` IQ-TREE runs with `-T AUTO`, which gives slightly different branch lengths from run to run, so give `--threads 1` and a seed whenever a rerun must match. `tree reroot` also takes a tip label for `--on`, which roots the tree on that one sequence's branch, and it places the root at the midpoint of the branch exactly as **Root on Selected Branch** does. `tree export subtree` takes the bundle path first, without `--bundle`, and the node as either `--node` or `--label`. The three commands that take a node name the unrooted tree so that one node ID serves them, since an ID comes from a node's place and label and differs in the rooted tree. The clade is the same two macaques either way, but a file exported from the unrooted tree ends with the whole long branch, where the window's file ends with half of it. `import tree` names the bundle after the file unless you give `--name`, writes it under the project's `Phylogenetic Trees/` folder unless `--output` gives the bundle's own `.lungfishtree` path, and takes `--source-format` with `newick` or `nexus` to override the guess it makes from the file.

## Next

Continue to [Importing Exports from Other Apps](06-importing-application-exports.md), which brings files that another program, such as Geneious, exported into a project as reference and annotation bundles. That chapter closes Sequences, the part that worked on finished sequences, meaning records someone already assembled and checked. Reads (FASTQ) comes next and starts with [Importing Sequencing Reads](../03-reads/01-importing-fastq.md), where the data are the raw reads a sequencer writes. Raw reads have to be checked and cleaned before they can be mapped to a reference like the ones this part imported.
