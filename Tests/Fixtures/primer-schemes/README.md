# Primer scheme capability fixtures

`capabilities.tsv` pins, for each of the 96 built-in primer schemes, whether the amplicon downsampler, BAM primer trim
and Viral Recon can use it, and why not. `PrimerSchemeCapabilityTableTests` rebuilds it from code and diffs it. It is a
scientific pin, so a row moves only with BIO's word.

| Column | Yes when |
|---|---|
| `downsample` | The scheme's BED reads with the `AmpliconPrimerScheme` reader against its own reference |
| `bamTrim` | The scheme covers one sequence, and every primer has a strand or a direction in its name |
| `viralRecon` | It is usable by BAM trim, and every sequence is MN908947.3 or a name Viral Recon's staging renames to it |
| `reason` | `-` when every consumer can use it, else `sequences=<n>`, `consensus=<sequence>` or `genome=<sequence>` |

`nc045512-only.lungfishprimers` is an imported SARS-CoV-2 scheme whose only sequence is NC_045512.2, the RefSeq name of
MN908947.3. Its four primers are the first two amplicons of the built-in ARTIC SARS-CoV-2 V5.3.2, with column 1 renamed.
