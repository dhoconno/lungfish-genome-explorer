# Platform fixtures

These three files hold the first reads of three public Oxford Nanopore amplicon runs, as the European Nucleotide
Archive (ENA) serves them. Their headers carry no ONT run fields, only the accession, the spot number and a read UUID,
so a header check cannot call them ONT. The platform rule of ruling R-PLAT-1 calls each one ONT by its quality scores
(step 4), and the length rule it replaced called all three Illumina (review F2, ruling R1).

| File | Source run | Records | Bytes | Distinct scores | Reads over Q42 | Longest read |
|---|---|---|---|---|---|---|
| `ERR10745611.fastq` | ERR10745611 | 59 | 48,607 | 48 | 57 | 763 |
| `ERR16055095.fastq` | ERR16055095 | 60 | 48,641 | 48 | 51 | 414 |
| `ERR18261395.fastq` | ERR18261395 | 66 | 48,513 | 49 | 66 | 364 |

## How they were made

Each file is the first records of the run's ENA FASTQ, taken in order until the next record would pass 49,000 bytes.
Sequences and quality strings are unchanged. Each header was cut to the accession and the spot number, so
`@ERR10745611.1 4b8791e5-22af-4e29-892e-532facbdf091` became `@ERR10745611.1`. The source files and their SHA-256:

| Source | SHA-256 |
|---|---|
| `ERR10745611.fastq.gz` | `84aab9dcdb4151c7432b9a3a2e8c8c1f35513e155af1d14df883b5908967daa3` |
| `ERR16055095.fastq.gz` | `6e3d6a13309169053e0d2a4d9c8ea2ddc477341fa42e175a049d1012218a91c6` |
| `ERR18261395.fastq.gz` | `71ab67685b706f2eab7b6dafca4cf98ef1b8c51dc2c6d7a202bd681daaa952d2` |

`SHA256SUMS` in this folder holds the digests of the three fixtures.
