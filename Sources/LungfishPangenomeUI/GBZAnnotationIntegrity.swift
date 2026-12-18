// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation
import LungfishCore
import LungfishIO
import Synchronization

/// Retain successful checks only for this open graph. No persistent cache or
/// cross-project trust. Ordinary project references are independently editable.
final class GBZAnnotationIntegrity: Sendable {
    struct Stamp: Hashable, Sendable {
        private let device: dev_t
        private let inode: ino_t
        let size: off_t
        private let modifiedSeconds, modifiedNanos, changedSeconds, changedNanos: Int

        private init(_ info: stat) throws {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 100 else {
                throw PanError("An embedded annotation database is missing or incomplete.")
            }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanos = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
        }

        init(url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw PanError("Missing embedded annotation database.") }
            try self.init(info)
        }

        init(descriptor: Int32) throws {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw PanError("Cannot inspect embedded annotations.") }
            try self.init(info)
        }
    }

    private let verified = Mutex<[URL: (stamp: Stamp, digest: String)]>([:])

    /// Called by the concurrent guide and feature-comparison loaders. Stream
    /// through a no-follow descriptor, keeping memory independent of track size.
    func verify(_ url: URL, stamp: Stamp, digest: String, project: URL) throws {
        if let prior = verified.withLock({ $0[url] }), prior.stamp == stamp, prior.digest == digest { return }
        let folder = try NoFollowFileSystem.openDirectoryHierarchy(url.deletingLastPathComponent(), anchoredAt: project)
        defer { close(folder) }
        let fd = openat(folder, url.lastPathComponent, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw PanError("Cannot open the embedded annotation database.") }
        defer { close(fd) }
        let changed = PanError("The embedded annotation database \(url.lastPathComponent) has changed.")
        guard try Stamp(descriptor: fd) == stamp else { throw changed }
        var hash = SHA256()
        var remaining = stamp.size
        var bytes = [UInt8](repeating: 0, count: min(1 << 20, Int(stamp.size)))
        while remaining > 0 {
            try Task.checkCancellation()
            let count = bytes.withUnsafeMutableBytes { buffer in
                Darwin.read(fd, buffer.baseAddress, min(buffer.count, Int(remaining)))
            }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw changed }
            bytes.withUnsafeBytes { buffer in
                hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer.prefix(count)))
            }
            remaining -= off_t(count)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest,
              try Stamp(descriptor: fd) == stamp, try Stamp(url: url) == stamp else { throw changed }
        verified.withLock { $0[url] = (stamp, digest) }
    }
}
