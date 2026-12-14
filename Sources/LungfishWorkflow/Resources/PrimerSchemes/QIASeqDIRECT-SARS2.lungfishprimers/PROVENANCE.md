# QIAseq Direct SARS-CoV-2 (with Booster A)

Panel designer: QIAGEN N.V.

Retrieved from: https://www.qiagen.com/us/products/discovery-and-translational-research/next-generation-sequencing/rna-sequencing/qiaseq-direct-sars-cov-2-kits-handbooks-and-supplemental-files

Retrieval date: 2026-04-24

No licence published by QIAGEN. Users should verify against QIAGEN's current product documentation before clinical or production use.

## Build

The bundle was authored by `scripts/build-primer-bundle.swift` from `scripts/inputs/qiaseq-direct-with-booster-a-primers.bed`. The script fetches both `MN908947.3` (canonical) and `NC_045512.2` (declared equivalent) from NCBI eutils efetch at build time, computes SHA256 over each FASTA's sequence body (excluding the header line, with all whitespace removed), and refuses to emit the bundle on hash mismatch. At this build the canonical reference (MN908947.3) was verified byte-identical to the equivalent (NC_045512.2).

## Sequences

No `primers.fasta` is bundled because primer sequences are derivable from MN908947.3 at the listed BED coordinates. Trimming tools that need the primer nucleotide sequences should look them up from a local copy of MN908947.3 (or an equivalent build of the same reference).

<!-- refresh-primalscheme:begin -->
## Reference sequence and upstream record

| Field | Value |
|---|---|
| reference.fasta | MN908947.3, copied unmodified from quick-lab/primerschemes artic-sars-cov-2/400/v5.3.2 at 3e35883415426e82b7794b7352c154ad908c5133 (CC-BY-4.0, ARTIC Network). Its sequence hashes to the MN908947.3 and NC_045512.2 values above. SHA-256 `eec2c5085009fd02c8c6b4db05983d36ef1f04a84d1f1cbdb8de91d16e87423a` |
| Upstream record | QIAGEN |
| Same coordinates as | no registry entry |
| Status upstream | not stated |
| Authors | QIAGEN N.V. |
| Licence of primers.bed | No licence published by QIAGEN. |
| Link | not applicable |
| Written by | scripts/primer-schemes/refresh-primalscheme.py |
<!-- refresh-primalscheme:end -->
