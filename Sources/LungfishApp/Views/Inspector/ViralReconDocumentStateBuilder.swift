import Foundation
import LungfishIO
import LungfishWorkflow

/// One catalogued Viral Recon output.
struct ViralReconDocumentRow: Equatable {
    let section: String
    let label: String
    let fileURL: URL
}

/// Catalogues the outputs of a Viral Recon run by scientific role.
///
/// The run produces many files and a flat file tree says nothing about what
/// they mean. Grouping by role answers the question a user actually has, which
/// is what was measured, not which directory the pipeline chose.
///
/// Only files that exist produce rows. An empty section heading would imply an
/// output was produced when it was not.
enum ViralReconDocumentStateBuilder {
    private enum Section {
        static let consensus = "Consensus"
        static let lineage = "Lineage"
        static let variants = "Variants"
        static let quality = "Quality"
        static let provenance = "Provenance"
    }

    /// Section order as presented, most interpreted result first.
    ///
    /// A user opening a finished run wants the answer (which lineage, what
    /// sequence) before the evidence (coverage, alignment), so the ordering is
    /// fixed here rather than left to whatever order files were discovered in.
    private static let sectionOrder = [
        Section.consensus,
        Section.lineage,
        Section.variants,
        Section.quality,
        Section.provenance,
    ]

    /// Builds the Inspector document for an ingested Viral Recon analysis.
    ///
    /// Returns nil when the bundle holds no outputs and the run's record names
    /// none missing, so the Inspector falls through to the reference bundle's
    /// own metadata instead of showing a heading over nothing. A section with
    /// no file is shown only when the record says why, in a line of its own
    /// (`notes(forBundleAt:)`).
    static func state(
        forBundleAt bundleDirectory: URL,
        sampleName: String,
        fileManager: FileManager = .default
    ) -> ViralReconDocumentState? {
        let rows = rows(forBundleAt: bundleDirectory, fileManager: fileManager)
        var notes = notes(forBundleAt: bundleDirectory, fileManager: fileManager)
        let sidecar = bundleDirectory.appendingPathComponent("viralrecon-result.json")
        if !rows.contains(where: { $0.label == "Original iVar Table" }),
           let bytes = fileManager.contents(atPath: sidecar.path),
           let json = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
           json["variantCaller"] as? String == "ivar" || (json["variantsPath"] as? String)?.contains("/ivar/") == true {
            notes.append(Note(section: Section.variants, line: "Original iVar table unavailable."))
        }
        guard !rows.isEmpty || !notes.isEmpty else { return nil }

        let sections = sectionOrder.compactMap { title -> ViralReconDocumentFileSection? in
            let matching = rows.filter { $0.section == title }
            let sectionNotes = notes.filter { $0.section == title }.map { $0.line }
            guard !matching.isEmpty || !sectionNotes.isEmpty else { return nil }
            return ViralReconDocumentFileSection(
                title: title,
                rows: matching.map {
                    ViralReconDocumentFileRow(
                        label: $0.label,
                        detail: detail(for: $0.label),
                        fileURL: $0.fileURL)
                },
                notes: sectionNotes)
        }

        return ViralReconDocumentState(
            title: sampleName,
            subtitle: "Viral Recon • \(rows.count) output\(rows.count == 1 ? "" : "s")",
            sections: sections)
    }

    /// One line the run's record gives for an output that is not in the bundle, with the section it belongs to.
    struct Note: Equatable {
        let section: String
        let line: String
    }

    /// The lines for the outputs `viralrecon-result.json` says the run did not write, each once, in the order the
    /// record gives them (`absentOutputs`, VR-INVENTORY). A sidecar with no such key or one that cannot be read gives
    /// none, and so does a value a later version writes.
    static func notes(forBundleAt bundleDirectory: URL, fileManager: FileManager = .default) -> [Note] {
        let sidecar = bundleDirectory.appendingPathComponent("viralrecon-result.json")
        guard let data = fileManager.contents(atPath: sidecar.path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["absentOutputs"] as? [String]
        else { return [] }
        var seen: Set<ViralReconAbsentOutput> = []
        let gaveNoDataset = runGaveNextcladeNoDataset(
            sidecar: json, bundleDirectory: bundleDirectory, fileManager: fileManager)
        return raw.compactMap { ViralReconAbsentOutput(rawValue: $0) }
            .filter { seen.insert($0).inserted }
            .map { note(for: $0, nextcladeGotNoDataset: gaveNoDataset) }
    }

    /// Whether the run's own parameters are readable and give Nextclade no dataset: no staged archive, no dataset name
    /// and no genome, whose entry in nf-core/configs holds one. A project run of a version before the pin passed none,
    /// so Nextclade never ran, and its table is absent for that reason (BIO faults ruling, item 9). The parameters are
    /// the newest `pipeline_info/params_*.json` of the raw results folder the sidecar names. A sidecar that names no
    /// folder, a folder that is gone and a file that cannot be read give false, so the older line stands and nothing
    /// is guessed.
    private static func runGaveNextcladeNoDataset(
        sidecar json: [String: Any],
        bundleDirectory: URL,
        fileManager: FileManager
    ) -> Bool {
        guard let rawPath = json["rawResultsPath"] as? String, !rawPath.isEmpty else { return false }
        let rawResults = rawPath.hasPrefix("@/")
            ? FASTQBundle.resolveBundle(relativePath: rawPath, from: bundleDirectory)
            : URL(fileURLWithPath: rawPath)
        let info = rawResults.appendingPathComponent("pipeline_info", isDirectory: true)
        let names = (try? fileManager.contentsOfDirectory(atPath: info.path)) ?? []
        guard let newest = names.filter({ $0.hasPrefix("params_") && $0.hasSuffix(".json") }).sorted().last,
              let data = fileManager.contents(atPath: info.appendingPathComponent(newest).path),
              let params = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return !ViralReconReferenceCatalog.paramsNameNextcladeDataset(params)
    }

    /// The decided line for an absent output (ux-text `codex/VR-INVENTORY-decided.md`, W1 to W8), in the section where
    /// the output would be. Each case is named, so a new one cannot go without a line.
    private static func note(for output: ViralReconAbsentOutput, nextcladeGotNoDataset: Bool = false) -> Note {
        switch output {
        case .sampleFailed:
            return Note(section: Section.variants,
                        line: "Too few reads were left to call variants.")
        case .noVariantsNoConsensus:
            return Note(section: Section.variants,
                        line: "No variants found, so the run made no consensus sequence or lineage tables.")
        case .noVariants:
            return Note(section: Section.variants, line: "No variants found.")
        case .variantsNotWritten:
            return Note(section: Section.variants, line: "Variant file missing from its expected location.")
        case .consensusNotWritten:
            return Note(section: Section.consensus,
                        line: "Consensus sequence file missing from its expected location.")
        case .pangolinNotWritten:
            return Note(section: Section.lineage,
                        line: "Pangolin lineage table missing from its expected location.")
        case .nextcladeNotWritten:
            // BIO faults ruling, item 9. A run whose parameters held no dataset never started Nextclade, and the older
            // line would say a file moved. A run that named a dataset keeps the older line.
            return Note(section: Section.lineage,
                        line: nextcladeGotNoDataset
                            ? "Nextclade did not run: the version that ran this gave it no SARS-CoV-2 dataset. "
                                + "Run Viral Recon again with this version for clades."
                            : "Nextclade clade table missing from its expected location.")
        case .freyjaNotWritten:
            return Note(section: Section.lineage,
                        line: "Freyja variant mix table missing from its expected location.")
        }
    }

    /// Catalogues an ingested Viral Recon analysis directory.
    ///
    /// Reads the bundle's own copies rather than the raw nf-core tree, so the
    /// catalogue still resolves after that tree is moved or cleaned up. Only
    /// files that are actually present produce rows.
    static func rows(
        forBundleAt bundleDirectory: URL,
        fileManager: FileManager = .default
    ) -> [ViralReconDocumentRow] {
        func files(in role: String) -> [URL] {
            let directory = bundleDirectory.appendingPathComponent(role, isDirectory: true)
            let contents = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            let parent = bundleDirectory.resolvingSymlinksInPath().appendingPathComponent(role)
            return contents.filter {
                !$0.hasDirectoryPath && $0.resolvingSymlinksInPath().path == parent.appendingPathComponent($0.lastPathComponent).path
            }.sorted { $0.path < $1.path }
        }

        var rows: [ViralReconDocumentRow] = []
        for consensus in files(in: "consensus") {
            rows.append(ViralReconDocumentRow(
                section: Section.consensus,
                label: "Consensus Sequence",
                fileURL: consensus))
        }
        for lineage in files(in: "lineage") {
            rows.append(ViralReconDocumentRow(
                section: Section.lineage,
                label: lineageLabel(for: lineage),
                fileURL: lineage))
        }
        for report in files(in: "reports") {
            rows.append(ViralReconDocumentRow(
                section: reportLabel(for: report) == "Original iVar Table" ? Section.variants : Section.quality,
                label: reportLabel(for: report),
                fileURL: report))
        }
        return rows
    }

    static func rows(for inventory: ViralReconResultInventory) -> [ViralReconDocumentRow] {
        var rows: [ViralReconDocumentRow] = []

        if let consensus = inventory.consensusFASTA {
            rows.append(ViralReconDocumentRow(
                section: Section.consensus,
                label: "Consensus Sequence",
                fileURL: consensus))
        }

        for lineage in inventory.lineageFiles {
            rows.append(ViralReconDocumentRow(
                section: Section.lineage,
                label: lineageLabel(for: lineage),
                fileURL: lineage))
        }

        if let vcf = inventory.variantVCF {
            rows.append(ViralReconDocumentRow(
                section: Section.variants,
                label: "Variant Calls",
                fileURL: vcf))
        }

        for report in inventory.reportFiles {
            rows.append(ViralReconDocumentRow(
                section: Section.quality,
                label: reportLabel(for: report),
                fileURL: report))
        }

        // The alignment is the evidence the other outputs were derived from, so
        // it is catalogued as provenance rather than as a result in its own
        // right. It is already viewable as a track.
        if let bam = inventory.sortedBAM {
            rows.append(ViralReconDocumentRow(
                section: Section.provenance,
                label: "Sorted Alignment",
                fileURL: bam))
        }
        if let bai = inventory.bamIndex {
            rows.append(ViralReconDocumentRow(
                section: Section.provenance,
                label: "Alignment Index",
                fileURL: bai))
        }

        return rows
    }

    /// Labels by the tool that wrote the table, read from its folder, its
    /// file name, or its header (`ViralReconLineageTool.classify`), since
    /// viralrecon's Nextclade table is a bare `<sample>.csv` whose name says
    /// nothing about the tool.
    private static func lineageLabel(for url: URL) -> String {
        ViralReconLineageTool.classify(url)?.rowLabel ?? url.lastPathComponent
    }

    private static func reportLabel(for url: URL) -> String {
        let name = url.lastPathComponent.lowercased()
        if name.hasPrefix("ivar-"), name.hasSuffix(".tsv") { return "Original iVar Table" }
        // Checked before the generic MultiQC match: the metrics CSV is also
        // written by MultiQC but answers a different question, and labelling it
        // "Full Run Report" would give two rows the same name.
        if name.contains("summary_variants_metrics") { return "Run Quality Summary" }
        if name.contains("mosdepth") { return coverageLabel(for: url) }
        if name.contains("multiqc") { return "Full Run Report" }
        if name.contains("fastp") { return "Read Trimming Report" }
        if name.contains("fastqc") { return "Read Quality Report" }
        return url.lastPathComponent
    }

    /// Distinguishes the two mosdepth tables, which share a filename and
    /// differ only by the directory the pipeline wrote them to.
    ///
    /// Only the file's own name and its immediate directory count. Ingest
    /// flattens both tables into `reports/`, qualifying each copy's name with
    /// its source directory (`amplicon-` or `genome-`). Reading the whole
    /// ancestor path instead let any enclosing folder whose name mentioned
    /// "amplicon" (a SARS-CoV-2 amplicon project, say) title both tables
    /// "Coverage Depth by Amplicon". A bare copy from a bundle ingested before
    /// the names were qualified carries no signal of its own, so it keeps the
    /// neutral title rather than a guessed one.
    private static func coverageLabel(for url: URL) -> String {
        let name = url.lastPathComponent.lowercased()
        let directory = url.deletingLastPathComponent().lastPathComponent.lowercased()
        if name.hasPrefix("amplicon-") || directory == "amplicon" { return "Coverage Depth by Amplicon" }
        if name.hasPrefix("genome-") || directory == "genome" { return "Coverage Depth Across Genome" }
        return "Coverage Depth Table"
    }

    /// Plain-language explanation of what a row's file answers.
    ///
    /// Keyed off the label rather than the filename so the two stay in step: a
    /// label with no explanation here fails the Inspector's own test.
    private static func detail(for label: String) -> String {
        switch label {
        case "Consensus Sequence":
            return "The assembled genome sequence for this sample, ready to submit or align."
        case "Pangolin Lineage":
            return "The SARS-CoV-2 lineage assignment, with the confidence Pangolin reported."
        case "Nextclade Clade":
            return "An independent clade assignment plus per-sample quality flags."
        case "Freyja Variant Mix":
            return "The estimated mixture of variants in this sample, for pooled or wastewater material."
        case "Original iVar Table":
            return "Original rows as deposited by the analysis, including repeated features and failed calls."
        case "Variant Calls":
            return "Every position where this sample differs from the reference genome."
        case "Run Quality Summary":
            return "One row per sample summarising read counts, coverage and variant totals. "
                + "\"# Mapped reads\" is viralrecon's own MultiQC figure, shown as viralrecon wrote it. "
                + "On an Illumina run it reads one of two flagstat files, the bowtie2 one or the iVar one, and the table does not say "
                + "which, so it can differ from the reads bowtie2 mapped. "
                + "\"# Trimmed reads (iVar)\" counts the reads left after iVar removed primers, from the flagstat of the "
                + "iVar-trimmed BAM, so it shows the same number as \"# Mapped reads\" when that column read the same file."
        case "Coverage Depth by Amplicon":
            return "Read depth for each amplicon. Low values mark dropout, where absent variants mean no data rather than no change."
        case "Coverage Depth Across Genome":
            return "Read depth along the genome, showing which regions were sequenced well enough to trust."
        case "Coverage Depth Table":
            return "Read depth for this sample, showing which regions were sequenced well enough to trust."
        case "Full Run Report":
            return "The combined quality report for every step of the run. Opens in a browser."
        case "Read Trimming Report":
            return "How many reads survived quality and adapter trimming. Opens in a browser."
        case "Read Quality Report":
            return "Per-base quality of the raw reads before trimming. Opens in a browser."
        case "Sorted Alignment":
            return "The read alignment the consensus and variants were derived from."
        case "Alignment Index":
            return "The companion index that lets the alignment be read by position."
        default:
            // An unrecognised file still gets a row: withholding it would hide
            // an output the run genuinely produced.
            return "An additional file produced by this run."
        }
    }
}
