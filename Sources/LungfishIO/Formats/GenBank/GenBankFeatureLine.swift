// GenBankFeatureLine.swift - The feature key and location GenBankWriter prints for an annotation
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

/// The feature line rule of Phase 2.13 lane 13.41 (row M858 GENBANK-FEATURE-LINE, the BIO ruling on lane 12.13
/// section 3). A feature that ``GenBankReader`` read keeps the key and the location of its source line while they
/// still describe the annotation, so `CDS`, the partial markers `<` and `>` and `order()` survive a read and a
/// write. A feature whose type, ranges or strand changed after the read, and one the reader never read, print the
/// INSDC key of the type (row KL-177 GENBANK-KEY-CASE) and a location rebuilt from the ranges, with the partial marks
/// and the `/codon_start` a GFF3 row holds (`partialMarks(of:)`, `codonStart(of:)`).
extension GenBankWriter {
    /// The key of the feature line `annotation` prints (`featureLine(of:)`).
    static func featureKey(of annotation: SequenceAnnotation) -> String {
        featureLine(of: annotation).key
    }

    /// The start of the note that keeps a stored type whose key is not its own (BIO-c L2 of backlog-zero 2026-11-29).
    static let typeNotePrefix = "type: "

    /// INSDC's feature keys (Feature Table Definition, Appendix II), as lane W8-4 listed them for BIO to check.
    static let insdcKeys: Set<String> = [
        "assembly_gap", "C_region", "CDS", "centromere", "D-loop", "D_segment", "exon", "gap", "gene", "iDNA", "intron",
        "J_segment", "mat_peptide", "misc_binding", "misc_difference", "misc_feature", "misc_recomb", "misc_RNA",
        "misc_structure", "mobile_element", "modified_base", "mRNA", "ncRNA", "N_region", "old_sequence", "operon", "oriT",
        "polyA_site", "precursor_RNA", "prim_transcript", "primer_bind", "propeptide", "protein_bind", "regulatory",
        "repeat_region", "rep_origin", "rRNA", "S_region", "sig_peptide", "source", "stem_loop", "STS", "telomere",
        "tmRNA", "transit_peptide", "tRNA", "unsure", "V_region", "V_segment", "variation", "3'UTR", "5'UTR",
    ]

    /// INSDC's `/ncRNA_class` values other than `other`.
    static let ncRNAClasses: Set<String> = [
        "antisense_RNA", "autocatalytically_spliced_intron", "guide_RNA", "hammerhead_ribozyme", "lncRNA", "miRNA",
        "piRNA", "pre_miRNA", "rasiRNA", "ribozyme", "RNase_MRP_RNA", "RNase_P_RNA", "scRNA", "siRNA", "snoRNA", "snRNA", "SRP_RNA",
        "telomerase_RNA", "vault_RNA", "Y_RNA",
    ]

    /// The key a feature line prints for `annotation` and the qualifiers that key adds. The stored type is the key the
    /// reader read, or the type `AnnotationDatabaseRecord.toAnnotation` kept, while the reader's own type map gives
    /// `annotation`'s type back, else the raw value of the type. Its key is `insdcKey(ofStoredType:)`, with the class
    /// qualifier the key needs unless the annotation holds one. A key that does not read back as the stored type adds
    /// `/note="type: <stored type>"`, which `GenBankReader` reads back to the stored type.
    static func featureLine(of annotation: SequenceAnnotation) -> (key: String, qualifiers: [(key: String, value: String)]) {
        let raw = annotation.qualifier(GenBankReader.rawFeatureTypeQualifierKey)?.trimmingCharacters(in: .whitespaces)
        let stored = raw.flatMap { !$0.isEmpty && GenBankReader.mapFeatureType($0) == annotation.type ? $0 : nil }
            ?? annotation.type.rawValue
        let (key, classQualifier) = insdcKey(ofStoredType: stored)
        var qualifiers: [(key: String, value: String)] = []
        if let classQualifier, annotation.qualifiers[classQualifier.key] == nil { qualifiers.append(classQualifier) }
        if keepsTypeNote(key: key, stored: stored) { qualifiers.append(("note", typeNotePrefix + stored)) }
        return (key, qualifiers)
    }

    /// Whether key `key` keeps stored type `stored` in a type note: the key does not read back as the type, and the type
    /// holds no control character, which no qualifier can hold (STORED-TYPE-ODD-CHARACTERS-UNPINNED).
    static func keepsTypeNote(key: String, stored: String) -> Bool {
        let listed = AnnotationType.from(rawString: stored)
        return key != stored && (listed == nil || AnnotationType.from(rawString: key) != listed)
            && !stored.isEmpty && stored.rangeOfCharacter(from: .controlCharacters) == nil
    }

    /// The class qualifier INSDC makes mandatory on a key (Feature Table Definition, Appendix III).
    static let mandatoryClassQualifiers: [String: String] = [
        "ncRNA": "ncRNA_class", "regulatory": "regulatory_class", "mobile_element": "mobile_element_type",
    ]

    /// The INSDC key of a stored type and the class qualifier the key needs (the key map of BIO-c L2). An INSDC key is
    /// its own key, and a listed type whose raw value is one (`CDS`, `mRNA`, `5'UTR`) prints it, except that ncRNA,
    /// regulatory and mobile_element add their mandatory class with the value `other`, which INSDC allows, and
    /// `featureLine(of:)` leaves out when the annotation holds a value (GENBANK-NCRNA-CLASS-MISSING). transcript is
    /// `misc_RNA` and primary_transcript is `prim_transcript`. lnc_RNA, a value of INSDC's class list and any other
    /// name of letters, digits, `_` and `-` that ends in RNA is `ncRNA` with its `/ncRNA_class`, `other` outside the
    /// list, except that a `pseudogenic_` name is `misc_feature` and a name that ends in mRNA, tRNA or rRNA takes that
    /// key. promoter, enhancer, silencer, terminator and polyA_signal are `regulatory` with `/regulatory_class`, SNP,
    /// insertion and deletion are `variation`, pseudogene is `gene` with `/pseudo` and a primer is `primer_bind`.
    /// Every other type is `misc_feature`, as is a type over 15 characters or with a space.
    static func insdcKey(ofStoredType stored: String) -> (key: String, qualifier: (key: String, value: String)?) {
        if let classKey = mandatoryClassQualifiers[stored] { return (stored, (classKey, "other")) }
        if insdcKeys.contains(stored) { return (stored, nil) }
        switch AnnotationType.from(rawString: stored) {
        case .transcript?: return ("misc_RNA", nil)
        case let type? where [.promoter, .enhancer, .silencer, .terminator].contains(type):
            return ("regulatory", ("regulatory_class", type.rawValue))
        case .polyASignal?: return ("regulatory", ("regulatory_class", "polyA_signal_sequence"))
        case .snp?, .insertion?, .deletion?: return ("variation", nil)
        case .pseudogene?: return ("gene", ("pseudo", ""))
        case .primer?: return ("primer_bind", nil)
        case let type?: return (insdcKeys.contains(type.rawValue) ? type.rawValue : "misc_feature", nil)
        case nil: break
        }
        if stored == "primary_transcript" { return ("prim_transcript", nil) }
        if stored == "lnc_RNA" { return ("ncRNA", ("ncRNA_class", "lncRNA")) }
        if ncRNAClasses.contains(stored) { return ("ncRNA", ("ncRNA_class", stored)) }
        if stored.hasPrefix("pseudogenic_") { return ("misc_feature", nil) }
        if let key = ["mRNA", "tRNA", "rRNA"].first(where: { stored.hasSuffix($0) }) { return (key, nil) }
        if stored.range(of: "^[A-Za-z0-9_-]+RNA$", options: .regularExpression) != nil {
            return ("ncRNA", ("ncRNA_class", "other"))
        }
        return ("misc_feature", nil)
    }

    /// The location the reader read, when the reader's own parse of it gives `annotation`'s ranges, the strand of
    /// each range and the feature strand, else `rebuilt`. A range with no strand of its own, as a bundle's annotation
    /// database reloads it, has the feature strand (GENBANK-EXPORT-DROPS-PARTIAL-MARKS). The phase is not compared,
    /// since the reader sets it from `/codon_start` and not from the location. `circularLength` is the record's length
    /// when the record is circular, so a span or a site across the origin (`16..5`, `20^1`) parses as the reader read
    /// it and prints as read, not as the rebuilt join (GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN).
    static func featureLocation(of annotation: SequenceAnnotation, rebuilt: String, circularLength: Int? = nil) -> String {
        guard let raw = annotation.qualifier(GenBankReader.rawLocationQualifierKey)?
                .trimmingCharacters(in: .whitespaces),
              let parsed = try? GenBankReader.parseLocation(raw, lineNumber: 0, circularLength: circularLength),
              parsed.1 == annotation.strand,
              parsed.0.count == annotation.intervals.count,
              zip(parsed.0, annotation.intervals).allSatisfy({ read, held in
                  read.start == held.start && read.end == held.end && read.strand == (held.strand ?? annotation.strand)
              })
        else { return rebuilt }
        return raw
    }

    /// The length `featureLocation(of:rebuilt:circularLength:)` parses with: the record's length when its LOCUS line
    /// says circular, as `GenBankReader` reads it, else nil.
    static func circularLength(of locus: LocusInfo) -> Int? {
        locus.topology == .circular ? locus.length : nil
    }

    /// Whether a rebuilt location marks its low coordinate with `<` and its high coordinate with `>`, from the GFF3
    /// attributes of a partial feature (GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE). `start_range=.,<start>` says the
    /// feature runs on past its low coordinate and `end_range=<end>,.` past its high one. Both name coordinates and not
    /// ends, as INSDC's marks do, so a minus CDS partial at its 5' end has `end_range` and prints `complement(a..>b)`.
    /// A bundle's database row holds each range as one value, and `GFF3Reader` splits it at the comma. A bare
    /// `partial=true` names no end and marks nothing.
    static func partialMarks(of annotation: SequenceAnnotation) -> (low: Bool, high: Bool) {
        func fields(_ key: String) -> [String] {
            (annotation.qualifiers[key]?.values ?? []).joined(separator: ",")
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let start = fields("start_range"), end = fields("end_range")
        return (start.count == 2 && start[0] == ".", end.count == 2 && end[1] == ".")
    }

    /// The `/codon_start` of a CDS that holds none of its own, its 5' phase plus 1, so GFF3 phase 0, 1 and 2 print 1, 2
    /// and 3 (GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE). The 5' phase is the one `TranslationEngine` reads, on the first
    /// part in reading order. A CDS that `GenBankReader` read keeps its own `/codon_start`, and a CDS with no phase
    /// prints none, as before.
    static func codonStart(of annotation: SequenceAnnotation) -> Int? {
        guard annotation.type == .cds, annotation.qualifiers["codon_start"] == nil,
              let phase = annotation.readingOrderIntervals.first(where: { $0.length > 0 })?.phase,
              (0...2).contains(phase)
        else { return nil }
        return phase + 1
    }
}

extension GenBankReader {
    /// `sequence` marked circular when `locus` says so, so a route that rebuilds a LOCUS line from the sequence (convert,
    /// the app's export staging, the registry's writer) keeps the topology and the writer prints a span or a site across
    /// the origin as read (GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN, review W3A-3 B1).
    static func markingTopology(_ sequence: LungfishCore.Sequence, of locus: LocusInfo) -> LungfishCore.Sequence {
        var marked = sequence
        marked.isCircular = locus.topology == .circular
        return marked
    }

    /// The stored type of a feature read with key `key`. It is the type of a `/note="type: <type>"` that
    /// `GenBankWriter.featureLine(of:)` prints with that key, and the note is then taken out of `qualifiers`. Otherwise
    /// it is `key`, so a note that names the type of another key stays a note.
    static func storedType(ofKey key: String, qualifiers: inout [String: AnnotationQualifier]) -> String {
        let prefix = GenBankWriter.typeNotePrefix
        guard var notes = qualifiers["note"]?.values,
              let index = notes.firstIndex(where: { note in
                  let stored = String(note.dropFirst(prefix.count))
                  return note.hasPrefix(prefix) && GenBankWriter.insdcKey(ofStoredType: stored).key == key
                      && GenBankWriter.keepsTypeNote(key: key, stored: stored)
              }) else { return key }
        let stored = String(notes.remove(at: index).dropFirst(prefix.count))
        qualifiers["note"] = notes.isEmpty ? nil : AnnotationQualifier(notes)
        return stored
    }
}
