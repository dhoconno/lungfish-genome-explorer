# Pangenome Explorer · interoperability profiles 1–3

Local Preview, December 2026. Use the [task guide](../user-manual/chapters/appendices/file-formats.md#pangenome-explorer-local-preview) to import a graph, inspect a branch or filter a matrix. This document describes the tested subset and the information that survives export.

## Project workflow

Open a writable Lungfish Genome Explorer (LGE) project. Choose **File > Import Pangenome…** (⌥⇧⌘P) to import one source. LGE writes a new `.lungfishpan` directory under `Imports/` in that project. Select its row in the project sidebar. The center viewer and right Inspector share the same dataset. **Bundle** gives source details. **Selected Item** gives graph evidence or family calls and filters. **Browse** opens a graph search and component picker in the center pane.

The menu and sidebar drops of raw graphs, tables and legacy files run the same CLI import. Drops of directory bundles between projects use the existing project copy route. **Operations** shows progress, cancellation and the replay command.

```bash
lungfish-cli import pangenome graph.gfa --project Study.lungfish --format json
```

The source can also be a GBZ v1 archive, a sorted multisample VCF, a binary Rtab, an earlier single-file snapshot or a directory bundle. The project must already exist. With `--format json` the CLI sends version 2 events to standard output. The completion gives the published bundle path in `outputs[0]` and a `pangenome` artifact with role `bundle`. Without that option the command prints a human-readable summary. The recorded replay command includes `--format json`.

The portable receipt stores the project as `@/` and an external input as `<external>/<filename>`. To replay a receipt outside LGE, supply the actual project and source paths. Verify the source against its recorded checksum first. **Export > Original File…** recovers the exact GFA or Rtab from the bundle. Replaying a bundle import also needs its original manifest and any saved view that the import read.

## Working and experimental inputs

| Source | Mode and scope | Index and semantics | Evidence and limits |
|---|---|---|---|
| GBZ v1 | Experimental native reader for sampled, named, bidirectional GBWT v5 and GBWTGraph v3 | Checkpoints for reference paths, local reconstruction of all traversing walks | [Version 3](#indexed-gbz-bundles-version-3) |
| VCF 4.x with samples | Experimental, plain text or BGZF | Indexed reference start positions and sample genotypes | [Version 2](#indexed-cohort-variant-bundles-version-2) |
| [GFA 1](https://gfa-spec.github.io/GFA-spec/GFA1.html) 1.0 and 1.1 | Working. Local text, gzip and BGZF, H/S/L/P/W. Header optional. | Segment and link lookup, source-order visits and per-path interval index. DNA with IUPAC ambiguity symbols. P names are opaque by default. W sample, haplotype, contig and fragment boundaries remain distinct. | [vg 1.79.0 P+W and all-P fixtures](../../Tests/LungfishIOTests/Resources/Pangenome/README.md). Four source rows spell exactly in both encodings. Alignment gaps and original alignment columns cannot be recovered. |
| GFA 1.2 | Experimental, same compression. J and semicolon-separated P steps. | Retain distance and uncertainty. Components and adjacency support exclude jumps. A jump prevents a continuous path axis and exact FASTA. | Synthetic gap and distance-conflict cases. No complete scaffold interpretation. C records stay in the original, with a warning. Nonstandard single-letter extensions are retained in the original with a warning. GFA2 record types, missing endpoints and missing required links reject the file. |
| [rGFA](https://github.com/lh3/gfatools/blob/master/doc/rGFA.md) | Experimental extension of the GFA reader. | SN, SO, SR and length give a reported interval and rank when valid. No reference or sample is selected on that basis. | minigraph 0.21-r606. Two known traversals reproduce the input sequences. Neither traversal occurs as a stored path in the output. |
| [PanSN](https://github.com/pangenome/PanSN-spec) | Experimental naming convention. Confirm a printable one-byte separator on P names. | Exactly three nonempty fields with a numeric middle field. Unmatched names stay unmapped. W metadata takes precedence. | vgP.gfa. No arbitrary name splitting, assumed ploidy or phase inference. |
| Binary gene_presence_absence.Rtab | Working. Plain UTF-8 TSV, literal Gene header, unique family and sample names, rectangular rows. | Dense byte cells, 1 present, 0 absent, NA, dot and empty missing. Rows with no callable samples have no frequency. Core requires at least one call and present × 100 ≥ threshold × callable. | Synthetic matrix and [upstream Roary 3.13.0 example](https://github.com/sanger-pathogens/Roary/blob/0ed3d0fb8abc4feb7b438158b33fa57812f56fa7/t/data/expected_gene_presence_and_absence.Rtab). No local Roary run. [Panaroo](https://github.com/gtonkinhill/panaroo/blob/master/docs/gettingstarted/output.md) files must fit this subset. Producer-specific CSV, counts, members, copy number and orthology are outside it. |
| .lungfishpan bundle v1 | Working. Project directory bundle with one embedded graph or matrix and a saved view. | Check the manifest against the embedded source. Rebuild indexes in memory. Selections reference input order. | [PangenomeBundleTests](../../Tests/LungfishIOTests/PangenomeBundleTests.swift) cover import, copies between projects, missing originals, duplicate names and damaged bundles. No linked source or external index. |
| Earlier single-file .lungfishpan | Legacy input only. Import an LGEPAN01 snapshot through the same menu. | The importer validates the embedded source and session, then creates a directory bundle. | The legacy file stays untouched. The matrix migration test preserves the original names, pinned sample, filter and threshold. |

Segment IDs and sequence content are independent. Reverse traversal flips orientation and complements DNA. The reader verifies oriented suffix and prefix equality for a single M or = overlap, including 30M, before trimming the next segment. An omitted overlap must resolve unambiguously. Symbol comparison is case-insensitive, so two Ns retain the ambiguity. A missing sequence marked * supplies no bases. Keep LN when available. Do not resolve UR. Walks need 0M links. Inexact, complex or conflicting overlaps disable exact reconstruction of the affected path. Optional tags retain their type code and value. Edge tags are available only through the original file in this UI. Validation does not interpret every tag payload.

### Coordinates, support and output

- Index intervals are zero-based half-open within one P record or W fragment. A known W start places that fragment on its contig. Stable intervals have a separate namespace. A displayed base or step starts at one. A shared overlap can have several covering visits. No projection across gaps, across contigs or from node identity alone.
- One occurrence identifies a source path record and step. Branch support requires consecutive steps with both orientations matching the display. Reverse View reverses all records. Each record counts once, even after repeated visits. Denominators cover the whole file, including unrelated components. Mapped samples count once. A nonmatch gives no evidence of biological absence, genotype or coverage.
- **Original File** is the GFA round trip for this release. It includes compression, comments, ordering and opaque metadata byte for byte. No rewritten or subgraph GFA export. FASTA loses topology and tags. A matching-path export includes each complete matching record once. The TSV carries individual visits with one-based source step, zero-based fragment offset and file-wide totals. The SVG is a schematic of the loaded one-hop neighborhood. It coalesces identical oriented endpoints with the same overlap and kind, includes all its pages and flags clipping.
- Filtered Rtab exports current row and column order, normalizes missing cells to NA and uses LF. Samples sort by name with pinned columns first. Keep the original to recover the exact table. Export outside the source bundle. Once imported, the original drive is unnecessary if the project itself remains available. The standard .lungfish-provenance.json sidecar names the source, checksum, export and settings. It can contain local paths. The [CLI scope](../contracts/CLI-EQUIVALENCE.md#scope) excludes exports. The viewer creates no managed scientific analysis, calls or inferences.

## Conversion and future adapters

| Status | Data | Required checks |
|---|---|---|
| External conversion only | [vg](https://github.com/vgteam/vg/wiki/File-Types) VG, XG, unsupported GBZ encodings, [Minigraph-Cactus](https://github.com/ComparativeGenomicsToolkit/cactus/blob/master/doc/pangenome.md) or [ODGI](https://odgi.readthedocs.io/en/latest/rst/commands/odgi_view.html) OG | Supply a GFA 1 export. Only the vg fixture commands above have been tested. Retain source and converter version, compare IDs, translations, oriented steps, fragment boundaries, reference tags and spelled sequences. Compressed paths may expand or disappear. No bundled converter. GBWT alone may lack the graph. |
| Planned evidence | GAF, compressed GAF, GAM and GAMP | Bind the exact graph digest and namespace. Keep alternative alignments, mapping quality, edits, query strand and multiple possible occurrences per alignment separate. A gap or unplaced alignment cannot support a base call. The Explorer does not load alignments, map reads or call variants. |
| Planned companions | Local segment FASTA, LGE references, BED, GFF3, GTF, PAF, BAM, CRAM, bedGraph and bigWig | Validate checksums, lengths, contigs, indexes, strand and coordinate maps before display. Missing or nonunique projections remain explicit. No implicit join by label. |
| Planned separate workflows | Phased VCF or BCF and exact reference, family CSV, counts and memberships | Construction requires a recorded, versioned procedure including phase blocks, missing genotypes and symbolic events. Preserve distinct family, gene and sample IDs. |
| Unsupported | [GFA2](https://gfa-spec.github.io/GFA-spec/GFA2.html), HAL, MAF, FASTG, AGC or a directory of assemblies | Require independent readers or a documented conversion. Never assume GFA 1 path semantics. |

All planned rows lack native reader, index, export and producer qualification in the Explorer. Existing linear LGE tools are separate.

### Plug-in registration

The native GBZ, GFA, cohort VCF and Rtab readers use the existing LGE runtime. The producer programs used for test fixtures are optional development tools. This Preview adds no supporting software or database.

Register any new runtime dependency through the [plug-in registry](../../Sources/LungfishWorkflow/Conda/PluginPack.swift) before connecting it to an import, conversion or analysis. Add managed software to the existing tool lock and its version checks. Connect each supporting database to the pack by managed database ID and use the [database registry](../../Sources/LungfishWorkflow/Databases/DatabaseRegistry.swift) for local state and verification. Expose installation, status and removal through Plugin Manager. Test missing, incompatible, installed and removed states. Never download a dependency from the viewer or follow imported resource links automatically. User-imported datasets remain project bundles.

## Storage and design decision

LungfishPangenomeUI supplies the project viewer and Inspector through a shared `PangenomeWorkspace`. The SwiftUI views read immutable LungfishIO values. The project sidebar remains available during exploration. The matrix uses compact rows with standard macOS selection, checkmarks, minus signs and question marks. Whole-graph layouts obscure repeats. [Bandage](https://rrwick.github.io/Bandage/) motivates orientation-aware local structure, [Sequence Tube Maps](https://pubmed.ncbi.nlm.nih.gov/31368484/) motivate following recorded paths, and [Panache](https://pmc.ncbi.nlm.nih.gov/articles/PMC11730171/) motivates a separate presence view. The first recorded visit is a convenient, replaceable anchor. Components and segment search also expose unvisited cycles and isolated segments. A branch with no recorded path remains visible. Compare alternatives checks differing next steps at the displayed visits, stopping at a jump or 64 steps. The first shared step must be the same in both orders and unique within each scanned suffix. The distance excludes the split and rejoin segments. Overlapping flanks or unknown offsets suppress that distance. This local comparison does not classify bubbles or assign homology.

The v1 snapshot reader bounds the source at 512 MiB, expanded graph at 384 MiB, line at 64 MiB, segments at 1.5 million, links at 2.5 million, steps at 6 million and paths at 200,000. Additional work and tag limits apply. Rtab limits are 128 MiB, one million rows and 20,000 samples. Path FASTA is limited to 256 MiB and matching-path output to 128 MiB. The graph reader uses a temporary source copy, streams decompression and validates before publishing a snapshot. Input bytes, parsed records and indexes are resident. Import may need another source-sized buffer. Test a paged store before increasing limits for larger graphs or less memory.

### Indexed cohort variant bundles (version 2)

The File menu and CLI accept sorted, local VCF 4.x text or BGZF streams with one or more sample columns. Use `.vcf` or `.msvcf` and optionally `.gz` or `.bgz`. Ordinary VCF drop and open routing stays with the linear viewer. Select **File > Import Pangenome…** to choose the cohort interpretation explicitly. A separate tabix index is unnecessary. The implementation uses Foundation, CryptoKit and system zlib with no new runtime package or database.

Version 2 retains the same project directory extension, publication protocol, receipt and core manifest fields. The manifest binds the cohort source facts to the SHA-256 of `loci.json`. The immutable `dataset.pan` is the exact original VCF byte stream. There is no LGEPAN01 prefix. The JSON index stores ordered samples, contiguous contig ranges, one-based start coordinates and global ordinals, checkpoints at each contig and every 2,048 records within it, and SHA-256 per 1 MiB source page. A checkpoint locates a block and byte offset within its expanded bytes. Import streams the source, validates ordering and compression, and checks the header and first site. Later FORMAT and genotype errors surface at query time. Opening verifies index identity and structure and source size. Queries verify touched pages and BGZF member checksums. This detects accidental changes and does not authenticate an untrusted producer.

A query uses inclusive VCF POS bounds. Filters on GT do not change the site counts. Results retain same-position rows, ploidy, missing alleles, allele order, separators and FORMAT/PS. INFO/PS and FORMAT/PS have different meanings. REF and ordered ALT define the genotype indices. The viewer leaves FORMAT/LAA, LAD and LPL uninterpreted. It counts nonzero indices in complete calls and separately flags partial calls with a nonzero allele. An index can refer to a star or symbolic allele. This measures recorded genotypes only. No phasing, population frequency, structural-variant overlap or graph reconstruction is inferred. The VCF pane has no saved session or export in this Preview.

Validation ceilings are 256 GiB of input, 96 MiB of encoded index, 100,000 contigs, 20,000 samples and one billion rows. These independent checks do not guarantee that a file near multiple limits will fit. A selected site can be at most 16 MiB. A query can decode up to 32 MiB of rows and two million sample calls. Large lines outside the requested interval can be indexed from their prefix. The display reserves one look-ahead row and shows at most 500 records. Dense windows can be narrowed. A single start with excess rows cannot be completely displayed.

**Interoperability.** Use the [VCF specification](https://samtools.github.io/hts-specs/) and confirm the release and FASTA identity independently. The [HPRC Minigraph-Cactus catalog](https://github.com/human-pangenomics/hpp_pangenome_resources#minigraph-cactus) distinguishes raw bubbles and decomposed reference projections. The v2.1 GRCh38 cohort was exercised in the local Preview. Its projection cannot substitute for GBZ paths. [Illumina joint genotyping](https://support-docs.illumina.com/SW/dragen_v42/Content/SW/DRAGEN/gVCFGenotyper.htm) and [DRAGEN reference construction](https://emea.support.illumina.com/sequencing/sequencing_software/dragen-bio-it-platform/product_files.html) are separate uses of multisample variants. The inspected hg38 v6 collection contains an encrypted graph input, not a readable text VCF. LGE cannot load that binary, encrypted archives, or DRAGEN hash tables. Dense VCF syntax is tested with a synthetic BGZF example. Native BCF, sparse spVCF and gVCF reference-block interpretation are outside this profile.

#### Repeat the human-scale check

With SwiftPM debug products built and a developer installation of Tabix already available, supply the local project, its indexed cohort bundle and the independently indexed original BGZF file. This is a development test. No application feature invokes the test executable or downloads a database.

```bash
swift build --product lungfish-cli
python3 scripts/pangenome/check-cohort.py "$PROJECT" "$PROJECT/Imports/HPRC.lungfishpan" "$SOURCE/HPRC.vcf.gz" --tabix "$(command -v tabix)"
```

The script builds an optimized copy of the production IO sources. It measures opening the project bundle and 100 deterministic 1 kb queries, then compares hashes of ordered site fields and all GT and FORMAT/PS entries to independently decoded Tabix results. It excludes QUAL, unrelated FORMAT annotations and overlaps whose POS precedes the window. It fails on a truncated page. Import, full app startup and interface rendering are separate measurements. The HPRC v2.1 Minigraph-Cactus GRCh38 run used 38,040,016 rows, 232 sample columns and 57 contigs. For the native integration test, point `LUNGFISH_PAN_EXISTING` at a disposable project with the public HPRC cohort, mitochondrial GFA, chr6 extract and chr21 structural-variation GFA and run `swift test --filter PangenomeRouteTests/testHumanProjectRoutes`. Raw samples and screenshots stay outside the repository.

### Indexed GBZ bundles (version 3)

The [HPRC v2.1 Minigraph-Cactus GRCh38 archive](https://github.com/human-pangenomics/hpp_pangenome_resources#minigraph-cactus) exercises the entire import, not a regional export. The original GBZ is 5,492,627,216 bytes, SHA-256 `11d6047f79575ffb83757462484bad134ed20928bd2c8171ec52e35a54976e2b`. The input version and project bundle version are independent.

**Input contract.** Read Simple-SDS [GBZ v1](https://github.com/jltsiren/gbwtgraph/blob/master/SERIALIZATION.md) containing [GBWT v5](https://github.com/jltsiren/gbwt/blob/master/SERIALIZATION.md), named bidirectional paths, jltsiren/gbwt document samples, metadata v2 and untranslated GBWTGraph v3. The reader expects document samples within 4,096 LF steps. Newer compressed layouts, segment translations, plain GBWT and externally compressed archives require another adapter. Validate the producer's fragment convention before using coordinates. LGE interprets the metadata fragment as a zero-based absolute offset, as in the tested HPRC archive. Running fragment numbers cannot establish absolute positions. Overlapping fragments on one track are rejected.

**Storage.** `dataset.pan` is an unchanged GBZ copy. `manifest.json` records kind `gbz`, version 3, the input checksum, counts and index checksum. `loci.json` contains one SHA-256 per MiB and base, handle and visit checkpoints every 512 steps. Limits include a 256 GiB archive, 60 MiB of checkpoints and 96 MiB of index JSON. Reopening verifies metadata and the index. The positional reader checks pages as loaded, with independent bounded caches. Reimport to rebuild the index. No service, downloaded database, converter or additional plug-in is involved. The ordinary project provenance and atomic staging rules apply.

**Coordinates.** The picker uses declared reference samples and generic paths, falling back to the first sample when none are available. Distinct phases get separate tracks. HPRC has 139,520,381 nodes, 53,150 named source fragments and 233 sample labels including the two references. The 219 selectable tracks cover 292 declared reference fragments. Search positions are inclusive and one-based. The viewer stays within the fragment containing the focal base and reports gaps. A shared node can have different positions on GRCh38 and CHM13.

**Evidence.** The local graph includes oriented reference steps and two hops of neighbors. Consecutive incoming rank intervals identify the roots of local walks. Follow each exact visit, retain the forward member of each bidirectional pair and label the result with its archive path ordinal, source fragment and local entry visit. A path may leave and reenter. Only the anchored local walk receives an absolute offset. Graph details shows directional records. Branch buttons count visits from both directions, including references and repeated passes. The Inspector deduplicates by label, separates references and distinguishes clipping from recording boundaries. These observations cannot estimate population prevalence, infer missing sequence or recover a deletion that bypasses the entire window. Long alternative routes may leave the displayed graph before rejoining.

**Chromosome overview.** The viewer uses the verified version 3 project index directly. Recorded ranges are one-based inclusive. Adjacent zero-based checkpoint starts a and b within one fragment enclose 512 reference steps. A bin overlapping k bases receives 512 × k / (b − a) estimated steps. Divide by the number of measured bases in that bin and multiply by 1,000. Preserve gaps and omit the terminal interval from the estimate because its step count is unknown. A measured bin can look uniform at sub-block scales. The estimate is a segmentation summary, with no variant or population interpretation. The baseline and bars are clipped to recorded intervals. Wider address ranges frame the overview and request a bounded local graph at the midpoint. Panning the local ruler previews the new interval before committing a read. Older generations cannot install a superseded frame.

**Subway map.** GBZ and path-bearing GFA share a native schematic view. Each focal occurrence supplies a signed walk with up to five steps on either side. Normalize the strand before grouping by the exact step vector and focal ordinal. Stop at jumps or fragment boundaries. A progressive alignment anchors both flanks independently on signed segment identities. An alignment column has no genomic coordinate meaning. A line follows the recorded order even when a shorter route bypasses intervening stops. No edge is used to synthesize another traversal. Line counts include repeated passes. For GBZ the copy counts use distinct sample and haplotype pairs outside the declared RS reference samples, computed separately for each departure and route. They are not additive.

The map retains at most six representatives, prioritizing the followed walk, selected branch, distinct departures and then support with a stable input-order tie break. After 512 candidate signatures, space is reserved for additional departures. The GBZ Routes table exposes the bounded catalog, including representatives outside the six map slots. It reports uncatalogued visits separately. Slot numbers are local. Counts and examples from distinct source pieces can share a label. Omitted visits remain in the reported total. Above 131,072 focal visits or a 64 MiB cumulative identifier budget the map declines to draw, leaving Graph details available. A route example retains the exact source record, step and orientation. This is an ephemeral projection. The file schema, project boundary, provenance and software registry are unchanged.

**Fixed bins and direct reference scans.** Fixed 25,000 and 100,000 base intervals start at 1 + k × width. LGE expands the scan to whole edge bins within the reference extent. A partially visible bar keeps its full value. For up to 1,000,000 bases, a background reader seeks to each intersecting reference fragment and follows its exact GBWT visits. It counts the last base of a reference step when the corresponding oriented node has at least two distinct nonterminal successors with recorded visits. A step ending outside the scan contributes no split. The same node can contribute at different positions on the walk. The scan excludes unrecorded intervals and never connects fragments. It caps work at 250,000 overlapping steps and 12,000,000 decoded runs and edges. The reported density denominator is recorded bases. A direct count and the coarse segmentation estimate are different quantities, with separate labels. Neither is an allele-frequency estimate.

**Local query reuse.** During a single query, the reader reuses the LF offset shift only within a single run bounded by its neighboring document samples. Cancellation and traversal limits continue to apply. The UI may retain one bounded previous page. It matches both reference track and requested window, including the focal base. A dense retry remains labeled with its original width.

**Budgets.** An individual local graph window is limited to 5,000 reference bases, 8,192 segments, 16 MiB of decoded segment sequence, two million oriented visits and 20,000 walk pieces. Extra limits bound document samples, runs and total lookup work. On a density limit the viewer can retry with 100 bp and then a single base. Each retry stays within the originally requested window and retains the focal coordinate. It reports the reduced extent or an error. Saved views and regional exports are currently unavailable for GBZ.

#### GBZ subway map

**Small cohorts.** In the current Preview, a GBZ with all samples tagged as coordinate references, 2–64 sample/phase identities, up to 256 paths, at most 40 million oriented visits and a node ID span of up to two million can use an in-memory visit index. Additional guards limit fragment size, total runs, branch records and search work. Unavailable cohorts retain the sampled read or density. The index belongs to the open graph. It expands forward visits once and uses a reverse lookup by canonical node. Reverse traversal is implicit. Storage per forward visit is 16 bytes plus a four-byte offset per node slot. Archive files are unchanged.

For an interval through 100 kb, one lane represents each sample and phase across all fragments. The primary drawing selects a single anchor chain, in either orientation, using ordered steps unique in the reference context and the candidate fragment. Highly recurrent seeds are excluded. This schematic can select a paralog in repetitive sequence. Unplaced and partially placed members remain in the cohort. Exact window crossings are a separate measurement. Two distinct boundary nodes must occur consecutively among all visits to either boundary, in compatible orientation on one fragment. The reference itself can have several or no such pairs. Every complete signed match of the selected feature step sequence is sought across both orientations, including repeats. No gaps are stitched. Searches have separate work limits and the map indicates incomplete evidence.

Grouping uses attribute hints named `inferred_*_groups` on corresponding annotations, or similar labels if hints are unavailable. Slashes mark alternatives. A gene label before an asterisk identifies the lookup stem. A suffix of `-like` is flagged as related. Exact name or identifier comparisons apply to other feature types. Groups partition the displayed members by feature evidence or crossing state, without inferring lineage or merging graph walks. Each reference annotation retains its own assembly coordinates. An annotation count can include overlapping paralogs, projections and multiple fragments. A bypass on the map skips all reference feature nodes between two anchors. It may represent alternate sequence. Flanking paths instead reports the exact length between the two immediately adjacent bases.

**Compare.** Up to 49 shared anchors define at most 48 intervals in reference order. A number names a distinct signed walk within one column. It has no meaning across columns or after navigation. Reverse paths are normalized for comparison, with placement and direction evidence shown separately. Repeated boundary visits prevent a unique pairing. Across missing anchors, a bridge between unique, consistently oriented outer anchors can show a skip or a nonempty alternate interval. Intermediate block assignments remain unresolved. Missing evidence alone never implies gene loss.

**Across genes.** When the selected gene carries exactly one inferred grouping attribute, compare that same attribute on all fully contained gene records from the matching annotation track on the indexed fragments of each assembly. Intersect nonempty candidate sets and retain ambiguous sets. An empty intersection with evidence is conflicting. Missing evidence stays separate. More than 10,000 queried records per assembly or a failed query yields unavailable. These summaries span fragments independently of the viewport and cannot establish recombination.

**Sampled mode.** The coordinate map reads the indexed reference and at most 24 alternate starts spread over left-end ranks. It displays the reference plus up to five complete examples between the same oriented boundary segments. The search uses the first signed right-end arrival. It can miss duplications extending past that endpoint, longer insertions, paths bypassing either boundary and low-frequency walks. A repeated reference endpoint can restrict the result to the reference alone. These examples cannot establish population frequency, structural variant calls or absence. Line lengths count spelled bases after trimming the two ends. Below 1 kb the diagram crops a context of up to 1 kb within one fragment.

The horizontal axis uses reference coordinates. A longest increasing chain of unambiguous signed segment matches bounds intervals where the underlying steps differ. An insertion between adjacent anchors has zero reference width and receives a minimum visible mark. Adjacent deviations can merge at screen resolution. Neither their display width nor their height measures alternate length. No sequence alignment is inferred. A path can differ at the selected position or skip it entirely. The local stop and route views instead group visits at the focus.

The settled map traces intervals through 100,000 bases with a 100,000-step cap per path, at most 1.5 million alternative traversal steps, and an alternate length bound of max(16,384, 3 × query width). Wider intervals and unavailable traversals use the reference profile. No graph is interpolated across a missing fragment. A gesture transforms the last available drawing during motion. Archive work begins after settlement.

#### Project reference annotations

The GBZ viewer can bind one project-local `.lungfishref` to the selected reference. A unique exact assembly label or accession match selects the source automatically. A source without either requires explicit confirmation. Conflicting labels and ambiguous contig aliases are rejected. The project must supply the index. No new service, database or projected coordinates are created. Metadata agreement alone cannot prove sequence identity.

Both **Go to Feature** and **Go to Gene** use the native reference index with read-only handles. The first command focuses the shared drawer, with no preference for genes. The second retains the direct gene shortcut. The drawer accepts `feature_id=` for exact case-sensitive matches on the parsed ID attribute. This filter applies before limiting rows and when exporting the filtered table. It creates no persistent index. The drawer covers indexed feature types on mapped sequences. Selection uses the track ID and database row ID. A genomic interval [start, end) in storage becomes [start + 1, end] on screen. Only features fully within a mapped reference extent can be navigated. The wide overview requests gene rows. At 5,000 bases or fewer, and on the local navigator, requests include all feature types and draw recorded blocks. The interval reader refuses requests over 5,000 records per index or combined, with guidance to zoom in. Drawer filters and the local display are separate unless the viewport filter is enabled.

**Flanking paths** uses the full outer genomic span of a selected feature, including gaps between blocks. Both neighboring bases must be present on one reference track. The reader follows recorded GBWT visits on the same fragment, preserving orientation, repeated occurrences and bypasses. It reports spanning visits and distinct path records separately. The distance excludes the anchors. One-sided observations, repeated anchors and search limits are not deletion calls. Neither a traversal nor its length proves orthology, gene content or expression. Paths missing both exact anchors are outside this report. The maximum selected interval is 1 Mb and work limits apply independently of the 5 kb induced graph budget.

#### Repeat the GBZ checks

Use an existing local project with sufficient room for the original archive plus the index. Only the final command requires the named public benchmark, imported as `HPRC.gbz` into a disposable test project.

```bash
swift build --product lungfish-cli
lungfish-cli import pangenome "$SOURCE/HPRC.gbz" --project "$PROJECT" --format json
bash scripts/pangenome/check-gbz.sh "$PROJECT" "$PROJECT/Imports/HPRC.lungfishpan"
LUNGFISH_PAN_GBZ_EXISTING="$PROJECT" swift test --filter PangenomeRouteTests/testWholeGenomeGBZProject
```

The optimized IO benchmark checks one midpoint per indexed fragment and an uncovered base in every internal gap. For the exact HPRC digest it also checks oriented nodes, local 101-base SHA-256 values and outgoing visit counts at eight loci across three zoom levels. The expected values were obtained with vg and an independent GBWT decoder. Startup, import and rendering are separate measurements. This sweep weights fragments equally, including short contigs. It is not a uniform sample of genomic bases. The small synthetic vg fixture and its generation command live with `PanGBZTests`. No raw HPRC input belongs in the repository.

### Project bundle layout

The remaining layout describes version 1 graph and family bundles.

`PangenomeBundle.importFile` validates the graph or family source before publication. It stages a hidden folder in `Imports/` and uses an exclusive rename on the same volume. If the name already exists, the new bundle gets a number. Reimporting a directory bundle carries its saved view into the new snapshot. The previous project and original source can then go offline.

| Member | Contents and validation |
|---|---|
| `manifest.json` | Outer version 1 manifest with a new UUID, ISO 8601 creation date, origin, importer and source facts. The reader verifies the source name, raw byte count, SHA-256, kind and counts against the parsed snapshot. Graph sample counts here include only named W samples. Matrix counts include all sample columns. |
| `dataset.pan` | The initial session and original bytes, including any compression. No external paths or remote fetches. The inner LGEPAN01 format also identifies legacy single-file input. |
| `.lungfish-provenance.json` and `provenance/` | Import record and output records from the shared workflow. The command, input hashes, destination, settings and hashes of the published manifest and snapshot describe this import. Check local paths before sharing. |
| `.viewstate.json` | Optional version 1 session with `sourceSHA256` matching the original bytes. **Save View** writes it separately. Adding or removing a bookmark saves the current view too. Unsaved changes are temporary. Read-only projects cannot save view changes. |

The session holds graph selection, bookmarks and the optional PanSN separator, or matrix filters, pins, sort and threshold. The selected family row and navigation history are temporary. Source checksums detect damage, without authenticating the author. If a saved view fails the version or SHA-256 check, the project viewer warns and shows the original dataset. Importing that damaged bundle into a new project fails. Unsupported bundle or snapshot versions fail validation.

The snapshot starts with eight ASCII bytes `LGEPAN01`, a four-byte big-endian unsigned JSON byte count and 32 raw SHA-256 bytes of that JSON. The UTF-8 JSON occupies at most 1 MiB. The remaining bytes are the original source.

Example inner snapshot header for the checked-in vg.gfa fixture, with zero-based record and step indices

```json
{
  "version": 1,
  "sourceName": "vg.gfa",
  "sourceSHA256": "fce7b390bef1dc91a3acb508c8d781d031f3c2249547de81f516e4c9e20477b0",
  "session": {
    "selection": {"pathIndex":0,"stepIndex":0,"segmentID":"2","reverse":false,"segmentReverse":false,"branch":{"id":"3","reverse":false}},
    "bookmarks": [], "family": "", "sample": "", "threshold": 100,
    "pinned": [], "pinnedOnly": false, "coreOnly": false, "sort": 0
  }
}
```

### Proposed companion exchange v1 · planned

The following separate JSON and UTF-8 TSV tables describe a future explicit adapter. The bundle reader does not accept them. Require schema, namespace, source digest, coordinate system, producer, version and parameters. Tables, ploidy, masks, warnings and inference records are optional. Absent ploidy stays unknown. Nonempty inference records must name the method, version, settings and supporting evidence IDs. Resolve only explicitly selected files after verifying their digests.

```json
{
  "schema": "lge-companions/1",
  "namespace": "synthetic-vg-alignment",
  "sourceSHA256": "fce7b390bef1dc91a3acb508c8d781d031f3c2249547de81f516e4c9e20477b0",
  "coordinates": "fragment-local-0-based-half-open",
  "producer": {"name":"vg","version":"1.79.0","parameters":["construct","-t","1","-M","aligned.fa","then","convert","-t","1","-f","aligned.vg"]},
  "warnings": [], "sampleMapping": "samples.tsv", "ploidy": null, "masks": [], "inferences": []
}
```

```tsv
record_index_0based	sample_id	haplotype	contig
1	sprout	1	leaf
2	sprout	2	leaf
3	sprout	3	leaf
```

```tsv
feature_id	record_index_0based	start	end	strand
example_interval	1	4	6	+
```

## Reproduction

Run `swift test --filter 'Pangenome|PanDocument|GFAInterval'` from the checkout. To include the live Operations import, build `swift build --product lungfish-cli` first and export `LUNGFISH_CLI_PATH="$(swift build --show-bin-path)/lungfish-cli"` and `LUNGFISH_PAN_CHECK_CLI=1` before running the tests. This keeps the development binary lookup out of the running SwiftPM test process. For larger inputs use `python3 scripts/pangenome/generate-benchmark.py` with a new output directory, set LUNGFISH_PANGENOME_BENCHMARK to that directory and run the benchmark test. See [producer commands and digests](../../Tests/LungfishIOTests/Resources/Pangenome/README.md).
