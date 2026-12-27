// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import Testing

/// Synthetic files only. Nothing here runs a mapper.
struct PanMapRequestTests {
    private final class Scratch {
        let root: URL
        let project: URL
        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("PanMapRequestTests-" + UUID().uuidString, isDirectory: true)
            project = root.appendingPathComponent("Example.lungfish", isDirectory: true)
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }

        @discardableResult
        func file(_ path: String, in base: URL? = nil) throws -> URL {
            let url = (base ?? project).appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: url)
            return url
        }

        func bundle(_ name: String, files: [String], extra: [String] = []) throws -> URL {
            let url = project.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            for file in files { try self.file(file, in: url) }
            for name in extra { try Data("{}".utf8).write(to: url.appendingPathComponent(name)) }
            return url
        }
    }

    @Test func singleFileInsideProjectIsAcceptedForEachPreset() throws {
        let scratch = try Scratch()
        let reads = try scratch.file("Reads/sample.fastq.gz")
        for preset in PanMapRequest.presets {
            let request = PanMapRequest(reads: [reads], preset: preset, threads: 2, paired: false)
            #expect(request.problem(in: scratch.project, processors: 4) == nil)
        }
    }

    @Test func aMovedReadRequiresSelectingTheNewBundle() throws {
        let scratch = try Scratch()
        let source = try scratch.file("Reads/sample.fastq")
        let selected = try PanMapRequest.readFiles(from: [source], project: scratch.project)
        let bundle = try scratch.bundle("Reads/sample.lungfishfastq", files: [])
        try FileManager.default.moveItem(at: source, to: bundle.appendingPathComponent("sample.fastq"))

        let stale = PanMapRequest(reads: selected, preset: "short", threads: 1, paired: false)
        #expect(stale.problem(in: scratch.project)?.contains("sample.fastq") == true)
        let refreshed = try PanMapRequest.readFiles(from: [bundle], project: scratch.project)
        #expect(PanMapRequest(reads: refreshed, preset: "short", threads: 1, paired: false)
            .problem(in: scratch.project) == nil)
    }

    @Test func missingSecondMatePreventsAPairedRun() throws {
        let scratch = try Scratch()
        let first = try scratch.file("Reads/example_R1.fastq.gz")
        let second = try scratch.file("Reads/example_R2.fastq.gz")
        try FileManager.default.removeItem(at: second)
        let request = PanMapRequest(reads: [first, second], preset: "short", threads: 1, paired: true)
        #expect(request.problem(in: scratch.project)?.contains("example_R2.fastq.gz") == true)
    }

    @Test func twoFilesAreOnlyForPairedShortReads() throws {
        let scratch = try Scratch()
        let r1 = try scratch.file("Reads/run_R1.fq.gz"), r2 = try scratch.file("Reads/run_R2.fq.gz")
        #expect(PanMapRequest(reads: [r1, r2], preset: "short", threads: 1, paired: true)
            .problem(in: scratch.project, processors: 2) == nil)
        #expect(PanMapRequest(reads: [r1, r2], preset: "short", threads: 1, paired: false)
            .problem(in: scratch.project, processors: 2) != nil)
        for preset in ["hifi", "ont"] {
            #expect(PanMapRequest(reads: [r1, r2], preset: preset, threads: 1, paired: true)
                .problem(in: scratch.project, processors: 2) == "Two files are allowed only for paired short reads.")
        }
        #expect(PanMapRequest(reads: [r1], preset: "short", threads: 1, paired: true)
            .problem(in: scratch.project, processors: 2) == nil)
        #expect(PanMapRequest(reads: [r1, r1], preset: "short", threads: 1, paired: true)
            .problem(in: scratch.project, processors: 2) == "The same file was chosen twice.")
        let r3 = try scratch.file("Reads/extra.fq")
        #expect(PanMapRequest(reads: [r1, r2, r3], preset: "short", threads: 1, paired: true)
            .problem(in: scratch.project, processors: 2) != nil)
    }

    @Test func emptyUnknownPresetAndThreadLimitsAreRefused() throws {
        let scratch = try Scratch()
        let reads = try scratch.file("a.fastq")
        #expect(PanMapRequest(reads: [], preset: "short", threads: 1, paired: false)
            .problem(in: scratch.project, processors: 2) != nil)
        #expect(PanMapRequest(reads: [reads], preset: "illumina", threads: 1, paired: false)
            .problem(in: scratch.project, processors: 2) == "Choose a read type.")
        #expect(PanMapRequest(reads: [reads], preset: "ont", threads: 0, paired: false)
            .problem(in: scratch.project, processors: 2) != nil)
        #expect(PanMapRequest(reads: [reads], preset: "ont", threads: 3, paired: false)
            .problem(in: scratch.project, processors: 2) != nil)
    }

    @Test func filesOutsideTheProjectAreRefusedEvenThroughALink() throws {
        let scratch = try Scratch()
        let outside = try scratch.file("elsewhere/reads.fastq", in: scratch.root)
        #expect(PanMapRequest(reads: [outside], preset: "short", threads: 1, paired: false)
            .problem(in: scratch.project, processors: 2)?.contains("outside this project") == true)
        let link = scratch.project.appendingPathComponent("linked.fastq")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(PanMapRequest(reads: [link], preset: "short", threads: 1, paired: false)
            .problem(in: scratch.project, processors: 2)?.contains("outside this project") == true)
        #expect(throws: PanError.self) { try PanMapRequest.readFiles(from: [link], project: scratch.project) }
        // The project folder itself is not a read file inside the project.
        #expect(!PanMapRequest.inside(PanMapRequest.resolved(scratch.project), PanMapRequest.resolved(scratch.project)))
    }

    @Test func nonFASTQFilesAreRefused() throws {
        let scratch = try Scratch()
        let bam = try scratch.file("reads.bam")
        #expect(PanMapRequest(reads: [bam], preset: "short", threads: 1, paired: false)
            .problem(in: scratch.project, processors: 2)?.contains("not a FASTQ file") == true)
        #expect(throws: PanError.self) { try PanMapRequest.readFiles(from: [bam], project: scratch.project) }
    }

    @Test func physicalBundlesResolveToTheirOwnReadFiles() throws {
        let scratch = try Scratch()
        let single = try scratch.bundle("One.lungfishfastq", files: ["reads.fastq.gz"])
        let files = try PanMapRequest.readFiles(from: [single], project: scratch.project)
        #expect(files.map(\.lastPathComponent) == ["reads.fastq.gz"])

        let pair = try scratch.bundle("Pair.lungfishfastq", files: ["x_R1.fastq.gz", "x_R2.fastq.gz"])
        let both = try PanMapRequest.readFiles(from: [pair], project: scratch.project)
        #expect(both.count == 2)
        #expect(PanMapRequest(reads: both, preset: "short", threads: 1, paired: true)
            .problem(in: scratch.project, processors: 2) == nil)
    }

    @Test func derivedAndChunkedBundlesAreRefused() throws {
        let scratch = try Scratch()
        let derived = try scratch.bundle("Trimmed.lungfishfastq", files: [], extra: [FASTQBundle.derivedManifestFilename])
        #expect(throws: PanError.self) { try PanMapRequest.readFiles(from: [derived], project: scratch.project) }
        let chunked = try scratch.bundle("Chunks.lungfishfastq", files: ["a.fastq", "b.fastq"], extra: ["source-files.json"])
        #expect(throws: PanError.self) { try PanMapRequest.readFiles(from: [chunked], project: scratch.project) }
        let empty = try scratch.bundle("Empty.lungfishfastq", files: [])
        #expect(throws: PanError.self) { try PanMapRequest.readFiles(from: [empty], project: scratch.project) }
    }

    @Test func everyPresetHasPlainWords() {
        #expect(PanMapRequest.presets.map(PanMapRequest.presetLabel)
            == ["Short reads (Illumina)", "PacBio HiFi", "Oxford Nanopore"])
    }
}
