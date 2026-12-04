// AffectedResults+AnnotationRoutes.swift - The affected rows of the annotation S1 fixes before Preview 2026.11.17
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension AffectedResults.RecordName {
    /// `lungfish extract sequence`, the record of the command and of the region bundle the app asks it for
    /// (`ExtractSequenceSubcommand+Bundle.swift:123`, `SequenceExtractionPipeline.cliArguments`).
    public static let extractSequence = "lungfish extract sequence"
    /// The window's own extraction route (`SequenceExtractionPipeline.swift:47`).
    public static let guiSequenceExtraction = "lungfish gui sequence extraction"
    /// `lungfish annotation track import` (`ReferenceBundleAnnotationImportService.swift:485`, `:612`). An import writes its
    /// canonical record to the root of a bundle that had none, and joins a standing record as its last steps (`:662`).
    public static let annotationTrackImport = "lungfish annotation track import"
    /// The root a bundle's record takes when the caller of `NativeBundleBuilder` names none, which is `bundle create`
    /// (`NativeBundleBuilder.swift:310-311`, `BundleCreateSubcommand.swift` passes no name).
    public static let nativeBundleBuild = "NativeBundleBuilder.build"
    /// `lungfish import fasta` (`ImportCommand+FASTA.swift:208`). Before 51b7d6a96 it built a bundle and its annotation
    /// database with `NativeBundleBuilder` under this root and recorded the FASTA as its only input. From 51b7d6a96 to 15288
    /// the attach of `--annotations` wrote its own root over it, and from 2e1915979 the attach joins it as a step.
    public static let importFasta = "lungfish import fasta"
}

extension AffectedResults {
    /// The rows of the annotation S1 fixes before Preview 2026.11.17 (lane ANNOT-EXPORT and its folds, AFFECTED-WORDS-17).
    /// Preview 2026.11.16 (14223) lacks each fix, so each row ends there. Stable 2026.11.14, a patch build stamped 13927, lacks
    /// each fix too. A row names the count of the commit that brought its defect in when a ruling measured it, and nil otherwise.
    /// Lane AFF7's GFF3 row joins them and ends at 15288, which lacks its fix.
    static let annotationRouteRows: [AffectedResultRow] = [
        // ANNOT-EXPORT names each left-out track on five routes. Of them only an extraction bundle and iVar calls are results
        // with a record. The other three write plain files (AFFECTED-WORDS-17 item 1).
        AffectedResultRow(
            backlogID: "ANNOT-EXPORT-MISSING-TRACK",
            kinds: [.sequenceExtractionBundle, .variantCallsWithoutCodonMerging], firstBuild: nil, lastBuild: 14223,
            sentence: "If an annotation track of the reference had a missing or unreadable file, the old version left "
                + "that track out with no warning, so this result can lack its annotations or, for iVar calls, "
                + "every codon and amino-acid change.",
            whatToDo: "Open the reference, import any annotations that are missing, then make this result again with "
                + "this version, which names any track it leaves out.",
            fixCommit: "6b31ac82f"
        ),
        // fa1506511 (2026-02-17) keyed copied rows on name, type, chromosome, start, end and strand (BIO-EXTRACT-DROPS-17).
        AffectedResultRow(
            backlogID: "EXTRACT-SAME-SITE-DEDUP", kinds: [.sequenceExtractionBundle], firstBuild: 256, lastBuild: 14223,
            sentence: "The version that made this bundle could leave out an annotation that shared its name, type and "
                + "exact position with another, such as two modification sites on one codon.",
            whatToDo: "Extract the region again with this version, which keeps every annotation.",
            fixCommit: "9048ba543"
        ),
        // 4b37d5d59 (2026-02-07) keyed GFF3 and GTF rows on name, type, seqid, start and end (BIO-GFF3-IMPORT-DEDUP-17,
        // BIO-GTF-ROWS-USE-17).
        AffectedResultRow(
            backlogID: "ANNOT-IMPORT-SAME-SITE-DEDUP", kinds: [.annotationTrackImport], firstBuild: 54, lastBuild: 14223,
            sentence: "If this track came from a GFF3 or GTF file, the old version could leave out a feature that shared "
                + "its name, type and position with another, such as an exon two transcripts share, and the "
                + "feature count left them out too.",
            whatToDo: "Import the GFF3 or GTF file again with this version, which keeps every feature, then remove the "
                + "old track.",
            fixCommit: "476f8fa47"
        ),
        // Lane AFF7 row A, review GXI SF1 and ruling BIO-D Q2. Up to 15288 the database joined a transcript's exons on another
        // sequence or the other strand into its blocks, until lane GXI's ef7fe8357, which changes only new imports. The GFF3
        // grouping is older than 9021bab94 (2654), so the first build is nil. An extraction record names no track or source
        // format, and a GenBank download needs other words, so neither is a kind of this row (MOVE TO DECIDE in AFF7.md).
        AffectedResultRow(
            backlogID: "GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID", kinds: [.annotationTrackImport], firstBuild: nil,
            lastBuild: 15288,
            sentence: "If this track or result came from a GFF3 or GTF file in which a transcript had exons on another "
                + "sequence or on the other strand, as in trans-splicing, the old version joined those exons into the "
                + "transcript, so Extract Sequence gave it wrong bases.",
            whatToDo: "Import the GFF3 or GTF file again with this version, which builds each transcript from the exons on "
                + "its own sequence and strand, then remove the old track and extract again.",
            fixCommit: "ef7fe8357"
        ),
        // GTF-SPLICE has no row (AFFECTED-GTF-SPLICE-ROW-SHOWS-ON-NO-APP-BUNDLE, BIO-a). The fault touched a one-part
        // extraction of a GTF transcript or CDS, but no field of an extraction record names the track or its source format
        // (`SequenceExtractionPipeline.extractionExplicitOptions`, `extractionResolvedOptions`), so the notes carry it, and old
        // tracks get words at the point of use.
    ]

    // MARK: - The kinds the records of these routes name

    /// A record's option, from the explicit options first and then the resolved ones, since both extraction routes write both
    /// (`SequenceExtractionPipeline.extractionExplicitOptions` and `extractionResolvedOptions`).
    private static func extractionOption(_ key: String, in envelope: ProvenanceEnvelope) -> ParameterValue? {
        envelope.options.explicit[key] ?? envelope.options.resolvedDefaults[key]
    }

    /// Whether `envelope`, a record of an extraction, names a source bundle. The region bundle of a FASTA input records
    /// `source_bundle` as null and keeps no track (`ExtractSequenceSubcommand+Bundle.swift:204-210`), so it is no kind. A record
    /// whose options hold no such key names the bundle in its command (`--source-bundle` of the window's route, `--bundle` of
    /// the command's). `--bundle` is the command's output flag, so such a record that names a FASTA input is no bundle source
    /// (AFFECTED-OLD-EXTRACTION-RECORD-READ-AS-BUNDLE-SOURCE).
    static func extractedFromASourceBundle(_ envelope: ProvenanceEnvelope) -> Bool {
        if let named = extractionOption("source_bundle", in: envelope) {
            switch named {
            case .file: return true
            case .string(let path): return !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            default: return false
            }
        }
        return envelope.argv.contains("--source-bundle") || (envelope.argv.contains("--bundle") && !namesAFASTAInput(envelope))
    }

    /// Whether an extraction record names a FASTA file that lies in no reference bundle as its `input` option or among its
    /// input files, as the FASTA routes record it (`ExtractSequenceSubcommand+Bundle.swift:212`, `:232`). The record of a
    /// source bundle lists the files in that bundle.
    private static func namesAFASTAInput(_ envelope: ProvenanceEnvelope) -> Bool {
        var paths = envelope.files.filter { $0.role == .input }.map(\.path)
        if case .file(let input)? = extractionOption("input", in: envelope) { paths.append(input.path) }
        return paths.contains { path in
            !path.lowercased().split(separator: "/").contains { $0.hasSuffix(".lungfishref") }
                && ["fa", "fasta", "fna", "fas"].contains(fileExtension(of: path))
        }
    }

    /// Whether the extraction `envelope` records asked for the exons of a feature to be joined (`concatenate_exons`).
    static func askedForJoinedExons(_ envelope: ProvenanceEnvelope) -> Bool {
        if case .boolean(let asked)? = extractionOption("concatenate_exons", in: envelope) { return asked }
        return envelope.argv.contains("--concatenate-exons")
    }

    /// Whether `envelope`, a record of `lungfish variants call`, holds an iVar step that was given no annotation file, so codon
    /// merging was off (`ViralVariantCallingPipeline.ivarVariantArguments` adds `-g` only when the GFF export returned a file).
    /// A reference with no annotations runs the same way, so the row says "If".
    static func ranIVarWithoutAnAnnotationFile(_ envelope: ProvenanceEnvelope) -> Bool {
        let ivarSteps = envelope.steps.filter { ranTool("ivar", $0) }
        return !ivarSteps.isEmpty && !ivarSteps.contains { $0.argv.contains("-g") }
    }

    /// Whether `envelope` holds an iVar step that was given an annotation file, so codon merging was on (IVAR-CODON-MERGE-EDGES).
    static func ranIVarWithAnAnnotationFile(_ envelope: ProvenanceEnvelope) -> Bool {
        envelope.steps.contains { ranTool("ivar", $0) && $0.argv.contains("-g") }
    }

    /// Whether `step` ran `tool`, by the tool name a caller records or the executable of its argv.
    private static func ranTool(_ tool: String, _ step: ProvenanceStep) -> Bool {
        step.toolName.lowercased() == tool
            || step.argv.first.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() == tool } == true
    }

    /// Whether `envelope`, the record of an annotation import or of a bundle build, lists a GFF3 or GTF file among its inputs,
    /// or names the format. A BED track holds no feature that shares a place with another (ANNOT-IMPORT-SAME-SITE-DEDUP).
    /// The kind is the root run's own: an import step joined to a standing record later (ANNOT-IMPORT-REPLACES-BUNDLE-RECORD)
    /// is written only by a build no annotation row reaches, so it and the files it lists are not read (ruling X1-6B-decide Q4).
    static func importedAGFF3OrGTFFile(_ envelope: ProvenanceEnvelope) -> Bool {
        importedAnAnnotationFile(envelope, formats: ["gff3", "gff", "gtf"])
    }

    /// Whether that record lists a GFF3 file or names the format. A GTF line carries no `ID=`, so a track that read a GTF file
    /// and no GFF3 file keeps no placeholder ID row (AFFECTED-GFF3-ID-DOT-ROW-ON-GTF).
    static func importedAGFF3File(_ envelope: ProvenanceEnvelope) -> Bool {
        importedAnAnnotationFile(envelope, formats: ["gff3", "gff"])
    }

    private static func importedAnAnnotationFile(_ envelope: ProvenanceEnvelope, formats: Set<String>) -> Bool {
        let rootIsAnImport = envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.annotationTrackImport
        let importSteps = envelope.steps.filter { $0.toolName == RecordName.annotationTrackImport }
        let joined = Set((rootIsAnImport ? Array(importSteps.dropFirst()) : importSteps).map(\.id))
        let joinedPaths = Set(envelope.steps.filter { joined.contains($0.id) }.flatMap(\.inputs).map(\.path))
        let inputs = envelope.files.filter { $0.role == .input && !joinedPaths.contains($0.path) }
            + envelope.steps.filter { !joined.contains($0.id) }.flatMap(\.inputs)
        if inputs.contains(where: { formats.contains(fileExtension(of: $0.path)) }) { return true }
        // An `import fasta` record from before 51b7d6a96 names its annotation files only in its command (lane AFF7 row A).
        let root = envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines)
        if root == RecordName.importFasta {
            return envelope.argv.dropFirst().contains(where: { formats.contains(fileExtension(of: $0)) })
        }
        if case .string(let format)? = envelope.options.explicit["format"] {
            return formats.contains(format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        return false
    }

    /// The extension of `path` in lower case, after a `.gz` one.
    private static func fileExtension(of path: String) -> String {
        var name = path.lowercased()
        if name.hasSuffix(".gz") { name.removeLast(3) }
        return URL(fileURLWithPath: name).pathExtension
    }
}
