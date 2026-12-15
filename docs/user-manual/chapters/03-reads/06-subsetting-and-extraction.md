---
title: Subsetting and Extracting Reads
chapter_id: 03-reads/06-subsetting-and-extraction
audience: bench-scientist
prereqs: [03-reads/01-importing-fastq]
estimated_reading_min: 21
task: Cut a read bundle down to a smaller one, either by drawing a random sample or by keeping only the reads that match a name, a sequence motif, or an adapter.
tags: [reads, subsample, extract, motif, sequence-filter, virtual-bundle, export]
tools: [seqkit, bbduk, reformat]
parameters_refs: [fastq.subsample-by-proportion, fastq.subsample-by-count, fastq.extract-reads-by-id, fastq.extract-reads-by-motif, fastq.select-reads-by-sequence]
entry_points:
  - "Tools > Search & Subsetting > Subsample by Proportion…"
  - "Tools > Search & Subsetting > Subsample by Count…"
  - "Tools > Search & Subsetting > Extract Reads by ID…"
  - "Tools > Search & Subsetting > Extract Reads by Motif…"
  - "Tools > Search & Subsetting > Select Reads by Sequence…"
  - "File > Export > FASTQ…"
  - "CLI: lungfish-cli fastq subsample, search-text, search-motif, sequence-filter, export reads"
  - "CLI: lungfish-cli extract reads --by-id"
shots:
  - id: search-subsetting-menu
    caption: "The Tools > Search & Subsetting submenu, listing the five subsetting and extraction operations."
  - id: select-reads-by-sequence-pane
    caption: "The Select Reads by Sequence pane at its defaults, with Search End on 5' End, Min Overlap 16, Error Rate 0.15, Keep Matched Reads on, and Search Reverse Complement off under Primary settings."
  - id: subsample-by-count-pane
    caption: "The Subsample by Count pane for one selected bundle, with the Count field under Primary settings and, under Output, the line The result appears under the sample name in the sidebar in place of the Output Strategy picker."
illustrations: []
glossary_refs: [fastq, bundle, sidebar, provenance, adapter, barcode, depth, shotgun, reverse-complement, seqkit, bbduk, subsampling, virtual-bundle, materialization, sequence-motif, alu-element, read-identifier, regular-expression, required-setup-pack, mate, fasta, interleaved-fastq, primer, degenerate-base, iupac-ambiguity-code, insert-size, standard-error, terminal]
features_refs: [fastq.search-subset, export.fastq]
fixtures_refs: [hg002-chr20]
brand_reviewed: false
lead_approved: false
---

## What it is

A subset is a smaller set of reads taken from an existing bundle. Lungfish Genome Explorer (LGE) saves the result as a separate `.lungfishfastq` read bundle. A [bundle](../../GLOSSARY.md#bundle) is a folder LGE treats as one item, as [What bundle means](../01-foundations/06-the-lungfish-project.md#what-bundle-means) explains.

In this chapter we’ll make two kinds of subsets. One is a random sample. The other contains reads that match something you specify.

If you need a smaller set with a similar mix of reads, [subsampling](../../GLOSSARY.md#subsampling) draws reads at random. The mix can vary from one draw to the next. Subsample by Proportion keeps a fraction of the reads, and Subsample by Count keeps a fixed number.

If you want particular reads, look for something in their names or sequences. Every entry in a [FASTQ](../../GLOSSARY.md#fastq) file starts with a line beginning with `@` that gives the read’s name. Here’s a name line from the HG002 practice data.

```
@HISEQ1:93:H2YHMBCXX:1:1101:1457:14988
```

Three operations work on identity. Extract Reads by ID matches text against the name line. Extract Reads by Motif matches a short stretch of bases, called a [sequence motif](../../GLOSSARY.md#sequence-motif), against each read's own bases. Select Reads by Sequence matches an [adapter](../../GLOSSARY.md#adapter) or a [barcode](../../GLOSSARY.md#barcode), the short tag added during library preparation so pooled samples can be told apart. It allows some mismatches, looks only at one end of the read, and can keep either the reads that match or the reads that do not.

For a [primer](../../GLOSSARY.md#primer), the short DNA piece that starts copying in a PCR, use Extract Reads by Motif when it could sit anywhere in a read, because that searches the whole read for an exact copy. Use Select Reads by Sequence when it sits at the start or the end of a read, because that forgives a few mismatches and searches only that end.

| Operation | What you give it | What comes back |
|---|---|---|
| Subsample by Proportion | A fraction such as 0.1 | Roughly that share of the reads, drawn at random |
| Subsample by Count | A number of reads such as 10000 | That many reads, drawn at random |
| Extract Reads by ID | Text to find in the read's name line | The reads whose name line matched |
| Extract Reads by Motif | A short sequence of bases | The reads whose sequence contains it |
| Select Reads by Sequence | An adapter or barcode, plus how strictly to match | The reads that carry it, or the reads that do not |

If you want a smaller version of the same data, subsample. If you want a specific set of reads and you can describe them, extract or select.

## Why you would do this

Three situations account for most subsetting.

The first is testing. A full run can take hours to assemble or classify. Cutting it to ten thousand reads first tells you in minutes whether the pipeline runs and whether the output has the shape you expected.

The second is comparing samples. [Depth](../../GLOSSARY.md#depth) is the number of reads that cover a position. Some measures increase with depth even when the samples are otherwise similar. Subsample by Count can give two bundles the same number of stored reads. Their coverage can still differ.

The third is asking a direct question of the reads, such as whether the library picked up the primer we designed. The three extraction operations answer by handing you the matching reads.

You can read the examples below without opening LGE or downloading the data. We’ll use HG002 reads from a region of human chromosome 20. <a href="https://www.nist.gov/programs-projects/genome-bottle" target="_blank" rel="noopener noreferrer">Genome in a Bottle</a> provides benchmark variant calls for HG002 in defined regions. The practice bundle starts with 91,148 reads in 45,574 pairs, and the reads are up to 250 bases long. Their name lines give two instrument identifiers, `HISEQ1` and `D00360`, which the Extract Reads by ID example uses. Being human, the reads are full of [Alu elements](../../GLOSSARY.md#alu-element), the most abundant repeat in the human genome, which gives Extract Reads by Motif a genuine target. And a small number of reads run into the sequencing adapter. That happens when a DNA fragment is shorter than 250 bases, so the instrument reads past its end and into the adapter attached during library preparation.

LGE displays the read count the same way in an already-open human result and a separate, already-open SARS-CoV-2 result. The provenance record identifies the source of the result.

## Before you start

You need a project open, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows.

Open the Human Reads demo project with **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. For the exercise, use the `HG002.chr20.10.0-10.5Mb` bundle already under `Imports/` in the demo. If you want to repeat the import, the demo also contains the original FASTQ pair under `Practice Data/hg002-chr20/`.

You can also download `HG002.chr20.10.0-10.5Mb_R1.fastq.gz` and `HG002.chr20.10.0-10.5Mb_R2.fastq.gz` from the [hg002-chr20 fixture folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.39/docs/user-manual/fixtures/hg002-chr20), as [Practice data for this manual](../01-foundations/06-the-lungfish-project.md#practice-data-for-this-manual) explains.

If you start with the two FASTQ files, follow [Importing Sequencing Reads](01-importing-fastq.md) to import them into one bundle. The result, `HG002.chr20.10.0-10.5Mb`, holds 91,148 reads. The counts shown here came from running the commands on the file in that bundle. The Tools menu gives the same counts for this example. On a paired bundle every operation keeps or drops the two [mates](../../GLOSSARY.md#mate) of a pair together, the two reads taken from opposite ends of one DNA fragment, so each count is even.

These operations use seqkit, reformat, and bbduk. Each arrives with the [Required Setup pack](../../GLOSSARY.md#required-setup-pack), which the Welcome window offers to install the first time you open LGE.

A result made from one sample is a new read bundle nested under that sample in the sidebar, as [Where results land](../01-foundations/06-the-lungfish-project.md#where-results-land) describes. For the HG002 exercise, expand `HG002.chr20.10.0-10.5Mb` and look for the row Subsample 10000 reads beneath it. The bundle's name on disk is `subsampleCount.lungfishfastq`, in the `derivatives` folder inside `HG002.chr20.10.0-10.5Mb.lungfishfastq`, and a second run on the same sample takes `subsampleCount-2.lungfishfastq`. A result made from several samples at once stays under `Analyses/`, as do the results of Decontamination, Read Processing, Translate, and the classifiers. Results made before this change stay where they were made.

## Procedure

All five operations work the same way. Select the read bundle in the [sidebar](../../GLOSSARY.md#sidebar), choose the operation from the **Tools > Search & Subsetting** submenu, fill in its fields, and click **Run**. The dialog follows the layout [Operation dialogs](../01-foundations/06-the-lungfish-project.md#operation-dialogs) describes. The readiness line is the small line of text at the lower left of the dialog, on the same row as **Cancel** and **Run**, and it says what the run still needs before it can start.

<!-- SHOT: search-subsetting-menu -->

For this exercise, take 10,000 reads from the HG002 bundle. That’s 5,000 read pairs.

1. Under `Imports/` in the sidebar, select `HG002.chr20.10.0-10.5Mb`.
2. Choose **Tools > Search & Subsetting > Subsample by Count…** from the menu bar.
3. Under **Primary settings**, enter `10000` in **Count**. When the field is blank or the count is invalid, **Run** is disabled and the readiness line reads “Enter a positive read count.”
4. Read the line under Output. With one bundle selected, the pane shows "The result appears under HG002.chr20.10.0-10.5Mb in the sidebar." in place of the Output Strategy picker.
5. Click **Run**.

<!-- SHOT: subsample-by-count-pane -->

Watch the run in the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel), which opens with **Operations > Show Operations Panel** (Cmd-Shift-P). The new bundle appears under the sample in the sidebar when the run finishes.

The other four operations follow the same five steps with different fields in step 3. Extract Reads by ID takes a **Query**, a **Field** choice, and a switch for pattern matching. Extract Reads by Motif takes a **Pattern** and the same switch. Subsample by Proportion takes a **Proportion** between 0 and 1. Select Reads by Sequence takes a sequence and five more controls, which the Settings below explain.

<!-- SHOT: select-reads-by-sequence-pane -->

## Settings

**Output Strategy.** Chooses how the results of several selected bundles are filed, offering Per Input and Grouped Result. It shows when you select more than one bundle, and when the input is a FASTA file, because the result of a single read bundle nests under it and the pane says so instead. The default is Per Input, which files each bundle's result as a bundle of its own and is right for most runs. Choose Grouped Result to keep a batch together in one new folder under `Analyses/`, where each selected bundle still runs its own command and gets a sub-folder named for it, with `-2` added when two bundles share a name. This setting has no command-line flag.

### Subsample by Proportion

**Proportion.** The share of reads to keep, so 0.1 keeps roughly one read in ten. The field starts empty and accepts a fraction above 0 and up to 1, and **Run** stays disabled with "Enter a proportion between 0 and 1." until you supply one. Use it when you want each library cut by the same factor, so a library that started twice as deep as another ends up twice as deep. On the command line this is `--proportion`.

The operation decides pair by pair whether to keep each one, so the count is close to the fraction rather than exactly on it. A tenth of 91,148 reads is about 9,115 reads, and three runs at 0.1 on the fixture returned 9,152, 9,240, and 9,304 reads. Each run draws a fresh random sample, which is why the counts differ.

### Subsample by Count

**Count.** The number of reads to keep. The field starts empty and accepts a whole number above 0, showing "Enter a positive read count." until you enter one. Use it when you want two or more libraries cut to the same depth so a comparison between them is not decided by which one was sequenced harder. On the command line this is `--count`.

Count is exact. Asking for 10,000 reads from the fixture returned exactly 10,000 reads, which is 5,000 read pairs. On a paired bundle an odd count is rounded down to keep whole pairs, so asking for 10,001 reads also returns 10,000 reads. If the bundle holds fewer reads than you asked for, you get all of them rather than an error.

Both subsample operations draw a new random sample every run and write the random seed they used, the number that fixes which reads are drawn, into the result's provenance record. The window has no seed field, so to repeat a draw exactly, pass that seed to `--seed` on the command line.

### Extract Reads by ID

**Query.** The text matched against each read's name line, which carries the [read identifier](../../GLOSSARY.md#read-identifier). Reads whose chosen field matches are written out. The field starts empty, with "Enter a read ID or search pattern." shown until you fill it. Set it to one exact read name to pull out a single read, or, with **Use Regular Expression** on, to the instrument name, run, or lane that marks the reads you want. On the command line this is `--query`.

The window takes one name or one pattern. A list of many names needs the command line, which [the last paragraphs of On the command line](#on-the-command-line) show.

A plain query must match the whole identifier, not a piece of it. Searching the fixture for `HISEQ1` with **Use Regular Expression** off returns zero reads, even though 21,244 reads have identifiers that begin with `HISEQ1`, because no read is named exactly `HISEQ1`. Searching for the complete identifier `HISEQ1:93:H2YHMBCXX:1:1101:1457:14988` returns two reads, the pair that shares that name. The first colon-separated field of an Illumina identifier is the instrument name, so a search for `HISEQ1` is a search for one instrument's reads.

**Field.** Chooses which part of the name line is searched, offering ID and Description. The default is ID, the first word after the `@`, because that is where the identifier lives. Choose Description to search the whole name line, the identifier plus any free text after the first space, such as `1:N:0:ATCACG`, which records which read of the pair this is and the sample's index sequence. A plain query must then equal the entire line, so turn on **Use Regular Expression** to find a label inside it. On the command line this is `--field`, which takes `id` or `description`.

The HG002 slice has no description, so either field gives the same answer on it. Leave this on ID unless your headers show a description.

**Use Regular Expression.** Treats the query as a pattern rather than as literal text, which lets it match part of an identifier or several identifiers at once. It is off by default, so a query is an exact whole-identifier match until you turn this on. Turn it on whenever you are matching a prefix, a lane, or anything short of a complete read name. On the command line this is `--regex`.

A [regular expression](../../GLOSSARY.md#regular-expression) is a small pattern language, but plain text with this switch on already means "contains this anywhere". Searching the fixture for `HISEQ1` with it on returns all 21,244 reads from that instrument. The characters `. * + ? [ ] ( ) { } ^ $ | \` become pattern instructions once the switch is on, so a period, for instance, comes to mean any single character.

### Extract Reads by Motif

**Pattern.** The sequence motif searched for inside each read's bases, and reads containing it are written out. The field starts empty and shows "Enter a motif or search pattern." until filled. Set it to a primer's sequence, a restriction site, a repeat, or any short sequence whose presence in a read is what you want to test. On the command line this is `--pattern`.

LGE sets no length limit on a pattern, and the window only checks that the field is not empty. A pattern longer than the reads cannot match any of them. A very short one matches by chance in many reads, as a short overlap does under Select Reads by Sequence below, so give the whole primer.

This operation searches both strands. A read carrying the [reverse complement](../../GLOSSARY.md#reverse-complement) of your pattern, the same sequence read backwards on the opposite strand, matches just as a read carrying the pattern itself does. Searching the fixture for the 26-base Alu motif `GCCTCCCAAAGTGCTGGGATTACAGG` returned 1,780 reads, which is 890 read pairs. Of those, 528 reads carry the motif as written, 539 reads carry its reverse complement, and the other 713 reads are mates kept with them, so 528 + 539 + 713 = 1,780. The mates come along because a motif belongs to the DNA fragment rather than to one read, so when either mate carries it LGE writes both. That near-even split is expected on [shotgun](../../GLOSSARY.md#shotgun) data, a library made by breaking DNA at random, where a fragment is equally likely to be read from either end.

**Use Regular Expression.** Treats the pattern as an expression rather than as a literal run of bases, so it can allow more than one base at a position. It is off by default, and with it off the pattern must appear letter for letter. Turn it on when the motif has a [degenerate base](../../GLOSSARY.md#degenerate-base), a position where the base varies. On the command line this is `--regex`.

A primer is often written with an [IUPAC ambiguity code](../../GLOSSARY.md#iupac-ambiguity-code) at such a position, a single letter for two or more bases, where `R` means A or G and `N` means any base. Square brackets are the piece of pattern syntax worth learning here. Writing `GCCTCCCAAAGTGCTGGGATTACAG[GA]` means "G or A in the final position". That pattern returned 1,936 reads from the fixture against the literal pattern's 1,780 reads, picking up 78 more read pairs whose Alu copy differs at that base. The search does not read letter codes, so an `R` is matched as the letter `R`. Write `[AG]` for `R` and `[ACGT]` for `N`, and turn the switch on.

### Select Reads by Sequence

This operation exists because the other two searches match exactly and biology rarely does. It allows a stated fraction of the matched bases to be wrong, looks at one end of the read, and returns either the reads that matched or the reads that did not, which suits an adapter or a barcode. It runs [bbduk](../../GLOSSARY.md#bbduk), which is why the settings below behave as they do.

**Sequence or FASTA Path.** What the reads are matched against. Type a run of bases to match that one sequence, or give the full path to a [FASTA](../../GLOSSARY.md#fasta) file, a plain text file of named sequences without quality scores, to match any sequence in it. To get a file's full path, select it in the Finder, hold Option, and choose Copy as Pathname from the Edit menu. LGE treats the text as a path when it contains a slash or ends in `.fa`, `.fasta`, `.fna`, or `.fas`, so a typed sequence is never mistaken for a file. The field starts empty and shows "Enter a literal sequence or FASTA path." until filled. Use a file when you are screening against a set of adapters or barcodes. On the command line these are two options, `--sequence` and `--fasta-path`.

**Search End.** Chooses which end of the read is searched, offering 5' End and 3' End, and only the first or last three times Min Overlap bases of that end are looked at, which is 48 bases at the default overlap of 16. It defaults to 5' End, the first bases of the read as it appears in the file, which is where a barcode sits. Choose 3' End for a read-through adapter, the usual case, since an adapter shows up at the far end of a read when the fragment was shorter than the read. On the command line this is `--search-end`, where `left` is the 5' end and `right` is the 3' end.

**Min Overlap.** The number of consecutive bases of your sequence that must line up inside a read, allowing the differences Error Rate permits, before the read counts as a hit. It defaults to 16 bases in the window, long enough that a match means something on 250-base reads. Lower it only when you expect a short adapter remnant. On the command line this is `--min-overlap`, which defaults to 8 bases rather than 16.

The gap between 16 and 8 bases matters more than it sounds. Searching the fixture for the Illumina TruSeq adapter `AGATCGGAAGAGCACACGTC` at the 3' end matched 518 reads at an overlap of 16 bases, 40,456 reads at 12, and 89,592 reads at 8. An 8-base match turns up by chance in almost any 250-base read, so a result that keeps most of your reads means the overlap is too low, not that the library is contaminated.

**Error Rate.** The fraction of the matched bases allowed to differ, which lets a real adapter with a sequencing error in it still match. It defaults to 0.15 in the window. LGE multiplies it by Min Overlap and rounds to the nearest whole number of differences, counting a substituted, missing, or extra base as one and never allowing fewer than one, so 16 times 0.15 allows two differences. Lower it when false matches are the worry. On the command line this is `--error-rate`, which defaults to 0.1.

bbduk accepts at most two differences, so Min Overlap times Error Rate must stay below 2.5. Raise Min Overlap only together with a lower Error Rate. The table works the rule out for four pairs of values.

| Min Overlap | Error Rate | Product | Differences allowed | What happens |
|---|---|---|---|---|
| 8 | 0.1 | 0.8 | 1 | Runs, the command-line defaults |
| 16 | 0.15 | 2.4 | 2 | Runs, the window defaults |
| 24 | 0.1 | 2.4 | 2 | Runs |
| 18 | 0.15 | 2.7 | 3 | Stops with an error before it writes anything |

The last row is a known defect listed in [Known defects in this release](../appendices/troubleshooting.md#defect-select-reads-edit-distance).

**Keep Matched Reads.** Decides which half of the split you get back. It starts on in the window, so the operation keeps the reads that carry the sequence. Turn it off to keep the reads without the sequence, which is what you want when you are using an adapter to remove reads rather than to find them. On the command line this is `--keep-matched`, which is off unless you type it, so a command meant to reproduce a window run has to include it.

The two halves add up, which makes a useful check. On the fixture, keeping matched reads returned 518 reads, turning the switch off returned 90,630 reads, and the two sum to 91,148 reads.

**Search Reverse Complement.** Asks for the reverse complement of your sequence to be searched as well. It is off by default, and you can leave it there, because the search already covers both strands, so on the fixture the adapter search returned the same 518 reads with the switch on or off. The switch changes nothing, a known defect listed in [Known defects in this release](../appendices/troubleshooting.md#defect-search-reverse-complement). On the command line this is `--search-rc`.

## Reading the results

Select the result bundle in the sidebar to see its FASTQ summary. The parent bundle is the input the subset came from, and a result of one sample sits beneath that sample in the sidebar. Compare **Reads** on the two bundles to see how many reads the result kept. [Quality Control for Reads](03-quality-control.md#reading-the-results) explains the other cards.

The human HG002 bundle starts with 91,148 reads. The table gives the recorded result counts and the share of those input reads each result kept.

| Operation and setting | Reads out | Share of the input |
|---|---|---|
| Subsample by Proportion, 0.1 | 9,152 to 9,304 across three runs | about 10% |
| Subsample by Count, 10000 | 10,000 | 11.0% |
| Extract Reads by ID, `HISEQ1` with the regex switch on | 21,244 | 23.3% |
| Extract Reads by Motif, the 26-base Alu motif | 1,780 | 2.0% |
| Select Reads by Sequence, TruSeq adapter at the 3' end | 518 | 0.6% |

The first two rows are requests, and they say only that the sampler did what it was told. The last three are findings about the data. The third says 21,244 reads, 10,622 read pairs, came off the `HISEQ1` instrument and the remaining 69,904 reads came off `D00360`. The fourth counts whole pairs, and the 1,067 reads that carry the motif themselves make about one read in eighty-five carrying this stretch of an Alu element, which fits a human shotgun library. The fifth says about half of one percent of pairs, 259 of 45,574 read pairs, had a read that ran into the adapter. A read reaches the adapter only when its DNA fragment, the [insert](../../GLOSSARY.md#insert-size), is shorter than the read, so the same library shows a larger share with long reads than with short ones. A small share fits fragments that mostly run longer than the reads. A figure in the tens of percent would mean much of the library was shorter than the read length, and the thing to check then is the fragment size the library was built to.

### What a virtual bundle stores {#virtual-bundles}

The results made with **Tools > Search & Subsetting** in this chapter each store a compressed FASTQ of the selected reads. Those reads travel with a copy of the bundle. A result of one sample is nested inside that sample's bundle, in its `derivatives` folder.

A [virtual bundle](../../GLOSSARY.md#virtual-bundle) refers to reads stored in a source bundle. [Demultiplexing by Barcode](09-demultiplexing-barcodes.md) describes one example. Its manifest names the parent bundle and the original bundle that holds the reads. The file `read-ids.txt` identifies which reads belong to the result, including the mates of retained pairs. LGE uses `preview.fastq` to display a preview of about 1,000 reads or fewer. If **Show in Finder** reveals only `preview.fastq` among its FASTQ files, the file holds just the preview. The **Reads** card uses the count stored in the manifest for the full result.

The virtual bundle takes up space for the read list, preview, and supporting files. The full read data stay in the source bundle. A virtual bundle copied to another computer still depends on that source, unless you use one of the two commands described after the next paragraph.

When a later step needs the actual reads, LGE performs [materialization](../../GLOSSARY.md#materialization). It rebuilds the full reads from the parent as the first step of that job and clears them away at the end. The rebuilt reads sit in the project's own temporary folder while the job runs. LGE does not state how much space that takes, and for a large run it can be many gigabytes, so leave free disk space. A virtual bundle can be selected for mapping or classification exactly like any other, and the rebuild happens without a command from you.

**Save Independent Copy and Materialize in Place.** Right-click a derived bundle in the sidebar to see both commands. **Save Independent Copy…** is offered on any derived bundle that has reads of its own to copy. It asks for a folder and a name and writes a full bundle that reads with its source, the project, and the run all gone. The copy records each reads file with a checksum, and its own provenance record names the source. **Materialize in Place** is offered on a virtual bundle only. It rebuilds the reads and stores them in the bundle itself, so the bundle no longer needs its source. Neither command replaces anything. A copy to a name that already exists is refused, and a run that fails leaves the virtual bundle as it was. A group of barcodes holds no reads of its own, and a bundle that holds reads of several types is not supported yet, so copy one barcode at a time and use **Export as FASTQ…** for the second. If the source of a barcode has been replaced since the run, both commands refuse with the sentence quoted in [Demultiplexing by Barcode](09-demultiplexing-barcodes.md).

In the Inspector, a bundle that holds its reads shows a **Reads** row reading Stored here, and a virtual bundle shows a **Reads from** row that names the sample it uses.

### Exporting reads as a FASTQ file

To get the reads of any bundle as an ordinary FASTQ file, for a program outside LGE or for a colleague, select the bundle and choose **File > Export > FASTQ…**, or right-click it in the sidebar and choose **Export as FASTQ…**. With one bundle selected a save panel asks for the file name, and with several a folder panel asks where to put one file per bundle. A bundle that sits inside another, under its `derivatives` or `demux` folder, is named for the sample or run that holds it, so the amplicon child of sample S1 is exported as `S1-amplicon-cap-n1000.fastq.gz`, barcode01 of run RunA as `RunA-barcode01.fastq.gz`, and the nested result of a count subsample of sample S1 as `S1-subsampleCount.fastq.gz`. Other bundles keep their own names. A name that is still repeated in the batch gets `-2`, `-3`, and so on before the extension, in the order you selected the bundles. If a file of a target name is already in the folder, one question titled Replace Existing Files? asks first. **Replace** overwrites those files, **Keep Both** saves the new files with a number added to the name, and **Cancel** starts no export. Neither panel has settings. Each bundle gets its own row in the Operations Panel, where LGE calls its own command-line tool as `lungfish-cli fastq export reads`, as [On the command line](#on-the-command-line) explains, and cancelling a row stops the rest of the batch. LGE rebuilds the full reads of a virtual bundle on the way out, so it exports every read it names, not just the preview. When the batch ends, an alert names the file, or says how many files were exported when there were several.

A bundle always exports as one file, a copy of the bundle's own FASTQ file. A paired bundle imported through the app holds one [interleaved FASTQ](../../GLOSSARY.md#interleaved-fastq) file, so it exports as one interleaved file with the two mates of each pair side by side. The save panel suggests the bundle's own file name, so the fixture bundle is offered as `HG002.chr20.10.0-10.5Mb.fastq.gz`, gzip-compressed because the bundle's file is. A virtual bundle is offered as `.fastq.gz`, and a bundle that holds R1 and R2 as two files is joined end to end into one file that is not interleaved. For separate R1 and R2 files, split an interleaved export with `lungfish-cli fastq deinterleave`, which [Read Processing](08-read-processing.md#on-the-command-line) shows.

## What good looks like

Four checks catch nearly every subsetting mistake.

Check the read count against what you asked for. A count subsample should return exactly your number of reads, or every read if the input held fewer. A proportion subsample lands near your fraction rather than on it, within about one percent of the input on a file this size.

Check that a subsample kept the shape of the original. The fixture's reads are 76.7 percent `D00360` and 23.3 percent `HISEQ1`, and one 0.1 subsample came back 76.4 percent and 23.6 percent. The quality and length cards should track the parent's just as closely.

Check that an extraction returned a plausible number. Zero reads usually means the match was stricter than you intended, most often an Extract Reads by ID query that needed **Use Regular Expression** turned on. Nearly all the reads usually means the opposite, most often a Min Overlap low enough to match by chance.

Check the search before trusting an absence. Finding no reads with your primer is evidence the primer is absent only if the search would have found it. Run the same search first for something you know is present, a positive control. On human data the Alu motif in this chapter serves, since a human shotgun library should return a steady share of its reads, which was 1,780 of 91,148 reads, about 2 percent, on this fixture. If the Alu search also comes back empty, the problem is the search, not your primer. Extract Reads by Motif demands a letter-for-letter match, so a single sequencing error hides a read from it. Prefer Select Reads by Sequence, which allows some mismatches, when a negative result would change your conclusion.

The new bundle’s [provenance](../../GLOSSARY.md#provenance) records which input and settings produced the subset. A subsampling record includes the random seed, the number used to initialize the sampling. [Provenance and Reproducibility](../01-foundations/08-provenance-and-reproducibility.md#reading-the-results) shows where to find the record.

## On the command line

This section is optional, so skip it if you never open [Terminal](../../GLOSSARY.md#terminal), the macOS application where you type commands. A run from the Tools menu calls LGE's own command-line tool, `lungfish-cli`, and the commands below are that tool typed by hand. [Finding the program](../appendices/cli-reference.md#finding-the-program) shows where it lives, and [Before you type anything](../appendices/cli-reference.md#before-you-type-anything) shows how to point Terminal at a folder.

The block follows [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block), which also explains the backslash at the end of a line, and [Read processing](../appendices/cli-reference.md#read-processing) in the CLI Reference lists every flag. Right-clicking a row in the Operations Panel and choosing **Copy CLI Command** copies the exact command of a window run. The commands read the FASTQ file inside the Human Reads demo project's bundle, so they reproduce the counts above, and each writes its output file into the folder Terminal is in.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/Human Reads.lungfish"
READS="$PROJECT/Imports/HG002.chr20.10.0-10.5Mb.lungfishfastq/HG002.chr20.10.0-10.5Mb.fastq.gz"

# Subsample a fraction, then a fixed count. --seed repeats an earlier draw.
lungfish-cli fastq subsample "$READS" \
  --proportion 0.1 --seed 1 --output subset-10pct.fastq
lungfish-cli fastq subsample "$READS" \
  --count 10000 --output subset-10k.fastq

# Extract by name line. Without --regex the query must match the whole identifier.
lungfish-cli fastq search-text "$READS" \
  --query HISEQ1 --regex --output hiseq-reads.fastq

# Extract by sequence motif. Both strands are searched.
lungfish-cli fastq search-motif "$READS" \
  --pattern GCCTCCCAAAGTGCTGGGATTACAGG --output alu-reads.fastq

# Select by adapter presence, at the window's defaults rather than the command line's.
lungfish-cli fastq sequence-filter "$READS" \
  --sequence AGATCGGAAGAGCACACGTC \
  --search-end right --min-overlap 16 --error-rate 0.15 --keep-matched \
  --output adapter-reads.fastq

# Extract the reads named in a file.
printf '%s\n' 'HISEQ1:93:H2YHMBCXX:1:1101:1457:14988' > names.txt
lungfish-cli extract reads --by-id \
  --ids names.txt --source "$READS" \
  --output pulled-by-name.fastq
```

Each `fastq` command reads the pairing the bundle records and keeps mates together, as the window does. `--pairing` overrides that choice, taking `interleaved`, `single`, or `auto`, the default, which reads the bundle's record first and then the read names. A bundle that mixes merged reads with the pairs that did not merge, such as a result of Merge Overlapping Pairs, needs care. The two search commands match reads by name, so on such a file they still return both mates of a matching pair and a matching merged read on its own. The filters and `subsample` treat every record as a single read and say so on [standard error](../../GLOSSARY.md#standard-error), the error messages Terminal shows in its window.

Four defaults of `sequence-filter` differ from the window and change the result, which is why the `sequence-filter` command states every setting. `--search-end` defaults to `both`, an option the window does not offer, `--min-overlap` defaults to 8 bases instead of 16, `--error-rate` defaults to 0.1 instead of 0.15, and `--keep-matched` is off unless you type it, the opposite of the window.

The last command pulls reads from a list of names, which the window cannot do. `--ids` names a plain text file with one read name on each line. Write each name as the first word of the read's name line, the part before the first space, without the `@`. Spaces around a name and blank lines are ignored, and a repeated name counts once. Names are compared whole and nothing is stripped, so a `/1` or `/2` ending counts only when it is part of that first word. Illumina names like the fixture's have none, so both mates share one name and one line pulls the pair. If your name lines end in `/1` and `/2`, list both forms.

`--source` names the file to search, and an imported bundle holds one interleaved file, which is why the block gives `$READS`. The output is `pulled-by-name.fastq.gz`, because this command always ends the name in `.fastq.gz`. For a pair kept as two files, give each its own `--source`. Every file is searched for every name, so the output comes as `_R1` and `_R2` files, and `--bundle` moves them into one `.lungfishfastq` bundle that mapping, classification, and assembly read as a pair.

The five operations of this chapter read one file, so they refuse that two-file bundle, in the window and on the command line, and run nothing. An app import does not make one, because it stores a pair as one interleaved file, and its **Pairing** row in the Inspector's **Ingestion** group reads Interleaved, as [Importing Sequencing Reads](01-importing-fastq.md#reading-the-results) shows. To check any bundle, choose **Show in Finder** on it in the sidebar and count its FASTQ files. To use a two-file bundle here, join the pair into one [interleaved FASTQ](../../GLOSSARY.md#interleaved-fastq) file, where the two mates of each fragment sit next to each other, with `lungfish-cli fastq interleave`, as [Read Processing](08-read-processing.md#on-the-command-line) shows. It leaves one plain FASTQ file at the path you gave `--output`, not a bundle, and adds nothing to the sidebar. Use that file in place of `$READS`, or import it as a single FASTQ file by following [Importing Sequencing Reads](01-importing-fastq.md) to get a bundle you can select.

## Next

Continue to [Oxford Nanopore Runs](07-ont-runs.md) for importing a nanopore run. To align a subset you made here, select it in [Mapping Reads to a Reference](../04-alignments/01-mapping-reads-to-a-reference.md) as you would any other bundle. The steps of [the order of read preparation](01-importing-fastq.md#the-order-of-read-preparation) are now all covered, and the remaining chapters of the part handle nanopore runs, reshaping reads, and [demultiplexing by barcode](09-demultiplexing-barcodes.md).
