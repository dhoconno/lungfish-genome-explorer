// PrimerSchemeReferenceDescriber.swift - The manifest's reference_fasta fields of a bundle's reference.fasta
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Foundation
import LungfishIO

/// Describes a reference FASTA as a primer scheme manifest records it (F10): its file name, its SHA-256, and each
/// record's first header word with its sequence length. The refresh script writes the same fields for built-in bundles
/// (scripts/primer-schemes/refresh-primalscheme.py `reference_block`). The file is read in chunks, so a bacterial genome
/// costs no more memory than a viral one.
public enum PrimerSchemeReferenceDescriber {
    public static func describe(_ url: URL) throws -> PrimerSchemeManifest.ReferenceFASTA {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var contigs: [PrimerSchemeManifest.ReferenceFASTA.Contig] = []
        var header: [UInt8]?
        var length = 0
        var atLineStart = true
        // The name of the record whose sequence lines are being counted.
        var pendingName: String?
        while true {
            let chunk = handle.readData(ofLength: 4 * 1_048_576)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            for byte in chunk {
                if byte == 0x0A || byte == 0x0D {
                    if let line = header {
                        if let name = pendingName { contigs.append(.init(name: name, length: length)) }
                        pendingName = firstWord(line)
                        length = 0
                        header = nil
                    }
                    atLineStart = true
                    continue
                }
                if atLineStart, byte == UInt8(ascii: ">") {
                    header = []
                } else if header != nil {
                    header?.append(byte)
                } else if pendingName != nil, byte != 0x20, byte != 0x09 {
                    length += 1
                }
                atLineStart = false
            }
        }
        if let line = header {
            if let name = pendingName { contigs.append(.init(name: name, length: length)) }
            pendingName = firstWord(line)
            length = 0
        }
        if let name = pendingName { contigs.append(.init(name: name, length: length)) }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return .init(path: url.lastPathComponent, sha256: digest, contigs: contigs)
    }

    private static func firstWord(_ bytes: [UInt8]) -> String {
        String(String(decoding: bytes, as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\t" }).first ?? "")
    }
}
