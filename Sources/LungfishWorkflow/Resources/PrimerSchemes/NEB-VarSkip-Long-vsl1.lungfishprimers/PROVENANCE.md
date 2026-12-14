# PROVENANCE - NEB VarSkip Long v1

## Workflow

| Field | Value |
|---|---|
| Tool/workflow | `scripts/build-primer-bundle.swift` |
| Tool version | `1.1.0` |
| Bundle schema version | `1` |
| Bundle content version | `1.0.0` |
| Started | `2026-09-01T22:13:13Z` |
| Completed | `2026-09-01T22:13:14Z` |
| Wall time | `0.740 seconds` |
| Exit status | `0` after validation, NCBI equivalence checks, and file writes completed |
| Runtime | `Version 26.6.2 (Build 25G83)` |
| Conda environment | `(not set)` |
| Container | `(not applicable)` |
| Bundle created timestamp | `2026-09-01T22:13:14Z` |

## Command

```sh
scripts/build-primer-bundle.swift --name NEB-VarSkip-Long-vsl1 --display-name 'NEB VarSkip Long v1' --description 'New England Biolabs VarSkip long-amplicon scheme for SARS-CoV-2, suited to long-read sequencing.' --organism 'Severe acute respiratory syndrome coronavirus 2' --canonical MN908947.3 --equivalent NC_045512.2 --bed scripts/inputs/neb-varskip-long-vsl1-primers.bed --source-url https://github.com/nf-core/test-datasets/tree/viralrecon/genome/MN908947.3/primer_schemes/NEB/nCov-2019/vsl1 --output Sources/LungfishApp/Resources/PrimerSchemes/NEB-VarSkip-Long-vsl1.lungfishprimers
```

## Options

| Option | Resolved value |
|---|---|
| --name | NEB-VarSkip-Long-vsl1 |
| --display-name | NEB VarSkip Long v1 |
| --description | New England Biolabs VarSkip long-amplicon scheme for SARS-CoV-2, suited to long-read sequencing. |
| --organism | Severe acute respiratory syndrome coronavirus 2 |
| --canonical | MN908947.3 |
| --equivalent | NC_045512.2 |
| --bed | scripts/inputs/neb-varskip-long-vsl1-primers.bed |
| --fasta | (not supplied) |
| --source-url | https://github.com/nf-core/test-datasets/tree/viralrecon/genome/MN908947.3/primer_schemes/NEB/nCov-2019/vsl1 |
| --source | built-in |
| --version | 1.0.0 |
| --output | Sources/LungfishApp/Resources/PrimerSchemes/NEB-VarSkip-Long-vsl1.lungfishprimers |

## Reference Verification

| Accession | Role | Sequence SHA-256 |
|---|---|---|
| MN908947.3 | canonical | `7d5621cd3b3e498d0c27fcca9d3d3c5168c7f3d3f9776f3005c7011bd90068ca` |
| NC_045512.2 | equivalent | `7d5621cd3b3e498d0c27fcca9d3d3c5168c7f3d3f9776f3005c7011bd90068ca` |

## Computed Counts

| Field | Value |
|---|---|
| Primers | `50` |
| Amplicons | `29` |

## Inputs

| Label | Path | Size bytes | SHA-256 |
|---|---|---:|---|
| Source BED | `scripts/inputs/neb-varskip-long-vsl1-primers.bed` | 2756 | `3dc2b39d7023ab6ce7006d56da2609457e575404cb769c22de5043e4c9b7b107` |

## Outputs

| Label | Path | Size bytes | SHA-256 |
|---|---|---:|---|
| Bundle directory | `Sources/LungfishApp/Resources/PrimerSchemes/NEB-VarSkip-Long-vsl1.lungfishprimers` | 0 | `(directory)` |
| Manifest | `Sources/LungfishApp/Resources/PrimerSchemes/NEB-VarSkip-Long-vsl1.lungfishprimers/manifest.json` | 715 | `5ae8db053411751ecc9a25889481a15af2efbf6fde87cd3fc1555f6c142964bd` |
| Bundled BED | `Sources/LungfishApp/Resources/PrimerSchemes/NEB-VarSkip-Long-vsl1.lungfishprimers/primers.bed` | 2756 | `3dc2b39d7023ab6ce7006d56da2609457e575404cb769c22de5043e4c9b7b107` |

## Stderr

Successful runs write NCBI fetch progress and reference SHA-256 lines to stderr.
No warning or error stderr was emitted for this completed bundle.
## Source and license

Retrieved from the nf-core/viralrecon test-datasets primer scheme collection (https://github.com/nf-core/test-datasets/tree/viralrecon), the copy the pipeline itself resolves. The MIT licence of nf-core/test-datasets does not cover this file. Its upstream licence is the GNU AGPL-3.0 of New England Biolabs (nebiolabs/VarSkip), whose text is LICENSE-AGPL-3.0.txt in this bundle, as the record at the end of this file says. Retrieval date: 2026-09-01.

Verify against the upstream scheme before clinical or production use.

<!-- refresh-primalscheme:begin -->
## Reference sequence and upstream record

| Field | Value |
|---|---|
| reference.fasta | MN908947.3, copied unmodified from quick-lab/primerschemes artic-sars-cov-2/400/v5.3.2 at 3e35883415426e82b7794b7352c154ad908c5133 (CC-BY-4.0, ARTIC Network). Its sequence hashes to the MN908947.3 and NC_045512.2 values above. SHA-256 `eec2c5085009fd02c8c6b4db05983d36ef1f04a84d1f1cbdb8de91d16e87423a` |
| Upstream record | nebiolabs/VarSkip neb_vsl1a |
| Same coordinates as | no registry entry |
| Status upstream | not stated |
| Authors | New England Biolabs |
| Licence of primers.bed | GNU Affero General Public License version 3 (AGPL-3.0-only), https://www.gnu.org/licenses/agpl-3.0.html |
| Link | https://github.com/nebiolabs/VarSkip/tree/92d6ab662335851e617531e7bc6b3e194fc2633f |
| Written by | scripts/primer-schemes/refresh-primalscheme.py |

The licence text is LICENSE-AGPL-3.0.txt in this bundle, copied from nebiolabs/VarSkip at 92d6ab662335851e617531e7bc6b3e194fc2633f. LGE ships primers.bed unmodified beside its own code as an aggregate.
<!-- refresh-primalscheme:end -->
