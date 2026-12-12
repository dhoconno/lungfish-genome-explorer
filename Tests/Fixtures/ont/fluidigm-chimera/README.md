# Fluidigm nanopore reads that join two amplicons

The smallest reads that show backlog row FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE (ruling `bio-s1-2026-12-11/rulings/BIO-PROBES.md`, items 5a to 5c). The reads are synthetic, with no accession and no person's data. `ONTFluidigmCrossedAmpliconCutTests` reads this folder through `#filePath`.

| File | What it holds |
|---|---|
| `chimera-cuts.fastq` | 19 reads, 13 from `chimera-m06-s1` (6% error) and 6 from `chimera-e015-s1` (1.5% error). For each one the base CLI (`28b7a8b6bb`) wrote an insert of 482 to 500 bases into the sample of the read's barcode, and that insert is nearest another sample's error-free insert. Read `c88_FLD0023_++_FLD0030` is the read that gave sample FLD0030 the allele of FLD0023 as its only genotype row |
| `single-closest.fastq` | 21 reads from the single-molecule sets `single-e01`, `single-e03`, `single-e06` and `single-e10`. Each holds one amplicon, and its written insert holds a CS1 or rc(CS2) within 5 edits on one strand or the other, the closest any insert of the five sets comes. `r5317_FLD0036_+` is the read a 4-substitution search lost in review FLD-4th |
| `sheet-asread.csv` | The 48-sample barcode sheet the probe used |
| `labels.tsv` | One line a read with the set, the sample the base CLI wrote it to, the nearest error-free insert by shared 12-mers on either strand, and the insert |
| `make_fixture.py`, `measure.py` | The scripts that cut the reads and measured the tag distances |

Every read name carries its truth. A chimera read is named `c<i>_<first sample>_<strands>_<second sample>`, and a single-molecule read `r<i>_<sample>_<strand>`. The tests take their expected values from these names and from `labels.tsv`, not from LGE.

## Sources

| Source | sha256 |
|---|---|
| `fld-chimera-2026-12-11/inputs/chimera-m06-s1.fastq` | `c735d5c2706de947877b369800a7c4650fd8415321151a1b5da9bf20d285800d` |
| `fld-chimera-2026-12-11/inputs/chimera-e015-s1.fastq` | `619d74c0fe6b4d31d44c68b7c70daaea9b9bd013a9743bb2708d0da1980e4387` |
| `fld-chimera-2026-12-11/inputs/sheet-asread.csv` | `091922ee7e6f775afcb4da92f0d9f87e97eb85ca1e01b71253acae0c4513d767` |
| `tmp-FLD/run3/single-e01.fastq` | `1439b93858cf0c11b32065085d92256e0856bcac2fe2f0716e209da087b821d6` |
| `tmp-FLD/run3/single-e03.fastq` | `b0422e8cdfdca69d2d40364dfb5f67f303bf2a2ac309ad1c0516670cb7aa51b4` |
| `tmp-FLD/run3/single-e06.fastq` | `e48f9ea3ae6c440b97e68fed1833c0cef9de5ec325f6c36268e0f92b3b135704` |
| `tmp-FLD/run3/single-e10.fastq` | `b095ba8c581e94218c2711c3d2a8f103ee3666399ccfab262d9ae94d075c5445` |
| `chimera-cuts.fastq` (this folder) | `0f11cda836bbc0cf2dea6ed82e77649933a6fc9e60bb6a0133c9208f0d3bd850` |
| `single-closest.fastq` (this folder) | `cc7eb30fc714dbefe04e35afa3c7d1589406ae4f815918ff742559f3d2ba0749` |

The `fld-chimera-2026-12-11` folder is under `/Volumes/lge_scratch/lge/probes/`, and `tmp-FLD` is under `lungfish-phase-records/backlog-zero-2026-11-29/rulings/`. `make_fixture.py` reads the base CLI's split of each chimera set from `fld-chimera-2026-12-11/cli/` and the split of each single-molecule set from `tmp-FLD/run3/out-single-*-asread`.
