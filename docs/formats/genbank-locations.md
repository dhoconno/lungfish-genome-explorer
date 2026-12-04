# GenBank feature locations

This page sets how Lungfish Genome Explorer (LGE) reads, stores and uses the location of a GenBank feature. It holds the backlog rows GENBANK-LOCATION-MODEL and CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX. Four lanes build it, X1-2 to X1-5, one consumer each. Its test inventory is `Tests/LungfishWorkflowTests/GenBankLocationModelTests.swift`.

## The reading of a location

The INSDC Feature Table Definition (section 3.4, the location operators) lists the parts of a location from the 5' end of the feature to its 3' end.

- `complement(X)` reverses the order of the parts of X and puts each part on the other strand.
- `join(...)` and `order(...)` keep their parts in the written order. `order` says the parts need not be joined, and LGE reads it as `join`, as Biopython's `extract` does.
- So `complement(join(a,b))` reads b then a on the minus strand, and `join(complement(a),complement(b))` reads a then b on the minus strand.

Biopython's `CompoundLocation` gives the same parts in the same order (`Bio.GenBank` turns `complement(join(...))` into reversed minus parts). Biopython is not installed on galah, so the expected values of the inventory come from the rule above, worked by hand and checked by a script in lane X1-1.

This page calls that list of parts the **reading order**. The bases of a feature in its own orientation, written F below, are the bases of each part in reading order, with each minus part reverse complemented.

## How LGE stores a location

- `SequenceAnnotation.intervals` holds the parts, 0-based and half-open, each with its own strand in `AnnotationInterval.strand`. The feature's `strand` is the strand all parts share, or unknown when they differ.
- **Stored order.** The parts are stored in reading order, except under an outermost `complement(...)`. There LGE stores them in the reverse of reading order, the order in which the plus strand meets them. For every form that LGE reads right today this is the order the reader already stores, so GFF3 rows, BED12 blocks and GenBank output do not change for those forms. The one change is a complemented group inside a `join` or an `order`, which the reader now stores in reading order (X1-4).
- The location text as read stays in the hidden qualifier `_lf_raw_genbank_location`, as it does today. The annotation database keeps it among a row's attributes.
- **The reading order is derived, never stored.** One accessor in LungfishCore gives it, proposed as `SequenceAnnotation.readingOrderIntervals` (X1-2 adds it).
  - When the location text names the stored parts (the same spans in its written order, as the reader stores them; a database reload's ascending blocks keep the rule below until X1-5), the accessor returns the stored order reversed if the text begins with `complement(`, and the stored order if it does not.
  - Otherwise (a GFF3 or BED feature, a feature built in code, a feature edited after the read) it keeps the rule of today's `TranslationEngine.transcriptionOrder`. A stored order that is not ascending is the reading order. An ascending one reads ascending on plus and descending on minus.

In the table, `c` marks a part on the minus strand, so `c2..5` is 2..5 on the minus strand. Coordinates are 1-based as written in the file.

| Location | Stored order | Reading order | Today |
|---|---|---|---|
| `5..9` | 5..9 | 5..9 | right |
| `complement(5..9)` | c5..9 | c5..9 | right |
| `join(2..5,8..14)` | 2..5, 8..14 | 2..5, 8..14 | right |
| `complement(join(2..5,8..14))` | c2..5, c8..14 | c8..14, c2..5 | right |
| `join(complement(15..18),complement(2..5))` | c15..18, c2..5 | c15..18, c2..5 | right (a pin) |
| `join(complement(2..5),complement(15..18))` | c2..5, c15..18 | c2..5, c15..18 | read as the row above it |
| `join(complement(2..4),7..9)` | c2..4, 7..9 | c2..4, 7..9 | both parts read on plus (case 5) |
| `join(complement(join(2..4,7..9)),12..14)` | c7..9, c2..4, 12..14 | c7..9, c2..4, 12..14 | stored c2..4, c7..9, 12..14 (case 4) |
| `order(...)` | as `join` | as `join` | as `join`, with the nested fault (case 6) |
| `join(16..20,1..5)`, circular | 16..20, 1..5 | 16..20, 1..5 | span and flanks wrong (case 3) |
| `complement(join(16..20,1..5))`, circular | c16..20, c1..5 | c1..5, c16..20 | turned bases wrong (case 1) |
| `join(complement(1..5),complement(16..20))`, circular | c1..5, c16..20 | c1..5, c16..20 | read as a linear minus join |
| `16..5`, circular | 16..20, 1..5 | 16..20, 1..5 | the read stops the program (Finding) |

## What each consumer does

### Extraction (X1-2, `SequenceExtractor`)

- The bases come from the accessor's reading order, never from a sort.
- A minus feature gives F with Reverse complement on, and the reverse complement of F with it off (`[plus-strand bases]`). A plus feature gives F with it off and the reverse complement of F with it on (`[minus-strand bases]`). A mixed-strand feature gives F with it off (`[feature orientation]`) and the reverse complement of F with it on. The two outputs of one feature are always reverse complements of each other. Every linear result of today stays as it is.
- **Span**, with Concatenate Exons off, runs from the 5' end of the first part to the 3' end of the last part along the feature's strand. On a circular record it crosses the origin when the parts do, so `join(16..20,1..5)` gives ten bases, not the box 1..20.
- A mixed-strand feature has no span, and neither does a linear feature whose parts go back along its strand. Extraction with Concatenate Exons off refuses it with the words "The feature NAME has parts on both strands or out of order, so it has no single span." The app adds "Turn on Concatenate Exons to extract its parts." The CLI adds "Add --concatenate-exons to extract its parts." and exits 3. On a circular record a feature whose parts cross the origin once keeps its span. One whose parts go back more than once, or cross the origin with the end of the span past its start, is refused the same way.

Flanks, the header and the topology follow the same reading order.

- **Flanks.** The 5' flank is the bases before the 5' end of the feature, on its strand. The 3' flank is the bases after its 3' end, on its strand. A feature whose parts lie on both strands has no single upstream or downstream side, so extraction with either flank above 0 refuses it with the words "This feature's parts are on both strands, so it has no single upstream or downstream side for a flank. Set both flanks to 0 to extract its parts, or extract each part with its own flanks." With both flanks 0 it extracts its parts as before. A feature on one strand whose parts go back along it, on a linear record or on a circular one other than one crossing of the origin, has its 5' and 3' ends away from its lowest and highest coordinates, where the flanks would be read, so with Concatenate Exons on and either flank above 0 extraction refuses it too, with the words "This feature's parts go back along its strand, so its flanks would not sit at its 5' and 3' ends. Set both flanks to 0 to extract its parts, or extract each part with its own flanks." A join that crosses the origin of a circular record once keeps its flanks where the route knows the record is circular. Extract Sequence and the CLI read every record as linear, so there such a join goes back and its flanks are refused with the same words. On a linear record a flank stops at the record's end, as today. On a circular record a flank runs across the origin and stops where it would reach the feature's own span. A flank shortened either way is named in the header, in feature orientation, with the bases taken and the bases asked for, such as `[5' flank 9 of 500 bp]` (row EXTRACT-SHORT-FLANK-NOT-NAMED). The protein header carries no flank tag.
- The header of a span across the origin names its two pieces. X1-2 settles the header words with its UX review.
- The extraction call learns the record's topology from the CLI and app callers (the LOCUS line, or the bundle's sequence record). A record of unknown topology, such as a FASTA file, is linear.
- Not built in X1-2, each its own row: the header naming a shortened flank, which row EXTRACT-SHORT-FLANK-NOT-NAMED built, and the topology on routes other than Copy as FASTA. Row EXTRACT-NO-SPAN-REFUSAL built the refusal of a feature with no single span, which gave the box before. A mixed-strand feature's flanks are not read on each part's strand. Row EXTRACT-MIXED-STRAND-FLANKS-PLUS refuses them instead, as Flanks says.

One test of lane STR moves as predicted. `SequenceExtractorStrandLabelTests.testAJoinedMinusFeatureAcrossTheOriginNotTurnedKeepsItsStoredOrder` builds c16..20, c1..5 in code with no location text, which the rule above reads as reading order. X1-2 gives that fixture the text `complement(join(16..20,1..5))`, and its expected bases stay.

### Translation and the protein header (X1-3, `TranslationEngine`, `SequenceExtractor`)

- The coding bases are F, and the frame is the phase of the first part in reading order, where the reader puts `/codon_start`. A mixed-strand CDS, such as a trans-spliced rps12 of a plastid record, translates across its parts the same way.
- The protein header carries no tag of nucleotide orientation, so `[reverse complement]` and `[feature orientation]` go from it on both strands, and one CDS gives one protein header with Reverse complement on or off. This moves the expectation of `SequenceExtractorStrandLabelTests.testTheProteinHeaderCarriesNoStrandOfBasesTag`. Row TRANSLATION-HEADER-NUCLEOTIDE-TAGS also takes `[exons concatenated]` and the nucleotide length `[<n> bp]` from it, and has it name the feature's own span, never a flank, so one CDS gives one protein header with Concatenate Exons on or off and with any flank.
- `TranslationEngine` takes its order from the accessor (X1-3), so Copy Translation, the extractor's protein, the viewer's codon tooltip and the variant table read the same parts in the same order.
- A CDS's amino-acid track comes from `TranslationEngine.translateCDS` (`SequenceViewerView+AnnotationRendering.swift`, `SequenceViewerView.swift`), so since X1-3 it reads the parts in the accessor's order, as Copy Translation and the codon tooltip do. `SequenceViewerView.codingCoordinateOrder`, which sorts the parts, serves only ORF and stored-translation annotations, never a CDS.
- Not built in X1-3, its own row: the translation of a mixed-strand CDS, which X1-3 left reading every part on the plus strand, because `TranslationEngine.codingLayout` took one strand for the whole feature. X1-3B built that row, and `codingLayout` now takes each part's strand. On a bundle, a minus CDS across the origin translates right only once X1-4 puts `/codon_start` on its 5' part and X1-5 reloads the stored order.

### The reader (X1-4, `GenBankReader`)

- It stores parts by the stored-order rule above. Only a complemented group inside a `join` or an `order` changes.
- `/codon_start` goes on the first part in reading order. That is the last stored part under an outermost `complement`, and the first stored part otherwise. For every linear feature this is the part it goes on today.
- A span `x..y` with x greater than y reads on a circular record as the join across the origin, `join(x..length,1..y)`. NCBI writes such a span as a join, and some other tools write `x..y`. On a linear record the reader refuses it with words.
- The fallback formatter of the GenBank writer (`GenBankReader.swift` near `:1439`) runs when the location text no longer names the stored parts. It writes from the reading order. An all-minus feature becomes `complement(join(...))` with its parts in the reverse of reading order, and a mixed-strand feature becomes `join(...)` with each minus part in `complement(...)`.
- A form the reader refuses gives a warning that names the feature type, the line and the location, and the feature is left out, as an unreadable location is today.

### The GFF3 writer (X1-5, `GFF3Writer`)

- Rows stay in stored order (a pin).
- Phases follow the reading order. The first part in reading order keeps its phase p, and each later part gets (p minus the coding bases before it) mod 3. This is today's phase for every CDS that does not cross the origin (a pin).
- A mixed-strand feature writes each row with its own part's strand.
- The `_lf_raw_*` keys are internal and leave no GFF3 file (row GFF3-WRITER-LF-RAW-ATTRIBUTES, also X1-5).

### The annotation database (X1-5, BED12 import and reload)

- The BED12 row keeps ascending blocks with no overlap, as BED12 requires, so the import's geometry stays as it is (a pin). The row of a feature across the origin covers the whole record, since BED12 cannot wrap.
- Both GenBank importers sort and clip this way, `NativeBundleBuilder.convertGenBankToBED` and `GenBankDownloadBundleBuilder`.
- On reload, `AnnotationDatabaseRecord.toAnnotation` puts the blocks back in stored order when the row's location text names the same spans as its blocks, and puts the 5' phase on the first part in reading order. A row whose blocks were clipped (overlapping parts) keeps ascending blocks and today's rule.

## Forms that stay refused

- A part in another record, `AB123456.1:1..50`. Today the reader drops the accession and reads the position as local (Finding). X1-4 refuses it with words.
- `bond()`, `gap()`, `one-of()` and any other operator the reader does not name. These are refused today with the reader's warning.
- A span `x..y` with x greater than y on a linear record.
- The span of a mixed-strand feature, or of a linear feature whose parts go back along its strand, with Concatenate Exons off.

Proposed words for the reader's refusals, which X1-4 settles with its review.

- "Skipped a CDS at line 42. Its location names bases in another record (AB123456.1), which LGE does not read."
- "Skipped a gene at line 42. Its span 16..5 ends before it starts, which only a circular record allows."

## Test inventory

`GenBankLocationModelTests` is in LungfishWorkflowTests, because the BED12 import is in LungfishWorkflow. Each case is under `XCTExpectFailure` with its lane in the message. That lane deletes the line, so the case becomes a plain assert. The pins pass at the base, and no lane moves them.

| Test | STR-LANDING case | Lane |
|---|---|---|
| `testCase1ATurnedMinusJoinAcrossTheOriginReadsFivePrimeToThreePrime` | 1, RC minus join across the origin | X1-2 |
| `testCase1TheUnturnedBasesOfAJoinOfComplementedPartsAreTheReverseComplementOfTheTurned` | 1, the unturned output (added) | X1-2 |
| `testCase3TheSpanAcrossTheOriginIsItsTenBasesNotTheLinearBox` | 3, span | X1-2 |
| `testCase3TheFlanksAcrossTheOriginAreTheBasesBesideTheParts` | 3, flanks | X1-2 |
| `testCase5AMixedStrandJoinTurnsEachMinusPart` | 5, mixed strands | X1-2 |
| `testCase2AMinusCDSAcrossTheOriginTranslatesFromItsFivePrimePart` | 2, translation | X1-3 |
| `testCase9TheProteinOfATurnedPlusCDSSaysNoReverseComplement` | 9, protein header | X1-3 |
| `testAnAscendingJoinOfComplementedPartsTranslatesInItsWrittenOrder` | the translation of the ascending join of complemented parts (added) | X1-3 |
| `testCase2CodonStartLandsOnTheFivePrimePartOfAMinusCDSAcrossTheOrigin` | 2, `/codon_start` | X1-4 |
| `testCase4ANestedComplementedJoinIsStoredInReadingOrder` | 4, nested join | X1-4 |
| `testCase6OrderTakesTheRuleOfJoin` | 6, `order()` | X1-4 |
| `testCase7TheGFF3PhasesOfAMinusCDSAcrossTheOriginFollowItsReadingOrder` | 7, GFF3 phase | X1-5 |
| `testCase8TheDatabaseRowOfAMinusCDSAcrossTheOriginReloadsInStoredOrder` | 8, BED12 import | X1-5 |
| `testPinGFF3RowsKeepTheStoredOrder` | pin, GFF3 row order | none |
| `testPinGFF3PhasesOfAnUnwrappedCDS` | pin, phase of an unwrapped CDS | none |
| `testPinTiedBlocksKeepTheirDatabaseGeometry` | pin, tied blocks | none |
| `testPinAJoinOfComplementedPartsReadsInItsWrittenOrder` | pin, `join(complement(a),complement(b))` | none |
| `testPinAReloadedJoinOfComplementedPartsReadsInItsWrittenOrder` | pin, the database route of the row above | none |
| `testPinAnUnturnedMinusJoinAcrossTheOriginReadsThePlusStrand` | pin, lane STR's landed result | none |
| `testPinATurnedPlusFeatureSaysItsBasesAreTheMinusStrand` | pin, the header of a turned plus feature (EXTRACT-PLUS-RC-FEATURE-ORIENTATION-TAG) | none |

## Order of the lanes

X1-2 and X1-4 can run side by side. X1-3 follows X1-2. X1-5 needs the accessor from X1-2 and the reader of X1-4, so it follows both.
