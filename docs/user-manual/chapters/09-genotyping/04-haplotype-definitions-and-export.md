---
title: Exporting Genotypes
chapter_id: 09-genotyping/04-haplotype-definitions-and-export
audience: analyst
prereqs: [09-genotyping/03-reading-the-genotype-comparison]
estimated_reading_min: 9
task: Export a genotype result as a one-way Excel report, a CSV or TSV table, or a set of LabKey-ready CSV files, and know what each export records.
tags: [genotyping, mhc, export, xlsx, labkey, macaque]
tools: []
parameters_refs: [genotype.export]
entry_points:
  - "Inspector > Bundle tab > Excel > Export to Excel…"
  - "CLI: lungfish-cli genotype export"
  - "CLI: lungfish-cli genotype export-xlsx"
  - "CLI: lungfish-cli genotype export-pivot-xlsx"
  - "CLI: lungfish-cli genotype export-labkey"
  - "CLI: lungfish-cli genotype export-manual-definitions"
  - "CLI: lungfish-cli haplotypes export"
shots:
  - id: genotype-inspector-export
    caption: "The Excel section of the Inspector's Bundle tab on a genotype result, holding the Export to Excel… button."
  - id: genotype-export-save-panel
    caption: "The Export Genotype View save panel, proposing a file name that begins with the result name and the word genotype, followed by a timestamp the field is too narrow to show."
  - id: genotype-pivot-workbook
    caption: "The Genotype Matrix - Filtered worksheet of an exported report open in a spreadsheet application, with allele targets down the rows, one column per sample, and the Evidence (display / raw support) column at the right."
illustrations: []
glossary_refs: [allele-target, audit-log, bundle, checksum, genotype-matrix, genotype-result-bundle, haplotype, inspector, labkey, long-format, provenance, required-setup-pack, smart-cohort]
features_refs: [viewport.genotype-matrix, genotype.export, genotype.smart-cohorts, genotype.haplotype-definitions]
fixtures_refs: [mhc-simulated]
brand_reviewed: false
lead_approved: false
---

## What it is

Lungfish Genome Explorer (LGE) keeps a genotype result as a `.lungfishgenotype` [bundle](../../GLOSSARY.md#bundle), a folder LGE treats as one item. The CSV tables and workbook already in the bundle record the original run. An export writes the result as it stands when you export it, in a format you can open outside LGE. Depending on the format, the export can include comments, review marks, or corrections. There are three kinds of export.

An Excel report is a snapshot of the result at export time. Edits you make in Excel stay in that workbook. When you change the result in LGE, export it again to get an updated workbook.

A CSV or TSV export is a plain-text table with one row per sample. CSV separates columns with commas and TSV separates them with tabs. The table usually has two columns per locus. For a full-length ONT result without haplotype calls, each locus gets enough allele columns for the sample with the most reported alleles at that locus. Both come from the command line only, which means typing a command into [Terminal](../../GLOSSARY.md#terminal), as [Before you type anything](../appendices/cli-reference.md#before-you-type-anything) explains.

The [LabKey](../../GLOSSARY.md#labkey) export writes files for a laboratory data management platform. It uses [long-format](../../GLOSSARY.md#long-format) tables. For example, in the allele counts file, each row gives one sample's read count for one allele target. The export runs only from the command line and saves the files locally for you to import into LabKey.

If the result has haplotype calls, all three exports report the same effective calls, including any analyst corrections. They differ in which counts, notes, review marks, and filters they include.

| Export | Calls | Read counts | Notes | Review marks | Window filters |
| --- | --- | --- | --- | --- | --- |
| Excel report | Yes | Yes | Yes | Yes | Filtered worksheet only |
| CSV or TSV table | Yes | No | No | No | No |
| LabKey files | Yes | Yes | Audit log and overrides | Audit log | No |

The [genotype matrix](../../GLOSSARY.md#genotype-matrix) lists allele targets in rows and samples in columns. [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md) shows how to read it and add annotations. A haplotype definition set lists named haplotypes and the alleles that mark them. LGE manages those sets separately in the MHC Haplotype Definitions window, described in [Where haplotype definitions come from](02-running-genotyping.md#where-haplotype-definitions-come-from). See [Import and export haplotype definitions](#keep-haplotype-definitions-in-step) for how to import and export a set.

## Why you would do this

A colony manager may need the calls for breeding records. A collaborator may need a table for a paper, and a lab database needs files it can import. The export gives each of them a copy of the reviewed result.

An Excel report records the filter settings at export time. LGE saves a receipt and a capture folder alongside the workbook. The receipt records how LGE made the workbook. The capture folder contains a snapshot of the result and the files needed to rebuild the workbook later.

## Before you start

Open a project with a finished genotype result, as [The Lungfish Genome Explorer Project](../01-foundations/06-the-lungfish-project.md#procedure) shows. The result used here is `simulated-mhc`, which you make in [Running Amplicon MHC Genotyping](02-running-genotyping.md). Open the MHC Genotyping demo project from **Help > Demo Projects…**, as [Demo projects](../01-foundations/06-the-lungfish-project.md#demo-projects) explains. The demo already contains the reads and allele library. If you haven’t made `simulated-mhc` yet, run that chapter’s procedure before exporting it here.

The result shows two simulated samples with reads assigned to three allele targets at MHC-G, MHC-DRB, and MHC-DPA1. It also shows MCM haplotype calls for three regions. The reads were generated for this practice exercise. The result reports 120, 80, and 4 supporting reads for sample A on those targets in order, and 12, 60, and 100 for sample B. The files come from the [mhc-simulated folder](https://github.com/dhoconno/lungfish-genome-explorer/tree/v2026.9.53/docs/user-manual/fixtures/mhc-simulated) of practice data, called a [fixture](../../GLOSSARY.md#fixture), as [Fixture files](../01-foundations/06-the-lungfish-project.md#fixture-files) explains.

This exercise exports an Excel workbook from LGE. Excel or Numbers can open the workbook. The command-line section uses the same genotype result to show CSV, TSV, and LabKey exports.

The app writes Excel workbooks with openpyxl, part of the [Required Setup pack](../../GLOSSARY.md#required-setup-pack) that the Welcome window offers on first launch. To check whether it’s installed, choose **Tools > Plugin Manager…**. The Third-Party Tools card shows **Install** until the pack is installed.

## Procedure

### Finish your review in the window

Open the result and make every review change you want the report to carry. Comments, false-positive and false-negative marks, colors, and haplotype corrections all live in the window, as [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md#procedure) describes.

### Set filters for the Filtered worksheet {#set-the-view-you-want-in-the-filtered-worksheet}

The Genotype Matrix - Filtered worksheet holds only what the window shows when you export. Set the filters now, and hide rows or columns with the **Rows…** and **Columns…** menus that [Settings](03-reading-the-genotype-comparison.md#settings) describes. On the demo result, set **Min reads** to 50 in the **Genotype Display** section of the Inspector's View tab. That hides sample A's 4 reads at MHC-DPA1 and sample B's 12 reads at MHC-G.

### Choose Export to Excel

Open the [Inspector](../../GLOSSARY.md#inspector)'s Bundle tab, the first of its five tabs, find its **Excel** section, which starts expanded, and click **Export to Excel…**.

<!-- SHOT: genotype-inspector-export -->

LGE captures the result and the view at this moment. Filter changes you make after clicking do not reach this export.

### Save the Excel workbook {#name-the-file-and-save-it}

A save panel titled Export Genotype View opens. It proposes a name built from the result name, the word `genotype`, and a timestamp, so repeated exports never overwrite each other. Choose a folder and click **Export**.

<!-- SHOT: genotype-export-save-panel -->

While LGE writes the file, the Excel section reads "Exporting workbook…", and the [Operations Panel](../01-foundations/06-the-lungfish-project.md#the-operations-panel) row **Export Genotype Workbook** reads Exported when it ends. A failed export shows its error in red under the button, and the file is not written. Two likely errors are annotations still saving, which means wait and export again, and haplotype assignments not saved, which means use **Retry** or **Reload** on the **Haplotype Assignments** card of [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md#read-one-samples-evidence) first.

### Open the report

Open the saved `.xlsx` in Excel or Numbers. [Reading the results](#reading-the-results) reads it.

<!-- SHOT: genotype-pivot-workbook -->

### Import and export haplotype definitions {#keep-haplotype-definitions-in-step}

1. Choose **Tools > Genotyping > MHC Haplotype Definitions…** with a project open.
2. To bring in the lab's set, click **Import** and choose its [JSON](../../GLOSSARY.md#json) file or a `.lungfishmhcref` bundle.
3. To write a set out, select its row, click **Export**, and choose a folder.
4. If **Export** is dimmed, the row's **Source** reads **MHC Reference Bundle**. Click **Duplicate to Project** in the detail pane and export the copy, whose **Source** reads **Project**.

## Settings

**Export to Excel….** Writes the one-way report described under Reading the results, capturing the full result together with the current display filters. There is no default beyond the save panel's proposed file name. Use it whenever someone outside LGE needs the reviewed result. This setting has no command-line flag, and `lungfish-cli genotype export-pivot-xlsx` writes the same report layout.

The filters that shape the Filtered worksheet are the Genotype Display controls, each explained once in the [Settings](03-reading-the-genotype-comparison.md#settings) of Reading the Genotype Comparison. Export Metadata records the value of each one.

## Reading the results

### Worksheets in the Excel report {#the-four-worksheets}

The Excel report uses the worksheet order below.

| Worksheet | Contents |
| --- | --- |
| Haplotype Calls | The haplotype call for each sample and locus, with its status and source. Present only when the result carries a haplotype analysis or haplotypes typed in by hand. |
| Genotype Matrix - All | Every allele target and every sample in the result, with your comments, colors, and review marks. |
| Genotype Matrix - Filtered | The rows and samples visible when you exported, with the display filters applied, plus an Evidence (display / raw support) column. |
| Export Metadata | When the report was made, a Source revision line of checksums and ids that identifies the saved result it came from, and every filter setting, one per line. |

Both matrix worksheets put allele targets in rows and samples in columns. The descriptive columns visible in the window, such as Genotype and Locus, appear at the left. When the result carries [haplotype](../../GLOSSARY.md#haplotype) calls, a band of H1 and H2 rows above the matrix gives each sample's two effective calls per region. A call cell takes its haplotype's color only when it holds one haplotype name, so an ambiguity token such as `M4|M7`, a `?`, a dash, `Not assayed`, or an error stays uncolored, as the table in [Haplotype call labels and notation](03-reading-the-genotype-comparison.md#haplotype-calls) lists. Every value is a plain number or text, never a formula. A call LGE left unresolved stays unresolved, and a genotype-only result, one made with **Genotyping only**, gains no invented haplotype calls.

The demo’s **Haplotype Calls** worksheet has one row per sample and region, six rows in all. Its columns include **Stable ID**, **Sample**, **Locus**, **Effective H1**, **Effective H2**, the status and source for each slot, **Pipeline H1**, **Pipeline H2**, and **Comment**. The demo rows use `called` for the status and `pipeline` for the source. The pipeline columns record the original values, such as `M4` and `-`. The effective columns show the values used in the report, including any override or hand-entered assignment. Effective H2 repeats H1 when one haplotype matched and no diagnostic allele was left unexplained. In that case, the original `M4` and `-` appear in the effective columns as `M4` and `M4`. On the demo that reading comes from the one-haplotype teaching set and is not a finding about the simulated animals, as [Haplotype call labels and notation](03-reading-the-genotype-comparison.md#haplotype-calls) explains.

### Filtered worksheet in the demo report {#the-filtered-worksheet-on-the-demo-result}

With Min reads at 50, the Filtered worksheet shows sample A's MHC-DPA1 cell and sample B's MHC-G cell as blank, and the other four cells as numbers. The All worksheet still shows all six.

Filtered includes a row only if at least one visible sample cell has a positive number. A row whose visible cells are all blank or zero is left out, even when it carries a comment or a review mark. All keeps every row. A zero the result actually recorded is written as 0, and a cell with no recorded value stays blank rather than turning into a 0.

The last column, Evidence (display / raw support), gives each sample's name and two values separated by a slash. The first is the displayed value and the second is the raw read count. The word `hidden` stands in for a value the view masked, and `unknown` for a count the result never recorded. On the demo, sample A is `SIMULATED-MHC-A-pairs`, so the Evidence cell of the MHC-DPA1 row reads `SIMULATED-MHC-A-pairs: hidden / 4; SIMULATED-MHC-B-pairs: 100 / 100`.

Filtering is not redaction. The All worksheet still holds the complete result, so do not send the workbook or the LabKey files to someone who should receive only part of it. To send only some animals, write a CSV or TSV table with `--sample <name>` once per animal.

### Comments and review marks

A cell comment contains the note exactly as you typed it. Review marks appear as formatting only, over the cell's own number, so a copy of the values alone loses the mark. A false-positive cell shows its count in gray italic inside square brackets, such as `[54]`. A false-negative cell shows `FN` inside a dashed orange border on a pale yellow fill.

### Export provenance and saved capture {#the-receipt-and-the-capture-folder}

Beside the `.xlsx` LGE writes two more items named after it.

| Item | What it holds |
| --- | --- |
| `<name>.xlsx.provenance.json` | The receipt, a [provenance](../../GLOSSARY.md#provenance) record listing the command, the tool versions, the options, and a [checksum](../../GLOSSARY.md#checksum) of each file. |
| `<name>.xlsx.export-<id>` folder | The saved result snapshot (`snapshot.json`), the workbook rendering script, the recorded request, and `replay.sh`, which rebuilds the report. |

File all three together in the lab's records, and send only the `.xlsx` outside the lab, because the capture folder holds the whole result. In Terminal, `sh` followed by the path of `replay.sh` and a new file name such as `rebuilt.xlsx` rebuilds the same workbook from the capture alone. It does not reopen the original bundle.

### CSV, TSV, and LabKey files

A CSV or TSV export writes a header row reading `Sample` and then `<locus> H1` and `<locus> H2` for each locus, and one row per sample. On the demo result the header reads `Sample,MHC-A H1,MHC-A H2,MHC-DP H1,MHC-DP H2,MHC-DR H1,MHC-DR H2`, and each sample's row reads `M4`, `M1`, and `M7` in the H1 columns and the same names again in the H2 columns, by the rule above. The table reports the same effective calls as the workbook, including any override or hand-entered assignment. A `-` in H2 appears only where an analyst marked the second haplotype absent, and a `?` where it is unresolved.

A genotype-only result, such as the demo run with Genotyping only chosen, still exports a table, with allele names in place of haplotypes. Its header names the loci the alleles were found at, not the regions above, `MHC-DPA1 H1`, `MHC-DRB H1`, `MHC-G H1`, and their H2 columns, and on the demo each H1 holds the sample's one allele at that locus, such as `Mafa-G_02:31:01:01|OR823640`. H2 is empty because it holds only a second haplotype name taken from an allele's name, so it says nothing about homozygosity.

A full-length ONT result with no haplotype analysis lists every allele instead. Its header reads `Sample` and then `<locus> allele 1`, `<locus> allele 2`, and so on, as many columns per locus as the sample with the most alleles there needs, each sample's alleles running from the most reads to the fewest. A locus here is a gene group such as `MHC-A`, so an allele named by an accession such as `NHP01270` is listed with its gene's columns and not in a column of its own.

The LabKey export saves five CSV files in the folder you named. Each uses long format, with one record per row.

| File | One row per | Columns |
| --- | --- | --- |
| `haplotype_calls.csv` | Sample, locus, and haplotype slot | `animal_id`, `gs_id`, `locus`, `slot`, `called_haplotype`, `status`, `reads_supporting`, `is_override`, `notes` |
| `allele_read_counts.csv` | Sample and allele target the run listed | `animal_id`, `gs_id`, `allele`, `locus_group`, `unique_reads`, `passed_unique_reads`, `passed_alignments` |
| `overrides.csv` | Haplotype call you changed in the window | `animal_id`, `locus`, `slot`, `original_call`, `override_call`, `reason_tag`, `rationale`, `author`, `timestamp` |
| `audit_log.csv` | Recorded review action, the [audit log](../../GLOSSARY.md#audit-log) | `action`, `animal_id`, `locus`, `slot`, `before`, `after`, `color`, `reason`, `rationale`, `author`, `timestamp` |
| `smart_cohorts.csv` | Saved [smart cohort](../../GLOSSARY.md#smart-cohort) | `cohort_id`, `cohort_name`, `predicate_json`, `created_at`, `sample_count` |

Both `animal_id` and `gs_id` contain the sample name. `haplotype_calls.csv` shows the effective calls. Its `is_override` column shows whether an analyst chose the value. In `allele_read_counts.csv`, `unique_reads` and `passed_unique_reads` both count the unique reads that support the allele, the reads that matched its target. The sample's retained unique reads stay in the genotype result and are not part of the LabKey files. In `audit_log.csv`, `action` names the kind of edit, such as `setSampleStatus` for a sample's review status, `before` and `after` hold the value an edit replaced and the value it set, and an Undo that left a sample with no status is a row whose `action` is `clearSampleStatus`. `smart_cohorts.csv` names each smart cohort by a `cohort_id`, a fixed 36-character code, a UUID, that stays the same when another cohort is deleted, restored, or renamed, so LabKey can match rows from one export to the next. It is the id that `genotype list-cohorts` prints, as [On the command line](03-reading-the-genotype-comparison.md#on-the-command-line) in Reading the Genotype Comparison shows. If two smart cohorts of a bundle share one `cohort_id`, `export-labkey` writes nothing, not even the folder, names each shared id, and stops with exit status 3, which tells a script the export was refused. Run `genotype list-cohorts` to find both, delete them in the window, save each one you still need again from its filter, and export again, since a delete removes every cohort with the same name and scope.

A file with only its header row is expected when the result carries no facts of that kind, such as `overrides.csv` for a result nobody corrected. To check a file, count its rows. `haplotype_calls.csv` holds two rows, `h1` and `h2`, for each sample and region, and `allele_read_counts.csv` one row for each sample and allele target the run listed. On the demo result before any review that makes 12 rows, two samples times three regions times two slots, and 6 rows. `overrides.csv` and `audit_log.csv` hold only their headers, and so does `smart_cohorts.csv` until you save your first edit, which adds the four built-in smart cohorts. A genotype-only result writes `haplotype_calls.csv` with only its header, since it carries no calls.

## What good looks like

Check four things before you send a report:

1. The worksheets appear in the order of the table above.
2. Genotype Matrix - All lists every sample you submitted.
3. Genotype Matrix - Filtered shows the rows and samples you meant to show, and Export Metadata lists the filters you set.
4. A few counts match the window. On the demo result, sample A's MHC-G cell reads 120 in both LGE and All.

Then check that blanks, zeros, and review marks are still distinguishable, and that the receipt and capture folder sit beside the workbook. Check each LabKey file's header and row count against the table and rule above.

## On the command line

The `lungfish-cli` program ships inside LGE. Open Terminal, run the `PATH` line from [Finding the program](../appendices/cli-reference.md#finding-the-program) once, then paste each block, as [Reading an On the command line block](../01-foundations/06-the-lungfish-project.md#reading-a-command-line-block) explains. Every flag is listed under [MHC genotyping](../appendices/cli-reference.md#mhc-genotyping) in the CLI Reference.

```bash
PROJECT="$HOME/Documents/LGE Demo Projects/MHC Genotyping.lungfish"
RESULT="$PROJECT/Analyses/Amplicon genotyping results/simulated-mhc.lungfishgenotype"

lungfish-cli genotype export-pivot-xlsx --bundle "$RESULT" \
  --output "$HOME/Documents/simulated-mhc.xlsx" \
  --min-reads 50 --percent-basis viewed-locus

lungfish-cli genotype export --bundle "$RESULT" \
  --export-format csv --output "$HOME/Documents/simulated-mhc.csv"

lungfish-cli genotype export-labkey --bundle "$RESULT" \
  --output-dir "$HOME/Documents/simulated-mhc-labkey"

lungfish-cli haplotypes list --project "$PROJECT" --include-reference-bundles

lungfish-cli haplotypes export mhc-simulated-mcm-teaching \
  --project "$PROJECT" \
  --output "$HOME/Documents/mhc-simulated-mcm-teaching.lungfishhaplotypedef.json"
```

Change `PROJECT` and `RESULT` to your own project and result, whose name is the **Report Name** you chose. Use `--export-format tsv` for a TSV table. `genotype export` and `export-pivot-xlsx` stop rather than replace an existing file unless you add `--force`.

One default differs from the window. The window's Percent Basis starts on Source Locus, which the command line spells `viewed-locus`, but `export-pivot-xlsx` starts on `sample-retained`. Pass `--percent-basis viewed-locus` to match the window, as above. The basis matters only with `--min-percent`, so with none, as here, it changes only what Export Metadata records.

`genotype export-manual-definitions` writes the haplotype assignments typed in by hand as a JSON file with its provenance record, a record of your assignments and not a definition set like the ones above. In the app, open the **Audit** lens of a full-length ONT result with haplotype calls, find its **Manual Haplotyping** section, which appears once the result holds assignments typed by hand, and click **Export Manual Definitions…**. A MiSeq result with haplotype calls, such as the demo, offers no Audit lens, so it has no such button. This is not the **Haplotype Assignments** card of [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md#read-one-samples-evidence), where you type assignments on a genotype-only result. The app runs the command behind an Operations Panel row. It reads the assignments from the `selection.json` file the app writes beside the output, not from the bundle, so it repeats an export the app began rather than starting one.

Definition sets have a command group of their own, `lungfish-cli haplotypes`, with eleven commands. `haplotypes list` prints a JSON entry for each set, and its `definitionID` is the id that `haplotypes export` takes, `mhc-simulated-mcm-teaching` on the demo, as the last two commands of the block show. The table gives each command's purpose, and the CLI Reference lists the flags of every command.

| Command | What it does |
| --- | --- |
| `list` | Lists a project's sets with their ids |
| `validate` | Checks a definition file without adding it |
| `import` | Checks a definition file and adds it to the project |
| `save` | Saves a file over the set with the same id |
| `export` | Writes one set to a JSON file |
| `duplicate` | Copies a set, under a new id if you give one |
| `delete` | Removes a set from the project |
| `bundle-install` | Copies a `.lungfishmhcref` bundle into the project |
| `bundle-create` | Builds a bundle from definitions and a [FASTA](../../GLOSSARY.md#fasta) file |
| `bundle-save` | Saves a definition file into a bundle |
| `bundle-replace-reference` | Swaps the FASTA file inside a bundle |

## Next

This is the last chapter of MHC Allele Genotyping. The manual continues with [What Is Primer Design](../10-primer-design/01-what-is-primer-design.md), which turns from reading the alleles an assay amplified to designing the primers of a new assay, using full-length MHC alleles like the ones this part matched against. To change the view before another export, return to [Reading the Genotype Comparison](03-reading-the-genotype-comparison.md).
