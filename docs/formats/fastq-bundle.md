# FASTQ bundles

A `.lungfishfastq` folder holds one read dataset of Lungfish Genome Explorer (LGE) with the files that describe it. A physical bundle holds its reads, and a virtual bundle points into the reads of another bundle. This page gives both layouts, their manifests, the `<reads>.lungfish-meta.json` sidecar and why a view never rewrites it, and the provenance records. It is written for developers. The kind id is `fastq` in `Sources/LungfishIO/Bundles/BundleKindRegistry.swift`, which records no single manifest for the kind, and the helpers are `FASTQBundle` in `Sources/LungfishIO/Formats/FASTQ/FASTQBundle.swift`.

## Physical bundles

A bundle made by an import holds the FASTQ file, its metadata sidecar and its records. The released MHC demo in `Tests/Fixtures/demo-projects/lge-demo-mhc-genotyping-2026.9.58.zip` has two bundles with this layout.

```
Sample.lungfishfastq/
  Sample.fastq.gz
  Sample.fastq.gz.lungfish-meta.json
  .lungfish-provenance.json
  provenance/
    bundle.lungfish-provenance.json
    Sample.fastq.gz.lungfish-provenance.json
    Sample.fastq.gz.lungfish-meta.json.lungfish-provenance.json
```

A FASTQ file is one whose extension is `fastq` or `fq`, with or without `.gz`, and an AppleDouble `._` file never counts (`FASTQBundle.isFASTQFileURL`). `FASTQBundle.resolvePrimaryFASTQURL(for:)` returns the first file that `source-files.json` lists when the bundle has that manifest, and otherwise the first FASTQ file at the top of the bundle in name order. It prefers any file to `preview.fastq` and returns `preview.fastq` only when no other FASTQ file is there.

Two optional manifests describe a bundle with more than one file. `source-files.json` (`FASTQSourceFileManifest` in `Sources/LungfishIO/Formats/FASTQ/FASTQSourceFiles.swift`) lists files that read as one dataset in the listed order, such as ONT chunk files linked under `chunks/`. `resolveAllFASTQURLs(for:)` returns them in that order. When a derived bundle reads such a root, `rootSequenceURLs(rootFASTQFilename:in:)` refuses a root with a missing member rather than reading it as a shorter dataset (`FASTQBundlePathError.missingMember`). `read-manifest.json` (`ReadManifest` in `Sources/LungfishIO/Formats/FASTQ/ReadManifest.swift`) gives each file its role when a bundle holds files of different read types, such as paired, merged and orphan reads after a merge.

## Virtual bundles

A derived bundle holds `derived.manifest.json`, which is `FASTQBundle.derivedManifestFilename`, and decodes as a `FASTQDerivedBundleManifest` (`Sources/LungfishIO/Formats/FASTQ/FASTQDerivedBundleManifest.swift`). The manifest names its parent and root bundles by relative path, the root FASTQ file it reads, the operation and the lineage that made it, the cached statistics, the pairing mode and read classification, payload checksums, and a materialization state.

The payload says what the bundle stores, and `FASTQDerivativePayload` in `Sources/LungfishIO/Formats/FASTQ/FASTQDerivativePayload.swift` names nine kinds.

| Payload | What the bundle stores |
| --- | --- |
| `subset` | A list of read IDs, by default `read-ids.txt` |
| `trim` | A TSV of trim positions, `trim-positions.tsv` |
| `orientMap` | A TSV of read orientations and a preview FASTQ |
| `demuxedVirtual` | A barcode's read IDs and a preview FASTQ, with optional trim positions and orientation map |
| `demuxGroup` | The folder of per-barcode bundles |
| `full` | A materialized FASTQ file |
| `fullPaired` | Materialized R1 and R2 files |
| `fullMixed` | Materialized files with classified read roles |
| `fullFASTA` | A materialized FASTA file |

The first four keep pointers into the root bundle's reads. A materialization state is `virtual`, `materializing` with a task id, or `materialized` with the SHA-256 of the written file (`Sources/LungfishIO/Formats/FASTQ/VirtualFASTQState.swift`). A manifest without a state reads as materialized for the four full payloads and as virtual for the others, and a `materializing` state left by a crashed session reads as virtual (`FASTQDerivedBundleManifest.resolvedState`).

### The root and the checksums

A manifest names its root by `rootBundleRelativePath` and the root's reads by `rootFASTQFilename`. A full child, which stores its own reads, is its own root. Its manifest records `"rootBundleRelativePath": "."` and sets `rootFASTQFilename` to its own first payload file. An older full child may still name its parent's root, and both forms read. `FASTQChildBundleWriter.fullChildManifest` (`Sources/LungfishWorkflow/Extraction/FASTQChildBundleWriter.swift`) builds the manifest of every full child, whether an import or the amplicon downsample wrote it.

A full child also records `payloadChecksums.checksums`, a map from the file name of each reads member to the lowercase hex SHA-256 of that member's bytes on disk, which for a gzip file means the compressed bytes. The amplicon child's `amplicons.tsv` and `kept-ids.txt` are not listed. Its `materializationState` is `{"materialized": {"checksum": <first member's SHA-256>}}`. The writer publishes the manifest last and durably, after the reads are synced to disk, so a child with no manifest is an unfinished run. While it works, the downsample keeps a scratch folder `.amplicon-downsample-<UUID>/` beside the child and the lock `.amplicon-downsample.lock`. It removes the folder when the run ends, and a later run removes one whose lock is free.

### The root digest of a virtual barcode

A `demuxedVirtual` barcode written by this build may carry `rootDigest` in `derived.manifest.json` (`FASTQRootDigest` in `Sources/LungfishIO/Formats/FASTQ/FASTQRootDigest.swift`). `schemaVersion` stays 2, and the field is absent in older manifests and in every other kind of child.

```json
"rootDigest": {
  "algorithm": "sha256",
  "files": [
    {"path": "chunks/run_0.fastq", "byteCount": 1048576, "value": "<64 hex>"},
    {"path": "chunks/run_1.fastq", "byteCount": 982311, "value": "<64 hex>"}
  ]
}
```

`files` holds one entry for each reads file of the root, in the order of `FASTQBundle.rootSequenceURLs`, which is every member of a multi-file root and otherwise the one recorded file. `value` is the SHA-256 of the bytes on disk, which `shasum -a 256` gives, and `path` is the file's path inside the root bundle, kept for reading only. A rebuild in `FASTQCLIMaterializer` (`Sources/LungfishWorkflow/Extraction/FASTQCLIMaterializer+RootDigest.swift`) compares the count and the sizes and then the digests in order. A difference refuses with `The reads of “<barcode>” cannot be rebuilt: its source “<root name>” has changed since demultiplexing. Demultiplex the run again, or restore the original file.` A manifest without the field rebuilds unchecked, as before. A moved root, which is a legacy `../` path that no longer resolves, is recovered only when exactly one top-level bundle of the project holds the root's file name and its bytes match `rootDigest` or, without one, it holds the first read the child lists (`Sources/LungfishWorkflow/Extraction/FASTQCLIMaterializer+RootRecovery.swift`).

### Independent copies

`Save Independent Copy…` (`FASTQIndependentCopyService` in `Sources/LungfishOperations/FASTQIndependentCopyService.swift`) writes a full bundle of payload `full`, `fullFASTA` or `fullPaired`. Its manifest records `"rootBundleRelativePath": "."`, `payloadChecksums` of each reads file, a materialized state, no `rootDigest`, the lineage of the source, and `"parentBundleRelativePath": "."`. Its own `.lungfish-provenance.json` names the source. `Materialize in Place` stores the rebuilt reads in the virtual bundle itself. A replaced root refuses both actions with the sentence above, and neither action replaces anything.

### preview.fastq

A virtual bundle holds a small `preview.fastq` so the dashboard has reads to show. Demultiplexing writes the first 1,000 reads of each barcode by default (`ExactBarcodeDemux` in `Sources/LungfishWorkflow/Demultiplex/ExactBarcodeDemux.swift`).

Because `preview.fastq` is then the only FASTQ file in a barcode bundle, `resolvePrimaryFASTQURL(for:)` returns it. A classifier or mapper that took that answer would see about 1,000 reads instead of the dataset, so every run first materializes a virtual bundle with `FASTQCLIMaterializer` in `Sources/LungfishWorkflow/Extraction/FASTQCLIMaterializer.swift`. This is a binding rule of `AGENTS.md` and a trap that `Sources/LungfishIO/AGENTS.md` lists. An ONT directory import's `source-files.json` makes `resolvePrimaryFASTQURL(for:)` return the first chunk instead, still not the dataset (`Sources/LungfishIO/Formats/FASTQ/ONTDirectoryImporter.swift`).

### Paths inside the manifests

A derived manifest records other bundles as project-relative paths that start with `@/`, or as older `../` paths relative to the bundle, and `FASTQBundle.resolveBundle(relativePath:from:)` reads both. A path that names a file inside a bundle must stay inside it, and it may not name a control file, which is `derived.manifest.json`, `source-files.json`, `read-manifest.json`, `.lungfish-provenance.json` or anything under `provenance/` (`FASTQBundle.validatedBundleMemberURL`).

## Nested bundles and other files

A bundle can hold other bundles, and the sidebar lists them under the bundle's row while it never lists the bundle's own files (`Sources/LungfishApp/Views/Sidebar/SidebarProjectScanner.swift`).

| Path | What it holds | Source |
| --- | --- | --- |
| `derivatives/` | Derived bundles, listed by creation date. A Search & Subsetting or Trimming & Filtering result of one sample is written here as `<operation>.lungfishfastq`, with `-2`, `-3` when the name is taken, as the amplicon child is | `FASTQBundle.scanDerivatives` |
| `demux/`, then `demux-2` and on | One bundle per barcode, from one demultiplex run each | `FASTQBundle+DemultiplexOutput.swift` |
| `demux-manifest.json` | The demultiplex configuration and the links to the barcode bundles | `DemultiplexManifest.swift` |
| `demux/batch-operations.json` | One operation run across the barcode bundles | `FASTQBatchManifest.swift` |
| Top-level `.lungfishfastq` folders | Read bundles that taxonomy extraction wrote | `SidebarProjectScanner.swift` |

A bundle may also hold `metadata.csv` with sample metadata (`FASTQBundleCSVMetadata.swift`) and `analyses-manifest.json` with the analyses run on it ([analyses-layout.md](analyses-layout.md)). While an operation builds a bundle it holds the hidden `.processing` marker of `OperationMarker` in `Sources/LungfishCore/Services/OperationMarker.swift`, and the sidebar hides the bundle until the marker goes. The files without a folder in the Source column are in `Sources/LungfishIO/Formats/FASTQ`.

## The reads metadata sidecar

`<reads>.lungfish-meta.json` sits beside the FASTQ file it describes, named by `FASTQMetadataStore.metadataURL(for:)` in `Sources/LungfishIO/Formats/FASTQ/FASTQMetadataStore.swift`. It is a `PersistedFASTQMetadata` (`Sources/LungfishIO/Formats/FASTQ/PersistedFASTQMetadata.swift`) and holds two sorts of facts. Some describe the reads and steer tools, such as the sequencing platform with its evidence, the assembly read type, the read classification, the ingestion steps and the SRA or ENA record. Others are computed and could be computed again, such as the dataset statistics and the `seqkit stats` summary.

The store writes the file with ISO 8601 dates, pretty printing and sorted keys by a Foundation atomic write, and never for a FASTQ file that is missing. `loadIfPresent(for:)` throws when a sidecar exists but cannot be decoded, so a caller that rewrites the file never replaces one it could not read.

For a bundle that `source-files.json` describes, the dashboard reads its statistics from a sidecar named after the bundle, `<name>.lungfishfastq.lungfish-meta.json`, which sits beside the bundle in its parent folder (`loadFASTQDatasetInBackground` in `Sources/LungfishApp/Views/MainWindow/MainSplitViewController+GenomicsDisplay.swift`). The deletion planner removes such a sidecar with the bundle ([bundle-kinds.md](bundle-kinds.md)).

### Instrument and read-pair fields

Two fields come from the one pass over the stored reads that records the read count at import. Both are optional, so a sidecar written before them decodes and is never rewritten to add them.

`sequencerInstrument` (`SequencerInstrument` in `Sources/LungfishIO/Formats/FASTQ/SequencerInstrument.swift`) holds what the read names say about the sequencer. Illumina CASAVA 1.8 names, also behind an ENA or SRA accession, give the instrument id, run, flow cell and lane. Names from before CASAVA 1.8 give the instrument id and the lane, and MGI names give the flow cell and the lane. A name that SRA rewrote gives none of these, so `nameForm` reads `notRecorded` and the summary reads Not recorded. The model is never read from the run. `SequencerInstrumentModels` infers it from the instrument id, so `modelsAreInferred` is true, `modelSource` names the table, and an id the table does not list reads Unknown.

| Key | Holds |
|---|---|
| `nameForm` | `casava18`, `illuminaBeforeCasava18`, `mgi` or `notRecorded` |
| `instrumentIDs`, `runNumbers`, `flowcells`, `lanes` | The distinct values in the names, lanes smallest first, at most 16 of each |
| `models`, `modelsAreInferred`, `modelSource` | The model of each instrument id in the same order, always marked inferred, and the source the table cites |
| `namedRecords`, `unnamedRecords` | Reads whose name carried the facts and reads whose name did not |
| `listsTruncated` | True when a list reached its limit |

`recordedReadCount.pair_hash` holds the order-free hash of the adjacent mate pairs (`FASTQPairHashAccumulator` in `Sources/LungfishIO/Formats/FASTQ/FASTQReadLayoutClassifier+PairHash.swift`). For every pair it takes the md5 of the Read 1 sequence, a tab and the Read 2 sequence, reads the digest as a 128-bit number, and adds the numbers modulo 2^128. Names and qualities are left out and the order of the pairs does not matter, so `scripts/repro/rnaseq/gse163196/pairhash.py` gives the same sum for the same pairs. Two bundles with equal hashes and equal pair counts hold the same pairs, up to a chance collision of about 2^-128. An import reads the other sidecars of the project, and on an equal hash and count it warns in words that name both bundles and say a differential expression analysis would count one library twice. It warns and never refuses. The import record carries the same facts as resolved parameters, among them `instrumentIDs`, `instrumentModels`, `readPairCount` and `readPairHash`.

### Why a view never rewrites it

The sidecar's name is not hidden, so `ProvenanceFileHasher.directoryManifest` in `Sources/LungfishWorkflow/Provenance/ProvenanceFileHasher.swift` covers it in every directory digest of the bundle. The bundle's record also lists it as an output, so the bundle carries `provenance/<reads>.lungfish-meta.json.lungfish-provenance.json` with its SHA-256, as both demo bundles do. A rewrite at view time would make that digest and that record stale.

Since lane B3 the FASTQ dashboard keeps the statistics it computes on view in memory instead (plan decision S11). It keeps at most 32 datasets for the session, each while the payload file keeps its device, inode, size and dates, and the view writes nothing into the project (`MainSplitViewController+GenomicsDisplay.swift`). `ReadTimeWriteTests` in `Tests/LungfishAppTests/ReadTimeWriteTests.swift` fails when viewing a FASTQ bundle changes a byte.

An explicit action may still write the sidecar. The imports, the operations that make a bundle, bundle merging, the SRA window and read extraction call `FASTQMetadataStore.save`. The demultiplex metadata drawer saves it when the user saves the drawer (`Sources/LungfishApp/Views/Viewer/ViewerViewController+FASTQDrawer.swift`). Refresh QC Summary saves the statistics it measured, with a record that lists the sidecar as an output (`Sources/LungfishApp/Services/FASTQOperationOutputImporter.swift`).

`<reads>.lungfish-meta.json` is a scientific sidecar that recorded digests cover, not an app cache, so it stays an output and the writer-wide filter keeps its record ([bundle-kinds.md](bundle-kinds.md)).

## Provenance

A FASTQ bundle follows the standard record rule, with a root `.lungfish-provenance.json` and a `provenance` folder that holds `bundle.lungfish-provenance.json` and one record for each output ([reference-bundle.md](reference-bundle.md) describes the writer). Some operations keep a record of their own in the bundle. Read extraction writes `extraction-metadata.json` at the bundle root (`Sources/LungfishWorkflow/Extraction/ReadExtractionService.swift`), and the finder in `Sources/LungfishWorkflow/Provenance/ProvenanceRecorder+SidecarLookup.swift` reads it by name. pbAA clustering writes `artifacts/pbaa-clusters/<id>/pbaa-clustering-provenance.json` beside each set of clusters (`FASTQPBAAArtifactStore` in `Sources/LungfishIO/Formats/FASTQ/FASTQPBAAArtifactStore.swift`).
