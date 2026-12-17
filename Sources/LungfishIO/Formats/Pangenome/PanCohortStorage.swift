// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation
import LungfishCore

extension PanCohort {
    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func open(_ item: String, in parent: Int32) throws -> FileHandle {
        let fd = Darwin.openat(parent, item, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw PanError("Could not open the indexed dataset. Check its location and permissions.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size > 0, st.st_size <= 256 << 30 else {
            throw PanError("Choose a regular, nonempty data file up to 256 GiB.")
        }
        return handle
    }

    /// Write only inside the unpublished project staging folder. Copy and hash in
    /// bounded pages, then build the index over the exact file being published.
    static func stage(input: FileHandle, at stage: Int32, original: URL, name: String,
                      prior: PanCohort? = nil) throws -> PanDocument {
        let fd = Darwin.openat(stage, "dataset.pan", O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let size = Int(try input.seekToEnd())
        guard size > 0, size <= 256 << 30 else { throw PanError("Invalid VCF file size.") }
        try input.seek(toOffset: 0)
        var pages = [Data]()
        var digest = SHA256()
        var compressed = false
        var done = 0
        while done < size {
            try Task.checkCancellation()
            try autoreleasepool {
                let n = min(PanCohortStream.page, size - done)
                guard let data = try input.read(upToCount: n), data.count == n else {
                    throw PanError("The input VCF changed or could not be read.")
                }
                if done == 0 { compressed = data.starts(with: [31, 139]) }
                try output.write(contentsOf: data)
                digest.update(data: data)
                pages.append(Data(SHA256.hash(data: data)))
                done += n
            }
        }
        try output.synchronize()
        let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard prior == nil || prior?.index.digest == hash else { throw PanError("The cohort checksum changed.") }
        let cohort = try build(output, size: size, digest: hash, pages: pages, bgzf: compressed)
        return PanDocument(sourceName: name, source: Data(), digest: hash, content: .cohort(cohort),
                           session: .init(), location: original, projectHash: prior == nil ? nil : hash)
    }
}
