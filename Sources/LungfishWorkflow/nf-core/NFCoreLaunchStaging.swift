// NFCoreLaunchStaging.swift - Stage nf-core inputs onto whitespace-free paths
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Copies file-valued nf-core inputs onto whitespace-free paths before launch.
///
/// nf-core schemas validate path parameters with patterns anchored on `\S`
/// (`^\S+\.csv$`, `^\S+\.bed(\.gz)?$`, and so on), so any path containing a
/// space is rejected outright with "Validation of pipeline parameters failed".
/// Lungfish projects are named by the user and routinely contain spaces
/// ("My Genome Project.lungfish"), which puts every bundled input on such a
/// path. The engine is therefore handed copies under the run's local scratch,
/// while the request's own record keeping (results directory, expected
/// outputs, provenance) keeps pointing at the real project paths.
package enum NFCoreLaunchStaging {
    enum StagingError: LocalizedError {
        case stagingRootContainsWhitespace(URL)

        var errorDescription: String? {
            switch self {
            case .stagingRootContainsWhitespace(let url):
                return "Cannot stage nf-core inputs under '\(url.path)': the staging directory itself contains whitespace."
            }
        }
    }

    /// Parameters whose values are paths the pipeline schema pattern-matches.
    /// Directory-valued parameters are excluded: they are passed to the
    /// pipeline as roots to glob, and copying a whole run directory is not
    /// something a launch step should do silently.
    static let stagedFileParameters: Set<String> = [
        "primer_bed",
        "primer_fasta",
        "fasta",
        "gff",
        "additional_annotation",
        "sequencing_summary",
    ]

    /// Where staged copies go, and whether that place had to leave the launch scratch.
    package struct StagingRoot: Equatable {
        /// Directory that `stage(_:in:)` will copy inputs into.
        package let root: URL
        /// True when `root` is a system temp directory (`nfcore-inputs-` or
        /// `nfcore-work-`) that the caller removes when it removes the launch
        /// scratch, and leaves for the abandoned-scratch sweep when a cancel
        /// leaves the scratch (P3, 2.9 N7); false when it sits under the
        /// launch scratch and goes or stays with it.
        package let isFallback: Bool
    }

    /// Chooses a whitespace-free directory for staged inputs.
    ///
    /// The launch scratch normally lives in the project's `.tmp` (see
    /// `ProjectTempDirectory`), and a project named "My Genome Project" puts a
    /// space into every path below it. Staging copies there would fail the same
    /// schema check they exist to satisfy, so when the scratch itself contains
    /// whitespace the copies go to a fresh system temp directory instead. Only
    /// the staged inputs move: Nextflow's scratch and work tree stay on the
    /// volume the caller picked for them.
    package static func stagingRoot(preferring launchScratch: URL) throws -> StagingRoot {
        let preferred = launchScratch
            .appendingPathComponent("inputs", isDirectory: true)
            .standardizedFileURL
        guard containsWhitespace(preferred) else {
            return StagingRoot(root: preferred, isFallback: false)
        }
        let fallback = try ProjectTempDirectory.create(
            prefix: "nfcore-inputs-",
            contextURL: nil,
            policy: .systemOnly
        ).standardizedFileURL
        guard !containsWhitespace(fallback) else {
            throw StagingError.stagingRootContainsWhitespace(fallback)
        }
        return StagingRoot(root: fallback, isFallback: true)
    }

    /// Chooses a whitespace-free directory for Nextflow's work tree.
    ///
    /// Every task runs inside the work tree, and at least one tool refuses a
    /// path with a space in it outright: QUAST exits with "QUAST does not
    /// support spaces in paths" before doing any work. Staging the inputs is
    /// not enough, because the task's own directory is what the tool is handed.
    /// A project is named by the user and routinely contains spaces, so when
    /// the scratch does, the work tree goes to a system temp directory
    /// instead. Nextflow's own cache and history stay in the scratch, where the
    /// volume probe put them.
    package static func workDirectory(preferring launchScratch: URL) throws -> StagingRoot {
        let preferred = launchScratch
            .appendingPathComponent("work", isDirectory: true)
            .standardizedFileURL
        guard containsWhitespace(preferred) else {
            try FileManager.default.createDirectory(at: preferred, withIntermediateDirectories: true)
            return StagingRoot(root: preferred, isFallback: false)
        }
        let fallback = try ProjectTempDirectory.create(
            prefix: "nfcore-work-",
            contextURL: nil,
            policy: .systemOnly
        ).standardizedFileURL
        guard !containsWhitespace(fallback) else {
            throw StagingError.stagingRootContainsWhitespace(fallback)
        }
        return StagingRoot(root: fallback, isFallback: true)
    }

    /// Returns a request whose engine-facing file paths contain no whitespace.
    ///
    /// When nothing needs staging the request is returned unchanged and no
    /// directory is created.
    package static func stage(_ request: NFCoreRunRequest, in stagingRoot: URL) throws -> NFCoreRunRequest {
        let needsStaging = request.inputURLs.contains(where: containsWhitespace)
            || request.params.contains { key, value in
                stagedFileParameters.contains(key) && containsWhitespace(URL(fileURLWithPath: value))
            }
        guard needsStaging else { return request }

        guard !containsWhitespace(stagingRoot) else {
            throw StagingError.stagingRootContainsWhitespace(stagingRoot)
        }
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        var usedNames: Set<String> = []
        let inputURLs = try request.inputURLs.map { url -> URL in
            guard containsWhitespace(url) else { return url }
            return try copy(url, into: stagingRoot, usedNames: &usedNames)
        }
        var params = request.params
        for (key, value) in request.params where stagedFileParameters.contains(key) {
            let url = URL(fileURLWithPath: value)
            guard containsWhitespace(url) else { continue }
            params[key] = try copy(url, into: stagingRoot, usedNames: &usedNames).path
        }

        return NFCoreRunRequest(
            workflow: request.workflow,
            version: request.version,
            executor: request.executor,
            inputURLs: inputURLs,
            outputDirectory: request.outputDirectory,
            expectedOutputURLs: request.expectedOutputURLs,
            params: params,
            resume: request.resume,
            workDirectory: request.workDirectory,
            presentationMode: request.presentationMode
        )
    }

    private static func containsWhitespace(_ url: URL) -> Bool {
        url.standardizedFileURL.path.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
    }

    /// Copies `url` into `stagingRoot` under a whitespace-free, unique name.
    ///
    /// `usedNames` holds the names in lowercase. APFS and ExFAT ignore letter case, so `Sample_1.fastq` and
    /// `sample_1.fastq` are one file there, and the second copy would replace the first.
    private static func copy(
        _ url: URL,
        into stagingRoot: URL,
        usedNames: inout Set<String>
    ) throws -> URL {
        var name = sanitized(url.lastPathComponent)
        if usedNames.contains(name.lowercased()) {
            // A compressed name keeps its inner extension whole, so x.fastq.gz repeats as x_2.fastq.gz, a name the
            // schema's own path patterns accept, and not as x.fastq_2.gz (NFCORE-GZ-REPEAT-STAGES-BAD-NAME).
            let stem = (name as NSString).pathExtension.lowercased() == "gz" ? (name as NSString).deletingPathExtension : name
            let base = (stem as NSString).deletingPathExtension
            let ext = String(name.dropFirst(base.count + 1))
            var index = 2
            repeat {
                name = ext.isEmpty ? "\(base)_\(index)" : "\(base)_\(index).\(ext)"
                index += 1
            } while usedNames.contains(name.lowercased())
        }
        usedNames.insert(name.lowercased())

        let destination = stagingRoot.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: url, to: destination)
        return destination.standardizedFileURL
    }

    private static func sanitized(_ name: String) -> String {
        let replaced = name.unicodeScalars.map { scalar -> Character in
            CharacterSet.whitespacesAndNewlines.contains(scalar) ? "_" : Character(scalar)
        }
        return String(replaced)
    }
}

extension NFCoreRunRequest {
    /// The same run with other engine inputs or parameters.
    package func replacing(inputURLs: [URL]? = nil, params: [String: String]? = nil) -> NFCoreRunRequest {
        NFCoreRunRequest(
            workflow: workflow,
            version: version,
            executor: executor,
            inputURLs: inputURLs ?? self.inputURLs,
            outputDirectory: outputDirectory,
            expectedOutputURLs: expectedOutputURLs,
            params: params ?? self.params,
            resume: resume,
            workDirectory: workDirectory,
            presentationMode: presentationMode
        )
    }

    /// The same run with the engine's work folder at `workDirectory`.
    package func replacing(workDirectory: URL) -> NFCoreRunRequest {
        NFCoreRunRequest(
            workflow: workflow,
            version: version,
            executor: executor,
            inputURLs: inputURLs,
            outputDirectory: outputDirectory,
            expectedOutputURLs: expectedOutputURLs,
            params: params,
            resume: resume,
            workDirectory: workDirectory,
            presentationMode: presentationMode
        )
    }
}
