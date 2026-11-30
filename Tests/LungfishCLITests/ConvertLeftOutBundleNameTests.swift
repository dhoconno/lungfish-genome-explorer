// ConvertLeftOutBundleNameTests.swift - Convert names the bundle of each left-out track when it reads several bundles
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// CONVERT-LEFTOUT-NO-BUNDLE-NAME (S3, backlog-zero W5-5). `convert` of two bundles that each lack a track of one name
// listed that name twice, with nothing to tell the two bundles apart. With several inputs each left-out name now
// carries its bundle, in the completion message, on standard error, in the record and in the JSON the app reads. A run
// of one bundle keeps the names it always had (`AnnotationLeftOutTrackCLITests`, `AnnotationLeftOutTrackLeafTests`).

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

final class ConvertLeftOutBundleNameTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "convert-left-out-bundle-name")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The four-track bundle of `AnnotationLeftOutTrackCLITests`, named `name`, whose database of track c is missing.
    private func bundle(named name: String) throws -> URL {
        let folder = root.appendingPathComponent("made-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = try AnnotationLeftOutTrackCLITests.makeBundle(in: folder, removing: ["track-c"])
        let renamed = root.appendingPathComponent("\(name).lungfishref", isDirectory: true)
        try FileManager.default.moveItem(at: made, to: renamed)
        return renamed
    }

    func testConvertOfTwoBundlesThatLackATrackOfOneNameNamesTheBundleOfEach() throws {
        let alpha = try bundle(named: "Alpha")
        let beta = try bundle(named: "Beta")
        let output = root.appendingPathComponent("both.gb")
        let arguments = [
            "convert", alpha.path, beta.path, "--to", output.path, "--to-format", "genbank", "--include-annotations",
        ]

        let run = try runCLI(arguments)

        XCTAssertEqual(run.status, 0, "the conversion still writes. \(run.stdout) \(run.stderr)")
        XCTAssertTrue(
            run.stdout.contains(
                "2 annotation tracks are not in this file, because their annotation databases are missing or cannot be read: "
                    + "two-parent c (Alpha), two-parent c (Beta)."
            ),
            "the completion names the bundle of each track. \(run.stdout)"
        )
        for bundleName in ["Alpha", "Beta"] {
            XCTAssertTrue(
                run.stderr.contains(
                    "warning: two-parent c (\(bundleName)): its annotation database is missing or cannot be read, "
                        + "so its annotations are not in this file."
                ),
                "one standard error line names the track and its bundle. \(run.stderr)"
            )
        }
        let envelope = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: output)))
        XCTAssertEqual(
            envelope.options.resolvedDefaults["left_out_tracks"],
            .array([.string("two-parent c (Alpha)"), .string("two-parent c (Beta)")])
        )

        let json = try runCLI(arguments + ["--force", "--format", "json", "--quiet"])
        struct Summary: Decodable { let leftOutTracks: [AnnotationDatabase.LeftOutTrack]? }
        let summary = try JSONDecoder().decode(
            Summary.self, from: Data(json.stdout.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        )
        XCTAssertEqual(summary.leftOutTracks?.map(\.name), ["two-parent c (Alpha)", "two-parent c (Beta)"], json.stdout)
    }

    /// Runs the built lungfish-cli and returns its exit status, standard output and standard error.
    private func runCLI(_ arguments: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
        let binary = try XCTUnwrap(
            CLISIGTERMHarness.cliBinaryURL(for: Self.self),
            "Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle"
        )
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = CLISIGTERMHarness.childEnvironment(overriding: [:])
        process.currentDirectoryURL = root
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
    }
}
