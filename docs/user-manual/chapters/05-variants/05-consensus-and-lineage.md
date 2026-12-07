---
title: Extracting a Consensus Sequence
chapter_id: 05-variants/05-consensus-and-lineage
audience: bench-scientist
prereqs: [04-alignments/02-reading-an-alignment, 05-variants/01-calling-variants-from-amplicons]
estimated_reading_min: 20
task: Read one sequence out of an alignment's read pile and save it as a FASTA record or a reference bundle.
tags: [variants, consensus, alignment, samtools, fasta]
tools: [samtools]
parameters_refs: [bam.extract-consensus]
entry_points:
  - "Inspector > Analysis > Consensus > Extract Consensus…"
  - "CLI: lungfish-cli bam consensus"
shots:
  - id: analysis-consensus-tab
    caption: "The Inspector's Consensus tab, showing Show consensus track in viewer, the Consensus Mode and Consensus scope pickers, the two toggles, the three evidence sliders with their number fields, and the Extract Consensus… button beneath the divider."
  - id: consensus-masking-sliders
    caption: "The Consensus tab with Hide high-gap sites turned on, revealing the Gap threshold and Masking minimum depth sliders between Consensus minimum depth and Consensus minimum MAPQ."
  - id: consensus-destination-dialog
    caption: "The Extract Sequence dialog showing its four Destination choices, with Save as Bundle selected by default above Save to File…, Copy to Clipboard, and Share…, and the Name field prefilled with the suggested consensus name."
illustrations:
  - id: pileup-consensus-column
    brief: "An alignment drawn as a grid on a white background, the reference sequence along the top row and eight or ten reads as rows beneath it, each column one reference position. Three columns are outlined in Lungfish Creamsicle and read downwards into a consensus row at the bottom. In the first every read shows A, and the consensus letter is A. In the second only three reads cover the position, below the depth floor, and the consensus letter is N. In the third about half the reads show A and half G, and the consensus letter is R, with a small note that R means A or G and appears only with ambiguity codes on. IBM Plex Mono for the letters, Deep Ink text."
glossary_refs: [alignment-track, amplicon, bcftools, benchmark-vcf, blast, command-line-flag, consensus-sequence, contig-reference, depth, exit-status, flag, haplogroup, haplotype, heterozygous, hg002, homozygous, inspector, iupac-ambiguity-code, ivar, lineage, mapq, phred-score, pileup, provenance, provenance-sidecar, read-group, reference-bundle, required-setup-pack, samtools, terminal, variant-caller, vcf, working-directory]
features_refs: []
fixtures_refs: [hg002-chr20, human-mito]
brand_reviewed: false
lead_approved: false
---

## What it is

A [consensus sequence](../../GLOSSARY.md#consensus-sequence) summarizes many reads as a single sequence. This chapter builds the kind you get by reading an alignment downward instead of across. Picture the alignment as a grid. Each read is a row, each reference position is a column, and a [pileup](../../GLOSSARY.md#pileup) is the stack of read bases over one reference position. Ask which base most reads agree on in each column, in order, and you get one sequence that stands for the sample as a whole.

<!-- ILLUSTRATION: pileup-consensus-column -->

Lungfish Genome Explorer (LGE) builds that sequence in the Inspector's Consensus tab and writes it out with **Extract Consensus…**. The button runs `lungfish-cli bam consensus`, a typed command that does the same work, so a script can make the same sequence again, as [On the command line](#on-the-command-line) shows. The result has one letter per reference position in the stretch you chose. Where the reads gave enough evidence, the letter is the base they carried, which may differ from the reference, because the consensus describes your sample. Where they did not, the letter is `N`, meaning no usable base. A position becomes `N` for one of three reasons. Too few reads covered it, the reads disagreed too sharply to settle, or the reads agree the base is deleted.

An [ambiguity code](../../GLOSSARY.md#iupac-ambiguity-code) is a single letter that can represent more than one possible base, such as `R` for `A` or `G`. Ambiguity codes are off by default, so the output holds only the four bases and `N`. Bases that reads carry between two reference positions, an insertion relative to the reference, have no position of their own, so LGE leaves them out of both the drawn consensus row and the extracted sequence. A sample with a real insertion therefore comes out without it, so look for one in the reads, where the **Show insertion and deletion markers** setting in the Inspector's **View** tab marks it.

"Enough evidence" is where the judgment lives, and the Consensus tab is a set of dials for it. You decide how many reads must cover a position (the depth floor, the **Consensus minimum depth** slider), whether to ignore reads the mapper placed without confidence (**Consensus minimum MAPQ**), whether to ignore bases the sequencer reported without confidence (**Consensus minimum base quality**), and whether disagreement is resolved into one winner or written as a letter standing for both. The MAPQ and base-quality sliders are the two quality floors. Reads disagree because the two copies of a chromosome carry different bases, or because the sequencer misread one of them. A permissive setting gives few `N` characters and some wrong letters. A strict one gives more `N` characters and more trust in the rest.

Under the surface LGE runs [samtools](../../GLOSSARY.md#samtools), which the [Required Setup pack](../../GLOSSARY.md#required-setup-pack) installs. Treat the consensus as a summary you configure, not a fact you read off, and set the depth floor, 8 reads by default, before you look at the sequence.

When the **Consensus** row is visible, it sits above the individual reads in an already-open human alignment and a separate, already-open SARS-CoV-2 alignment. The label identifies the summary sequence in each view.

This chapter stops at the FASTA record. Naming a viral consensus with a lineage is covered in [Reading the lineage calls](../04-alignments/05-viral-recon-wizard.md#reading-the-lineage-calls), and lineage abundances in a mixed sample belong to [Running Freyja](../06-classification/07-running-freyja.md).

### Pileup consensus versus variants-applied consensus

Two different programs are called consensus builders, and they start from different evidence. A pileup consensus, the kind this chapter builds with `samtools consensus`, reads the reads themselves at every position and never looks at a [VCF](../../GLOSSARY.md#vcf), the text file that lists where a sample differs from the reference. A variants-applied consensus starts from the reference and writes in the changes a [variant caller](../../GLOSSARY.md#variant-caller), a program that finds those differences, reported. [The Viral Recon Wizard](../04-alignments/05-viral-recon-wizard.md) builds one this way with `bcftools consensus`, a command of the [bcftools](../../GLOSSARY.md#bcftools) toolkit. Its pipeline writes a change only when at least three quarters of the reads carry it, and it masks positions with fewer than 10 reads as `N`.

A pileup consensus decides every position from its own reads, so a stretch the caller never reported still gets the reads' base, and a thin stretch becomes `N`. A variants-applied consensus copies the reference wherever no call was made, so it is only as good as the call set and the mask that come with it. Use a pileup consensus when you have the alignment in front of you and want the reads to speak for every position. The calls you made in [Calling Variants](01-calling-variants-from-amplicons.md) are not an input to this chapter.

## Why you would do this

The next program you want often reads sequences, not alignments. [BLAST](../../GLOSSARY.md#blast), the search that finds known sequences resembling yours, takes a FASTA record. So do tree-building programs and public database deposits. Consensus extraction is the conversion step.

We’ll use reads from HG002, a human reference sample. The example covers a 500,001-base region of chromosome 20. Its [benchmark call set](../../GLOSSARY.md#benchmark-vcf) contains 961 variant records in that region. A consensus shows a continuous sequence, including positions where the reported base matches the reference.

The consensus also reports its own uncertainty. A variant caller that finds nothing at a position is silent, whether the sample matched the reference or no reads were there. The consensus tells the two apart, a base for a match and an `N` where the reads gave no usable base, so the `N` characters show where the sample went unsupported, whether from thin coverage, conflicting reads, or a deletion.

## Choosing a tool

Check whether your sample is haploid or diploid and whether it came from [amplicons](../../GLOSSARY.md#amplicon), stretches of DNA copied between a pair of primers, as [Know your reads before you choose a tool](../01-foundations/02-sequencing-reads.md#know-your-reads-before-you-choose-a-tool) shows. The choice then rests on what should happen at a position where the reads disagree, whether it becomes one base, an `N`, or a letter standing for both. The Consensus tab offers two modes of samtools consensus, and for SARS-CoV-2 the Viral Recon pipeline builds a consensus of its own.

**Bayesian** mode, the default, weighs the evidence statistically. At each position it weighs every base by its quality score, lowers the weight of bases that sit next to poor-quality bases, and takes account of how confidently each read was mapped. It allows for a position where the two copies of a chromosome differ, so with ambiguity codes on it writes such a position as a two-base letter. It suits human and macaque samples, and any data whose base qualities mean something. Its weakness is that the decision at one position is hard to reproduce by hand.

On a diploid sample either mode gives a blend of the two chromosome copies, not a [haplotype](../../GLOSSARY.md#haplotype), the sequence of one copy. Where the copies differ the consensus cannot say which base belongs to which copy, and with ambiguity codes off many such positions become `N`. Turn ambiguity codes on to keep those heterozygous sites visible as two-base letters.

**Simple** mode counts one vote for each base in the column and ignores quality scores. It writes the leading base only when at least 75 percent of the reads carry it and writes `N` otherwise, so a position split 60 to 40 becomes `N` rather than the majority base. With ambiguity codes on, a strong second base is written as a two-base letter instead. It is easy to explain and to check by hand, and it suits a haploid sample such as a virus, where a genuinely mixed position is the exception. It struggles where base quality varies a lot, because a doubtful base counts as much as a confident one.

**Viral Recon** builds a variants-applied consensus inside the pipeline, from primer-trimmed reads, meaning reads with the amplicon primer sequences clipped off, and masks stretches with too little coverage before it assigns a [lineage](../../GLOSSARY.md#lineage), the named branch of the virus family tree the genome belongs to. For a SARS-CoV-2 genome headed for a public database, use it rather than this tab.

| Tool | Built for | Choose it when | Choose something else when |
|---|---|---|---|
| Bayesian mode | Diploid samples and quality-aware calls | The sample is a person or a macaque, whose two chromosome copies can differ | You need a rule a colleague can check by hand |
| Simple mode | A stated share of reads per base | The sample is haploid and you want a reproducible rule | Base quality varies widely across the reads |
| Viral Recon | SARS-CoV-2 amplicon genomes | The sequence is headed for a lineage call or a public deposit | The sample is not a virus the pipeline supports |

This chapter uses Bayesian mode on [HG002](../../GLOSSARY.md#hg002), a diploid human sample, and [Reading the results](#reading-the-results) shows what Simple mode changes on the same reads. For a viral sample, switch to Simple mode on a primer-trimmed alignment and raise the depth floor to 10, the default of [iVar](../../GLOSSARY.md#ivar)'s consensus command, or to 20, the depth below which the ARTIC amplicon pipeline masks a position, so that thin and mixed positions become `N` rather than a guess. samtools is cited in [Tools installed with every copy of LGE](../appendices/bibliography.md#tools-installed-with-every-copy-of-lge), and the samtools consensus manual page at <https://www.htslib.org/doc/samtools-consensus.html> describes both modes. Viral Recon is cited in [Pinned external pipelines](../appendices/bibliography.md#pinned-external-pipelines), and the ARTIC pipeline in [Other works cited in the manual](../appendices/bibliography.md#other-works-cited-in-the-manual).

## Before you start

You need a project open, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows.

Open **Human Mapping and Variants (with results)** with **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. It already holds the finished `HG002 minimap2` mapping this chapter reads. The plain **Human Mapping and Variants** project holds inputs only, among them the `HG002.chr20.10.0-10.5Mb` reads and the `GRCh38.chr20.10.0-10.5Mb` reference bundle, so map the reads first, as the last paragraph here says.

This chapter uses the HG002 chromosome 20 slice fixture. To import the files yourself, download `GRCh38.chr20.10.0-10.5Mb.fasta`, `HG002.chr20.10.0-10.5Mb_R1.fastq.gz`, and `HG002.chr20.10.0-10.5Mb_R2.fastq.gz` from the [hg002-chr20 fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains, and import them as the [Before you start](../04-alignments/01-mapping-reads-to-a-reference.md#before-you-start) section of Mapping Reads to a Reference describes.

You need an alignment inside a [reference bundle](../../GLOSSARY.md#reference-bundle), because **Extract Consensus…** stays disabled until the bundle holds an [alignment track](../../GLOSSARY.md#alignment-track). The `HG002 minimap2` alignment is the one this chapter reads. To make it, follow [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md#map-the-hg002-reads-with-minimap2), which leaves **Preset** on **Short-read** and names the track `HG002 minimap2`. Mapping as it describes reproduces every number here. samtools arrives with the Required Setup pack, which the Welcome window offers to install the first time you open LGE. If you skipped the offer, choose **Tools > Plugin Manager…** (Cmd-Shift-B), open **Packs**, and click **Install** on the **Third-Party Tools** card under **Required Setup**, as [Plugin Packs](../01-foundations/07-plugin-packs.md#procedure) shows.

## Procedure

### Open the Consensus tab and set the controls

1. Click the `minimap2-` mapping result under **Analyses** in the sidebar. The mapping viewport opens with the `HG002 minimap2` alignment, and the Inspector fills with the run's summary. Open the [Inspector](../../GLOSSARY.md#inspector) with **View > Show Inspector** (Cmd-Opt-I) if it is hidden.
2. Open the Inspector's **Analysis** tab and click its **Consensus** tab, one of the six [Analysis tabs](../04-alignments/02-reading-an-alignment.md#the-inspector-summary-and-the-analysis-tabs). The tab opens with a note that begins "Adjust consensus evidence settings here." <!-- SHOT: analysis-consensus-tab -->
3. Leave **Show consensus track in viewer** on, so a **Consensus** row draws above the reads once you zoom in, and changes as you move the controls. Set **Consensus scope** to `Whole contig` for the whole slice, a [contig](../../GLOSSARY.md#contig-reference) being one named sequence in the reference.
4. Leave the evidence controls at their defaults for a first pass, **Consensus Mode** on `Bayesian`, **Consensus minimum depth** at 8, both quality floors at 0, and **Use IUPAC ambiguity codes** and **Hide high-gap sites** off. Each slider has a number field beside it, so you can type an exact value instead of dragging. Turning **Hide high-gap sites** on reveals two more sliders, which the Settings section explains. <!-- SHOT: consensus-masking-sliders -->
5. To watch the row, choose **Sequence > Go to Location…** (Cmd-L), type `chr20_10.0-10.5Mb:2078`, and zoom in with **View > Zoom In** until the status bar, which counts bases per pixel, reads `0.5 bp/px` or lower. The row draws letters once the status bar reads below the **Show letters** setting in Settings, `10 bp/px` by default, and at position 2,078 it shows `A` where the reference row shows `G`.

### Extract the sequence

1. Click **Extract Consensus…** below the divider. A dialog headed Extract Sequence asks where the sequence should go. <!-- SHOT: consensus-destination-dialog --> Keep the default Destination, **Save as Bundle**, which puts a `.lungfishref` bundle straight into the project's Reference Sequences folder with no file dialog. The other choices are **Save to File…**, which opens a save panel in the project for a plain FASTA, **Copy to Clipboard**, and **Share…**. The **Name** field is prefilled with `HG002.chr20.10.0-10.5Mb-chr20_10.0-10.5Mb-consensus` and names the bundle or file, not the FASTA header line. The button at the bottom reads **Create Bundle**, and renames itself **Save**, **Copy**, or **Share** to match your choice. Click it.
2. A row titled "Generate Alignment Consensus" appears in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). The row runs `lungfish-cli bam consensus`, and right-clicking the row and choosing **Copy CLI Command** copies that command with every setting filled in. When the row's detail line reads "Consensus reference bundle created", the new bundle is under **Reference Sequences** in the sidebar, and clicking it opens the sequence.

If every position in the scope falls below the depth floor, the command stops before writing anything and an alert headed "Consensus Contains Only N" asks whether to continue. **Continue** would write a sequence of nothing but `N`, so click **Cancel**, lower **Consensus minimum depth**, to 4 for example so thinner positions can get a base, and try again.

## Settings

Every control below sits in the Consensus tab and steers what the viewport draws. The mode, scope, ambiguity codes, and the depth, MAPQ, and base-quality floors also steer the sequence **Extract Consensus…** writes, and each of those has a [flag](../../GLOSSARY.md#command-line-flag), a named option, in `lungfish-cli bam consensus`. The **Show consensus track in viewer** toggle changes only the drawn consensus row, and the three gap-masking controls change only how the read rows shade their gap-heavy columns. None of the four changes the sequence **Extract Consensus…** writes.

The settings belong to the bundle you have open. Open a different reference or alignment and the mode, the ambiguity switch, the depth floor, the three gap-masking controls, and both quality floors return to their defaults, as do the alignment view's **Minimum alignment confidence** slider, its **Read Inclusion** toggles, and its read-group choice. Selecting the same bundle again keeps them.

**Show consensus track in viewer.** Draws the consensus as its own row of letters above the reads, which appears once you zoom in to bases. The default is on, so you can judge a setting by looking at it rather than extracting a file. Turn it off when the viewport is crowded, which changes nothing about what extraction writes. This setting has no command-line flag.

**Consensus Mode.** Chooses how the base at each position is decided. The default is `Bayesian`, which weighs each base by its own quality score, the sequencer's confidence in that base, so a confident base counts for more than a doubtful one, the safer choice on real sequencing data. Switch to `Simple`, which ignores quality and writes a base only where at least 75 percent of the reads agree on it, when you want a call anyone can reproduce by hand. On the command line this is `--caller-mode`.

**Consensus scope.** Decides whether the sequence covers the whole contig or only a stretch you highlighted by dragging across the alignment viewport, starting on the **Consensus** row, because a drag that starts on a read selects the read. The default is `Whole contig`, which a whole-genome deposit or a tree needs. Choose `Selected region` for one gene or amplicon, and highlight the stretch first, because with nothing selected **Extract Consensus…** greys out and the line "Select a region in the viewer first" appears below it. On the command line the stretch is `--region`, written `contig:start-end`, and `--scope` only records whether it was `wholeContig` or `selectedRegion`.

**Use IUPAC ambiguity codes.** Writes one letter standing for two or more bases wherever the reads disagree, instead of the leading base or `N`. The default is off, because most downstream tools expect plain `A`, `C`, `G`, and `T`, and an `R` (`A` or `G`) or a `Y` (`C` or `T`) can confuse them. Turn it on when the mixture is itself the finding, such as the positions where a person's two chromosome copies differ, as the [IUPAC ambiguity code](../../GLOSSARY.md#iupac-ambiguity-code) entry explains. On the command line this is `--use-ambiguity`.

**Hide high-gap sites.** Masks columns where most reads spanning the position carry a gap (no base at that position) rather than a base, shading them in the read rows, since such columns are often alignment artifacts. The default is off, which suits short accurate reads like this fixture's. Turn it on when a noisy alignment shows gap-heavy columns among the reads that you do not believe, which also reveals the two sliders below. It changes neither the consensus row nor the extracted sequence, which already writes `N` where the reads agree a base is deleted. This setting has no command-line flag.

**Consensus minimum depth.** Sets how many reads must cover a position before LGE calls a base there, writing `N` for anything thinner. [Depth](../../GLOSSARY.md#depth), also called coverage, is the number of reads covering one position. The default of 8 is LGE's own starting point rather than a published standard. It sits a little below the 10 reads the Call Variants dialog asks for, and keeps most of a well-covered genome while refusing the thinnest evidence. The range is 1 to 50. Raise it to 10, the depth Viral Recon masks below, or to about 20 for a sequence going into a publication or deposit. On the command line this is `--min-depth`.

**Gap threshold.** Sets what share of the spanning reads must carry a gap before a column is masked. The default is 90 percent, so only a column where at least 90 percent of the spanning reads carry a gap is masked, and the range is 50 to 99 percent. Lower it when obvious artifact columns survive, and note that it appears only while **Hide high-gap sites** is on. This setting has no command-line flag.

**Masking minimum depth.** Sets how many reads must span a position before gap masking may act on it, so a thin pile is never masked on two reads' evidence. The default is 8, matching the depth floor, and the range is 1 to 50. It is rarely worth changing, and it appears only while **Hide high-gap sites** is on. This setting has no command-line flag.

**Consensus minimum MAPQ.** Ignores reads the mapper was not confident it placed. [MAPQ](../../GLOSSARY.md#mapq) is the mapper's confidence in where it placed a read, from 0 for a read that fits several places equally to 60 for one clear placement, as [What one row of a BAM records](../01-foundations/04-alignment-files.md#what-one-row-of-a-bam-records) explains. The default is 0, which applies no floor of its own. The alignment view's **Minimum alignment confidence** slider also applies, and the higher of the two wins. Raise it to about 20 when repeated sequence drags misplaced reads into the consensus. On the command line this is `--min-mapq`.

**Consensus minimum base quality.** Ignores individual bases the sequencer called with low confidence. A [Phred score](../../GLOSSARY.md#phred-score) is a per-base quality on a logarithmic scale, where 20 means one wrong base in a hundred and 30 means one in a thousand. The default is 0, which uses every base, and the range runs to 60. Raise it to about 20 when the run's quality is poor, knowing that with `Bayesian` mode the bases below the cutoff are dropped first and the rest are still weighted by quality. On the command line this is `--min-baseq`.

Further filters reach the consensus from outside this tab, all under **View Settings** in the Inspector's **View** tab. On its **Alignment** tab, the **Minimum alignment confidence** slider sets a MAPQ floor, as above. The three **Read Inclusion** toggles decide whether duplicate-marked records (copies of one fragment), secondary records (other placements of a read), and supplementary records (extra pieces of a split read) are included, a marked record being a read whose [FLAG](../../GLOSSARY.md#flag) carries that bit. The read-group choices decide which [read groups](../../GLOSSARY.md#read-group) count. The consensus is built from exactly the reads those settings include, which the command passes as `--exclude-flags` and `--read-group`. The **Maximum displayed depth** setting on the **Reads** tab, which thins the reads drawn in a deep window, does not reach it. The consensus always uses every read, however deep the pile.

## Reading the results

Run at the defaults with `Whole contig` scope, the fixture gives a sequence 500,001 letters long. Its length should equal the reference's. The slice counts both ends of the 10.0 to 10.5 megabase range, which is why it is not the round 500,000 its name suggests. To read the length and the `N` count, run `lungfish-cli analyze composition` on a saved FASTA, as the last section shows. Its **Total length** line gives the length in bases, and the `N` row of its **Base Composition** table gives the number of `N` letters. Run it on `GRCh38.chr20.10.0-10.5Mb.fasta` too, to see that the two lengths agree.

Of those letters, 498,974 are a plain `A`, `C`, `G`, or `T` and 1,027 are `N`, 0.205 percent of the slice. Each `N` has one of the three causes named at the start, fewer than eight reads at the position, a pileup too conflicted to settle, or reads that agree on a deletion, so an `N` count is not purely a measure of what you failed to observe.

Comparing the consensus letter by letter against `GRCh38.chr20.10.0-10.5Mb.fasta` finds 337 positions where a called letter differs from the reference. That sits below the benchmark's 961 variants because the two measure different things. A consensus has one letter per reference position, so an insertion or deletion does not show as a differing letter, and a masked `N` is not compared at all. Treat 337 as visible single-letter differences, not a variant count. Because `analyze composition` compares nothing, the position check below is the comparison you can repeat in LGE.

The first difference is at position 2,078, the one you zoomed to in the Procedure, counted from the start of the slice, where the reference carries `G` and the consensus carries `A`. Every read base in the pileup there is `A`, so both of this person's copies of chromosome 20 carry the change, a [homozygous](../../GLOSSARY.md#homozygous) position a consensus should call without hesitation.

Each row below is a separate run with one setting changed.

| Setting changed | `N` count | Share of the slice |
|---|---|---|
| None, the defaults | 1,027 | 0.205 percent |
| **Consensus minimum depth** raised to 20 | 5,646 | 1.129 percent |
| **Consensus Mode** set to `Simple` | 1,176 | 0.235 percent |
| **Use IUPAC ambiguity codes** turned on | 361 | 0.072 percent |
| **Consensus minimum MAPQ** raised to 20 | 1,107 | 0.221 percent |

Raising the depth floor to 20 turns 4,619 more positions into `N`, so the slice holds about five and a half times as many `N` letters with no change to the data. `Simple` masks 149 more than `Bayesian`, because it writes `N` wherever fewer than 75 percent of the reads agree, and more columns fall short of that share than Bayesian mode marks `N`. Ambiguity codes mask 666 fewer, because a conflicted column is written as an ambiguity letter instead of `N`. That row is a change of notation, not a gain. The run wrote 549 ambiguity letters, 182 `R`, 191 `Y`, and 176 among `M` (`A` or `C`), `W` (`A` or `T`), `K` (`G` or `T`), and `S` (`C` or `G`). The MAPQ row adds only 80, because only 401 of the file's 91,203 alignment records sit below MAPQ 20, as [Alignment Quality](../04-alignments/04-alignment-quality.md#what-filtering-changed) counts.

The settings behind every run are written down. Saving to a file or a bundle records them in the [provenance sidecar](../../GLOSSARY.md#provenance-sidecar), a small file named like the FASTA with `.lungfish-provenance.json` added and kept beside it, and a bundle carries the same record inside it, which the Inspector's **Provenance** tab shows when you select the bundle. Copying to the clipboard logs a summary on the Operations Panel row instead and shows it in an alert headed "Consensus Copied". The summary and the record both state two fixed policies, shown in the summary as `Low-depth policy: N` and `Reference-fill policy: never` and in the record as `lowDepthPolicy` and `referenceFillPolicy`. LGE never fills a thin position with the reference base, which would read as confirmation of the reference when it is really an absence of evidence. An `N` in the output never stands for the reference base. It marks a position that was too thin, too conflicted, or deleted.

The first line of the saved FASTA is its header. It lists the sample name and the contig name, followed by the word consensus. The HG002 example reads `>HG002.chr20.10.0-10.5Mb chr20_10.0-10.5Mb consensus`. A selected-region consensus adds the 1-based coordinates (the first base is 1) to the contig and the word selected, as in `chr20_10.0-10.5Mb:2001-3000 selected consensus`.

### The human mitochondrial consensus {#the-human-mitochondrion-a-sequence-worth-reading}

A diploid consensus such as HG002's chromosome 20 blends two chromosome copies, so it is good for learning the dials and poor for a deposit or a tree. The human mitochondrial genome is the opposite case. A person carries one mitochondrial sequence in hundreds of copies per cell, so its consensus is a real sequence.

The Long Reads and Assembly demo project holds HG002's Illumina mitochondrial reads, `HG002.chrM`, beside the `NC_012920.1` reference, the revised Cambridge Reference Sequence (rCRS) that [Nanopore Variant Calling](04-nanopore-variant-calling.md#why-you-would-do-this) introduces, but it holds inputs only. Map the reads with minimap2 and the **Short-read** preset, as [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md#map-the-hg002-reads-with-minimap2) shows, and 19,853 of the 19,916 reads land, at a mean depth of 295. The recorded mitochondrial consensus is 16,569 bases long, matching the reference. Its only `N` is at position 3107. The rCRS itself carries an `N` there as a placeholder that keeps the historical numbering, so no read has a base to offer.

The consensus differs from the rCRS at 13 positions, 263, 310, 456, 750, 1438, 4336, 4769, 6800, 8557, 8860, 15175, 15326, and 16304. Raising the depth floor to 20 or switching to `Simple` changes none of them, because every position is deep and unanimous. Twelve are the substitutions the nanopore reads also support in [Nanopore Variant Calling](04-nanopore-variant-calling.md#reading-the-results), including six that nearly every person's mitochondrial sequence shows against the rCRS and three markers of a [haplogroup](../../GLOSSARY.md#haplogroup), a branch of the human maternal family tree. The thirteenth, 310, sits in a run of C bases in the control region, about 1,100 bases of short repeats where short reads align least reliably, so look at it in the viewport before you rely on it. The consensus also settles the two nanopore `0/1` calls at 9028 and 14229, the VCF code for a [heterozygous](../../GLOSSARY.md#heterozygous) position, where it carries the reference base, as every Illumina read does.

## What good looks like

First, check the length. A whole-contig consensus should be exactly as long as the contig, 500,001 on this fixture, which the **Total length** line of `analyze composition` shows. A shorter sequence means the scope was `Selected region`.

Second, count the `N` characters against what you plan to do next. The fixture's 0.205 percent at the defaults and 1.129 percent at a depth floor of 20 bracket what the settings alone do to a well-covered sample. A share far above that points at the sequencing, not a slider.

Third, look at where the `N` characters sit. Scattered single `N` positions are ordinary noise. An unbroken run of hundreds is a stretch with no usable reads, and the coverage curve in the alignment viewport shows the same gap. No consensus setting fixes that.

Fourth, spot-check a position you already know. On this fixture it is 2,078, `G` in the reference and `A` in every read. On your own data, use any position with a variant call or a Sanger trace behind it. If it comes back as `N` or as the reference base, the filters are stricter than the data supports, and the depth floor is the first to loosen.

Fifth, read the recorded settings rather than your memory of the sliders, in the [provenance](../../GLOSSARY.md#provenance) record that [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) reads.

## On the command line

`lungfish-cli bam consensus` is the command the Operations Panel row runs, so the block below writes the same whole-contig consensus at the default settings. Type it into [Terminal](../../GLOSSARY.md#terminal) after the `PATH` step in [Finding the program](../appendices/cli-reference.md#finding-the-program), as [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block) explains, and run `lungfish-cli bam consensus --help` to list every flag. The last two lines use [`analyze composition`](../appendices/cli-reference.md#analyze-composition). For your own mapping, run `find "$PROJECT/Analyses" -name "*.bam"`, which lists every file inside the `Analyses` folder whose name ends in `.bam`, after the `PROJECT` line has run, and put the path under the result you opened in the `BAM` line. In your own mapping, the eight characters `A0C84843` are different.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Mapping and Variants (with results).lungfish"
BAM="$PROJECT/Analyses/minimap2-2026-09-25T00-00-00/GRCh38.chr20.10.0-10.5Mb.lungfishref/alignments/mapped/aln_A0C84843.bam"

# The whole slice at the Consensus tab's defaults, written as a FASTA with its record beside it.
lungfish-cli bam consensus \
  --alignment "$BAM" \
  --index "$BAM.bai" \
  --scope wholeContig \
  --region chr20_10.0-10.5Mb:1-500001 \
  --min-depth 8 --min-mapq 0 --min-baseq 0 \
  --exclude-flags 3332 \
  --caller-mode bayesian --use-ambiguity false \
  --name "HG002.chr20.10.0-10.5Mb chr20_10.0-10.5Mb consensus" \
  --output hg002-chr20-consensus.fasta

# Length and N count of that file, then the reference's length.
lungfish-cli analyze composition hg002-chr20-consensus.fasta
lungfish-cli analyze composition "$PROJECT/Practice Data/hg002-chr20/GRCh38.chr20.10.0-10.5Mb.fasta"
```

Pass `--min-depth` every time, because the command's own default is 1 read, not the tab's 8. `--exclude-flags 3332` leaves out unmapped, secondary, duplicate-marked, and supplementary records, as the default **Read Inclusion** toggles do, because 3332 is the sum of their four FLAG values, 4, 256, 1024, and 2048. The option `--use-ambiguity` takes `true` or `false`. The FASTA lands in the folder the Terminal window is sitting in, its [working directory](../../GLOSSARY.md#working-directory). An output ending in `.lungfishref` is written as a reference bundle instead. A consensus that is `N` at every position makes the command stop with [exit status](../../GLOSSARY.md#exit-status) 3, the number a command hands back when it ends, where 0 means success, and write nothing, unless you add `--allow-all-low-depth`.

## Next

Continue to [Importing Existing VCFs](06-importing-existing-vcfs.md) to read variant calls from an external pipeline, such as a benchmark, beside your own. For a consensus genome built end to end from reads with lineage calls attached, see [The Viral Recon Wizard](../04-alignments/05-viral-recon-wizard.md). For a mixed sample where one consensus would hide the mixture, see [Running Freyja](../06-classification/07-running-freyja.md).
