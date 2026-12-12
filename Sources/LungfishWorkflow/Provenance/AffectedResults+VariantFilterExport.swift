// AffectedResults+VariantFilterExport.swift - The affected rows of Variants tables exported under filters lane VARS fixed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension AffectedResults {
    /// Lane AFF3 of session bio-s1-2026-12-11: the rows of lane VARS's landed fixes 5457ddd4b (build 18289) and 939fa4741
    /// (build 18291). Neither repairs a saved table on open (review VARS item 5), and a database's older ClinVar or High
    /// impact table is rebuilt only by importing its file again, so each row's step says what to import or export again.
    /// A Variants export's record keeps the chips as `tokens=` and the bar text as `text=` in its resolved `query`
    /// (`AnnotationTableDrawerView+ExportCapture.swift:356-367`), and no import profile or database size.
    static let variantFilterExportRows: [AffectedResultRow] = [
        // From e240a0eb5 (build 17186) the ClinVar chip's match took `NOT LIKE '%conflicting%'` on the whole value, so a
        // value joining a pathogenic term to a Conflicting one with `&`, `|` or `,` was left out of the table, its count and
        // an export. Before it `%athogenic%` kept such a value. 5457ddd4b matches term by term
        // (``exportedVariantsUnderTheClinvarChipMatch(_:)``).
        AffectedResultRow(
            backlogID: "VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT", kinds: [.variantTableExportClinvarJoinedValue],
            firstBuild: 17186, lastBuild: 18228,
            sentence: "The version that wrote this table left out variants whose ClinVar significance joins a pathogenic term "
                + "to a Conflicting one with &, | or a comma, such as Pathogenic|Conflicting_classifications_of_pathogenicity, "
                + "so the table may leave out pathogenic variants.",
            whatToDo: "Export the table again with this version, and if the variant tracks of this bundle total 25 GB or "
                + "more, first import the variant file again to rebuild the ClinVar table in its database.",
            fixCommit: "5457ddd4b"
        ),
        // From 546c4ead9 (build 313) the High impact table of a database with no `variant_info`, which variant calling's
        // default import (`BundleVariantCallingModels.swift`) and the automatic profile on large files
        // (`VariantDatabase.resolveImportProfile`) make, matched `;IMPACT=HIGH;` and nine terms anywhere in the INFO text, and
        // a later materialization kept that table. 5457ddd4b reads the INFO by key. The record names no import profile, so
        // the row shows on every export under the chip and its sentence says "If".
        AffectedResultRow(
            backlogID: "VARIANT-CALLED-HIGH-IMPACT-RAW-INFO", kinds: [.variantTableExportRawInfoHighImpact],
            firstBuild: 313, lastBuild: 18228,
            sentence: "If the variants behind this table came from variant calling or from a file imported with Ultra Low "
                + "Memory, as files of 5 GB or more are (2 GB on a Mac with 16 GB of memory or less), the version that wrote "
                + "it chose High impact variants by a text pattern, so the table may leave out variants such as "
                + "IMPACT=HIGH,LOW and may hold variants that name a severe change only in another field.",
            whatToDo: "Import the variant file or call the variants again with this version, which rebuilds the High impact "
                + "table in its database, then export the table again.",
            fixCommit: "5457ddd4b"
        ),
        // From 546c4ead9 (build 313), on variant tracks whose databases total 25 GB or more, the drawer turned off a chip,
        // typed rule or INFO value filter it could not run with no words, so the Clinical profile kept PASS only (VARS2 F2).
        // 5457ddd4b refuses such a profile in words and 939fa4741 names each filter it turns off. The record lists the
        // filters left after the drop, so the row reads the bundle (``exportedVariantsOfATrackSetOf25GBOrMore(_:)``).
        AffectedResultRow(
            backlogID: "VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR", kinds: [.variantTableExportLargeSetFilterDropped],
            firstBuild: 313, lastBuild: 18228,
            sentence: "The variant tracks of this bundle total 25 GB or more, and the version that wrote this table may have "
                + "turned off a filter with no warning, such as the ClinVar filter of the Clinical profile, a typed rule or an "
                + "INFO value filter, so the table may hold variants that filter leaves out.",
            whatToDo: "Export the table again with this version, which names each filter it cannot run on tracks this large "
                + "and does not apply a profile it cannot run in full.",
            fixCommit: "939fa4741"
        ),
    ]

    /// The name the High impact (Biological) chip records in its `tokens=` entry (`VariantDatabase+Cache.swift`).
    static let highImpactBiologicalToken = "highImpactBiological"
    /// `AnnotationTableDrawerView.materializedOnlyThreshold`, the total size of a bundle's variant databases from which the
    /// drawer filters only through tables built at import.
    static let variantTrackSetMaterializedOnlyBytes: UInt64 = 25_000_000_000

    /// The kinds of a `bundle export-annotation-table` record, each of which names the others it holds as narrower kinds.
    static let variantTableExportKinds: Set<AffectedResultKind> = [
        .variantTableExportNegatedRule, .variantTableExportClinvarDiseaseName, .variantTableExportClinvarJoinedValue,
        .variantTableExportRawInfoHighImpact, .variantTableExportLargeSetFilterDropped,
    ]

    /// The kinds of lane AFF3 a Variants export's record names, in table order.
    static func variantFilterExportKinds(_ envelope: ProvenanceEnvelope) -> [AffectedResultKind] {
        guard let tokens = exportedVariantTokens(envelope) else { return [] }
        var kinds: [AffectedResultKind] = []
        if exportedVariantsUnderTheClinvarChipMatch(envelope) { kinds.append(.variantTableExportClinvarJoinedValue) }
        if tokens.contains(highImpactBiologicalToken) { kinds.append(.variantTableExportRawInfoHighImpact) }
        if exportedVariantsOfATrackSetOf25GBOrMore(envelope) { kinds.append(.variantTableExportLargeSetFilterDropped) }
        return kinds
    }

    /// The tabs whose export ran the Variants chips and bar. Lane AFF4 item 4 (review AFF3 B1): a Genotypes export writes
    /// the Variants `tokens=` and `text=` (`AnnotationTableDrawerView+ExportCapture.swift:369-373`), its All Matching rows
    /// come from the Variants query under the chips (`:177-229`, `:253`), and its Selected rows from the genotypes of the
    /// Calls rows the table shows (`AnnotationTableDrawerView+Genotypes.swift:134-139`).
    static let variantFilteredExportTabs: Set<String> = [
        AnnotationTableExport.Tab.variants.rawValue, AnnotationTableExport.Tab.genotypes.rawValue,
    ]

    /// The Variants bar text of a Variants or Genotypes export, or nil for another tab.
    static func exportedVariantBarText(_ envelope: ProvenanceEnvelope) -> String? {
        exportedBarText(envelope, tab: .variants) ?? exportedBarText(envelope, tab: .genotypes)
    }

    /// The chips a Variants or Genotypes export's record names in the `tokens=` entries of its resolved `query`, or nil for
    /// another tab.
    static func exportedVariantTokens(_ envelope: ProvenanceEnvelope) -> Set<String>? {
        guard case .string(let tab)? = envelope.options.explicit["tab"], variantFilteredExportTabs.contains(tab),
              case .array(let query)? = envelope.options.resolvedDefaults["query"] else { return nil }
        var tokens: Set<String> = []
        for case .string(let line) in query where line.hasPrefix("tokens=") {
            tokens.formUnion(line.dropFirst("tokens=".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        }
        return tokens
    }

    /// Whether a Variants export took the ClinVar chip's match: the chip (which the Clinical profile writes), or a typed `~`
    /// whose value is the chip's `athogenic` in any case on a key of ``clinvarSignificanceBarKeys``, as
    /// `VariantDatabase.InfoFilter.likeCondition` reads it. Any other `~` value compared the text as typed. The text is cut
    /// as ``exportedVariantsUnderAClinvarRule(_:)`` cuts it.
    static func exportedVariantsUnderTheClinvarChipMatch(_ envelope: ProvenanceEnvelope) -> Bool {
        guard let tokens = exportedVariantTokens(envelope) else { return false }
        if tokens.contains(clinvarPathogenicToken) { return true }
        guard let text = exportedVariantBarText(envelope) else { return false }
        let clauses = text.contains(";")
            ? text.split(separator: ";").map(String.init)
            : [text] + text.split(whereSeparator: \.isWhitespace).map(String.init)
        return clauses.contains { raw in
            guard let clause = barClause(raw), let key = clause.key?.lowercased() else { return false }
            return clause.op == "~" && clinvarSignificanceBarKeys.contains(key)
                && clause.value.caseInsensitiveCompare(VariantDatabase.clinvarPathogenicValue) == .orderedSame
        }
    }

    /// Whether the bundle a Variants export names, the first absolute word after `export-annotation-table` whose manifest
    /// loads, holds variant tracks whose database files total ``variantTrackSetMaterializedOnlyBytes`` or more, summed as the
    /// drawer sums them (`AnnotationTableDrawerView.totalVariantDatabaseSizeBytes`). A bundle that is gone shows no row.
    static func exportedVariantsOfATrackSetOf25GBOrMore(_ envelope: ProvenanceEnvelope) -> Bool {
        guard exportedVariantTokens(envelope) != nil,
              let index = envelope.argv.firstIndex(of: "export-annotation-table") else { return false }
        let opened = envelope.argv[(index + 1)...].lazy.filter { $0.hasPrefix("/") }.compactMap { path -> (URL, BundleManifest)? in
            let bundle = URL(fileURLWithPath: path)
            return (try? BundleManifest.load(from: bundle)).map { (bundle, $0) }
        }.first
        guard let (bundle, manifest) = opened else { return false }
        let total = manifest.variants.reduce(UInt64(0)) { sum, track in
            guard let path = track.databasePath,
                  let size = (try? FileManager.default.attributesOfItem(atPath: bundle.appendingPathComponent(path).path))?[.size]
                      as? UInt64 else { return sum }
            return sum + size
        }
        return total >= variantTrackSetMaterializedOnlyBytes
    }
}
