import Foundation
import LungfishCore
import LungfishWorkflow
import XCTest
@testable import LungfishApp

/// GENEIOUS-HALF-BUILT-FOLDER. The collection folder was made before the bundles were built, so a throw (or a cancel,
/// or a kill) left a `... Geneious Import` folder that looked like an import. The collection is now built in a hidden
/// `.<name>.building-<UUID>` folder beside its final place and moved there as the last step, so a throw leaves neither.
final class GeneiousImportStageTests: XCTestCase {
    private let fileManager = FileManager.default
    private var tempRoots: [URL] = []

    private struct BundleStepFailure: Error {}

    override func tearDownWithError() throws {
        for url in tempRoots {
            try? fileManager.removeItem(at: url)
        }
        tempRoots.removeAll()
        try super.tearDownWithError()
    }

    func testAFailingBundleStepLeavesNeitherACollectionFolderNorAStage() async throws {
        let (projectURL, sourceURL) = try makeProjectAndFolderSource()
        let service = stageTestService(referenceImporter: { _, _, _ in throw BundleStepFailure() })

        do {
            _ = try await service.importGeneiousExport(sourceURL: sourceURL, projectURL: projectURL, options: .default)
            XCTFail("The failing bundle step must stop the import.")
        } catch is BundleStepFailure {
            // expected
        }

        XCTAssertEqual(
            entries(of: projectURL.appendingPathComponent("Geneious Imports")),
            [],
            "A failed import must leave no Geneious Import folder and no hidden stage."
        )
    }

    func testACancelledImportLeavesNeitherACollectionFolderNorAStage() async throws {
        let (projectURL, sourceURL) = try makeProjectAndFolderSource()
        let service = stageTestService(referenceImporter: { _, _, _ in throw CancellationError() })

        do {
            _ = try await service.importGeneiousExport(sourceURL: sourceURL, projectURL: projectURL, options: .default)
            XCTFail("The cancelled bundle step must stop the import.")
        } catch is CancellationError {
            // expected
        }

        XCTAssertEqual(
            entries(of: projectURL.appendingPathComponent("Geneious Imports")),
            [],
            "A cancelled import must leave no Geneious Import folder and no hidden stage."
        )
    }

    /// The control. A finished import has one folder and no stage, every URL it returns lies inside that folder, and
    /// every path its records name is a file that exists there (no record names the stage).
    func testASuccessfulImportLeavesOneFolderWhoseRecordsNameFilesThatExist() async throws {
        let (projectURL, sourceURL) = try makeProjectAndFolderSource()

        let result = try await stageTestService().importGeneiousExport(
            sourceURL: sourceURL,
            projectURL: projectURL,
            options: .default
        )

        let importsURL = projectURL.appendingPathComponent("Geneious Imports")
        XCTAssertEqual(entries(of: importsURL), ["Source Geneious Import"], "No stage may be left beside the folder.")
        XCTAssertEqual(result.collectionURL.lastPathComponent, "Source Geneious Import")
        XCTAssertEqual(result.nativeBundleURLs.map(\.lastPathComponent), ["reference.lungfishref"])
        for url in [result.inventoryURL, result.reportURL, result.provenanceURL] + result.nativeBundleURLs {
            XCTAssertTrue(fileManager.fileExists(atPath: url.path), "\(url.path) must exist.")
            XCTAssertTrue(url.path.hasPrefix(result.collectionURL.path + "/"), "\(url.path) must lie in the collection.")
        }
        let report = try String(contentsOf: result.reportURL, encoding: .utf8)
        XCTAssertFalse(report.contains(".building-"), "The report names the stage: \(report)")
        let recorded = try recordedPaths(in: result.provenanceURL)
        XCTAssertFalse(recorded.isEmpty, "The collection record must name its files.")
        // A record names a file inside the project as `@/<path in the project>`.
        for path in recorded where path.hasPrefix("@/") {
            XCTAssertFalse(path.contains(".building-"), "A record names the stage: \(path)")
            let resolved = projectURL.appendingPathComponent(String(path.dropFirst(2))).path
            XCTAssertTrue(fileManager.fileExists(atPath: resolved), "A record names \(path), which is not there.")
        }
        XCTAssertTrue(
            recorded.contains("@/Geneious Imports/Source Geneious Import"),
            "The collection record must name the folder at its final place: \(recorded)"
        )

        // The bundle's own record is written while the stage still stands, and it must name the bundle where it lies.
        let bundleURL = try XCTUnwrap(result.nativeBundleURLs.first)
        let nested = try XCTUnwrap(ProvenanceEnvelopeReader.load(from: bundleURL))
        XCTAssertEqual(
            nested.options.resolvedDefaults["bundle_path"]?.fileValue?.path,
            bundleURL.path,
            "The bundle's record must name the bundle where it lies, not in the stage."
        )
        XCTAssertFalse(nested.outputs.isEmpty)
        for output in nested.outputs {
            XCTAssertFalse(output.path.contains(".building-"), "The bundle's record names the stage: \(output.path)")
            XCTAssertTrue(fileManager.fileExists(atPath: output.path), "The bundle's record names \(output.path), which is not there.")
        }
    }

    private func entries(of folder: URL) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    /// Every string under a `path` key in the JSON file, at any depth.
    private func recordedPaths(in url: URL) throws -> [String] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        var paths: [String] = []
        func walk(_ value: Any) {
            if let dictionary = value as? [String: Any] {
                for (key, inner) in dictionary {
                    if key == "path", let text = inner as? String { paths.append(text) } else { walk(inner) }
                }
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(object)
        return paths
    }

    /// A project and a folder source of one standalone reference, `Source/reference.fa`, which the import hands to the
    /// bundle step.
    private func makeProjectAndFolderSource() throws -> (project: URL, source: URL) {
        let root = fileManager.temporaryDirectory.appendingPathComponent("geneious-stage-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        tempRoots.append(root)
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try fileManager.createDirectory(at: project, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try fileManager.createDirectory(at: source, withIntermediateDirectories: true)
        try ">ref\nACGT\n".write(to: source.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)
        return (project, source)
    }
}

/// The import service with a stand-in for the bundle step, which makes a bundle with a manifest and a provenance
/// sidecar and no tools.
func stageTestService(
    referenceImporter: @escaping GeneiousReferenceImporter = stageTestStandInImporter
) -> GeneiousImportCollectionService {
    GeneiousImportCollectionService(
        toolName: LungfishAppIdentity.recordedToolName,
        toolKind: LungfishAppIdentity.recordedToolKind,
        scanner: GeneiousImportScanner(),
        referenceImporter: referenceImporter
    )
}

let stageTestStandInImporter: GeneiousReferenceImporter = { sourceURL, outputDirectory, preferredName in
    let bundle = outputDirectory.appendingPathComponent("\(preferredName).lungfishref", isDirectory: true)
    try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    let manifest = BundleManifest(
        name: preferredName,
        identifier: "org.lungfish.test.\(UUID().uuidString.lowercased())",
        source: SourceInfo(organism: "Synthetic", assembly: "test")
    )
    try manifest.save(to: bundle)
    try writeStageTestBundleProvenance(bundleURL: bundle, sourceURL: sourceURL, outputDirectory: outputDirectory)
    return ReferenceBundleImportResult(bundleURL: bundle, bundleName: preferredName)
}

func writeStageTestBundleProvenance(bundleURL: URL, sourceURL: URL, outputDirectory: URL) throws {
    let command = ["lungfish-cli", "import", "fasta", sourceURL.path, "--output-dir", outputDirectory.path]
    let manifestURL = bundleURL.appendingPathComponent(BundleManifest.filename)
    let step = StepExecution(
        toolName: "ReferenceBundleImportService",
        toolVersion: "test",
        command: command,
        inputs: [ProvenanceRecorder.fileRecord(url: sourceURL, role: .input)],
        outputs: [ProvenanceRecorder.fileRecord(url: manifestURL, format: .json, role: .output)],
        exitCode: 0,
        wallTime: 0.1,
        endTime: Date()
    )
    let run = WorkflowRun(
        name: "NativeBundleBuilder.build",
        status: .completed,
        steps: [step],
        parameters: [
            "source_url": .file(sourceURL),
            "input_files": .array([.file(sourceURL)]),
            "output_directory": .file(outputDirectory),
            "bundle_path": .file(bundleURL),
        ]
    )
    try ProvenanceWriter(signingProvider: nil).write(run.canonicalEnvelope(), to: bundleURL)
}
