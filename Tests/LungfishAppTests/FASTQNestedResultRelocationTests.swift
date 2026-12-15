// FASTQNestedResultRelocationTests.swift - A nested result travels with its sample and keeps its reads verifiable
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

/// Lane L10 fix round (BIO SF2), the importer's twin of `AmpliconChildRelocationTests`. A result nested under its
/// sample sits inside the sample's folder, so a copied project or a moved sample takes it along, and its reads, root
/// and checksum are relative to itself.
final class FASTQNestedResultRelocationTests: XCTestCase {
    private var root: URL!
    private static let childPath = "derivatives/subsampleCount.lungfishfastq"

    override func setUpWithError() throws {
        let made = try TestTempDirectory.make(prefix: "fastq-nested-result-relocation")
        let physical = try XCTUnwrap(realpath(made.path, nil))
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    func testANestedResultKeepsItsReadsWhenTheProjectIsCopiedAndTheSampleMoved() async throws {
        let fixtures = try ReadSetFixtures(in: root.appendingPathComponent("fixtures", isDirectory: true))
        let project = fixtures.projectURL.standardizedFileURL
        let sample = fixtures.singleRoot.standardizedFileURL
        let importer = FASTQNestedResultTitleTests.importer(publishingInto: project)
        let child = try await FASTQNestedResultTitleTests.publish(
            .subsampleCount(2), of: sample, with: importer, work: root.appendingPathComponent("work", isDirectory: true)
        )
        XCTAssertEqual(child.standardizedFileURL.path, sample.appendingPathComponent(Self.childPath).path)
        XCTAssertTrue(sample.path.hasPrefix(project.path + "/"), "the sample is in the project")
        let sampleInProject = String(sample.path.dropFirst(project.path.count + 1))

        // 1. A copied project: the copy's child verifies and names the copy's sample.
        let copy = root.appendingPathComponent("Copy.lungfish", isDirectory: true)
        try FileManager.default.copyItem(at: project, to: copy)
        let copiedSample = copy.appendingPathComponent(sampleInProject, isDirectory: true)
        let copiedChild = copiedSample.appendingPathComponent(Self.childPath, isDirectory: true)
        let copiedManifest = try Self.assertReadsVerify(copiedChild, "copy")
        XCTAssertEqual(
            FASTQBundle.resolveBundle(relativePath: copiedManifest.parentBundleRelativePath, from: copiedChild)
                .standardizedFileURL.path,
            copiedSample.standardizedFileURL.path, "the copy's child names the copy's sample"
        )

        // 2. The sample moved into a subfolder of its project: the child moves with it and its reads still verify.
        // The project-relative parent pointer may dangle here; the reads must not.
        let moved = project.appendingPathComponent("Samples/\(sample.lastPathComponent)", isDirectory: true)
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: sample, to: moved)
        _ = try Self.assertReadsVerify(moved.appendingPathComponent(Self.childPath, isDirectory: true), "move")
    }

    /// The child's manifest loads, it is its own root, and its checksum matches the reads file beside it.
    private static func assertReadsVerify(_ child: URL, _ label: String) throws -> FASTQDerivedBundleManifest {
        let manifest = try XCTUnwrap(FASTQBundle.loadDerivedManifest(in: child), "\(label): the child's manifest loads")
        guard case .full(let file) = manifest.payload else {
            XCTFail("\(label): the child is not full")
            return manifest
        }
        XCTAssertEqual(manifest.rootBundleRelativePath, ".", "\(label): the child is its own root")
        XCTAssertEqual(manifest.payloadChecksums?.checksums[file],
                       try PayloadChecksum.sha256Hex(fileAt: child.appendingPathComponent(file)),
                       "\(label): the checksum matches the reads")
        return manifest
    }
}
