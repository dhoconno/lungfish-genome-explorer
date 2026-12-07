// GenBankDownloadBundleBuilder+GFF3Track.swift - The annotation track a GenBank download builds from NCBI's GFF3
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import os.log

private let genBankGFF3TrackLogger = Logger(subsystem: LogSubsystem.workflow, category: "GenBankBundleDownload")

extension GenBankDownloadBundleBuilder {

    /// The track of NCBI's GFF3 for the record, or nil when the file has no feature row or none is stored. NCBI names the
    /// record by its accession with version, an alias of the bundle's one chromosome, so each alias takes the
    /// chromosome's length and a feature on it is cut or moved as one on the chromosome. A feature whose end runs past a
    /// record `isCircular` names goes on across the origin, and one past the end of any other is cut and added to
    /// `endsPast` (GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED, C-CLIP review Backlog 3).
    func buildGFF3AnnotationTrack(
        gff3URL: URL,
        annotationsDir: URL,
        chromosomes: [ChromosomeInfo],
        isCircular: (String) -> Bool,
        endsPast: inout [AnnotationDatabase.EndPastSequence]
    ) async throws -> AnnotationTrackInfo? {
        let gff3Content = try String(contentsOf: gff3URL, encoding: .utf8)
        guard Self.gff3FeatureRowCount(in: gff3Content) > 0 else { return nil }

        var named = Set<String>()
        let sizes = chromosomes.flatMap { chromosome in
            ([chromosome.name] + chromosome.aliases).map { ($0, chromosome.length) }
        }.filter { named.insert($0.0).inserted }
        let dbURL = annotationsDir.appendingPathComponent("ncbi_gff3_annotations.db")
        let built = try await AnnotationDatabase.createFromGFF3(
            countingRepeatsIn: gff3URL,
            outputURL: dbURL,
            chromosomeSizes: sizes,
            isCircularSequence: isCircular
        )
        guard built.stored > 0 else {
            genBankGFF3TrackLogger.warning("downloadAndBuild: GFF3 conversion produced no annotation records")
            return nil
        }
        endsPast += built.endsPastSequence

        genBankGFF3TrackLogger.info("downloadAndBuild: Created GFF3 annotation database with \(built.stored) records")
        return AnnotationTrackInfo(
            id: "ncbi_gff3_annotations",
            name: "NCBI GFF3 Annotations",
            description: "GFF3 annotations from NCBI EFetch",
            path: "annotations/ncbi_gff3_annotations.db",
            databasePath: "annotations/ncbi_gff3_annotations.db",
            annotationType: .gene,
            featureCount: built.stored,
            source: "NCBI",
            version: nil
        )
    }

    static func gff3FeatureRowCount(in content: String) -> Int {
        content.split(whereSeparator: \.isNewline).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#") && trimmed.split(separator: "\t", omittingEmptySubsequences: false).count >= 9
        }.count
    }
}
