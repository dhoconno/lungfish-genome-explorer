// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Input checks shared by the mapping dialog and its tests.
package struct PanMapRequest: Sendable, Equatable {
    /// One project FASTQ or materializable bundle, or a matched pair of short-read files.
    package var reads: [URL]
    /// `short`, `hifi` or `ont`.
    package var preset: String
    package var threads: Int
    package var paired: Bool

    package init(reads: [URL], preset: String, threads: Int, paired: Bool) {
        self.reads = reads
        self.preset = preset
        self.threads = threads
        self.paired = paired
    }

    package static let presets = ["short", "hifi", "ont"]

    /// The words the form shows for each preset, in the order the form lists them.
    package static func presetLabel(_ preset: String) -> String {
        switch preset {
        case "short": "Short reads (Illumina)"
        case "hifi": "PacBio HiFi"
        case "ont": "Oxford Nanopore"
        default: preset
        }
    }

    /// The first reason this request cannot run, or nil when it can.
    /// `project` is the open project folder.
    package func problem(in project: URL, processors: Int = ProcessInfo.processInfo.activeProcessorCount) -> String? {
        guard Self.presets.contains(preset) else { return "Choose a read type." }
        guard (1...max(1, processors)).contains(threads) else {
            return "Choose between 1 and \(max(1, processors)) threads."
        }
        guard !reads.isEmpty else { return "Choose a FASTQ file or a FASTQ bundle in this project." }
        guard reads.count <= 2 else { return "Choose one FASTQ file, or the two files of one paired run." }
        if reads.count == 2 {
            guard preset == "short" else { return "Two files are allowed only for paired short reads." }
            guard paired else { return "Two files must be the two halves of one paired run." }
        } else if paired && preset != "short" {
            return "Interleaved pairs require short reads."
        }
        let root = Self.resolved(project)
        var seen = Set<String>()
        for url in reads {
            let file = Self.resolved(url)
            guard Self.inside(file, root) else {
                return "\(url.lastPathComponent) is outside this project. Import it into the project first."
            }
            guard FASTQBundle.isFASTQFileURL(file) || FASTQBundle.isDerivedBundle(file) else {
                return "\(url.lastPathComponent) is not a FASTQ file (.fastq, .fq or the same with .gz)."
            }
            // Import can move a loose FASTQ into a bundle after selection. Never guess a replacement.
            guard FileManager.default.isReadableFile(atPath: file.path) else {
                return "Cannot read \(url.lastPathComponent). Check that the file is available, then select the reads again in the sidebar."
            }
            guard seen.insert(file.path).inserted else { return "The same file was chosen twice." }
        }
        return nil
    }

    /// Resolve the project sidebar selection, leaving virtual reads for CLI materialization.
    /// A physical `.lungfishfastq` bundle becomes the one or two FASTQ files it holds.
    /// Throws a sentence for the form when the choice cannot become a request.
    package static func readFiles(from chosen: [URL], project: URL) throws -> [URL] {
        let root = resolved(project)
        var files = [URL]()
        for url in chosen {
            let item = resolved(url)
            guard inside(item, root) else {
                throw PanError("\(url.lastPathComponent) is outside this project. Import it into the project first.")
            }
            if FASTQBundle.isFASTQFileURL(item) {
                files.append(item)
            } else if FASTQBundle.isBundleURL(item) {
                if FASTQBundle.isDerivedBundle(item) {
                    guard let manifest = FASTQBundle.loadDerivedManifest(in: item) else {
                        throw PanError("Cannot read the selected bundle's manifest.")
                    }
                    switch manifest.payload {
                    case .full, .subset, .trim, .demuxedVirtual, .orientMap:
                        files.append(item)
                        continue
                    case .fullFASTA, .fullPaired, .fullMixed, .demuxGroup:
                        throw PanError("Choose an individual FASTQ sample or export matching R1 and R2 files.")
                    }
                }
                guard !FASTQBundle.isMultiFileBundle(item) else {
                    throw PanError("\(url.lastPathComponent) joins several chunk files. For Nanopore reads, import the folder again as one file per sample. For paired reads, choose matching R1 and R2 files.")
                }
                let held = (FASTQBundle.resolveAllFASTQURLs(for: item) ?? []).map(resolved)
                guard (1...2).contains(held.count), held.allSatisfy({ inside($0, root) }) else {
                    throw PanError("\(url.lastPathComponent) does not hold one read file, or two for a paired run.")
                }
                files += held
            } else {
                throw PanError("\(url.lastPathComponent) is not a FASTQ file or a FASTQ bundle.")
            }
        }
        return files
    }

    static func resolved(_ url: URL) -> URL { url.resolvingSymlinksInPath().standardizedFileURL }

    static func inside(_ url: URL, _ root: URL) -> Bool {
        let parts = url.pathComponents, base = root.pathComponents
        return parts.count > base.count && parts.starts(with: base)
    }
}
