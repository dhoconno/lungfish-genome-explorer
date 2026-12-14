// FASTQAmpliconDownsampleRequest.swift - The settings of Downsample per Amplicon and their lungfish-cli argv
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishWorkflow

/// How `lungfish-cli fastq amplicon-downsample` treats reads that join no amplicon (`--unassigned`).
public enum AmpliconUnassignedChoice: String, CaseIterable, Sendable, Equatable {
    case cap
    case keep
    case drop

    /// The Unassigned Reads picker's words (plan GUI, R2-UX C5).
    var title: String {
        switch self {
        case .cap: return "Treat as One Amplicon"
        case .keep: return "Keep All"
        case .drop: return "Leave Out"
        }
    }
}

/// The platform the reads came from (`--platform`). Nil in a request is `auto`, which the command reads from the
/// first reads (R-PLAT-1). The app passes the platform it holds, with where it came from (`--platform-origin`).
public enum AmpliconPlatformChoice: String, CaseIterable, Sendable, Equatable {
    case illumina
    case ont

    var title: String {
        switch self {
        case .illumina: return "Illumina"
        case .ont: return "Oxford Nanopore"
        }
    }

    /// The Minimum Mean Quality the command uses on this platform (`AmpliconDownsamplingDefaults`).
    var defaultMinimumMeanQuality: Double {
        switch self {
        case .illumina: return AmpliconDownsamplingDefaults.minMeanQualityIllumina
        case .ont: return AmpliconDownsamplingDefaults.minMeanQualityONT
        }
    }
}

/// The primer input of Downsample per Amplicon, which the tool and the import sheet both build: a scheme bundle the
/// app lists, or a BED file chosen with Choose BED File, and the reference the person chose when the bundle holds none
/// (``AmpliconPrimerSchemeResolver``). Nothing is fetched.
public struct AmpliconDownsamplePrimerInput: Sendable, Equatable {
    /// `--primer-scheme`: a built-in scheme's name, or a bundle folder's path. Nil for a BED file.
    var scheme: String?
    /// `--primer-bed`: a BED file chosen with Choose BED File, nil for a scheme.
    var bedPath: String?
    /// `--reference`: the reference the person chose, nil when the scheme's bundle holds `reference.fasta`.
    var referencePath: String?
    /// Whether the scheme's bundle holds its own reference, so none need be chosen.
    var schemeHoldsReference = false

    /// The input of a scheme bundle. A built-in bundle is named by its name and any other by its folder, so the
    /// recorded command replays on another Mac.
    static func scheme(_ bundle: PrimerSchemeBundle, builtIn: [PrimerSchemeBundle], referencePath: String?) -> Self {
        let isBuiltIn = builtIn.contains { $0.url.standardizedFileURL == bundle.url.standardizedFileURL }
        let holdsReference = AmpliconPrimerSchemeResolver.bundledReference(of: bundle) != nil
        // A reference chosen earlier, for a BED file or another scheme, must not ride along: the command prefers a given
        // --reference over the bundle's own, and the pane says the reference comes from the scheme.
        return Self(scheme: isBuiltIn ? bundle.manifest.name : bundle.url.path, bedPath: nil,
                    referencePath: holdsReference ? nil : referencePath, schemeHoldsReference: holdsReference)
    }

    /// Whether a reference must still be chosen: a BED file always needs one, and a scheme whose bundle holds none.
    var needsReference: Bool { bedPath != nil || (scheme != nil && !schemeHoldsReference) }

    /// The readiness line, nil when the input is complete.
    var problem: String? {
        if scheme == nil, bedPath == nil { return "Choose a primer scheme." }
        if needsReference, referencePath == nil { return "Select a reference sequence for this primer scheme." }
        return nil
    }

    /// Puts the input on a request.
    func apply(to request: inout FASTQAmpliconDownsampleRequest) {
        request.primerScheme = scheme
        request.primerBEDPath = bedPath
        request.referencePath = referencePath
    }
}

/// One run of Downsample per Amplicon. A nil optional writes no flag, so the command uses its own default.
public struct FASTQAmpliconDownsampleRequest: Sendable, Equatable {
    var cap: Int = AmpliconDownsamplingDefaults.cap
    var seed: UInt64 = AmpliconDownsamplingDefaults.seed
    var threads: Int = AmpliconDownsamplingDefaults.threads
    var platform: AmpliconPlatformChoice?
    /// Where ``platform`` came from, which the command's record names. Nil or `cli` writes no flag.
    var platformOrigin: AmpliconPlatformOrigin?
    /// Off is `--floor none`: an amplicon over the cap samples all its reads, low quality or not.
    var dropLowQualityFirst = true
    var minimumMeanQuality: Double?
    var unassigned: AmpliconUnassignedChoice = .cap
    /// `--primer-scheme`, a built-in scheme's name or a bundle folder, with `referencePath` when the bundle holds none.
    var primerScheme: String?
    /// `--primer-bed`, a BED file in place of a scheme, with `referencePath`.
    var primerBEDPath: String?
    var referencePath: String?

    /// The child bundle's folder stem, `amplicon-cap-n1000` (plan GUI, Result).
    var childBundleStem: String { "amplicon-cap-n\(cap)" }

    /// The `lungfish-cli fastq` argv after `fastq`. `outputTarget` is the child bundle, or a folder that gets the
    /// child's default name.
    func cliArguments(inputPath: String, outputTarget: String) -> [String] {
        let output = outputTarget.hasSuffix(".\(FASTQBundle.directoryExtension)")
            ? outputTarget
            : (outputTarget as NSString).appendingPathComponent("\(childBundleStem).\(FASTQBundle.directoryExtension)")
        var arguments = [
            "amplicon-downsample", inputPath,
            "--output", output,
            "--cap", "\(cap)",
            "--seed", "\(seed)",
            "--threads", "\(threads)",
        ]
        if let platform {
            arguments += ["--platform", platform.rawValue]
            if let platformOrigin, platformOrigin != .cli { arguments += ["--platform-origin", platformOrigin.rawValue] }
        }
        if !dropLowQualityFirst { arguments += ["--floor", "none"] }
        if dropLowQualityFirst, let minimumMeanQuality {
            arguments += ["--min-mean-quality", Self.number(minimumMeanQuality)]
        }
        if unassigned != .cap { arguments += ["--unassigned", unassigned.rawValue] }
        if let primerScheme {
            arguments += ["--primer-scheme", primerScheme]
            if let referencePath { arguments += ["--reference", referencePath] }
        } else if let primerBEDPath, let referencePath {
            arguments += ["--primer-bed", primerBEDPath, "--reference", referencePath]
        }
        return arguments
    }

    /// The settings a batch manifest shows, one string each.
    var batchParameters: [String: String] {
        var parameters = [
            "cap": "\(cap)", "seed": "\(seed)", "threads": "\(threads)",
            "floor": dropLowQualityFirst ? "quality" : "none", "unassigned": unassigned.rawValue,
        ]
        if let platform { parameters["platform"] = platform.rawValue }
        if platform != nil, let platformOrigin { parameters["platformOrigin"] = platformOrigin.rawValue }
        if let primerScheme { parameters["primerScheme"] = primerScheme }
        if let primerBEDPath { parameters["primerBED"] = primerBEDPath }
        if let referencePath { parameters["reference"] = referencePath }
        return parameters
    }

    /// A number as the command line writes it, `0.9` and never `0.90` or `0.9000`. A value that is not finite or
    /// is too large for an Int keeps its full form, since `Int(_:)` traps on it.
    static func number(_ value: Double) -> String {
        guard value.isFinite, value == value.rounded(), abs(value) < 1e15 else { return String(value) }
        return String(Int(value))
    }
}

extension FASTQDerivativeRequest {
    /// Whether this request is Downsample per Amplicon, whose child the command writes in the parent bundle.
    var isAmpliconDownsampleRequest: Bool {
        if case .ampliconDownsample = self { return true }
        return false
    }
}

extension FASTQOperationLaunchRequest {
    /// Whether this launch runs `lungfish-cli fastq amplicon-downsample`.
    var isAmpliconDownsampleLaunch: Bool {
        if case .derivative(let request, _, _) = self { return request.isAmpliconDownsampleRequest }
        return false
    }

    /// Whether only the output this launch's plan names counts as its output. A Savont FASTA and an amplicon child
    /// sit beside older results (the shared Analyses folder, the parent's `derivatives/`), which the command runner
    /// would otherwise list as outputs of this run.
    var discoversPlannedOutputsOnly: Bool {
        if case .savont = self { return true }
        return isAmpliconDownsampleLaunch
    }
}

/// Where Downsample per Amplicon writes. The command writes the child straight into the parent bundle's
/// `derivatives/` folder (FASTQBundle.swift:613-617), so the manifest it writes stays byte for byte and its
/// relative parent and root paths hold where the child sits.
enum AmpliconDownsampleRoute {
    /// The first free `<parent>/derivatives/amplicon-cap-n<cap>[-k].lungfishfastq`, or nil when the request is not
    /// Downsample per Amplicon on one bundle.
    static func childBundleURL(
        for request: FASTQOperationLaunchRequest,
        fileManager: FileManager = .default
    ) -> URL? {
        guard case .derivative(.ampliconDownsample(let settings), let inputURLs, _) = request,
              inputURLs.count == 1, let parent = inputURLs.first, FASTQBundle.isBundleURL(parent) else { return nil }
        let folder = FASTQBundle.derivativesDirectoryURL(in: parent)
        let ext = FASTQBundle.directoryExtension
        var candidate = folder.appendingPathComponent("\(settings.childBundleStem).\(ext)", isDirectory: true)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(settings.childBundleStem)-\(counter).\(ext)", isDirectory: true)
            counter += 1
        }
        return candidate
    }
}
