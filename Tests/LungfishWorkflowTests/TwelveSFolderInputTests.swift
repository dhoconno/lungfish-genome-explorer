import Foundation
import LungfishIO
@testable import LungfishWorkflow
@testable import LungfishWorkflowTwelveS
import XCTest

/// A 12S match given a plain folder where it wants a read file ended at 40% in a bare Cocoa 512 error that named
/// neither the folder nor what was wanted (backlog row TWELVES-FOLDER-INPUT-COCOA-ERROR). The run refuses it before it
/// starts, in words that name the path and ask for a FASTQ file. A `.lungfishfastq` bundle is a folder too and stays a
/// valid input.
final class TwelveSFolderInputTests: XCTestCase {

    private var root: URL!
    private var referenceURL: URL!
    private var outputDirectory: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TwelveSFolderInputTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        referenceURL = root.appendingPathComponent("reference.fa")
        outputDirectory = root.appendingPathComponent("outputs", isDirectory: true)
        try ">human (Homo sapiens)|locus=12S|len=8\nACGTACGT\n".write(to: referenceURL, atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private static let reads = "@read1\nTTACGTACGTGG\n+\nIIIIIIIIIIII\n@read2\nTTAAAAAAAAGG\n+\nIIIIIIIIIIII\n"

    private func run(_ input: URL, name: String) async throws -> TwelveSAmpliconMatchingResult {
        let configuration = TwelveSAmpliconMatchingConfiguration(
            inputFASTQs: [input],
            referenceFASTA: referenceURL,
            outputDirectory: outputDirectory,
            outputName: name,
            minimumSoftClipBases: 2,
            maximumIndelBases: 2,
            runChimeraReview: true
        )
        return try await TwelveSAmpliconMatchingWorkflow(chimeraReviewer: TwelveSNoOpChimeraReviewer()).run(configuration)
    }

    private func folder(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testAPlainFolderIsRefusedBeforeTheRunInWordsThatNameItAndWhatIsWanted() async throws {
        // The shape the probe used, a folder that holds an R1 and an R2 file.
        let plain = try folder("reads-folder", in: root)
        try Self.reads.write(to: plain.appendingPathComponent("S_R1.fastq"), atomically: true, encoding: .utf8)
        try Self.reads.write(to: plain.appendingPathComponent("S_R2.fastq"), atomically: true, encoding: .utf8)

        do {
            _ = try await run(plain, name: "plain-12s")
            XCTFail("a plain folder is not a read file and must be refused")
        } catch let error as TwelveSAmpliconMatchingError {
            XCTAssertEqual(
                error.errorDescription,
                "The input \(plain.path) is a folder. Name a FASTQ file or a .lungfishfastq bundle instead."
            )
        } catch {
            XCTFail("a plain folder ended in \(error), not in a refusal that names the folder")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputDirectory.appendingPathComponent("plain-12s.lungfish12s").path))
    }

    func testAFASTQBundleFolderIsStillAValidInput() async throws {
        let bundle = try folder("SampleA.lungfishfastq", in: root)
        try Self.reads.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)

        let result = try await run(bundle, name: "bundle-12s")

        let loaded = try TwelveSAmpliconResultBundle.loadResult(from: result.bundleURL)
        XCTAssertEqual(loaded.readFate.totalReads, 2)
    }

    /// A folder inside a bundle ended the same run, late, in a bare Cocoa error ("The file sub doesn't exist"), so it
    /// is refused in the same words as a plain folder. Only the bundle folder itself is a folder input.
    func testAFolderInsideABundleIsRefusedInTheSameWords() async throws {
        let bundle = try folder("SampleB.lungfishfastq", in: root)
        try Self.reads.write(to: bundle.appendingPathComponent("reads.fastq"), atomically: true, encoding: .utf8)
        let inside = try folder("sub", in: bundle)

        do {
            _ = try await run(inside, name: "inside-12s")
            XCTFail("a folder inside a bundle is not a read file and must be refused")
        } catch let error as TwelveSAmpliconMatchingError {
            XCTAssertEqual(error, .folderInput(inside.path))
        }
    }
}
