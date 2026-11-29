// SPAdesStatisticsReadFailureTests.swift - a statistics read that throws ends the SPAdes run failed
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishWorkflow

/// Lane W1-1, row SPADES-STATS-THROW-ZERO-CONTIGS. When the statistics read of `contigs.fasta` threw, the
/// pipeline logged it and returned a result of zero contigs, so a non-empty `contigs.fasta` opened as an
/// assembly that found nothing. The run now ends failed, with words that name the statistics error and say
/// where `contigs.fasta` is kept. A stand-in runtime writes the file a real SPAdes run would leave.
final class SPAdesStatisticsReadFailureTests: XCTestCase {
    func testAStatisticsReadThatThrowsEndsTheRunFailedAndKeepsContigs() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SPAdesStatisticsReadFailureTests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        let assemblies = project.appendingPathComponent("Assemblies", isDirectory: true)
        try FileManager.default.createDirectory(at: assemblies, withIntermediateDirectories: true)
        let reads = project.appendingPathComponent("reads.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: reads, atomically: true, encoding: .utf8)

        // A contig line with one byte that is not UTF-8, so the statistics read throws.
        var contigs = Data(">NODE_1_length_4_cov_2.0\nAC".utf8)
        contigs.append(0xFF)
        contigs.append(Data("GT\n".utf8))
        let config = SPAdesAssemblyConfig(
            unpairedReads: [reads], memoryGB: 1, threads: 1, outputDirectory: assemblies, projectName: "run"
        )
        let contigsURL = assemblies.appendingPathComponent("run/contigs.fasta")

        do {
            let result = try await SPAdesAssemblyPipeline().run(
                config: config, runtime: ContigsWritingRuntime(contigs: contigs)
            ) { _, _ in }
            XCTFail("The run ended with \(result.statistics.contigCount) contigs and no error")
        } catch let error as SPAdesPipelineError {
            XCTAssertEqual(
                error.localizedDescription,
                "SPAdes wrote contigs.fasta, but its assembly statistics could not be read (File is not valid UTF-8 text). "
                    + "The file contigs.fasta is kept at \(contigsURL.path)."
            )
        }
        XCTAssertEqual(try Data(contentsOf: contigsURL), contigs)
    }
}

/// A stand-in container runtime whose run writes `contigs.fasta` into the `/output` mount and exits 0.
private actor ContigsWritingRuntime: ContainerRuntimeProtocol {
    let runtimeType: ContainerRuntimeType = .appleContainerization
    private let contigs: Data

    init(contigs: Data) {
        self.contigs = contigs
    }

    func isAvailable() async -> Bool { true }

    func version() async throws -> String { "stand-in" }

    func pullImage(reference: String) async throws -> ContainerImage {
        ContainerImage(reference: reference, runtimeType: runtimeType)
    }

    func createContainer(name: String, image: ContainerImage, config: ContainerConfiguration) async throws -> Container {
        Container(
            id: name, name: name, runtimeType: runtimeType, image: image, configuration: config,
            nativeContainer: AnySendable()
        )
    }

    func startContainer(_ container: Container) async throws {}

    func runAndWait(_ container: Container) async throws -> Int32 {
        guard let output = container.configuration.mounts.first(where: { $0.destination == "/output" }) else {
            return 1
        }
        try contigs.write(to: URL(fileURLWithPath: output.source).appendingPathComponent("contigs.fasta"))
        return 0
    }

    func stopContainer(_ container: Container) async throws {}

    func exec(
        in container: Container,
        command: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: String
    ) async throws -> ContainerProcess {
        throw ContainerRuntimeError.execFailed(containerID: container.id, command: command, reason: "stand-in")
    }

    func removeContainer(_ container: Container) async throws {}
}
