# primer-bed-ont

48 single Oxford Nanopore reads for the primer BED route on ARTIC SARS-CoV-2 V4.1, built for lane F3 (SCR
briefs/F3-ont-bed.md, report SCR reports/F3-ont-bed.md). The scheme is the app's
`Sources/LungfishWorkflow/Resources/PrimerSchemes/ARTIC-SARS-CoV-2-V4.1.lungfishprimers/primers.bed` and the reference is
`../reference_MN908947.3.fasta`.

| File | What it holds |
|---|---|
| `reads.fastq` | the reads, in the order of `truth.tsv`, each header cut to its read ID |
| `truth.tsv` | `unit` (0-based file order), `read_id`, `group`, `class`, `expected` (the V4.1 amplicon, or `unassigned`) |
| `aligned.sam` | `minimap2 -ax map-ont --secondary=no` (2.31-r1302) of the reads renamed by unit, against the reference: SAM columns 1 to 6, with 7 to 11 written as `*`, `0`, `0`, `*`, `*` |

## Groups

Selection is by file order, never by outcome.

| Units | Group | Source | Selection |
|---|---|---|---|
| 0-19 | `adapters` | A2 set 3a (`set3a_ont_artic41`, simulated ONT on ARTIC V4.1, 3-14% error) | the first 16 `target` reads whose truth note has `adapter5:` with `+barcode` (ligation adapter and native barcode 01 before the amplicon), then the first 4 with `adapter3:` only |
| 20-31 | `trimmed` | A2 set 5b (`set5b_ont_artic41_junk`) | the first 12 `target_trimmed` reads (primers cut from both ends) |
| 32-43 | `real` | ERR10745611 (ENA, GridION, ARTIC V4.1, public) | the first read at or after every 16,000th record with one primary line, no supplementary line, and both ends 0 to 45 bases inside the outer ends of one V4.1 amplicon, which is its truth |
| 44-47 | `junk` | A2 set 5b | the first 2 `primer_dimer` and the first 2 `host` reads |

A2 names amplicons `A41_NNN`. The app's BED names the same amplicons `SARS-CoV-2_N`, and adds alternate primers, so for
each amplicon one outer end matches and the other may differ (the builder checks this).

## How it was made

Scripts are in SCR/scratch/F3/ (SCR is /Users/dho/lungfish-phase-records/amplicon-downsampling):

```
python3 -I f3_fixture.py <this folder> <app V4.1 primers.bed> <D>/sim/sets/set3a_ont_artic41 \
    <D>/sim/sets/set5b_ont_artic41_junk <D>/err10745611/ERR10745611.fastq.gz <D>/f3/err.samcut
bash f3_fixture_sam.sh <this folder> ../reference_MN908947.3.fasta
```

`D` is /Volumes/lge_scratch/lge/amplicon-downsampling. `err.samcut` is SAM columns 1 to 6 of
`minimap2 -ax map-ont --secondary=no` of ERR10745611 against MN908947.3 (f3_map.sh).

SHA-256:

```
b5b02fc3532c94daad842825f193f2525b8a64f87fd8990198e9f5feb4b82aa9  reads.fastq
24a408494025e58f19b204b31c5395a03f18bed3a398b0724a59c4bf00ab6be2  truth.tsv
f9a12981d860fbf75616007202355055f943d15d6ee4d6f39ad1c5c007849a1e  aligned.sam
```

## Used by

`Tests/LungfishCLITests/FastqAmpliconDownsamplePrimerBEDONTTests.swift`: the stand-in class feeds `aligned.sam`, and
the Conformance class runs the managed minimap2 through the leaf.
