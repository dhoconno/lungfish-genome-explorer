// FASTQCLIMaterializer+RootRecovery.swift - A moved root is recovered only when one bundle holds the child's reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension FASTQCLIMaterializer {

    /// The bundle a virtual child's moved root is now, recorded in the child's manifest, or nil when no top-level
    /// bundle of the project holds a file of the root's name.
    ///
    /// Recovery took the first such bundle in directory order. Chunked ONT bundles share names like
    /// `chunks/run_0.fastq`, so it could rebuild another sample's reads and record that bundle as the root (L5 BIO
    /// review, backlog 5, F4). A bundle is now taken only when it is the one that holds the name and its reads are the
    /// child's: its bytes match the root digest the child recorded or, for a child without one, it holds the first
    /// read the child lists. Otherwise the child is refused in words and its manifest is left as it was.
    func recoverMovedRoot(of bundleURL: URL, manifest: FASTQDerivedBundleManifest) async throws -> URL? {
        let filename = manifest.rootFASTQFilename
        let candidates = FASTQBundle.bundlesContaining(fastqFilename: filename, from: bundleURL)
            .filter { $0.standardizedFileURL.path != bundleURL.standardizedFileURL.path }
        guard let candidate = candidates.first else { return nil }
        guard candidates.count == 1 else {
            throw FASTQCLIMaterializerError.movedRootAmbiguous(
                child: manifest.name, filename: filename, bundles: candidates.count
            )
        }
        guard try await root(candidate, holdsReadsOf: manifest, in: bundleURL) else {
            throw FASTQCLIMaterializerError.movedRootHoldsOtherReads(
                child: manifest.name, filename: filename, candidate: candidate.deletingPathExtension().lastPathComponent
            )
        }
        // Record the project-relative path for later reads. A read-only project keeps the old path, as before.
        if let projectPath = FASTQBundle.projectRelativePath(for: candidate, from: bundleURL) {
            try? FASTQBundle.saveDerivedManifest(manifest.withRootBundleRelativePath(projectPath), in: bundleURL)
        }
        return candidate
    }

    /// Whether `candidate` holds the reads the child at `bundleURL` was made from.
    private func root(
        _ candidate: URL,
        holdsReadsOf manifest: FASTQDerivedBundleManifest,
        in bundleURL: URL
    ) async throws -> Bool {
        guard let urls = try? rootSequenceURLs(manifest.rootFASTQFilename, in: candidate) else { return false }
        if let digest = manifest.rootDigest, digest.isCheckable {
            guard digest.sizesMatch(urls) else { return false }
            let now = try FASTQRootDigest.compute(of: urls, in: candidate, shouldContinue: { !Task.isCancelled })
            return digest.sameBytes(as: now)
        }
        // A child that lists no read rebuilds nothing from its root.
        guard let readIDs = firstListedReadIDForms(of: manifest, in: bundleURL) else { return true }
        return try await rootFiles(urls, holdAnyOf: readIDs, fasta: manifest.sequenceFormat == .fasta)
    }

    /// The forms of the first read the child lists in its read list, trim table or orientation map, normalized as
    /// the rebuild matches root records. A positional key (`id#2`) is also tried as `id`. Nil when it lists none.
    func firstListedReadIDForms(of manifest: FASTQDerivedBundleManifest, in bundleURL: URL) -> Set<String>? {
        let listing: String
        switch manifest.payload {
        case .subset(let name), .demuxedVirtual(_, let name, _, _, _), .trim(let name), .orientMap(let name, _):
            listing = name
        case .full, .fullPaired, .fullMixed, .fullFASTA, .demuxGroup:
            return nil
        }
        guard let url = try? payloadMemberURL(listing, in: bundleURL, field: "payload"),
              let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 65_536) else { return nil }
        for line in String(decoding: head, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard !line.hasPrefix("#"), !line.hasPrefix("read_id\t"),
                  let field = line.split(separator: "\t", maxSplits: 1).first,
                  !field.trimmingCharacters(in: .whitespaces).isEmpty else {
                continue
            }
            let id = normalizedIdentifier(String(field))
            var forms: Set<String> = [id]
            if let hash = id.lastIndex(of: "#"), id[id.index(after: hash)...].allSatisfy(\.isNumber) {
                forms.insert(String(id[..<hash]))
            }
            return forms
        }
        return nil
    }

    /// Whether any root record is named by one of `readIDs`. Stops at the first.
    private func rootFiles(_ urls: [URL], holdAnyOf readIDs: Set<String>, fasta: Bool) async throws -> Bool {
        struct Found: Error {}
        for url in urls {
            if fasta {
                do {
                    try FASTAReader(url: url).forEachSequenceSync { sequence in
                        if readIDs.contains(normalizedIdentifier(sequence.name)) { throw Found() }
                    }
                } catch is Found {
                    return true
                }
            } else {
                for try await record in FASTQReader(validateSequence: false).records(from: url)
                where readIDs.contains(normalizedIdentifier(record.identifier)) {
                    return true
                }
            }
        }
        try Task.checkCancellation()
        return false
    }
}
