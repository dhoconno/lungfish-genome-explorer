import Foundation
import LungfishIO

public struct ViralReconResolvedInput: Sendable, Equatable {
    public let bundleURL: URL
    public let sampleName: String
    /// The sample's samplesheet entries: its FASTQ files, or for an Illumina
    /// bundle the run plans (``ViralReconReadPairing/plansBundle(_:)``) the
    /// bundle itself.
    public let fastqURLs: [URL]
    public let platform: ViralReconPlatform
    public let barcode: String?
    public let sequencingSummaryURL: URL?

    public init(
        bundleURL: URL,
        sampleName: String,
        fastqURLs: [URL],
        platform: ViralReconPlatform,
        barcode: String?,
        sequencingSummaryURL: URL?
    ) {
        self.bundleURL = bundleURL
        self.sampleName = sampleName
        self.fastqURLs = fastqURLs
        self.platform = platform
        self.barcode = barcode
        self.sequencingSummaryURL = sequencingSummaryURL
    }
}

public enum ViralReconInputResolver {
    public enum ResolveError: Error, Sendable, Equatable {
        case noInputs
        case noFASTQ(URL)
        case unsupportedPlatform(URL)
        case mixedPlatforms
    }

    public static func makeSamples(from resolvedInputs: [ViralReconResolvedInput]) throws -> [ViralReconSample] {
        guard !resolvedInputs.isEmpty else { throw ResolveError.noInputs }
        let platforms = Set(resolvedInputs.map(\.platform))
        guard platforms.count == 1 else { throw ResolveError.mixedPlatforms }
        // viralrecon refuses a sample name with a space and the whole run
        // fails, so the name is refused here, before any read is staged.
        try ViralReconSamplesheetBuilder.refuseSampleNamesWithSpace(resolvedInputs.map(\.sampleName))
        // viralrecon joins the rows of one sample name into one sample, so two inputs that go by one name (or by
        // names that differ only in letter case) are refused, never renamed (trust session VR-SAME-NAME, S1).
        try ViralReconSamplesheetBuilder.refuseInputsThatShareASampleName(
            resolvedInputs.map { (name: $0.sampleName, url: $0.bundleURL) },
            platform: resolvedInputs[0].platform
        )

        let samples = resolvedInputs.enumerated().map { index, input in
            let barcode: String?
            if input.platform == .nanopore {
                barcode = input.barcode ?? String(format: "%02d", index + 1)
            } else {
                barcode = input.barcode
            }
            return ViralReconSample(
                sampleName: input.sampleName,
                sourceBundleURL: input.bundleURL,
                fastqURLs: input.fastqURLs,
                barcode: barcode,
                sequencingSummaryURL: input.sequencingSummaryURL
            )
        }
        // Two Nanopore samples on one barcode would share a folder, so they are refused here as they are at Run
        // (VIRALRECON-SHARED-BARCODE-WIZARD-LATE).
        if platforms.first == .nanopore {
            try ViralReconSamplesheetBuilder.refuseSamplesThatShareABarcode(samples)
        }
        return samples
    }

    public static func resolveInputs(from urls: [URL]) throws -> [ViralReconResolvedInput] {
        guard !urls.isEmpty else { throw ResolveError.noInputs }
        var resolved: [ViralReconResolvedInput] = []
        for url in urls {
            resolved.append(try resolveInput(from: url))
        }
        _ = try makeSamples(from: resolved)
        return resolved
    }

    private static func resolveInput(from url: URL) throws -> ViralReconResolvedInput {
        let fastqURLs: [URL]
        let sourceURL: URL
        if FASTQBundle.isBundleURL(url) {
            guard let urls = FASTQBundle.resolveAllFASTQURLs(for: url), !urls.isEmpty else {
                throw ResolveError.noFASTQ(url)
            }
            fastqURLs = urls
            sourceURL = url
        } else if FASTQBundle.isFASTQFileURL(url) {
            fastqURLs = [url]
            sourceURL = url
        } else {
            throw ResolveError.noFASTQ(url)
        }

        guard let platform = resolvePlatform(for: sourceURL, fastqURLs: fastqURLs) else {
            throw ResolveError.unsupportedPlatform(url)
        }

        // The files above only tell the platform. An Illumina bundle whose
        // reads are not one file is named in the samplesheet as the bundle,
        // and the run plans it (ViralReconReadPairing.prepareIlluminaSamples).
        let plansBundle = platform == .illumina && ViralReconReadPairing.plansBundle(sourceURL)
        return ViralReconResolvedInput(
            bundleURL: sourceURL,
            sampleName: sampleName(for: sourceURL),
            fastqURLs: plansBundle ? [sourceURL] : fastqURLs,
            platform: platform,
            barcode: try barcode(for: sourceURL, platform: platform),
            sequencingSummaryURL: sequencingSummaryURL(in: sourceURL)
        )
    }

    private static func resolvePlatform(for sourceURL: URL, fastqURLs: [URL]) -> ViralReconPlatform? {
        for fastqURL in fastqURLs {
            if let persisted = FASTQMetadataStore.load(for: fastqURL) {
                if let platform = persisted.sequencingPlatform,
                   let normalized = normalize(platform: platform) {
                    return normalized
                }
                if let assemblyReadType = persisted.assemblyReadType,
                   let normalized = normalize(assemblyReadType: assemblyReadType) {
                    return normalized
                }
            }
        }

        if FASTQBundle.isBundleURL(sourceURL),
           let metadata = FASTQBundleCSVMetadata.load(from: sourceURL) {
            let sampleMetadata = FASTQSampleMetadata(from: metadata, fallbackName: fallbackSampleName(for: sourceURL))
            for value in persistedPlatformValues(from: sampleMetadata, legacy: metadata) {
                if let platform = normalize(platform: LungfishIO.SequencingPlatform(vendor: value)) {
                    return platform
                }
            }
        }

        var detectedPacBio = fastqURLs.contains { FASTQMetadataStore.load(for: $0)?.sequencingPlatform == .pacbio }
        for fastqURL in fastqURLs {
            let detected = LungfishIO.SequencingPlatform.detect(fromFASTQ: fastqURL)
            if let detected, let platform = normalize(platform: detected) {
                return platform
            }
            if detected == .pacbio { detectedPacBio = true }
        }
        // Unknown platform: a default from read length, never a refusal.
        // PacBio stays unresolved because Viral Recon has no PacBio pipeline.
        guard !detectedPacBio else { return nil }
        for fastqURL in fastqURLs {
            switch PlatformInference.lengthProfile(forFASTQ: fastqURL) {
            case .long?: return .nanopore
            case .short?: return .illumina
            case .intermediate?, nil: continue
            }
        }
        return nil
    }

    private static func normalize(platform: LungfishIO.SequencingPlatform) -> ViralReconPlatform? {
        switch platform {
        case .illumina, .element, .ultima, .mgi:
            return .illumina
        case .oxfordNanopore:
            return .nanopore
        case .pacbio, .unknown:
            return nil
        }
    }

    private static func normalize(assemblyReadType: FASTQAssemblyReadType) -> ViralReconPlatform? {
        switch assemblyReadType {
        case .illuminaShortReads:
            return .illumina
        case .ontReads:
            return .nanopore
        case .pacBioHiFi:
            return nil
        }
    }

    private static func sampleName(for sourceURL: URL) -> String {
        if FASTQBundle.isBundleURL(sourceURL),
           let metadata = FASTQBundleCSVMetadata.load(from: sourceURL),
           let sampleName = typedSampleName(from: metadata, fallbackName: fallbackSampleName(for: sourceURL)) {
            return sampleName
        }
        let name = fallbackSampleName(for: sourceURL)
        return name.isEmpty ? "sample" : name
    }

    private static func fallbackSampleName(for sourceURL: URL) -> String {
        var name = sourceURL.deletingPathExtension().lastPathComponent
        if name.hasSuffix(".fastq") || name.hasSuffix(".fq") {
            name = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
        }
        return name
    }

    private static func typedSampleName(from metadata: FASTQBundleCSVMetadata, fallbackName: String) -> String? {
        let sampleMetadata = FASTQSampleMetadata(from: metadata, fallbackName: fallbackName)
        if !sampleMetadata.sampleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           sampleMetadata.sampleName != fallbackName {
            return sampleMetadata.sampleName
        }
        if let label = metadata.displayLabel, !label.isEmpty {
            return label
        }
        return nil
    }

    private static func persistedPlatformValues(
        from sampleMetadata: FASTQSampleMetadata,
        legacy: FASTQBundleCSVMetadata
    ) -> [String] {
        let keys = ["sequencing_platform", "platform", "vendor", "read_type", "assembly_read_type"]
        var values: [String] = []
        for key in keys {
            if let value = sampleMetadata.customFields[key], !value.isEmpty {
                values.append(value)
            }
            if let value = legacy.value(forKey: key), !value.isEmpty {
                values.append(value)
            }
        }
        if let libraryStrategy = sampleMetadata.libraryStrategy, !libraryStrategy.isEmpty {
            values.append(libraryStrategy)
        }
        return values
    }

    /// The bundle's barcode from its `metadata.csv`. The header-and-row form keys each row by its first column, so
    /// there the first `barcode`, `barcode_id` or `barcode_alias` column (any letter case) that holds a value is read
    /// by its header, and data rows that give two barcodes are refused
    /// (VIRALRECON-METADATA-BARCODE-COLUMN-IGNORED).
    /// Only a Nanopore barcode names a folder, so an Illumina bundle keeps the key lookup it had before.
    private static func barcode(for sourceURL: URL, platform: ViralReconPlatform) throws -> String? {
        guard FASTQBundle.isBundleURL(sourceURL),
              let metadata = FASTQBundleCSVMetadata.load(from: sourceURL) else {
            return nil
        }
        if platform == .nanopore, !metadata.isKeyValue {
            let headers = metadata.headers.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            for key in ["barcode", "barcode_id", "barcode_alias"] {
                guard let column = headers.firstIndex(of: key) else { continue }
                var barcodes: [String] = []
                for row in metadata.rows where column < row.count {
                    let cell = row[column].trimmingCharacters(in: .whitespaces)
                    if !cell.isEmpty, !barcodes.contains(cell) { barcodes.append(cell) }
                }
                if barcodes.count > 1 {
                    throw ViralReconSamplesheetBuilder.ValidationError.metadataGivesMoreThanOneBarcode(sourceURL, barcodes)
                }
                if let barcode = barcodes.first { return barcode }
            }
        }
        return metadata.value(forKey: "barcode")
            ?? metadata.value(forKey: "barcode_id")
            ?? metadata.value(forKey: "barcode_alias")
    }

    private static func sequencingSummaryURL(in sourceURL: URL) -> URL? {
        guard FASTQBundle.isBundleURL(sourceURL) else { return nil }
        let candidateNames = ["sequencing_summary.txt", "sequencing_summary.tsv"]
        for name in candidateNames {
            let url = sourceURL.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}
