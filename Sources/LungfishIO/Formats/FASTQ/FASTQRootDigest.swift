// FASTQRootDigest.swift - The size and digest of each reads file a virtual child was made from
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import CryptoKit

/// The byte size and SHA-256 of each reads file of a virtual child's root, in the order
/// `FASTQBundle.rootSequenceURLs` lists them, recorded when the child is demultiplexed (bundle panel L8,
/// DEMUX-DIGEST).
///
/// A virtual barcode is a read list over its root, rebuilt each time it is read. A root replaced by a file of the
/// same name that holds other reads rebuilt a wrong sample with no word. A rebuild now compares the sizes, then the
/// digests, and refuses on a difference. A manifest written before this field has none and rebuilds as before.
public struct FASTQRootDigest: Codable, Sendable, Equatable {
    /// The one algorithm written. A digest of another algorithm is not checked.
    public static let sha256Algorithm = "sha256"

    public struct File: Codable, Sendable, Equatable {
        /// The file's path inside the root bundle, else its name. For reading only: files are compared in order.
        public let path: String
        public let byteCount: Int64
        /// The lower-case hex digest of the file's bytes on disk.
        public let value: String

        public init(path: String, byteCount: Int64, value: String) {
            self.path = path
            self.byteCount = byteCount
            self.value = value
        }
    }

    public let algorithm: String
    public let files: [File]

    public init(algorithm: String = FASTQRootDigest.sha256Algorithm, files: [File]) {
        self.algorithm = algorithm
        self.files = files
    }

    /// Whether this digest can be checked by this build.
    public var isCheckable: Bool {
        algorithm == Self.sha256Algorithm && !files.isEmpty
    }

    /// The digest of the reads files of the root at `rootBundleURL` that a child recording `rootFASTQFilename` reads.
    public static func compute(
        rootFASTQFilename: String,
        in rootBundleURL: URL,
        shouldContinue: () -> Bool = { true }
    ) throws -> FASTQRootDigest {
        let urls = try FASTQBundle.rootSequenceURLs(rootFASTQFilename: rootFASTQFilename, in: rootBundleURL)
        return try compute(of: urls, in: rootBundleURL, shouldContinue: shouldContinue)
    }

    /// The digest of `urls`, in order, each named by its path inside `rootBundleURL`.
    public static func compute(
        of urls: [URL],
        in rootBundleURL: URL,
        shouldContinue: () -> Bool = { true }
    ) throws -> FASTQRootDigest {
        let rootPath = rootBundleURL.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let files = try urls.map { url -> File in
            let path = url.standardizedFileURL.path
            let name = path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : url.lastPathComponent
            let (byteCount, value) = try sha256(of: url, shouldContinue: shouldContinue)
            return File(path: name, byteCount: byteCount, value: value)
        }
        return FASTQRootDigest(files: files)
    }

    /// Whether `urls` are as many as the recorded files and each has its recorded size. The first, cheap check. A file
    /// that is a link is sized by its target, which the digest read through the link (review L8 SWIFT SF1).
    public func sizesMatch(_ urls: [URL]) -> Bool {
        guard urls.count == files.count else { return false }
        for (url, file) in zip(urls, files) {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
            guard let size = (attributes?[.size] as? NSNumber)?.int64Value, size == file.byteCount else { return false }
        }
        return true
    }

    /// Whether `other`, computed now, describes the same bytes, in the same order.
    public func sameBytes(as other: FASTQRootDigest) -> Bool {
        guard algorithm == other.algorithm, files.count == other.files.count else { return false }
        return zip(files, other.files).allSatisfy { $0.byteCount == $1.byteCount && $0.value == $1.value }
    }

    /// The size and SHA-256 of one file, read in 1 MiB pieces.
    static func sha256(of url: URL, shouldContinue: () -> Bool) throws -> (Int64, String) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var byteCount: Int64 = 0
        while true {
            guard shouldContinue() else { throw CancellationError() }
            let chunk: Data? = try autoreleasepool { try handle.read(upToCount: 1 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            byteCount += Int64(chunk.count)
            hasher.update(data: chunk)
        }
        return (byteCount, hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }
}
