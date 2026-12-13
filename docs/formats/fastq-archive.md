# Archive metadata in FASTQ bundles

A download can include an optional `Archive/` directory in a
`.lungfishfastq` bundle. Opening a bundle without it creates no files.
Refresh Archive Metadata adds a snapshot without fetching sequence data.

| Path under Archive | Contents |
| --- | --- |
| `objects/<sha256>.<xml|csv|json>` | Unmodified public metadata response shared across snapshots |
| `snapshots/<uuid>.json` | Initial version 1 manifest |
| `snapshots/<uuid>/manifest.json` | Refresh manifest with its provenance alongside |
| `reviews/<uuid>.json` | Separate reviewer note or correction with author, date and snapshot ID |

Each manifest names the run and retrieval date. Its records identify
the provider, record kind, accession, source URL and retrieval status.
A present response has a digest and byte count. Multiple locators may
refer to one combined document. Resolve files relative to the bundle,
reject links and verify the size and SHA-256 before reading. A partial
snapshot leaves earlier records available. A review does not modify
archive data or analysis settings.
