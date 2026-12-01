// ClassifierReadResolver+TaxTriageLayout.swift - The BAM of a TaxTriage sample in a result that records no path
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension ClassifierReadResolver {
    // MARK: - The nf-core layout (Phase 3.4 lane EXTRACT, EXTRACT-PREFIX-SCAN-NO-DATABASE)

    /// The end of the BAM name that nf-core TaxTriage writes for a sample, `{S}.{S}.dwnld.references.bam`.
    private static let taxTriageReferencesBAMSuffix = ".dwnld.references.bam"

    /// The BAM candidates of one TaxTriage sample, in the order ``firstContainedBAM(among:within:sample:)`` tries them.
    ///
    /// The paths that the result's database records come first, read only from inside the result root (decision C4).
    /// Then come the two names the pipeline gives a sample's BAM in `minimap2/`, `{S}.bam` and
    /// `{S}.{S}.dwnld.references.bam`. The folder is scanned only when nothing is recorded and neither name exists, and
    /// the scan reads the listing sorted by name for the files whose names fit the sample and no longer sample id that
    /// the result lists (``taxTriageNameFits(_:sampleId:amongSampleIds:)``). One fit is the candidate, and the extraction says so
    /// (``taxTriageScanNotice(tool:sampleId:resultPath:bam:)``). Two or more cannot be told apart, so the lookup
    /// ends in ``ClassifierExtractionError/moreThanOneBAMFitsSample(sampleId:names:)`` and no file is read.
    ///
    /// A database with no `fitted_bam_samples` key, which a build before 2026.11.6 made, whose recorded BAM for the sample
    /// names neither of those two files and exists inside the result, ends the lookup in
    /// ``ClassifierExtractionError/taxTriageBAMBeforeFitMark(sampleId:fileName:resultFolder:)`` before any file is read
    /// (``refuseUnmarkedFittedBAM(among:sampleId:resultDir:)``).
    static func taxTriageBAMCandidates(sampleId: String, resultDir: URL) throws -> [URL] {
        let recorded = taxTriageRecordedBAMCandidates(sampleId: sampleId, resultDir: resultDir)
        try refuseUnmarkedFittedBAM(among: recorded, sampleId: sampleId, resultDir: resultDir)
        let named = taxTriageNamedBAMs(sampleId: sampleId, resultDir: resultDir)
        guard recorded.isEmpty, named.allSatisfy({ checkedBAMCandidate($0, within: resultDir) == .absent }) else {
            return recorded + named
        }
        return try named + taxTriageScanFits(sampleId: sampleId, resultDir: resultDir)
    }

    /// Refuses `sampleId` when the BAM that the result's database records for it can be another sample's file that a build
    /// before 2026.11.6 fitted and marked nowhere (S1/S2 sweep, lane BUILDDB-OLDER-DB-CLI, the ruling of BIO). That holds
    /// when `taxtriage.sqlite` has no `fitted_bam_samples` key and a recorded path names a file that exists inside the
    /// result under neither `{sample}.bam` nor `{sample}.{sample}.dwnld.references.bam`. It is the per-sample form of
    /// `TaxTriageDatabase.recordsUnmarkedFittedBAM`, so the database's other samples are asked alone and extract as before.
    /// A recorded file that is not there, or that leaves the result, keeps the refusal of
    /// ``firstContainedBAM(among:within:sample:)``, and a key that lists no sample is a key. The check reads the database
    /// and writes nothing.
    private static func refuseUnmarkedFittedBAM(among recorded: [URL], sampleId: String, resultDir: URL) throws {
        guard let foreign = foreignNamedRecordedBAM(among: recorded, sampleId: sampleId, resultDir: resultDir),
              taxTriageDatabaseHoldsNoFitMark(resultDir: resultDir) else { return }
        throw ClassifierExtractionError.taxTriageBAMBeforeFitMark(
            sampleId: sampleId, fileName: foreign.lastPathComponent, resultFolder: resultDir
        )
    }

    /// The two names that the pipeline gives a sample's BAM, `{S}.bam` and `{S}.{S}.dwnld.references.bam`.
    private static func taxTriageOwnBAMNames(of sampleId: String) -> [String] {
        ["\(sampleId).bam", "\(sampleId).\(sampleId)\(taxTriageReferencesBAMSuffix)"]
    }

    /// The first recorded BAM that exists inside the result under neither of the sample's own two names, or nil.
    private static func foreignNamedRecordedBAM(among recorded: [URL], sampleId: String, resultDir: URL) -> URL? {
        let ownNames = taxTriageOwnBAMNames(of: sampleId)
        return recorded.first { candidate in
            guard !ownNames.contains(candidate.lastPathComponent),
                  case .inside = checkedBAMCandidate(candidate, within: resultDir) else { return false }
            return true
        }
    }

    /// Whether the metadata of the result's `taxtriage.sqlite` holds no `fitted_bam_samples` key at all, the mark of a
    /// database that a build before 2026.11.6 made. A key that lists no sample is a key, and a result with no readable
    /// database holds no mark to miss, so both are false.
    private static func taxTriageDatabaseHoldsNoFitMark(resultDir: URL) -> Bool {
        let databaseURL = resultDir.appendingPathComponent("taxtriage.sqlite")
        guard FileManager.default.fileExists(atPath: databaseURL.path),
              let metadata = try? TaxTriageDatabase(at: databaseURL).fetchMetadata() else { return false }
        return metadata[TaxTriageDatabase.fittedBAMSamplesMetadataKey] == nil
    }

    /// The two names that the pipeline gives a sample's BAM in `minimap2/`.
    private static func taxTriageNamedBAMs(sampleId: String, resultDir: URL) -> [URL] {
        let minimap2Dir = resultDir.appendingPathComponent("minimap2")
        return [
            minimap2Dir.appendingPathComponent("\(sampleId).bam"),
            minimap2Dir.appendingPathComponent("\(sampleId).\(sampleId)\(taxTriageReferencesBAMSuffix)"),
        ]
    }

    /// The files of `minimap2/` whose names fit the sample and that exist, none or one. Two or more end in
    /// ``ClassifierExtractionError/moreThanOneBAMFitsSample(sampleId:names:)``. A file whose name also fits a longer
    /// sample id that the result lists (``taxTriageResultSampleIds(resultDir:)``) belongs to that sample and is no fit,
    /// so sample `S1` of a result that lists `S1_2` never takes `S1_2.bam` and ends in the missing-BAM refusal
    /// (EXTRACT-SCAN-EXTENDED-ID, BIO-THREE-ROWS item 5). A result that lists no sample keeps every fit.
    private static func taxTriageScanFits(sampleId: String, resultDir: URL) throws -> [URL] {
        let sampleIds = taxTriageResultSampleIds(resultDir: resultDir)
        let fits = listedFiles(in: resultDir.appendingPathComponent("minimap2"), within: resultDir)
            .filter { taxTriageNameFits($0.lastPathComponent, sampleId: sampleId, amongSampleIds: sampleIds) }
            .filter { checkedBAMCandidate($0, within: resultDir) != .absent }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard fits.count < 2 else {
            throw ClassifierExtractionError.moreThanOneBAMFitsSample(
                sampleId: sampleId, names: fits.map(\.lastPathComponent)
            )
        }
        return fits
    }

    /// The sample ids that a TaxTriage result lists for itself, read in turn from the samples of its `taxtriage.sqlite`,
    /// the `samplesheet.csv` that LGE writes into a run's folder (`TaxTriageConfig.samplesheetURL`) and the samples of
    /// the run's `taxtriage-result.json`. Each place that reads adds its ids, since the database holds no sample whose
    /// reports found nothing. The two files of a run keep each name as a person typed it, so each also gives the name
    /// the pipeline writes for it (``TaxTriageSample/pipelineName(of:)``), which the BAM files carry. The set is empty
    /// when the result lists no sample. The reader writes nothing.
    private static func taxTriageResultSampleIds(resultDir: URL) -> Set<String> {
        var ids = Set<String>()
        let databaseURL = resultDir.appendingPathComponent("taxtriage.sqlite")
        if FileManager.default.fileExists(atPath: databaseURL.path),
           let samples = try? TaxTriageDatabase(at: databaseURL).fetchSamples() {
            ids.formUnion(samples.map(\.sample))
        }
        var typed: [String] = []
        let samplesheetURL = resultDir.appendingPathComponent("samplesheet.csv")
        if FileManager.default.fileExists(atPath: samplesheetURL.path),
           let entries = try? TaxTriageSamplesheet.parse(url: samplesheetURL) {
            typed += entries.map(\.sampleId)
        }
        if FileManager.default.fileExists(atPath: resultDir.appendingPathComponent("taxtriage-result.json").path),
           let run = try? TaxTriageResult.load(from: resultDir) {
            typed += run.config.samples.map(\.sampleId)
        }
        for name in typed {
            ids.insert(name)
            ids.insert(TaxTriageSample.pipelineName(of: name))
        }
        ids.remove("")
        return ids
    }

    /// The words that say which file a fit of its name gave a sample, or nil when `bam` came from anywhere else, one of
    /// the two names the pipeline gives or a path the database records with no fitted mark (EXTRACT-SCAN-EXTENDED-ID).
    /// The fit is the scan's when nothing is recorded, or the build's when the database records a path and its
    /// metadata marks the sample as fitted (BUILDDB-BAM-FIT, ``TaxTriageDatabase/fittedBAMSamplesMetadataKey``). A file
    /// such as `S1_2.bam` fits sample `S1` and can belong to another sample. The scan's fits are those of
    /// ``taxTriageScanFits(sampleId:resultDir:)``, so a file of a longer sample that the result lists is never one, and
    /// a result that lists no sample can still give `S1` the file `S1_2.bam`. The extraction names the file, prints
    /// the words as a progress line (the CLI line and the Operations Panel Log) and records them with the extraction.
    static func taxTriageScanNotice(tool: ClassifierTool, sampleId: String?, resultPath: URL, bam: URL) -> String? {
        guard tool == .taxtriage, let sampleId else { return nil }
        let resultDir = resultPath.hasDirectoryPath ? resultPath : resultPath.deletingLastPathComponent()
        let recorded = taxTriageRecordedBAMCandidates(sampleId: sampleId, resultDir: resultDir)
        let fitted: [URL]
        if !recorded.isEmpty {
            fitted = taxTriageRecordedBAMIsFitted(sampleId: sampleId, resultDir: resultDir) ? recorded : []
        } else if taxTriageNamedBAMs(sampleId: sampleId, resultDir: resultDir)
            .allSatisfy({ checkedBAMCandidate($0, within: resultDir) == .absent }) {
            fitted = (try? taxTriageScanFits(sampleId: sampleId, resultDir: resultDir)) ?? []
        } else {
            fitted = []
        }
        guard let scanned = fitted.first(where: {
            $0.resolvingSymlinksInPath().path == bam.resolvingSymlinksInPath().path
        }) else { return nil }
        if !recorded.isEmpty {
            return "Sample \(sampleId)'s own BAM was not found when Lungfish built this result's database, so Lungfish "
                + "read \(scanned.lastPathComponent), a file in the minimap2 folder whose name fits it. "
                + "If that file belongs to another sample, put \(sampleId)'s own BAM back, delete taxtriage.sqlite in "
                + "the result folder and select the result again so that Lungfish builds the database anew."
        }
        return "Sample \(sampleId)'s own BAM was not found, so Lungfish read \(scanned.lastPathComponent), "
            + "the one file in the minimap2 folder that fits its name. "
            + "If that file belongs to another sample, put \(sampleId)'s own BAM back and try again."
    }

    /// The words that the TaxTriage view, the Inspector and BLAST Verify show for sample `sampleId`, whose BAM `bam` the view
    /// reads, or nil when `bam` is no file that a fit of its name gave the sample (BIO-WALK-T2-VIEW, items 2, 6, 7 and 10).
    /// A file with one of the sample's own two names has no notice, and no database is opened for it. A database with no
    /// `fitted_bam_samples` key that records `bam` under neither name gets the notice that opens with the sentence of
    /// ``ClassifierExtractionError/taxTriageBAMBeforeFitMark(sampleId:fileName:resultFolder:)``. Any other fit gets the words
    /// of ``taxTriageScanNotice(tool:sampleId:resultPath:bam:)``, which also cover the fit that a rebuild marks again when
    /// the sample's own BAM is still missing. Extract Reads says the same words, so the four places read one source.
    /// Nothing is refused and no number changes. The check reads the folder and the database, never a BAM, and writes
    /// nothing. `resultPath` is the result folder or its database, and the disk tells the two apart, so a folder URL that
    /// ends with no slash is still the folder (FIX-T2-VIEW-BIO 3.2).
    package static func taxTriageRecordedBAMNotice(sampleId: String, resultPath: URL, bam: URL) -> String? {
        guard !taxTriageOwnBAMNames(of: sampleId).contains(bam.lastPathComponent) else { return nil }
        var isFolder: ObjCBool = false
        let pathIsFolder = FileManager.default.fileExists(atPath: resultPath.path, isDirectory: &isFolder) && isFolder.boolValue
        let resultDir = pathIsFolder ? resultPath : resultPath.deletingLastPathComponent()
        let recorded = taxTriageRecordedBAMCandidates(sampleId: sampleId, resultDir: resultDir)
        if let foreign = foreignNamedRecordedBAM(among: recorded, sampleId: sampleId, resultDir: resultDir),
           foreign.resolvingSymlinksInPath().path == bam.resolvingSymlinksInPath().path,
           taxTriageDatabaseHoldsNoFitMark(resultDir: resultDir) {
            return ClassifierExtractionError.taxTriageBAMBeforeFitMarkNotice(
                sampleId: sampleId, fileName: foreign.lastPathComponent, resultFolder: resultDir
            )
        }
        return taxTriageScanNotice(
            tool: .taxtriage, sampleId: sampleId, resultPath: resultDir.appendingPathComponent("taxtriage.sqlite"), bam: bam
        )
    }

    /// The notice of each sample of `bamsBySample`, the BAM that the view reads for it, with no entry for a sample that has none.
    package static func taxTriageRecordedBAMNotices(bamsBySample: [String: URL], resultPath: URL) -> [String: String] {
        var notices: [String: String] = [:]
        for (sampleId, bam) in bamsBySample {
            if let notice = taxTriageRecordedBAMNotice(sampleId: sampleId, resultPath: resultPath, bam: bam) {
                notices[sampleId] = notice
            }
        }
        return notices
    }

    /// Whether the metadata of the result's `taxtriage.sqlite` marks `sampleId` as a sample whose recorded BAM
    /// `build-db taxtriage` took by a fit of its name. A database of an older build holds no mark, so false.
    private static func taxTriageRecordedBAMIsFitted(sampleId: String, resultDir: URL) -> Bool {
        let databaseURL = resultDir.appendingPathComponent("taxtriage.sqlite")
        guard FileManager.default.fileExists(atPath: databaseURL.path),
              let metadata = try? TaxTriageDatabase(at: databaseURL).fetchMetadata() else { return false }
        return TaxTriageDatabase.fittedBAMSamples(in: metadata).contains(sampleId)
    }

    /// `destination` and `options` that carry `notes`, the words of ``taxTriageScanNotice(tool:sampleId:resultPath:bam:)``,
    /// into the extraction's record as the Kraken 2 read-change notes are carried
    /// (``recordingReadChangeNotes(_:in:options:)``), a bundle's parameters and a file export's resolved options.
    static func recordingBAMScanNotes(
        _ notes: [String], in destination: ExtractionDestination, options: ExtractionOptions
    ) -> (destination: ExtractionDestination, options: ExtractionOptions) {
        guard let note = joinedScanNote(notes) else { return (destination, options) }
        var recorded = destination
        if case .bundle(let projectRoot, let displayName, let metadata) = destination {
            recorded = .bundle(
                projectRoot: projectRoot, displayName: displayName,
                metadata: metadata.mergingParameters([bamScanNoteBundleKey: note])
            )
        }
        let recordedOptions = options.fileProvenance.map {
            options.recordingFileProvenance($0.mergingResolved([bamScanNoteResolvedKey: .string(note)]))
        } ?? options
        return (recorded, recordedOptions)
    }

    /// The key of the scan note in a bundle's extraction parameters.
    package static let bamScanNoteBundleKey = "classifierExtractionBAMScanNote"
    /// The key of the scan note in the resolved options of a file's record.
    package static let bamScanNoteResolvedKey = "bamScanNote"

    /// The one note a record holds for `notes`: the notes joined by a space, or nil when there are none.
    package static func joinedScanNote(_ notes: [String]) -> String? {
        notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// Whether the file name `name` fits `sampleId`. It ends in `.bam` and is the sample id followed by `.`, `_` or `-`.
    /// The nf-core name `{X}.{X}.dwnld.references.bam` belongs to sample X alone, so it fits `sampleId` only when X is
    /// `sampleId`. That keeps sample `S1` from taking the BAM of `S10`, whose name has no boundary after `S1`, or of
    /// `S1.1`, whose file names `S1.1` twice.
    package static func taxTriageNameFits(_ name: String, sampleId: String) -> Bool {
        guard name.hasSuffix(".bam"), name.hasPrefix(sampleId),
              let boundary = name.dropFirst(sampleId.count).first, ".-_".contains(boundary) else { return false }
        guard let owner = taxTriageReferencesBAMOwner(of: name) else { return true }
        return owner == sampleId
    }

    /// Whether the file name `name` fits `sampleId` (``taxTriageNameFits(_:sampleId:)``) and fits no longer id of
    /// `sampleIds`, the samples of the same result. A name that fits two ids, such as `S1_2.bam` for S1 and S1_2 or
    /// `S1.5.dedup.bam` for S1 and S1.5, belongs to the longer one, so S1 never takes the other sample's file and the
    /// other sample keeps its own. With no ids the rule is ``taxTriageNameFits(_:sampleId:)`` alone. `build-db
    /// taxtriage` (BUILDDB-BAM-FIT) and the extract scan (EXTRACT-SCAN-EXTENDED-ID) read this one rule.
    package static func taxTriageNameFits(_ name: String, sampleId: String, amongSampleIds sampleIds: Set<String>) -> Bool {
        taxTriageNameFits(name, sampleId: sampleId)
            && !sampleIds.contains { $0.count > sampleId.count && taxTriageNameFits(name, sampleId: $0) }
    }

    /// The sample X that the nf-core name `{X}.{X}.dwnld.references.bam` belongs to, or nil for any other name.
    private static func taxTriageReferencesBAMOwner(of name: String) -> String? {
        guard name.hasSuffix(taxTriageReferencesBAMSuffix) else { return nil }
        let twice = name.dropLast(taxTriageReferencesBAMSuffix.count)
        let half = twice.count / 2
        guard half > 0, twice.count == 2 * half + 1,
              twice[twice.index(twice.startIndex, offsetBy: half)] == ".",
              twice.prefix(half) == twice.suffix(half) else { return nil }
        return String(twice.prefix(half))
    }
}
