import XCTest
@testable import LungfishWorkflow

/// A run of a bundled example from the Workflow Library window ends Completed only when the example writes its
/// bundle where the window expects it. The window passes `<Directory>/<pathTemplate>` as `--expected-output` and
/// launches the engine with `<Directory>` as its root, so the path an example writes, taken against that root, has
/// to be the manifest's `pathTemplate` (WORKFLOW-EXAMPLE-SNAKEMAKE-OUTPUT-PATH).
final class WorkflowExampleOutputPathTests: XCTestCase {
    /// Snakemake runs with `--directory <Directory>`, so the relative path in the Snakefile lands under it.
    func testSnakemakeExampleWritesItsBundleWhereTheWindowExpectsIt() throws {
        let package = try validatedExample("hello-world-snakemake")
        let template = try XCTUnwrap(package.manifest.outputs.first?.pathTemplate)
        let snakefile = package.packageURL.appendingPathComponent("Snakefile")
        let source = try String(contentsOf: snakefile, encoding: .utf8)
        let bundlePath = try XCTUnwrap(Self.bundleLiteral(in: source), "The Snakefile has no BUNDLE = \"...\" line")

        let request = Self.windowRequest(workflowURL: snakefile, engine: .snakemake, pathTemplate: template)
        let arguments = request.processLaunch.arguments
        let directoryIndex = try XCTUnwrap(arguments.firstIndex(of: "--directory"))
        let engineRoot = URL(fileURLWithPath: arguments[directoryIndex + 1], isDirectory: true)
        let written = engineRoot.appendingPathComponent(bundlePath, isDirectory: true).standardizedFileURL

        XCTAssertEqual(
            written.path,
            request.expectedOutputURLs.first?.path,
            "Snakemake writes \(bundlePath) under its --directory, but the window expects \(template) there"
        )
    }

    /// The Nextflow example is the rule the Snakemake example follows. It publishes the bundle straight into the
    /// `--outdir` the window passes, under the name the manifest gives.
    func testNextflowExamplePublishesItsBundleWhereTheWindowExpectsIt() throws {
        let package = try validatedExample("hello-world-nextflow")
        let template = try XCTUnwrap(package.manifest.outputs.first?.pathTemplate)
        let source = try String(
            contentsOf: package.packageURL.appendingPathComponent("main.nf"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("publishDir params.outdir"))
        XCTAssertTrue(source.contains("path '\(template)'"))
    }

    private static func windowRequest(
        workflowURL: URL,
        engine: WorkflowEngineType,
        pathTemplate: String
    ) -> LocalWorkflowRunRequest {
        let directory = URL(fileURLWithPath: "/Users/Shared/Demo Project.lungfish/Analyses", isDirectory: true)
        return LocalWorkflowRunRequest(
            workflowURL: workflowURL,
            engine: engine,
            outputDirectory: directory,
            expectedOutputURLs: [directory.appendingPathComponent(pathTemplate, isDirectory: true)],
            params: ["outdir": directory.path]
        )
    }

    /// The text between the quotes of the Snakefile's `BUNDLE = "..."` line.
    private static func bundleLiteral(in snakefile: String) -> String? {
        for line in snakefile.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("BUNDLE") else { continue }
            let parts = text.split(separator: "\"", omittingEmptySubsequences: false)
            if parts.count >= 3 { return String(parts[1]) }
        }
        return nil
    }

    private func validatedExample(_ name: String) throws -> WorkflowPackageValidationResult {
        let packageURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Examples/WorkflowPackages/\(name).lungfishflowpkg", isDirectory: true)
        return try WorkflowPackageValidator.validatePackage(at: packageURL)
    }
}
