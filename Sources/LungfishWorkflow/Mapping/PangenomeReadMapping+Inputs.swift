// SPDX-License-Identifier: MIT
import Foundation
import LungfishCore
import LungfishIO

extension PangenomeReadMapping {
    static func validateBundleSelection(_ url: URL) throws {
        guard let bundle = SequenceInputResolver.enclosingFASTQBundleURL(for: url) else { return }
        if FASTQBundle.isDerivedBundle(bundle) {
            guard let manifest = FASTQBundle.loadDerivedManifest(in: bundle) else {
                throw PanError("Cannot read the selected FASTQ bundle's manifest.")
            }
            switch manifest.payload {
            case .fullPaired, .fullMixed:
                throw PanError("Export matching R1 and R2 FASTQ files from this bundle, then pass both with --paired.")
            case .fullFASTA, .demuxGroup:
                throw PanError("Choose one FASTQ sample for mapping.")
            case .full, .subset, .trim, .demuxedVirtual, .orientMap:
                break
            }
        }
        guard FASTQBundle.isBundleURL(url) else { return }
        if FASTQBundle.isMultiFileBundle(url) {
            throw PanError("This bundle joins several chunks. For Nanopore reads, import the folder again as one file per sample.")
        }
        if let members = FASTQBundle.resolveAllFASTQURLs(for: url), members.count > 1 {
            throw PanError("This bundle holds multiple FASTQ files. For paired reads pass R1 and R2 together with --paired.")
        }
    }

    static func hash(_ url: URL) throws -> String {
        try ProvenanceFileHasher.sha256(of: url, cancellationCheck: { try Task.checkCancellation() })
    }
    static func input(_ url: URL) throws -> ProvenanceFileDescriptor {
        .init(path: url.path, checksumSHA256: try hash(url),
              fileSize: try ProvenanceFileHasher.fileSize(of: url), role: .input)
    }
    static func ensureFolder(_ directory: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        guard try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw PanError("The project analysis folder cannot be a link.")
        }
    }
    static func publish(_ source: URL, as destination: URL) throws {
        let result = source.path.withCString { from in
            destination.path.withCString { to in
                PortableRename.renameatxNP(AT_FDCWD, from, AT_FDCWD, to, UInt32(RENAME_EXCL))
            }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func checkFASTQ(_ files: [URL], in work: URL, interleaved: Bool = false) throws -> Int {
        guard files.count == 1 || (files.count == 2 && !interleaved) else {
            throw PanError("Choose one FASTQ file or one pair.")
        }
        let separateMates = files.count == 2
        let spool = work.appendingPathComponent("mates.txt")
        if separateMates {
            guard files[0].resolvingSymlinksInPath() != files[1].resolvingSymlinksInPath(),
                  FileManager.default.createFile(atPath: spool.path, contents: nil) else {
                throw PanError("Choose two different mate files.")
            }
        }
        defer { if separateMates { try? FileManager.default.removeItem(at: spool) } }
        var total = 0
        for (i, url) in files.enumerated() {
            let count = try inspect(url, spool: separateMates ? spool : nil, first: i == 0, interleaved: interleaved)
            guard i == 0 || count == total else { throw PanError("R1 and R2 contain different numbers of reads.") }
            total += count
        }
        return total
    }
}

extension PangenomeReadMapping {
    /// Compare mate names in order with bounded memory, even on a whole exome.
    private static func inspect(_ url: URL, spool: URL?, first: Bool, interleaved: Bool) throws -> Int {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw PanError("Expected a FASTQ file.")
        }
        let mates = try spool.map { try FileHandle(forUpdating: $0) }
        defer { try? mates?.close() }
        var buffer = Data()
        var cursor = buffer.startIndex
        var previous: String?
        var number = 0
        var length = 0
        let mismatch = PanError("Mate names or counts differ. Choose matched R1 and R2 files in that order.")
        let malformed = { (index: Int) in PanError("Invalid FASTQ record number \(index / 4 + 1) in \(url.lastPathComponent).") }
        try url.forEachLineAutoDecompressing { line in
            if number % 4096 == 0 { try Task.checkCancellation() }
            switch number % 4 {
            case 0:
                guard line.hasPrefix("@"), line.utf8.count > 1 else { throw malformed(number) }
                let name = String(line.dropFirst())
                if let mates {
                    if first {
                        buffer.append(contentsOf: name.utf8)
                        buffer.append(10)
                        if buffer.count >= 65536 {
                            try mates.write(contentsOf: buffer)
                            buffer.removeAll(keepingCapacity: true)
                        }
                    } else {
                        // Compact once per chunk. A Data slice can retain all
                        // previously consumed names when appended to repeatedly.
                        while !buffer[cursor...].contains(10) {
                            if cursor != buffer.startIndex {
                                buffer.removeSubrange(..<cursor)
                                cursor = buffer.startIndex
                            }
                            guard let next = try mates.read(upToCount: 65536), !next.isEmpty else { throw mismatch }
                            buffer.append(next)
                        }
                        guard let end = buffer[cursor...].firstIndex(of: 10),
                              FASTQReadLayoutClassifier.areMates(String(decoding: buffer[cursor..<end], as: UTF8.self), name)
                        else { throw mismatch }
                        cursor = end + 1
                    }
                } else if interleaved {
                    // Compare disjoint R1/R2 pairs. Keep only the current R1 name.
                    if let r1 = previous {
                        guard FASTQReadLayoutClassifier.areMates(r1, name) else {
                            throw PanError("Expected a matching R2 at FASTQ record \(number / 4 + 1). Interleaved mates must alternate R1 and R2.")
                        }
                        previous = nil
                    } else {
                        previous = name
                    }
                } else {
                    if let previous, FASTQReadLayoutClassifier.areMates(previous, name) {
                        throw PanError("This file contains paired reads. Select Paired ends or use --paired for interleaved short reads.")
                    }
                    previous = name
                }
            case 1:
                length = line.utf8.count
                guard length > 0 else { throw malformed(number) }
            case 2:
                guard line.hasPrefix("+") else { throw malformed(number) }
            default:
                guard line.utf8.count == length else { throw malformed(number) }
            }
            number += 1
        }
        guard number > 0, number % 4 == 0 else { throw malformed(number) }
        if interleaved, previous != nil {
            throw PanError("The final interleaved FASTQ record has no R2 mate.")
        }
        if first { try mates?.write(contentsOf: buffer) }
        return number / 4
    }
}
