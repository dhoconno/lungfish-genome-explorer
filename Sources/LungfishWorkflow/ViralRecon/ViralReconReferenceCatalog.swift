import Foundation

/// The reference Viral Recon always uses.
///
/// Viral Recon is a SARS-CoV-2 tool. Every bundled primer scheme declares that
/// organism and names MN908947.3 as canonical, so a primer scheme cannot apply
/// to any other genome. The reference is therefore fixed here rather than
/// chosen by the user. A project bundle is reused only when it holds exactly
/// MN908947.3; an equivalent accession is never substituted.
public enum ViralReconReferenceCatalog {
    /// The only accession Viral Recon runs against.
    public static let canonicalAccession = "MN908947.3"

    /// Bundle directory name for the canonical accession.
    public static var bundleFilename: String { "\(canonicalAccession).lungfishref" }

    /// Where a downloaded canonical bundle is written inside a project.
    public static func bundleURL(inProject projectURL: URL) -> URL {
        projectURL
            .appendingPathComponent("Downloads", isDirectory: true)
            .appendingPathComponent(bundleFilename, isDirectory: true)
    }

    /// The canonical bundle the project already holds, if any.
    ///
    /// Checked in order: the download location, then the project's
    /// `Reference Sequences` folder. A bundle named for the canonical
    /// accession is used unless its index names another sequence; any other
    /// bundle there is used only when its index names MN908947.3 exactly.
    /// Without this, a project that imported the reference into
    /// `Reference Sequences` got a second, duplicate copy in `Downloads`.
    public static func existingBundleURL(
        inProject projectURL: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        // The download is checked too: one fetched while `fetch genome` still
        // substituted NC_045512.2 carries the canonical name but not the
        // canonical sequence, and every primer BED line would fail to match.
        let downloaded = bundleURL(inProject: projectURL)
        if fileManager.fileExists(atPath: downloaded.path) {
            let found = ViralReconReferenceAcquisition.sequenceIdentifier(
                inBundleAt: downloaded, fileManager: fileManager)
            if found == nil || found == canonicalAccession { return downloaded }
        }

        let folder = projectURL.appendingPathComponent("Reference Sequences", isDirectory: true)
        let named = folder.appendingPathComponent(bundleFilename, isDirectory: true)
        if fileManager.fileExists(atPath: named.path) {
            let found = ViralReconReferenceAcquisition.sequenceIdentifier(
                inBundleAt: named, fileManager: fileManager)
            if found == nil || found == canonicalAccession { return named }
        }
        // Names only, rebuilt against the project URL: a directory listing can
        // resolve symlinks (/var to /private/var), so the returned URL would
        // not match the project path it came from.
        let others = ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".lungfishref") && !$0.hasPrefix(".") && $0 != bundleFilename }
            .sorted()
            .map { folder.appendingPathComponent($0, isDirectory: true) }
        return others.first {
            ViralReconReferenceAcquisition.sequenceIdentifier(
                inBundleAt: $0, fileManager: fileManager) == canonicalAccession
        }
    }

    /// Accessions that are the same genome but carry a different sequence
    /// identifier. Recorded so a caller can explain why one is refused. These
    /// are never substituted for the canonical accession: the primer BED is
    /// written against MN908947.3, so an alignment against another identifier
    /// leaves the trimming step with nothing to match.
    public static let equivalentAccessions: Set<String> = ["NC_045512.2", "NC_045512"]

    /// The Nextclade dataset every Viral Recon run is given, and the tag of its version.
    ///
    /// viralrecon 3.0.0 takes its Nextclade dataset only from the `genomes` entry of nf-core/configs for the `--genome`
    /// it is given (`main.nf:48-50`). A project run passes the fetched reference as `--fasta`, so before this pin it
    /// reached Nextclade with no dataset, started no NEXTCLADE_RUN and wrote no clade table. The request now names the
    /// dataset itself, and NEXTCLADE_DATASETGET fetches it from data.clades.nextstrain.org.
    ///
    /// Both values are the ones nf-core/configs holds for MN908947.3 (`nextclade_dataset_name` and
    /// `nextclade_dataset_tag_v3pl`), read on 2026-12-14 at nf-core/configs commit
    /// 22db1d6f223cd5fbce4d5142d3d4931312697895, the last commit that touches the file:
    /// https://raw.githubusercontent.com/nf-core/configs/22db1d6f223cd5fbce4d5142d3d4931312697895/conf/pipeline/viralrecon/genomes.config
    ///
    /// The name is the dataset's shortcut. The Nextclade dataset index (https://data.clades.nextstrain.org/v3/index.json,
    /// read the same day) lists the dataset `nextstrain/sars-cov-2/wuhan-hu-1/orfs` with the shortcuts `sars-cov-2`,
    /// `nextstrain/sars-cov-2` and `nextstrain/sars-cov-2/wuhan-hu-1`, and holds this tag among its 26 versions, with
    /// the compatibility `cli` 3.0.0-alpha.0. The module that fetches it (`modules/nf-core/nextclade/datasetget`) runs
    /// Nextclade 3.11.0, which reads that tag.
    public static let nextcladeDatasetName = "sars-cov-2"
    public static let nextcladeDatasetTag = "2024-10-17--16-48-48Z"

    /// The Nextclade parameters a request passes for `genome`: the pinned dataset for MN908947.3 and its equivalent
    /// accessions, and none for any other genome, whose clades the SARS-CoV-2 dataset would call wrongly.
    public static func nextcladeDatasetParams(forGenome genome: String) -> [String: String] {
        guard genome == canonicalAccession || equivalentAccessions.contains(genome) else { return [:] }
        return ["nextclade_dataset_name": nextcladeDatasetName, "nextclade_dataset_tag": nextcladeDatasetTag]
    }

    /// Whether a run's parameters, the pipeline's own `params_*.json`, give Nextclade a dataset: a staged archive, a
    /// dataset name, or a genome, whose entry in nf-core/configs holds one. A null or blank value gives none.
    public static func paramsNameNextcladeDataset(_ params: [String: Any]) -> Bool {
        for key in ["nextclade_dataset", "nextclade_dataset_name", "genome"] {
            if let text = params[key] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        return false
    }
}
