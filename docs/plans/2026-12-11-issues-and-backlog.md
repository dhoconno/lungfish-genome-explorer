# Issues 39 and 40, then the ranked backlog (the IB plan)

Status: active. Issues 39 and 40 remain open as of December 27, 2026. Check the remaining work against the current release before selecting the next backlog items.

Round 2 applied on 2026-12-11 by `lge-planner` to the draft (`SCR/plan/PLAN-DRAFT.md`), from the five challenges (`SCR/challenge/*.md`), the votes (`SCR/votes/*.md`) and the rulings `SCR/rulings/BIO-RANKS.md` and `SCR/rulings/SWIFT-SANITIZER.md`. SCR is `~/lungfish-phase-records/bio-s1-2026-12-11`, and `SCR/plan/ROUND2-CHANGES.md` lists each change with its source. Every `path:line` is at `28b7a8b6b` (origin/main, 2026-12-10) unless it says `@27cc35c10d` (the program head, 2026-12-11) or names a records file. At `27cc35c10d` the tsv rows after line 501 sit one line earlier, since `408e88abee` closed one. Lane ids start `IB-`. Records, rulings, votes and lane reports stay in the records folder of the session that runs this plan.

## Name

This plan is not Biomark X. Owner direction O173 and the program plan call Biomark X "Phase 6" (`docs/contracts/OWNER-DIRECTIONS.md:19`), and `docs/plans/BACKLOG.md:3` already reads `Phase now: 6`, which is the backlog's counter for the two-phase rule (`scripts/checks/backlog.py:226-229`). So this plan calls itself the IB plan (issues and backlog) and never "Phase 6", and it names Biomark X only as Biomark X. Decision D2 sets how the Phase now line moves.

## Owner direction

- 2026-12-11, in chat: "OK, based on the experts recommendations, continue fixing issues as appropriate. The goal should be a new Preview release by the end of the weekend with as much of this work as can be completed, plus a plan for what should come next."
- 2026-12-11 21:01. The owner gave no answer in 15 minutes on which way the next plan goes, so the manager took the stated default (`SCR/events.log` 21:01): the panel ranks the backlog, the open remainders of GitHub issues 39 and 40 come first, and Biomark X (O173 to O176) starts only on the owner's word. This plan scopes Biomark X as an option and gives it no lane.
- 2026-12-11, about 21:40 CST, in chat: "The panel should rank the backlog, then create a prompt I can use with a different LLM to ensure that it broadly agrees with the backlog and fixing plan. Make sure to include exact files in the prompt so ChatGPT knows what to evaluate." So the panel's ranking is now the owner's own choice, not a default. Section Ranked backlog lists it row by row, with file and line, for the second model to check. The prompt for the second model is written after round 2 and is not part of this plan.
- Standing rules: `docs/contracts/OWNER-DIRECTIONS.md` and `docs/contracts/SCOPE-AND-DELIVERY.md:44-49` (at least 12 lanes, a computed budget, at most six exit checks, a phase ends in a Preview). Issue 41 stays out (owner, 2026-12-03). Nothing is posted on GitHub without a yes.
- Not in this plan. This weekend's Preview 2026.11.28 carries these, each in a lane of this session with its brief in `SCR/briefs/` (`SCR/STATE.md:2`):
  - the four BIO S1 fixes: the ClinVar disease name, variant calls lost on extraction, the RNA-seq animal column, and GFF3 features across a circular origin with their 5' phase;
  - the draft's ranks 3, 4 and 5, which BIO ruled S1 (`SCR/rulings/BIO-RANKS.md:1`), in lane VARS1;
  - FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE, an open S1 at the base, in FLDFIX and FLDFIX2 (D10);
  - the export-gff3 phases across the origin, in GFF3EXPORT;
  - SANITIZER-QUADRATIC-ON-ONE-LONG-TOKEN and RNASEQ-GZ-FASTQ-MAIN-THREAD-TOOL, which SWIFT ruled S1 (`SCR/rulings/SWIFT-SANITIZER.md:1`), in SANFIX and RNASEQGZ;
  - the S2 issue-draft fix DRAFTSAN, which lands only once SANFIX's fix S-1 or S-2 is on its branch (`SWIFT-SANITIZER.md:5`).

  Section Ranked backlog lists these rows, marked P, so the table stays complete.

## User outcome

The Preview after 2026.11.28 carries these (2026.11.29, unless another Preview comes first).
1. Issue 39. A person who saved BLAST searches from a Kraken2 result finds each one under that result in the sidebar, or under its sample in a batch. Each is labelled by taxon, sample and local time, read from the search's own record, and one click opens it, also after a relaunch (`GH39-SEARCH-CHILDREN`, `docs/plans/backlog-later.tsv:464`).
2. Issue 40. A TaxTriage result made before v2026.11.24 kept no reference (kept since `477648fc8d`, `Sources/LungfishIO/Formats/TaxTriage/TaxTriageOutputArtifactPolicy.swift:29-35`). Its owner gets the reference back by choosing the run's FASTA, or by fetching the exact accession versions the BAM names, and then Extract Consensus works.
   - A FASTA that does not match the reads is refused in words, and length alone never accepts (D3).
   - The consensus record says where the reference came from and how it was checked.
   - Today the Inspector offers only a new run (`Sources/LungfishApp/Views/Inspector/ClassifierAlignmentInspectorCapabilities.swift:175-179`).
3. Counts, files and records read true:
   - the Rare chip gives a count for a file whose only frequency field is the gnomAD exome or genome one, and a typed AF filter stays on with Rare;
   - a circular GenBank export keeps its sites, and a gzipped circular GenBank reads as circular;
   - a failed run leaves a failed record;
   - the window stays live through a sample metadata import, and a failed inline edit puts the old value back with words.
4. Two tool families that no lane read in the last two phases are compared number by number with the tool run by hand (`docs/contracts/SCOPE-AND-DELIVERY.md:91`).
5. The backlog lists only live faults. The inventories name about 130 filed rows that are already fixed on main (UX 105, ARCH 7, SWIFT 6, QA 4, BIO 5, with overlaps). Each closes against its fixing commit.

## Budget

The budget is computed as `docs/contracts/SCOPE-AND-DELIVERY.md:46` sets, at $20 a point of the week (`docs/plans/2026-11-23-view-state.md:41`). A lane is $24, or $36 when it adds a type, a viewer or a launch. IB-GH40-APP adds a launch, since each Inspector action runs `lungfish-cli` from the app through `CLIProcessLauncher` (`docs/contracts/RUNNING-A-TOOL.md:15`). No other lane adds one (D6). The XCUI gate counts as a lane. Round 2 removed no lane: IB-VARCLIN and IB-CIRCULAR each keep two rows.

| Item | Count | Each | One session | Two sessions |
|---|---|---|---|---|
| Lanes | 16 | $24 | $384 | $384 |
| Lane that adds a launch (IB-GH40-APP) | 1 | $36 | $36 | $36 |
| Sessions | 1 or 2 | $120 | $120 | $240 |
| Packaged candidates | 2 | $100 | $200 | $200 |
| Total | | | $740, 37.0 points | $860, 43.0 points |

- The plan runs in one session, which starts with at least 37 points of the week free (`SCOPE-AND-DELIVERY.md:46-47`). $860 is past the O78 ask line of $750, so a second session starts only after the owner says yes (OQ4).
- If ARCH calls IB-GH40-CLI's new subcommand a type, that lane is $36 too, and one session is $752, past the ask line (`SCR/challenge/SWIFT.md:6`).
- Stop line. At $1,110, one and a half times $740, the manager starts no new lane (`SCOPE-AND-DELIVERY.md:49`).
- This session's opus fix lanes ran 103 to 121 calls, past their 85 line (`SCR/events.log` 20:56 to 21:16). The price stays at SAD's, and the close reports calls and cost for each lane (D15).

## Rows of this plan

At the plan landing the manager moves these rows into the Phase 6 section of `docs/plans/BACKLOG.md`, together with the new row GH40-REFERENCE-REBUILD (section Backlog rows for the manager).

| Row | Where | Severity, field | Lane |
|---|---|---|---|
| GH39-SEARCH-CHILDREN | `backlog-later.tsv:464` | S3 UX | IB-GH39 |
| GH40-REFERENCE-REBUILD | new | S3 BIO (BIO rated it in round 2) | IB-GH40-CLI, IB-GH40-FETCH, IB-GH40-APP |
| VIEWPORT-HOST-REPIN-STALE-BAR | `BACKLOG.md:28` | S? probe, UX | IB-VIEWPORT |
| VARIANT-RARE-TABLE-AF-LIST-SHORT, VARIANT-RARE-CHIP-TYPED-AF-DROPPED | `backlog-later.tsv:399,397` | S3 BIO | IB-VARCLIN |
| GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN, EXTRACT-LOCUS-READ-OF-A-GZIPPED-GENBANK-IS-LINEAR | `backlog-later.tsv:282,626` | S3 BIO | IB-CIRCULAR |
| WORKFLOW-RUN-RECORD-COMPLETED-WITHOUT-OUTPUT, NFCORE-RUN-AND-FINAL-WRITES-NO-FAILED-RECORD, NFCORE-FAILRUN-WRITES-THROW, NFCORE-FAILED-RECORD-EXIT-1-VS-64, RECORD-JOIN-INVENTS-EXIT-0, ANNOT-JOIN-SOURCE-STEPS-WRONG-BUILD | `backlog-later.tsv:300,383,384,385,382,381` | S3 BIO | IB-RECORDS |
| VARIANT-METADATA-IMPORT-MAIN-THREAD, GUI-FREE-SPACE-MAIN-ACTOR, VARIANT-VIEWER-READ-FAILS-DURING-IMPORT, VARIANT-INLINE-METADATA-EDIT-MAIN-THREAD, VARIANT-METADATA-EDIT-WAIT-PER-DATABASE | `backlog-later.tsv:499,448,498,394,493` | S3 SWIFT | IB-MAINACTOR |
| VARIANT-DRAWER-EDIT-GUARDS-LOG-ONLY | `backlog-later.tsv:494` | S3 UX | IB-MAINACTOR (D16) |
| XCUI-F3-LASSO-SAVE-REPLAY, XCUI-F4-IMPORT-EMBEDDING-ALERTS, DEMUX-EXACT-BARE-NAMES-NO-XCUI, and their umbrella WALK-FULL-CONTROL-ROWS-XCUI | `backlog-later.tsv:74,75,50,68` | S3 QA | IB-XCUI |

Why each earns a lane (`SCOPE-AND-DELIVERY.md:54-62`):
- GH39 and GH40. Users met these faults (issues 39 and 40).
- VARCLIN. BIO's ruling keeps these two S3 rows in it (`SCR/rulings/BIO-RANKS.md:22`): the Rare chip shows no count for a gnomAD exome or genome file, and with Rare on a typed AF filter is dropped, so extra rows show (`:399,397`). Its S1 rows ride 2026.11.28 in VARS1.
- CIRCULAR fixes a wrong exported file, a site written as a two-base join (`:282`), and in the same code a circular sequence read as linear behind misleading words (`:626`).
- RECORDS fixes records that claim a run completed, or an exit nobody recorded (`:300,382`). This breaks "A row reads Completed only when its outputs exist" (`SCOPE-AND-DELIVERY.md:105`).
- MAINACTOR stops a hang: every sample metadata import freezes the window while it copies and hashes each variant database (`:499`). The same lines carry D16's unsaved edit.
- VIEWPORT is a probe row.
- XCUI follows the two-walk rule (`SCOPE-AND-DELIVERY.md:25`).
- The two TRUTH lanes are the phase's truth sweep (`:91`).

## Ranked backlog

This is the panel's rank from the five inventories, with round 2 applied, set out for the second model's check. The plan takes ranks 1 to 18. Two rule rows are required by a rule and sit outside the rank. Ranks 19 to 33 fall below the line and stay in the backlog. Rows marked P ride Preview 2026.11.28 in the lane named, and rows marked closed are fixed. Both are listed so that every row the panel weighed appears once. Every `tsv` line is `docs/plans/backlog-later.tsv` at `28b7a8b6b`. The order runs: first the faults users met, then wrong counts, wrong files and bases, wrong records, and hangs. Within a lane, rows go by harm.

| Rank | Row | Sev | Field | Reason | Where |
|---|---|---|---|---|---|
| 1 | GH40-REFERENCE-REBUILD (new) | S3 | BIO | Issue 40: an older TaxTriage result cannot make a consensus, and a length-only restore would let a wrong version pass | `ClassifierAlignmentEvidenceValidator.swift:239-255` |
| 2 | GH39-SEARCH-CHILDREN | S3 | UX | Issue 39: a saved Kraken2 BLAST search has no sidebar row after a relaunch | tsv:464 |
| 3 | VARIANT-RARE-TABLE-AF-LIST-SHORT | S3 | BIO | A file whose only frequency field is gnomAD exome or genome gets no Rare count; its rows are right (BIO-RANKS) | tsv:399, `VariantDatabase+CreateFromVCF.swift:1178` @27cc35c10d |
| 4 | VARIANT-RARE-CHIP-TYPED-AF-DROPPED | S3 | BIO | With Rare on, a typed AF filter on a track without AF is dropped and extra rows show; no number moves from what the chip says (BIO-RANKS) | tsv:397, `VariantDatabase+Query.swift:493` |
| 5 | GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN | S3 | BIO | A between-bases site on a circle exports as a two-base join | tsv:282 |
| 6 | EXTRACT-LOCUS-READ-OF-A-GZIPPED-GENBANK-IS-LINEAR | S3 | BIO | A gzipped circular GenBank is read as linear; it gives a refusal or a named short flank, never a false base, but the words mislead (BIO-RANKS) | tsv:626 |
| 7 | WORKFLOW-RUN-RECORD-COMPLETED-WITHOUT-OUTPUT | S3 | BIO | The record says completed while an expected output is missing | tsv:300 |
| 8 | NFCORE-RUN-AND-FINAL-WRITES-NO-FAILED-RECORD | S3 | BIO | A late nf-core failure leaves "running" and a raw error | tsv:383 |
| 9 | NFCORE-FAILRUN-WRITES-THROW | S3 | BIO | On a full disk the write error hides the real cause | tsv:384 |
| 10 | NFCORE-FAILED-RECORD-EXIT-1-VS-64 | S3 | BIO | The record's exit code differs from the command's | tsv:385 |
| 11 | RECORD-JOIN-INVENTS-EXIT-0 | S3 | BIO | A join writes exit 0 that nobody recorded | tsv:382 |
| 12 | ANNOT-JOIN-SOURCE-STEPS-WRONG-BUILD | S3 | BIO | A join gives a GFF3's own steps the wrong build | tsv:381 |
| 13 | VARIANT-METADATA-IMPORT-MAIN-THREAD | S3 | SWIFT | Every import holds the main actor through a copy and hash of each variant database and a wait of up to 1 s | tsv:499 |
| 14 | GUI-FREE-SPACE-MAIN-ACTOR | S3 | SWIFT | A stalled network disk freezes the window, and only then | tsv:448 |
| 15 | VARIANT-VIEWER-READ-FAILS-DURING-IMPORT | S3 | SWIFT | A viewer read fails at once while the import holds the lock | tsv:498 |
| 16 | VARIANT-INLINE-METADATA-EDIT-MAIN-THREAD | S3 | SWIFT | An inline edit stalls the drawer on a large database | tsv:394 |
| 17 | VARIANT-METADATA-EDIT-WAIT-PER-DATABASE | S3 | SWIFT | About 1 s of freeze for each variant file in an edit | tsv:493 |
| 18 | VARIANT-DRAWER-EDIT-GUARDS-LOG-ONLY | S3 | UX | A failed inline save keeps the unsaved value on screen with only a log line; it rides IB-MAINACTOR (D16) | tsv:494 |
| rule | VIEWPORT-HOST-REPIN-STALE-BAR | S? probe | UX | No row keeps `S? probe` for two phases (`SCOPE-AND-DELIVERY.md:69`) | `BACKLOG.md:28` |
| rule | XCUI-F3-LASSO-SAVE-REPLAY, XCUI-F4-IMPORT-EMBEDDING-ALERTS, DEMUX-EXACT-BARE-NAMES-NO-XCUI | S3 | QA | Walk rows left unwalked twice become XCUI tests (`SCOPE-AND-DELIVERY.md:25`) | tsv:74,75,50 |
| 19 | RNASEQ-EXPORT-ANIMAL-ID-TRIM-MISMATCH | S3 | BIO | The app and the R script count an odd animal id differently; S3 on reach, since only a hand-edited samples file reaches it (D18) | tsv:287 |
| 20 | FASTQ-UNMARKED-PAIRS-ROUTE-VERDICT | S3 | BIO | An older bundle is paired by order on one path and refused on another | tsv:258 |
| 21 | MERGE-DEDUP-PLUS-PLAIN-READS-KEPT | S3 | BIO | A misleading record line, whose fix is a design step | tsv:217 |
| 22 | NAOMGS-STREAM-MATE-SCORES-SHARED | S3 | BIO | A small gap between the CLI's and the app's averages | tsv:272 |
| 23 | EXTRACT-BUNDLE-REGION-WORDS-AND-SILENT-CLAMP | S3 | BIO | A CLI region past the end is clamped, or read across the origin, with no words; filed from a review | tsv:625 |
| 24 | EXTRACT-NO-SPAN-REFUSAL | S3 | BIO | A mixed-strand feature returns its lowest-to-highest span instead of a refusal; the header names the span | tsv:276 |
| 25 | SANITIZER-SECRET-SHAPES-WITH-NO-PASS | S3 | SWIFT | Common key forms are not redacted, and a general warning stands | tsv:596 |
| 26 | REFSET-CANCEL-SLOW-IN-HASH-COPY | S3 | SWIFT | Cancel waits for one large copy | tsv:257 |
| 27 | RNASEQ-ADOPT-CANCEL-BETWEEN-SAMPLES | S3 | SWIFT | Cancel is not checked between samples | tsv:43 |
| 28 | MEM-GUARD-POLICY | S3 | UX | The guard cancels every running operation at once, child-process runs that hold none of the app's memory included, and stops a BLAST row as a person's Stop; lost work outranks wrong words | `BACKLOG.md:41`, `AppMemoryGuard.swift:62-71` |
| 29 | EXTRACT-SPLICED-FEATURE-OF-THREE-PARTS-ACROSS-ORIGIN-REFUSED | S3 | BIO | Refused in words, with no wrong bases | tsv:617 |
| 30 | DEMUX-FLOOR-NULL-MIXED-MATES | S3 | BIO | A flip changes words only (`SCR/rulings/BIO-PROBES.md:8`) | `BACKLOG.md:26` |
| 31 | DEMUX-FLOOR-TRIALS-SINGLE-SET-ASIDE | S3 | BIO | The same ruling | `BACKLOG.md:27` |
| 32 | KRAKEN2-FINISH-TAKES-VIEWPORT | S3 | UX | A finished run moves the view, and no result changes | tsv:363 |
| 33 | CANCEL-ALL-SAVED-AS-QUIT-STOP | S3 | UX | Wrong words only; IB-NOTES names it on the Preview page (D19) | tsv:564 |
| P | VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT | S1 | BIO | Joined values that also hold Conflicting drop out: 4 of 4 measured, count 3 where the chip's rule gives 7. Lane VARS1 | tsv:501, `SCR/rulings/BIO-RANKS.md:7` |
| P | VARIANT-CALLED-HIGH-IMPACT-RAW-INFO | S1 | BIO | The ultra-low-memory import's raw-INFO table counts high impact wrong both ways, 5 of 8 cases. Lane VARS1 | tsv:398, `BIO-RANKS.md:8,24` |
| P | VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR | S1 | BIO | On variant databases of 25 GB or more, the Clinical profile drops ClinVar with no words. Lane VARS1 | tsv:500, `BIO-RANKS.md:9` |
| P | FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE | S1 | BIO | A read that joins two amplicons puts another sample's allele in a sample. Lanes FLDFIX, FLDFIX2 | `BACKLOG.md:19` @27cc35c10d, `SCR/rulings/BIO-PROBES.md:1` |
| P | export-gff3 phases across the origin (no row) | S1 | BIO | `bundle export-gff3` gives a CDS's 5' phase to its 3' part across the origin. Lane GFF3EXPORT | `SCR/briefs/lane-GFF3EXPORT.md:3-5`, `AnnotationDatabaseGFFExporter.swift:253-290` |
| P | SANITIZER-QUADRATIC-ON-ONE-LONG-TOKEN | S1 | SWIFT | One long nucleotide run holds the main thread, 16 s for 32 KB, through Report on GitHub. Lane SANFIX | tsv:595, `SCR/rulings/SWIFT-SANITIZER.md:1` |
| P | RNASEQ-GZ-FASTQ-MAIN-THREAD-TOOL | S1, provisional | SWIFT | Selecting a gzipped FASTQ runs a blocking tool call on the main thread; a walk met it. Lane RNASEQGZ | tsv:213, `SWIFT-SANITIZER.md:1,8` |
| closed | EXTRACT-MIXED-STRAND-FLANKS-PLUS | S3 | BIO | Fixed at `d7489ea657`: a flank on a mixed-strand feature is refused in words on every route | tsv:278, `BIO-RANKS.md:12,19` |
| closed | EXTRACT-SHORT-FLANK-NOT-NAMED | S3 | BIO | Fixed at `e0894a368b`: the header names a short flank | tsv:277, `BIO-RANKS.md:14,19` |
| closed | GENBANK-LOCUS-DATE-LOCALE | S3 | BIO | Fixed at the base: the LOCUS formatter sets `en_US_POSIX`; IB-STALE-A closes it by D1 | tsv:403, `Sources/LungfishIO/Registry/BuiltInFormats.swift:135-141` |

## Panel decisions

Round 2 voted on the six contested decisions (`SCR/votes/{BIO,UX,SWIFT,ARCH,QA}.md`). Each carried "amend as the objection says", and the table below holds the amended text and the lanes it touches:
- D1, 4-0, UX abstaining (objections `SCR/challenge/SWIFT.md:18`, `SCR/challenge/QA.md:4`).
- D2, 4-0, SWIFT abstaining (`SCR/challenge/QA.md:6`).
- D4, 4-0, QA abstaining (`SCR/challenge/ARCH.md:13-18`).
- D6, 5-0 (`SCR/challenge/UX.md:11-19`, `SCR/challenge/SWIFT.md:19`). The other four fields left to SWIFT where the label read runs, and SWIFT's vote puts it at the disclosure, since the record that holds the sample is `blast-result.json` itself (`SCR/votes/SWIFT.md:11`).
- D12, 2-0, BIO, SWIFT and ARCH abstaining (`SCR/challenge/UX.md:32-36`).
- D16, 5-0 (`SCR/challenge/UX.md:38-40`).

Every other decision drew no objection, or an objection that no second field opposed (D3, D10, D13 and D14 among them), and it is applied as its field asked. D19 is new.

| Id | Decision | Ruled |
|---|---|---|
| D1 | The stale closes go in two documentation lanes in wave 1, with no build. A row closes only when three things hold: its fixing commit is an ancestor of the base; that commit changes the file where the row's fault lives, product code for a product row and the test or script for a test, pin or gate row (`8a888776dc`, `affdda390b` and `89eded29d2` change only the test at fault); and the code at the base shows the fix. A red or pin commit alone never closes a product row. A row that fails any of these stays open, with one line in the report. IB-STALE-A takes the BIO, SWIFT, ARCH and QA rows. IB-STALE-B takes UX's list. | QA; panel 4-0 |
| D2 | (a) The IB plan is backlog phase 6, and Phase now stays 6 while it runs. No phase-5 row trips the two-phase rule, and every push passes `backlog.py` (`scripts/checks/backlog.py:222-229`). <br>(b) IB-STALE-A item 2 writes `keep` (`results`, `data`, `crash` or `hang`, `backlog.py:44`) on each phase-5 later row whose own effect names one, and closes the ones already fixed: 75 rows with keep empty at the base (24 BIO, 24 QA, 17 UX, 6 SWIFT, 4 ARCH). A `BACKLOG.md` row has no keep cell (`backlog.py:42-43`), so for the 23 rows of the Phase 5 section (`BACKLOG.md:35-57`) IB-STALE-A only proposes a keep, and IB-PHASE-CLOSE writes it when it moves them. <br>(c) After the publish, IB-PHASE-CLOSE closes every phase-5 row still unscheduled with keep empty, under the phase-close rule (`SCOPE-AND-DELIVERY.md:68`). A phase-5 row that comes back unfinished from a cut or failed lane also closes when no keep value fits, with the reason written. A row with a results or data effect keeps `results` or `data` and stays open. The four XCUI walk rows (`backlog-later.tsv:50,68,74,75`) close on UX's word, which UX gives at the close after reading what IB-XCUI left (`SCOPE-AND-DELIVERY.md:25`). In the same commit IB-PHASE-CLOSE moves the kept Phase 5 section rows to the later file and sets `Phase now: 7`, so no push sees an empty-keep phase-5 row under phase 7. <br>(d) That commit adds one header sentence: Phase now counts backlog phases for the two-phase rule and is not the program's phase name. <br>(e) When the owner says go, Biomark X runs under whatever backlog phase is current then, 7 at the earliest, and its plan is named Biomark X. | ARCH, QA, owner (OQ1); panel 4-0 |
| D3 | How GH40 checks a reference. <br>1. Where: only in the restore subcommand, when a reference is written into an older result, with its strength recorded in the D4 sidecar. The shared validator, which EsViritu, NVD and TaxTriage all use (`ClassifierAlignmentEvidenceViewportController.swift:57`), keeps today's statuses for a reference a run kept itself. For a restored reference the viewer shows the sidecar's strength once the sidecar's sha256 matches the file, never only "structurally validated" (`:337`). A read check for every classifier in the viewer is a separate row. <br>2. How: M5 when the BAM's @SQ carries it. Otherwise MD where the BAM has it, since MD names the reference base, and NM otherwise, over every mapped read of the contig, or reads spread over its whole length in windows, never the first N. Any disagreement refuses in words. <br>3. A BAM with no M5, MD or NM refuses: "This file cannot be checked against the reads". <br>4. Length alone never accepts. This closes the hole of `ClassifierAlignmentEvidenceValidator.swift:255`. <br>5. The tests add a fixture whose only difference from the BAM's reference lies past the first 10,000 reads, with its expected NM from `samtools calmd` run directly. <br>IB-GH40-CLI first reads what the BAMs of an older walk result carry. | BIO |
| D4 | Where the restored FASTA goes and what records it. <br>- One path function in `TaxTriageOutputArtifactPolicy` (IO) builds the single and the batch place. The CLI and both leaf lookups call it (`Sources/LungfishTaxTriageUI/TaxTriageResultViewController.swift:91-93,1889,1897-1898`), so the path is not spelled a third time. <br>- The provenance sidecar goes where the policy keeps files, and the policy names it as a kept file, since today `download/` keeps only the FASTA (`TaxTriageOutputArtifactPolicy.swift:21-30`). Its place and fields (the source as the chosen file's sha256, or the URL without `api_key` and the accession.version; the date; the check's strength) are written into `docs/formats/provenance.md` or a new TaxTriage page before the writer lands. <br>- Write order: stage in the project's `.tmp`, check by D3, put the FASTA in place with `DurableReplace` (`Sources/LungfishCore/Storage/DurableReplace.swift:42`), write the sidecar last. <br>- A FASTA with no sidecar, a run's own or a restore that stopped before its sidecar, keeps today's viewer status, and the Inspector and the consensus record read its source as Not recorded, never a strength. A rerun of the restore over it goes through the same order. <br>- The result's own record is not rewritten. A read-only project refuses. <br>- CLI first. Workflow cannot import Kit (`docs/architecture/MODULES.md:24,34`), and the validator's API takes Kit types (`ClassifierAlignmentEvidenceValidator.swift:9,61-67,106`). So IB-GH40-CLI's first commits are: the widening to public, an ordinary commit; the value types of `Sources/LungfishKit/ClassifierAlignmentEvidence.swift:9-247` split from its AppKit part (`:248-288`) and moved down to IO or Workflow; then the validator moved to Workflow. Each move prints `PURE-MOVE OK`, and the module map is regenerated (`MODULES.md:6`). <br>- The manager files GH40-REFERENCE-REBUILD at the plan landing. BIO rates it S3: the Inspector says what to do, and a new run restores the reference (`SCR/challenge/BIO.md:39`). | ARCH, BIO; panel 4-0 |
| D5 | Fetching by accession is an app feature, as the GenBank download is. Tests use a stand-in with faults on demand (`SCOPE-AND-DELIVERY.md:72`). The walk's live fetch is a smoke on the walk clones (`:35`). If IB-GH40-FETCH is cut, choosing a FASTA ships alone. | owner (OQ3), default yes; SWIFT agrees |
| D6 | How GH39 lists the searches. <br>- They are sidebar rows over the existing `blast-verifications` store, not a new bundle kind, so no registry pin or deletion pin moves. <br>- The scan lists them from folder entries and the existence of `blast-result.json` only, inside the `Task.detached` that calls `SidebarProjectScanner.scanRootNodes` (`SidebarViewController.swift:1380-1382`), with no decode. <br>- The label's taxon and sample come from the search's own record lineage (`taxonName` and `sample`, `BlastSubmitRoute.swift:86,99`; the record is `blast-result.json`, `Sources/LungfishCore/Services/Blast/BlastSubmissionRecord.swift:25,45-51` @27cc35c10d). It is decoded when the person opens the result's disclosure, never in the scan and never on the main actor, at most once a folder and only for the rows shown. Rows show once their labels are read, so a label never changes after it appears. <br>- The time is parsed from the folder's UTC stamp (`BlastSubmitRoute.swift:182-188`) and shown in the person's time zone, with a medium date and a short time. <br>- A record that cannot be read shows the folder stem with its hyphens turned back to spaces, and the sample reads "Not recorded". The sample is never guessed from the folder name. In a batch, a row goes under a sample only by its lineage sample, never by order. <br>- A result shows at most 50 rows. The last row says what to do next, as "12 more saved searches. Open the result and pick a taxon to see them.", since the result lists saved searches per taxon (`BlastVerificationArchive.swift:28-29`). <br>- Three placements: `blast submit` folders under a result (`BlastSubmitRoute.swift:89-91`); older `<taxid>-<ts>.json` records under a result (`BlastVerificationArchive.swift:16-17`), where the existing open route reads them; and submit folders in the project's own `blast-verifications/` (`BlastSubmitRoute.swift:38-40,89`), which get no sidebar row here, since they open from their classifier row by lineage (`BlastSavedSearchRow.swift:7-13` @27cc35c10d). <br>- `docs/formats/blast-searches.md` names the three placements and every field the label reads. <br>- The folder name, spelled at `BlastVerificationArchive.swift:37` and `BlastSubmitRoute.swift:44`, becomes one constant in Core beside `BlastSavedSearchRow`, and the public Workflow name stays as its alias, so no public type moves. | ARCH, SWIFT, UX; panel 5-0 |
| D7 | A batch row's label uses the display name of the record's lineage sample, so one label names a sample everywhere. | BIO |
| D8 | GH39 writes nothing, so the verdict's build stays out of it. AFFECTED-TABLE-BUILD-GAPS (`BACKLOG.md:38`) goes through the D2 triage like any phase-5 row, and BIO reads it as a lost record fact that keeps `results` (`SCR/challenge/BIO.md:41`). | BIO |
| D9 | The condition holds: the stop is one shared line that both scripts run (`Sources/LungfishWorkflow/RNASeq/RNASeqExportTemplates.swift:168-171`, interpolated at `RNASeqExportTemplates+EdgeR.swift:17`). So IB-STALE-A closes RNASEQ-EXPORT-BATCH-STEP-TYPO-RUNS-SVA (`backlog-later.tsv:270`, `7af146df07`) in full. | BIO |
| D10 | DEMUX-FLOOR-NULL-MIXED-MATES and DEMUX-FLOOR-TRIALS-SINGLE-SET-ASIDE are S3 and get no lane, since a flip changes words only (`SCR/rulings/BIO-PROBES.md:8`). GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART is fixed (`cb60b68d10`, closed at `408e88abee`). FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE is an open S1 at the base (`BACKLOG.md:19` @27cc35c10d), with no FLD commit on `27cc35c10d`. Its fix rides 2026.11.28 in FLDFIX and FLDFIX2, and until it lands it stops any publish (`SCOPE-AND-DELIVERY.md:34`). | BIO |
| D11 | The issue-draft row is S2 (`SCR/rulings/SWIFT-DRAFT.md`). Its fix DRAFTSAN rides 2026.11.28 and lands only after SANFIX's fix S-1 or S-2 is on its branch (`SCR/rulings/SWIFT-SANITIZER.md:5`). | SWIFT |
| D12 | <br>- Walk rows F3 and F4 and the exact-bare refusal become XCUI tests (IB-XCUI). <br>- XCUI-CELLMAP-VOICEOVER-TREE (`backlog-later.tsv:76`) stays open in field QA, since no test reads the accessibility tree it asks for. QA schedules it, or it closes at the phase close under D2 (c) with the reason written. Hearing VoiceOver stays an owner row (`SCOPE-AND-DELIVERY.md:25`). <br>- BLAST-RESULTS-HIDES-RUNNING-PANE (`:366`) closes by design on UX's word, against `dced029361` (`SCR/challenge/UX.md:54`). <br>- XCUI-TWINS-RUN-HYGIENE (`BACKLOG.md:42`) moves to field QA, cut to its teardown half (`WalkTwinsXCUITests.swift:34-37`), since `scripts/testing/run-macos-xcui.sh:33-36` now restores both `Package.resolved` files. NTCP-TWIN-VIEWER-FLAG-NOT-READ (`:44`) moves to field QA. | UX, QA; panel 2-0 |
| D13 | Read when IB-CIRCULAR spawns, since no EXTRACTVAR commit is on `27cc35c10d`. If extraction still keeps its own contig rule, the length fallback of 5% or 20% (`Sources/LungfishWorkflow/Extraction/SequenceExtractionBundleBuilder+Tracks.swift:362-380`), the first commits of IB-CIRCULAR route it through `ChromosomeAliasResolver` (`Sources/LungfishCore/Models/ChromosomeAliasResolver.swift:33`) under ARCH 7. The length fallback stays untouched, with its pins passing, behind a switch that routes back to it until a recorded removal. A parity test runs both rules on the EXTRACT-VARIANT-ZERO-CALL-ALIAS fixture and the existing extraction pins. The change alters which variants an extraction carries, so it is a behaviour change under BIO's review, not a pure move. IB-CIRCULAR owns both files. | ARCH |
| D14 | The full tier runs once, quiet, on the last code commit before the candidate. Neither the base nor the last Stable has a full-tier record that `gate_evidence.py full-evidence` finds now (Stable 2026.11.27 had one when it was packaged). `docs/user-manual/` is not on `gates.releaseNeutralPaths` (`config/release-contract.json:99` @27cc35c10d), so IB-NOTES writes its `features.yaml` lines after the tag. Before `package preview` the manager runs `python3 scripts/release/gate_evidence.py full-evidence --commit <candidate>`, and if it prints none, the full tier runs on the candidate first (`docs/contracts/VERIFICATION-ORDER.md:46`). | QA |
| D15 | A lane stays at SAD's price. The close reports calls and cost for each lane. The `ctx_watch.py` stop-line fault (`scripts/session/ctx_watch.py:229-232`) is for the monitor to propose a fix, which ARCH and QA rule at the close (`SCOPE-AND-DELIVERY.md:50`). | ARCH, QA |
| D16 | None of these gets a lane of its own: <br>- RNASEQ-USES-KEYED-BY-PATH (`BACKLOG.md:50`) takes keep `data`, since a set removal could delete an index that is in use. <br>- VARIANT-DRAWER-EDIT-GUARDS-LOG-ONLY (`backlog-later.tsv:494`) stays S3 and rides IB-MAINACTOR item 2. Any failed inline save, the two guards included (`AnnotationTableDrawerView+SampleMetadata.swift:237,240-242` @27cc35c10d), puts back the old value and shows words in the drawer. After the await, the revert finds the row by `sampleRowKey`, not by index, and puts back `oldMetadata` (`:225`) only while the cell still holds this save's value. IB-MAINACTOR's review adds UX. <br>- RNASEQ-GFFREAD-FIRST-ROOT stays S3 while no in-app reference-set screen is scheduled. <br>- ERCC92 waits for the reference-set work. <br>- The reference-set screen stays in App. <br>- SAMPLE-NAME-TWO-SANITIZERS stays in the backlog. | ARCH, BIO, UX; panel 5-0 |
| D17 | BIO names assembly (the contig table: count, lengths, N50, coverage) and read mapping (mapped reads, depth and breadth in the viewer and in its exports), and found no sweep record at the base that names either. Each TRUTH lane takes its truth from the tool's own files, for mapping `samtools depth -a` and `samtools coverage` run directly, never from the screen against `lungfish-cli` (`SCOPE-AND-DELIVERY.md:90`). | BIO |
| D18 | RNASEQ-EXPORT-TRUTH gets no lane. Five of its six rows give no false number by their own ratings (`backlog-later.tsv:268,269,466,468,483`). RNASEQ-EXPORT-ANIMAL-ID-TRIM-MISMATCH (`:287`) rates S3 on reach, since only a hand-edited samples file reaches it, and the no-lane outcome holds on that. | BIO |
| D19 | CANCEL-ALL-SAVED-AS-QUIT-STOP stays below the line, and IB-NOTES item 1 names it on the Preview page, as the row asks (`backlog-later.tsv:564`). | UX |

## Lanes

Each lane ends at one milestone of at most three items, and its brief is `plan/briefs/lane-<id>.md`. Reviews are `lge-review`. A lane's files include the new tests it names. The longest chain, IB-GH40-CLI, then IB-GH40-FETCH, then IB-GH40-APP, runs on `lge-lane-opus`. So do the two design steps, IB-GH39 (the row layout) and IB-MAINACTOR (how a read during an import behaves, chosen after its red test). Every other lane runs on `lge-lane`.

| Id | Files owned | Milestone | Order | Review | Agent |
|---|---|---|---|---|---|
| IB-STALE-A | `docs/plans/backlog-later.tsv` and `docs/plans/BACKLOG.md`, rows only | 1. Close the stale rows named by BIO (F8, F9, D9, and GENBANK-LOCUS-DATE-LOCALE), SWIFT (section 2), ARCH (section E) and QA, each by D1. Close EXTRACT-MIXED-STRAND-FLANKS-PLUS (`d7489ea657`) and EXTRACT-SHORT-FLANK-NOT-NAMED (`e0894a368b`) if the landing agent has not (`SCR/rulings/BIO-RANKS.md:19`). Cut RNASEQ-SMALL-MAC-INDEX (`backlog-later.tsv:211`) to its remainder. <br>2. The D2 keep pass, with proposals only for the Phase 5 section rows. <br>3. The field moves of D12. | w1 | none | `lge-lane` |
| IB-STALE-B | the same two files, UX rows only | 1. UX's 105 rows (`SCR/scratch/inv-UX/stale2.txt:2-106`) at tsv lines below 300, each by D1. <br>2. The same rows at line 300 and above, with BLAST-RESULTS-HIDES-RUNNING-PANE closed by design (D12). <br>3. A reading of the 11 rows with only a red or pin commit (`stale2.txt:108-118`). Each closes only where the fix is found. | w1, rebased after IB-STALE-A | none | `lge-lane` |
| IB-GH39 | new `docs/formats/blast-searches.md`; one folder-name constant in `Sources/LungfishCore/Services/Blast/`, read by `BlastVerificationArchive.swift:37` and `BlastSubmitRoute.swift:44`; new `Sources/LungfishApp/Views/Sidebar/SidebarProjectScanner+BlastSearchChildren.swift`; a net-zero call in `SidebarProjectScanner.swift` (baseline 1003, `scripts/ratchets/file-size.baseline:43`); the open route in `TaxonomyViewController+Blast.swift` and `OperationResultNavigation.swift` | 1. The format page for the three placements and every field the label reads, and the one constant (D6). <br>2. Child rows listed in the detached scan, labelled on disclosure (D6, D7). <br>3. A click opens the search through the real store, also after a relaunch. | w1 | UX | `lge-lane-opus` |
| IB-GH40-CLI | `ClassifierAlignmentEvidenceValidator.swift` and the value types of `Sources/LungfishKit/ClassifierAlignmentEvidence.swift:9-247`, moved down (D4); `docs/architecture/MODULES.md`; `Tests/LungfishAppTests/ClassifierAlignmentEvidenceValidatorTests.swift`; one path function in `TaxTriageOutputArtifactPolicy.swift` and its callers at `TaxTriageResultViewController.swift:91-93,1889,1897-1898`; the sidecar's format page; a new restore subcommand in `Sources/LungfishCLI/Commands/` and its help file | 1. The widening commit, the two pure moves and the path function (D4). <br>2. The read check of D3 in the restore subcommand, and the sidecar's format page before any writer. <br>3. The restore from a chosen FASTA in D4's write order, refusals in words, and the argv round trip, replay and cancel cases (`SCOPE-AND-DELIVERY.md:95`). | w1, longest chain | BIO, SWIFT | `lge-lane-opus` |
| IB-GH40-FETCH | a new `+Fetch` file of the restore subcommand; a `URLProtocol` stand-in under the real `URLSessionHTTPClient` (`Sources/LungfishCore/Services/DatabaseService.swift:386-391` @27cc35c10d), in tests; its help file | 1. Fetch the exact accession.version of each @SQ SN in batched `efetch` requests into one staged file in `.tmp`, then keep or refuse each contig by D3. <br>2. Faults on demand: a stall that ends in `NCBIService`'s 30 s timeout with words (`NCBIService.swift:1440`), a wrong length, an HTTP error, and a cancel that ends the task and leaves no file. <br>3. The record names the URL without `api_key`, the version and the date, and an argv case is added. | w2, after IB-GH40-CLI lands | SWIFT, BIO | `lge-lane-opus` |
| IB-GH40-APP | `ClassifierAlignmentInspectorCapabilities.swift:164-180`; a new Inspector restore file in `Sources/LungfishApp/Views/Inspector/`; the restored-reference status at `ClassifierAlignmentEvidenceViewportController.swift:337`; the consensus record line | 1. The Inspector offers "Choose the run's FASTA…" and "Fetch from NCBI". Each runs the CLI argv as an Operations row through `CLIProcessLauncher`, and Cancel ends the process tree (`docs/contracts/RUNNING-A-TOOL.md:15,32,98`). A cancelled fetch reads Cancelled with no alert and leaves no file. <br>2. After a pass, Extract Consensus turns on, and the viewer shows the sidecar's check (D3). <br>3. The consensus record names the restored source, or Not recorded (D4). | w3, after IB-GH40-FETCH lands | UX, SWIFT | `lge-lane-opus` |
| IB-TRUTH-A | none in the repository. Its work lives in `SCR/lanes/IB-TRUTH-A/` | 1. Run assembly (D17) by hand on a public data set with real-shaped inputs. <br>2. Run the same input through the `lungfish-cli` of Preview 2026.11.28. <br>3. Compare every number printed and exported with the tool's own files. Each difference gets a draft three-part row for BIO to rate. | w1 | none (BIO rates findings) | `lge-lane` |
| IB-TRUTH-B | the same for read mapping, in `SCR/lanes/IB-TRUTH-B/` | the same three items, with `samtools depth -a` and `samtools coverage` run directly (D17) | w1 | none (BIO rates findings) | `lge-lane` |
| IB-VIEWPORT | `Sources/LungfishKit/ViewMemory/ViewportHost+ViewMemory.swift:126-160`; the draft test `SCR/lanes/VIEWPORTREPIN/ViewportHostRepinStaleBarTests.swift` | 1. Measure the stale bar on the four views. <br>2. If it shows, the one-line fix. If not, UX rates the row. | w1, stop 40 (`SCOPE-AND-DELIVERY.md:69`) | UX if code changes | `lge-lane` |
| IB-VARCLIN | `Sources/LungfishIO/Bundles/VariantDatabase+CreateFromVCF.swift` (the AF list, `:1178` @27cc35c10d) and `VariantDatabase+Query.swift` (`InfoFilter`, `:168` @27cc35c10d); the drawer line that adds the Rare chip's filter | 1. The import's AF list takes `gnomADe_AF` and `gnomADg_AF`, and tables built earlier rebuild (`:399`). <br>2. With Rare on, a typed AF filter is kept (`:397`). Expected counts come from `bcftools view -i` run directly (`SCR/rulings/BIO-RANKS.md:23`). | w2, after VARS1 lands | BIO | `lge-lane` |
| IB-CIRCULAR | `Sources/LungfishIO/Formats/GenBank/GenBankFeatureLine.swift`; `Sources/LungfishCLI/Commands/ExtractSequenceSubcommand+Bundle.swift:303-310`; for D13, `SequenceExtractionBundleBuilder+Tracks.swift:362-380` and `ChromosomeAliasResolver.swift` | First, D13 if it is needed. <br>1. A circular wrap and a between-bases site export as written (`:282`). <br>2. A gzipped GenBank's topology, read from its LOCUS line by streaming (`:626`). | w2 | BIO | `lge-lane` |
| IB-RECORDS | `Sources/LungfishCLI/Commands/RunSubcommand.swift:395-422,580`; `RunSubcommand+NFCore.swift:264,274,475,483-500`; `Sources/LungfishWorkflow/Provenance/SampleMetadataImportRecordJoin.swift:49-73`; `ReferenceBundleAnnotationImportService.swift:657` | 1. Check the expected outputs before any record says completed (`:300`). <br>2. Late nf-core errors and a full disk leave a failed record, with the command's exit code (`:383,384,385`). <br>3. Joins keep an unknown exit as unknown, and keep each step's own build (`:382,381`). | w2 | BIO | `lge-lane` |
| IB-MAINACTOR | `InspectorViewController+MetadataImport.swift:553-571`; `AnnotationTableDrawerView+SampleMetadata.swift:225-258`; `Sources/LungfishIO/Bundles/VariantDatabase.swift:164-170`; `UpdateToolsSheetViewModel.swift:32-34,86,172-173` and `UpdateToolsSheetController.swift:130-131`; `AssemblyConfigurationViewModel.swift:490-508`; after the rebase, the read path in `VariantDatabase+Query.swift` | 1. The import, with its copy and hash, runs off the main actor (`:499,493`). <br>2. So does the inline edit (`:394`), and a failed save puts back the old value with words (D16). <br>3. Reads during an import, after a red test records the code a read gets (`:498`), and the free-space reads off the main actor (`:448`). | w3, after IB-VARCLIN | SWIFT, UX | `lge-lane-opus` |
| IB-XCUI | three new files in `Tests/LungfishXCUITests/`; `gates.appSmokeTests` in `config/release-contract.json:77-94` | 1. F3: lasso, save, line count, Shift and Option joins, and a cancelled save sheet. <br>2. F4: Import Embedding twice on pbmc_1k_v3. It joins the smoke list only if IB-XCUI-GATE shows the smoke's fixture path carries pbmc_1k_v3. <br>3. The exact-bare read-names refusal. | w3 | QA | `lge-lane` |
| IB-XCUI-GATE | none. It is a gate on IB-XCUI's head, run in that lane's worktree | 1. One run at the base of `ExactBareWordsXCUITests`. <br>2. The new tests at the head, behind the manager's GO file, run with `scripts/testing/run-macos-xcui.sh:20`, leaving no `Package.resolved` change. IB-XCUI lands only in the same range as this gate's pass. | after IB-XCUI | none | `lge-lane` |
| IB-NOTES | `docs/release-notes/2026.11.29.md`; the technical record and the owner check list in `docs/reports/`; `docs/user-manual/features.yaml` for changed words | 1. The notes for bench scientists, under 15,000 characters, with the known-issue line of D19. <br>2. The record and the check list, committed before the last package. <br>3. After the tag, the publish facts and the `features.yaml` lines (D14). | after the last code landing | none | `lge-lane` |
| IB-PHASE-CLOSE | `docs/plans/BACKLOG.md`, `backlog-later.tsv`, and this plan's exit lines | 1. Close every phase-5 row still unscheduled, and each unfinished one that no keep fits (D2 c). <br>2. The Phase now line and the header sentence (D2 c, d), in that same commit. <br>3. Each exit check marked Met, or Moved to a named row. | after the publish | none | `lge-lane` |

## Order, waves and the candidate

- Base. Each lane starts from the newest origin/main at its spawn, which holds the landings of Preview 2026.11.28.
- Wave 1. The two STALE lanes and the two TRUTH lanes build nothing. IB-GH40-CLI, IB-GH39 and IB-VIEWPORT build. Wave 2: IB-GH40-FETCH, IB-VARCLIN, IB-CIRCULAR and IB-RECORDS. Wave 3: IB-GH40-APP, IB-MAINACTOR and IB-XCUI, then IB-XCUI-GATE in the GO-file window.
- Builders. At most five at once, through the build-slots folder (O78). A lane's `.build`, about 20 GB, is deleted once the lane lands. After each wave lands, the unit tier runs once on the merged commit and holds every build slot for its roughly 19 minutes, since it runs with no lane build (`docs/contracts/VERIFICATION-ORDER.md:38`).
- ARCH reads once a wave each commit that edits `Package.swift` or widens access (`SCOPE-AND-DELIVERY.md:70`). IB-GH40-CLI's widening is an ordinary commit that lands before its moves, since `verify_pure_move.py` fails a move that also widens (`scripts/refactoring/verify_pure_move.py:12-13`).
- Shared files run in order:
  - IB-GH40-APP edits the Inspector only after IB-GH40-CLI has moved the validator.
  - IB-MAINACTOR rebases on IB-VARCLIN. They share no file, but a retried viewer read belongs in `VariantDatabase+Query.swift`, which IB-VARCLIN owns, so IB-MAINACTOR's files grow by that read path after the rebase.
  - IB-VARCLIN starts after VARS1 lands, and IB-CIRCULAR after EXTRACTVAR and GFF3EXPORT land, this weekend.
- The candidate:
  - First, the temp-folder clear of R5, then the full tier once, quiet, on the last code commit (D14).
  - Then IB-NOTES items 1 and 2, which touch only release-neutral paths, and the `full-evidence` read of D14.
  - Then the unit tier once, `package preview`, and at once the walk. A finding ends the candidate.
  - Then the replay suites, the golden compare and the executor replay. Each moved key needs a prediction row (`SCOPE-AND-DELIVERY.md:96`). IB-GH40-CLI and IB-GH40-FETCH each recapture the `cli-help` files they changed, with their own row. IB-VARCLIN and IB-RECORDS each name the capture files they read (`scripts/golden/captures.py:644-645,829-849,1000-1001`) and predict each key moved or unmoved. A moved key with no row is a blocker.
  - Then the XCUI smoke; the push of `main` once unit evidence covers the commit; `release.py setup`; the QA PASS file for that exact commit; a check that `git branch --show-current` reads `main`; the publish; and the yank dry run two minutes later (`VERIFICATION-ORDER.md:30,40`).
  - IB-PHASE-CLOSE comes last.

## Exit checks

Each ends Met, or Moved to a named backlog row with its severity. An open S1 or S2 stops the publish (`SCOPE-AND-DELIVERY.md:34`).

| Check | Outcome | Passes when |
|---|---|---|
| X1 | issues 39 and 40, the Rare chip | The background walk rows W1, W2, W3, W4 and W7, and W6 when IB-VIEWPORT changed code, pass on the last packaged candidate, in one walk |
| X2 | issue 40 never accepts a wrong reference | The command below passes with no skip, and its output shows Test Case lines from both classes. It includes the refusal in words of a FASTA of the same length from another accession version, and of one whose only difference lies past the first 10,000 reads (D3) |
| X3 | every lane's fix | `bash scripts/full-suite-gate.sh --tier unit --quiet` passes on the candidate commit |
| X4 | walk rows F3 and F4 and the refusal leave the owner list | `python3 scripts/release/app_smoke_gate.py` passes on the last packaged candidate with no skip, with IB-XCUI's F3 and refusal tests, and its F4 test if it joined the list |
| X5 | the truth sweep | For each family, `python3 SCR/lanes/IB-TRUTH-<A or B>/compare.py` prints no difference from the tool's own files that lacks a filed row with BIO's severity |
| X6 | the Preview ships | `python3 scripts/release/release.py publish preview --evidence-read <the QA PASS file>` exits 0 on `main` after the push, and the yank dry run follows two minutes later |

X2's command, kept out of the table so its pipe stays a pipe: `LUNGFISH_REQUIRE_TOOLS=1 swift test --skip-update --filter 'TaxTriageReference(Restore|Fetch)Tests'`.

## The walk and the owner list

The walk prep works through the shell on clones under `~/LGE-GUI-Walk`. A row with a multi-select, a pop-up menu, a modifier-click or keys into a sheet is full control. It runs only after the owner says in chat that they are at the Mac, and otherwise it goes to the owner list with no walker (E-RUN-59).

| Row | Control | What the walker does and reads |
|---|---|---|
| W1 | background | The prep copies IB-GH39's two fixture search folders, each with its record, into a Kraken2 result's `blast-verifications/`. Click the result's disclosure triangle in the sidebar. Two rows show, each naming its taxon, its sample and a local time. Click one, and its BLAST results open in the viewer |
| W2 | background | After W1, quit with a quit Apple event to the candidate's bundle id, never `kill` (as in `docs/plans/2026-11-23-view-state.md:258`). Relaunch and open the project. W1's rows show, and a click opens the search |
| W3 | background | Take a TaxTriage result made before v2026.11.24. The prep restores its reference from the shell with IB-GH40-CLI's subcommand, using the FASTA that a newer TaxTriage run of the same sample kept. Click the result's row. Extract Consensus is on. Click it. The consensus opens, and its Inspector record names the restored source and the check |
| W4 | background, in X1 | On a second older result, click "Fetch from NCBI" in the Inspector. It passes when the Operations row reads Completed, Extract Consensus turns on and the record names the source, or when the row reads Failed with the step and the next thing to try in view and the Inspector still offers both actions. It fails on a spinner that stays, on Completed with Extract Consensus off, or on an ending with no words. The network's answer never decides the pass, so the row needs no live service. Its time and request ids go in the event log (`SCOPE-AND-DELIVERY.md:35,72`) |
| W5 | full | "Choose the run's FASTA…" through the open panel, which takes keys into a sheet |
| W6 | background, only if IB-VIEWPORT changed code | Take a Kraken2, an EsViritu, a NAO-MGS and an NVD result. For each, the prep swaps in a changed copy through the shell (as view-state W6 did, `docs/plans/2026-11-23-view-state.md:263`). The reset line shows. Switch away and back, and the summary bar reads current |
| W7 | background | The prep copies in IB-VARCLIN's fixture variant bundle. Its Rare chip count equals the `bcftools view -i` count in IB-VARCLIN's report |
| W8 | full | Import sample metadata on a large variant bundle through the Inspector's open panel, and move the window while it runs. The window answers |

If background control cannot do a step of a background row, the row is logged as not walked, never as a Pass, and goes to the owner list. The owner list rows do not block (`SCOPE-AND-DELIVERY.md:25`): W5, W8, hearing the cell map's VoiceOver (D12), and any background row that was not walked.

## Biomark X, an option for the owner (no lane)

Biomark X follows RNA-seq by O173 and the program plan (`docs/contracts/OWNER-DIRECTIONS.md:19`): understand how the Biomark X software calls genotypes for the lab's SNP parentage assays. It starts only on the owner's word, as its own plan named Biomark X. The panel's shape for it: ARCH, a new leaf on Core, IO, Kit and Workflow (`docs/architecture/MODULES.md:14-33`), CLI first, with a format page before any reader, whose `BundleKindRegistry` row (`Sources/LungfishIO/Bundles/BundleKindRegistry.swift:23`) moves the deletion pinned set. SWIFT, a streamed import that hashes once and writes durably. QA, a capture in `scripts/golden/captures.py:997` or a byte golden of the sorted call table, a truth probe, a probe at 96 samples before its Preview, the view-switch and deletion pins, and an XCUI smoke row. UX, the Fluidigm refusal words walked first (`backlog-later.tsv:104`) under a words budget as `docs/plans/2026-11-21-text-in-views.md` sets. BIO, the S3 FLUIDIGM-* rows of `backlog.py list --phase 6 --later`. Size: about 13 lanes, three of them at $36 (the kind, the viewer and the import), so $668 (33.4 points) for one session by `SCOPE-AND-DELIVERY.md:46`.

## Backlog rows for the manager

At the plan landing:
1. File this row in the Phase 6 section of `BACKLOG.md`: GH40-REFERENCE-REBUILD, S3 (BIO rated it in round 2), field BIO, source GitHub issue 40 (last comment 2026-12-06). Its text:
   - "Summary: A TaxTriage result made before Lungfish 2026.11.24 holds no reference sequence, so Extract Consensus stays off, and the only step offered is to run TaxTriage again.
   - Fix or leave: A fix restores the reference from the run's FASTA, or by fetching the exact accession versions the BAM names, checked against the reads. Leaving it costs a new run for each such result. The app says what to do, so S3. A restore that accepted another version of the sequence would give a silently wrong consensus (S1), so the read check is part of the fix.
   - Detail: References are kept since `477648fc8d` (`TaxTriageOutputArtifactPolicy.swift:29-35`). Without an M5 the validator accepts on name and length (`ClassifierAlignmentEvidenceValidator.swift:239-255`). The Inspector's words are at `ClassifierAlignmentInspectorCapabilities.swift:175-179`."
2. Move the rows of section Rows of this plan from the later file into the Phase 6 section, with their text unchanged.

## Owner questions

Each is asked in a plain message. Work goes on, and after 15 minutes the stated default holds (`SCOPE-AND-DELIVERY.md:36`).
- OQ1. Phase names (D2). May plans name Biomark X only "Biomark X", and let the Phase now line count backlog phases on its own? Default: yes.
- OQ2. Biomark X: start it? Default: not until you say so.
- OQ3. May the app fetch a missing TaxTriage reference from NCBI by its exact accession version, as it already fetches GenBank records (D5)? Default: yes.
- OQ4. Asked only if the first session runs out: a second session takes the sum to $860, past the $750 ask line. Default: no second session. The remaining lanes go back to the backlog.

## Cut order

If budget or time runs short, cut in this order, first to last, so the lowest ranks go first:
1. IB-MAINACTOR (ranks 13 to 18).
2. IB-RECORDS (ranks 7 to 12).
3. IB-CIRCULAR (ranks 5 and 6).
4. IB-STALE-B item 3.
5. IB-VARCLIN (ranks 3 and 4). BIO's ruling took it off the cut order for its S1 work (`SCR/rulings/BIO-RANKS.md:22`). That work is VARS1 in 2026.11.28, so the two S3 rows left cut by rank, unless BIO rules otherwise at the landing.
6. IB-GH40-FETCH. Choosing a FASTA then ships alone (D5).

Not cut: IB-GH39, IB-GH40-CLI and IB-GH40-APP (the owner's first rows); the TRUTH lanes (`SCOPE-AND-DELIVERY.md:91`); IB-VIEWPORT, since no row keeps `S? probe` for two phases (`:69`); IB-XCUI and its gate (`:25`); and IB-STALE-A, IB-NOTES and IB-PHASE-CLOSE.

## Risks

- R1. No CALLS line came for `lge-lane-opus` agents this session (QA F14), so lanes can run past their call count. The manager reads `ctx_watch.py` by hand at each wake.
- R2. Without D3, GH40 writes a wrong-version reference into a settled result, and the consensus ships with no warning. BIO would rate that S1 (BIO R4). D3's read of every mapped read, or reads spread over the whole contig, keeps a difference past the first reads from passing.
- R3. A test added to a parallel-hazard suite never runs in the unit tier (`scripts/full-suite-gate.sh:211`, which skips `ClassifierAlignmentInspectorTests`). IB-GH40-APP puts its tests in a new suite, and the landing names the suite.
- R4. `SidebarProjectScanner.swift` sits at its baseline of 1003 lines and `TaxTriageResultViewController.swift` at 4538 (`scripts/ratchets/file-size.baseline:43,138`). New code goes in sibling files, and IB-GH40-CLI's edit of the second is net-zero or smaller.
- R5. The test temp folder held 253,752 entries on 2026-12-11 (QA F1, F8). Before the full tier the manager counts its top-level entries. If they run to thousands, the clear is one scripted step, recorded under TEST-TEMP-FOLDER-LEFTOVERS and run in a quiet window, never a long run of single-path calls.
- R6. The truth lanes need a CLI at or after the base. `/Applications/Lungfish.app` is 2026.9.4 (`SCR/events.log` 20:46), so they use the CLI of the 2026.11.28 package.

## Carried from Preview 2026.11.28

Preview 2026.11.28 (build 18372 from `e8c9ab3b9`, facts `932278057`) shipped the P rows above and one fix the walk found, Save as Bundle (EXTRACT-FEATURE-SAVE-AS-BUNDLE-FAILS-ON-REFERENCE-BUNDLE S2 and EXTRACT-BUNDLE-FEATURE-NAMED-LIKE-SEQUENCE S1, fix `98a379abc`). Ranks 1 to 18 and the rule rows are still open and stay this plan's lanes. Before wave 1, or inside its first landing:

- C1. Add 2026.11.28, build 18372, to `AffectedResults.publishedReleases`, with its test pins (a small lane, since it changes `Sources/`).
- C2. The pre-push hook lowered `scripts/ratchets/file-size.baseline` for ten shrunk files at the facts push. That change landed with the O186 commits on 2026-12-12, and the release checkout was put back to clean.
- C3. Walk row W8e (the Affected rows on the 18221 Fluidigm split and genotype results) and W6's app result view were never walked on a packaged build. Walk them in this plan's walk, or make W8e an XCUI test (`SCOPE-AND-DELIVERY.md:25`).
- C4. Owner rows O1 (25 GB words), O2 (Report on GitHub and the Log drawers), O3 (Clinical profile pick, right-click extract, Copy as FASTA), O4 (Merge Reference Bundles) and O7 (File > Import and the FASTQ-IMPORT-MISSING-SOURCE probe) were not done. Put them on this plan's owner list.
- C5. Rows filed by the walk and landing 8, all S3 or S4, ranked below the line until the panel says otherwise: FLD-SPLIT-JOINED-READS-NO-WORDS, FAILED-ROW-REASON-CUT, CIRC-EXTRACT-HEADER-SPAN-WORDS, FAILED-REPORT-TAIL-NO-MARK, EXTRACT-NOTES-LINE-START-FROM-ZERO.
- C6. The technical record's S1 and S2 table lacks landing 8's two Save as Bundle rows for want of room (15 KB). The documentation step adds them.
- C7. O186 sets the manager to opus at xhigh, and `scripts/session/preflight.py` defaults `--manager-effort` to xhigh from the same day.
