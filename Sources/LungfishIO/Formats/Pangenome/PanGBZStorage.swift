// SPDX-License-Identifier: MIT
import CryptoKit
import Darwin
import Foundation

extension PanGBZ {
    /// The caller owns an unpublished staging directory. Hash each page for
    /// random access and the complete file for the provenance envelope.
    static func stage(input: FileHandle, at stage: Int32, original: URL, name: String,
                      prior: PanGBZ? = nil) throws -> PanDocument {
        let size = Int(try input.seekToEnd())
        try input.seek(toOffset: 0)
        guard size > 16, size <= 256 << 30, size % 8 == 0,
              try input.read(upToCount: 4) == Data([0x47, 0x42, 0x5a, 0x20]) else {
            throw PanError("Choose a GBZ file with a valid header. Check for truncation or external compression.")
        }
        try input.seek(toOffset: 0)
        let fd = Darwin.openat(stage, "dataset.pan", O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var digest = SHA256()
        var pages = [Data]()
        var done = 0
        while done < size {
            try Task.checkCancellation()
            try autoreleasepool {
                let n = min(1 << 20, size - done)
                guard let bytes = try input.read(upToCount: n), bytes.count == n else {
                    throw PanError("The GBZ input changed or could not be read.")
                }
                try output.write(contentsOf: bytes)
                digest.update(data: bytes)
                pages.append(Data(SHA256.hash(data: bytes)))
                done += n
            }
        }
        try output.synchronize()
        let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard prior == nil || prior?.index.digest == hash else { throw PanError("The GBZ checksum changed.") }
        let graph = try GBZGraph(file: output, pages: pages)
        let index = try Index(size: size, digest: hash, pages: pages, fragments: build(graph))
        let archive = try PanGBZ(file: output, index: index, opened: graph)
        return PanDocument(sourceName: name, source: Data(), digest: hash, content: .gbz(archive),
                           session: .init(), location: original, projectHash: prior == nil ? nil : hash)
    }
}
