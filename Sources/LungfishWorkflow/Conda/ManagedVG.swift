// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

/// A trusted user-selected Apple Silicon build. Only the manifest's companion
/// dylibs travel with the executable. Never copy a whole adjacent lib directory.
enum ManagedVG {
    /// The local build may embed the original Pixi prefix in libcrypto. Reading its
    /// configuration there can prompt for access to an unrelated removable volume.
    /// Use the system configuration for this offline tool, including installation probes.
    static let environment = ["PATH": "/usr/bin:/bin", "OPENSSL_CONF": "/etc/ssl/openssl.cnf"]

    struct FilePin: Codable, Equatable {
        let sha256: String
    }

    struct Receipt: Codable {
        let version: String
        let files: [String: FilePin]
    }

    static let receiptPath = "share/lungfish/managed-tools/vg.json"

    static func invalid(_ reason: String) -> PluginPackStatusServiceError {
        .verificationFailed(requirementID: "vg", reason: reason)
    }

    static func checkExecutable(_ url: URL) throws {
        // MH_MAGIC_64, CPU_TYPE_ARM64, CPU_SUBTYPE_*, MH_EXECUTE.
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              FileManager.default.isExecutableFile(atPath: url.path) else {
            throw invalid("Select the executable bin/vg from a trusted Apple Silicon build.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 16) ?? Data()
        guard header.count == 16, header.starts(with: [0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1]),
              header.suffix(4).elementsEqual([2, 0, 0, 0]) else {
            throw invalid("vg must be an arm64 Mach-O executable for Apple Silicon.")
        }
    }

    static func digest(_ url: URL) throws -> FilePin {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw invalid("Expected a regular file in the vg build.")
        }
        return FilePin(sha256: try ProvenanceFileHasher.sha256(of: url) { try Task.checkCancellation() })
    }

    static func validPath(_ path: String) -> Bool {
        if path == "bin/vg" { return true }
        return path.hasPrefix("lib/") && path.hasSuffix(".dylib")
            && !path.dropFirst(4).contains("/") && !path.contains("\0")
    }

    static func install(from source: URL, into root: URL, version: String) async throws {
        let fm = FileManager.default
        try checkExecutable(source)
        let directory = source.deletingLastPathComponent().deletingLastPathComponent()
        let manifest = directory.appendingPathComponent("manifest.json")
        let pins: [String: FilePin]
        if source.deletingLastPathComponent().lastPathComponent == "bin",
           fm.fileExists(atPath: manifest.path) {
            pins = try JSONDecoder().decode([String: FilePin].self, from: Data(contentsOf: manifest))
            guard pins["bin/vg"] != nil, pins.keys.allSatisfy(validPath),
                  (try? directory.appendingPathComponent("lib").resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
                throw invalid("Invalid file list in the local vg manifest.")
            }
        } else {
            pins = ["bin/vg": try digest(source)]
        }
        try fm.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("lib"), withIntermediateDirectories: true)
        for (path, pin) in pins {
            try Task.checkCancellation()
            let input = path == "bin/vg" ? source : directory.appendingPathComponent(path)
            guard try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw invalid("Expected a regular file for \(path).")
            }
            let output = root.appendingPathComponent(path)
            try fm.copyItem(at: input, to: output)
            guard try digest(output) == pin else { throw invalid("Checksum mismatch in the local vg build for \(path).") }
        }
        let executable = root.appendingPathComponent("bin/vg")
        try await probe(executable, version: version)
        let receipt = root.appendingPathComponent(receiptPath)
        try fm.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
        let contents = try JSONEncoder().encode(Receipt(version: version, files: pins))
        try DurableReplace.replace(contents, named: receipt.lastPathComponent, in: receipt.deletingLastPathComponent())
    }

    static func probe(_ executable: URL, version: String) async throws {
        func run(_ args: [String]) async throws -> ToolProcessResult {
            try await ToolProcess.run(ToolProcessSpec(
                executableURL: executable, arguments: args,
                environment: environment, stdout: .capture(limit: 64 * 1024),
                stderr: .capture(limit: 64 * 1024), timeout: .seconds(90)
            ))
        }
        do {
            let result = try await run(["version", "-s"])
            let slug = result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard result.status == 0, slug == version || slug == "v" + version else {
                throw invalid("Expected vg \(version) for Apple Silicon. Verify the build version and its companion libraries.")
            }
            let giraffe = try await run(["giraffe", "--help"])
            guard [0, 1].contains(giraffe.status), (giraffe.stdoutText + giraffe.stderrWholeLines).contains("--gbz-name") else {
                throw invalid("This vg build did not report Giraffe support for GBZ graphs.")
            }
        } catch ToolProcessError.cancelled {
            throw CancellationError()
        } catch let error as PluginPackStatusServiceError {
            throw error
        } catch {
            throw invalid("Cannot run the installed vg copy. Check the executable and its libraries. \(error.localizedDescription)")
        }
    }
}

extension CondaManager {
    /// Verify the installed copy on each workflow launch. No PATH or external fallback.
    package func verifiedVGURL() async throws -> URL {
        let root = environmentURL(named: "vg")
        let executable = root.appendingPathComponent("bin/vg")
        let record = root.appendingPathComponent(ManagedVG.receiptPath)
        guard let version = ManagedToolLock.bundled.packTool(packID: "pangenomics", id: "vg")?.version,
              let data = try? Data(contentsOf: record),
              let receipt = try? JSONDecoder().decode(ManagedVG.Receipt.self, from: data),
              receipt.version == version, receipt.files["bin/vg"] != nil else {
            throw ManagedVG.invalid("Install the Pangenomics pack in Plugin Manager and select a trusted Apple Silicon vg build.")
        }
        for (path, pin) in receipt.files {
            try Task.checkCancellation()
            guard ManagedVG.validPath(path), (try? ManagedVG.digest(root.appendingPathComponent(path))) == pin else {
                throw ManagedVG.invalid("The installed vg files have changed or are missing. Reinstall Pangenomics in Plugin Manager.")
            }
        }
        try ManagedVG.checkExecutable(executable)
        try await ManagedVG.probe(executable, version: version)
        return executable
    }
}
