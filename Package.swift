// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "LungfishGenomeBrowser",
    platforms: [
        .macOS(.v26)  // macOS 26 Tahoe minimum - required for Apple Containerization
    ],
    products: [
        // The main application executable
        .executable(
            name: "Lungfish",
            targets: ["Lungfish"]
        ),
        // Command-line interface for headless operation
        .executable(
            name: "lungfish-cli",
            targets: ["LungfishCLIExecutable"]
        ),
        .library(name: "LungfishCLILibrary", targets: ["LungfishCLI"]),
        // Portable layer below LungfishCore: no internal dependency, builds for macOS and for static Linux (musl)
        .library(
            name: "LungfishPortable",
            targets: ["LungfishPortable"]
        ),
        // Static Linux executor for CHTC jobs, built with the swift.org toolchain and the Static Linux SDK
        .executable(
            name: "lungfish-executor",
            targets: ["LungfishExecutor"]
        ),
        // Core library for sequence data models and services
        .library(
            name: "LungfishCore",
            targets: ["LungfishCore"]
        ),
        // File format parsing and I/O
        .library(
            name: "LungfishIO",
            targets: ["LungfishIO"]
        ),
        // Workflow integration (Nextflow/Snakemake)
        .library(
            name: "LungfishWorkflow",
            targets: ["LungfishWorkflow"]
        ),
        // UI-free services extracted from LungfishApp, imported by LungfishApp only
        .library(
            name: "LungfishOperations",
            targets: ["LungfishOperations"]
        ),
        // macOS Application UI components
        .library(
            name: "LungfishApp",
            targets: ["LungfishApp"]
        ),
        // Shared UI kernel extracted from LungfishApp
        .library(
            name: "LungfishKit",
            targets: ["LungfishKit"]
        ),
        // 12S amplicon results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishTwelveSUI",
            targets: ["LungfishTwelveSUI"]
        ),
        // RNA-seq results UI leaf module
        .library(
            name: "LungfishRNASeqUI",
            targets: ["LungfishRNASeqUI"]
        ),
        // Alignment results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishAlignmentUI",
            targets: ["LungfishAlignmentUI"]
        ),
        // Assembly results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishAssemblyUI",
            targets: ["LungfishAssemblyUI"]
        ),
        // NVD (Novel Virus Diagnostics) results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishNvdUI",
            targets: ["LungfishNvdUI"]
        ),
        // NAO-MGS metagenomics results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishNaoMgsUI",
            targets: ["LungfishNaoMgsUI"]
        ),
        // TaxTriage metagenomics results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishTaxTriageUI",
            targets: ["LungfishTaxTriageUI"]
        ),
        // EsViritu metagenomics results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishEsVirituUI",
            targets: ["LungfishEsVirituUI"]
        ),
        // MHC Genotype results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishGenotypeUI",
            targets: ["LungfishGenotypeUI"]
        ),
        // Phylogenetic tree viewer UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishPhylogeneticsUI",
            targets: ["LungfishPhylogeneticsUI"]
        ),
        // Kraken2 taxonomy and CZ-ID results UI leaf module extracted from LungfishApp
        .library(
            name: "LungfishTaxonomyUI",
            targets: ["LungfishTaxonomyUI"]
        ),
    ],
    dependencies: [
        // Swift Argument Parser for CLI tools
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        // Swift Collections for efficient data structures
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.1.0"),
        // Swift Algorithms for sequence algorithms
        .package(url: "https://github.com/apple/swift-algorithms.git", from: "1.2.0"),
        // Swift System for low-level file operations
        .package(url: "https://github.com/apple/swift-system.git", from: "1.3.0"),
        // SHA-256 for LungfishPortable on Linux only (macOS uses CryptoKit). Already resolved as a
        // transitive dependency of grpc-swift and containerization.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.15.1"),
        // Swift Async Algorithms for async sequence processing
        .package(url: "https://github.com/apple/swift-async-algorithms.git", from: "1.0.0"),
        // Pin transitive plugin providers to releases that are clean under Swift 6.2.
        .package(url: "https://github.com/grpc/grpc-swift.git", exact: "1.27.5"),
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.35.0"),
        // Apple Containerization for running Linux containers on macOS 26+.
        // AppleContainerRuntime is pinned to the 0.24 API surface; newer
        // containerization releases require a deliberate runtime migration.
        .package(url: "https://github.com/apple/containerization.git", exact: "0.24.5"),
        // App-only updater framework. Keep this out of LungfishApp so lungfish-cli
        // does not inherit the graphical updater dependency.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"),
        // Test-only SwiftUI inspection harness (F3: replaces source-text greps of
        // production .swift files with behavioral view assertions). Only test
        // targets depend on this product; no non-test target imports ViewInspector.
        // Upstream macOS 26 SDK compatibility fix for iOS-only SwiftUI types.
        .package(
            url: "https://github.com/nalexn/ViewInspector",
            revision: "35650956fc0a809ae0492c3af727d9042692d268"
        ),
    ],
    targets: [
        .target(
            name: "LungfishTestSupport",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishPortable",
                "LungfishTestObserverBootstrap",
            ],
            path: "Tests/Support/LungfishTestSupport"
        ),
        // One C constructor that installs TestStateObserver when a test bundle loads (Phase 3.1 ruling
        // QA-RELEASE-LOOP, section 4). Every bundle that links LungfishTestSupport links it. It names the observer
        // and the App checks by their Objective-C names only, so it depends on no target.
        .target(name: "LungfishTestObserverBootstrap", path: "Tests/Support/LungfishTestObserverBootstrap"),

        // MARK: - LungfishPortable (portable layer, no internal dependency)
        .target(
            name: "LungfishPortable",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
            ],
            path: "Sources/LungfishPortable",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishPortableTests",
            dependencies: ["LungfishPortable"],
            path: "Tests/LungfishPortableTests"
        ),

        // MARK: - LungfishExecutor (static Linux executor for CHTC jobs)
        .executableTarget(
            name: "LungfishExecutor",
            dependencies: ["CLungfishExecutor", "LungfishPortable"],
            path: "Sources/LungfishExecutor",
            exclude: ["AGENTS.md"]
        ),
        // The executor's C wrapper of the Linux child subreaper call. Only LungfishExecutor lists it, and
        // scripts/ratchets/portable-imports.sh refuses any argument beyond the name and the path.
        .target(name: "CLungfishExecutor", path: "Sources/CLungfishExecutor"),
        .testTarget(
            name: "LungfishExecutorTests",
            dependencies: ["LungfishExecutor"],
            path: "Tests/LungfishExecutorTests"
        ),

        // MARK: - LungfishCore
        .target(
            name: "LungfishCore",
            dependencies: [
                "LungfishPortable",
                .product(name: "Collections", package: "swift-collections"),
                .product(name: "Algorithms", package: "swift-algorithms"),
            ],
            path: "Sources/LungfishCore",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishCoreTests",
            dependencies: ["LungfishCore", "LungfishTestSupport"],
            path: "Tests/LungfishCoreTests"
        ),

        // MARK: - LungfishIO
        .target(
            name: "LungfishIO",
            dependencies: [
                "LungfishCore",
                .product(name: "SystemPackage", package: "swift-system"),
                .product(name: "AsyncAlgorithms", package: "swift-async-algorithms"),
            ],
            path: "Sources/LungfishIO",
            exclude: ["AGENTS.md"],
            resources: [
                .copy("Resources/GenotypeWorkbook")
            ]
        ),
        .testTarget(
            name: "LungfishIOTests",
            dependencies: ["LungfishIO", "LungfishTestSupport"],
            path: "Tests/LungfishIOTests",
            resources: [
                .copy("Resources")
            ]
        ),

        // MARK: - LungfishWorkflow
        .target(
            name: "LungfishWorkflow",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                .product(name: "Containerization", package: "containerization"),
                .product(name: "ContainerizationOCI", package: "containerization"),
                .product(name: "ContainerizationArchive", package: "containerization"),
                .product(name: "ContainerizationExtras", package: "containerization"),
            ],
            path: "Sources/LungfishWorkflow",
            exclude: ["AGENTS.md"],
            resources: [
                .copy("Resources/Containerization"),
                .copy("Resources/ManagedTools"),
                .copy("Resources/CHTCImage"),
                .copy("Resources/Tools"),
                .copy("Resources/Databases"),
                .copy("Resources/AIHaplotyping"),
                .copy("Resources/MCMHaplotyping"),
                .copy("Resources/Recipes"),
                .copy("Resources/ONTGenotyping"),
                .copy("Resources/PrimerDesignAdapters"),
                .copy("Resources/PrimerOrdering"),
                .copy("Resources/DemoProjects"),
                // The built-in primer schemes, which the app and every CLI build reach (F10, BuiltInPrimerSchemeLocator).
                .copy("Resources/PrimerSchemes")
            ]
        ),
        .testTarget(
            name: "LungfishWorkflowTests",
            dependencies: [
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishWorkflowTwelveS",
                "LungfishTestSupport",
            ],
            path: "Tests/LungfishWorkflowTests",
            // QA ruling QA-parity-1: the C0 Mac determinism table's excerpt sits beside the V15 list, and no test
            // parses it.
            exclude: ["ExecutorPlan/mac-determinism-c0.md"],
            resources: [
                .copy("Resources")
            ]
        ),

        // MARK: - LungfishWorkflowTwelveS (12S amplicon matching, the first Workflow domain target)
        // Imports only Core, IO and Workflow, and LungfishWorkflow never imports it. It lists no resources, so the bundle
        // list of scripts/build-app.sh does not change, and no product. A target that names one of its types lists it.
        .target(
            name: "LungfishWorkflowTwelveS",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
            ],
            path: "Sources/LungfishWorkflowTwelveS"
        ),

        // MARK: - LungfishOperations (UI-free services extracted from LungfishApp)
        .target(
            name: "LungfishOperations",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
            ],
            path: "Sources/LungfishOperations",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishOperationsTests",
            dependencies: [
                "LungfishOperations",
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishTestSupport",
            ],
            path: "Tests/LungfishOperationsTests"
        ),

        // MARK: - LungfishKit (shared UI kernel)
        .target(
            name: "LungfishKit",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
            ],
            path: "Sources/LungfishKit",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishKitTests",
            dependencies: ["LungfishKit", "LungfishCore", "LungfishTestSupport", "LungfishKitTestSupport"],
            path: "Tests/LungfishKitTests"
        ),
        // Test doubles for LungfishKit types. Kept apart from
        // LungfishTestSupport so that library stays free of Kit.
        .target(
            name: "LungfishKitTestSupport",
            dependencies: [
                "LungfishCore",
                "LungfishKit",
                "LungfishTestSupport",
                "LungfishWorkflow",
            ],
            path: "Tests/Support/LungfishKitTestSupport"
        ),

        // MARK: - LungfishTwelveSUI (12S amplicon results UI leaf)
        .target(
            name: "LungfishTwelveSUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishWorkflowTwelveS",
                "LungfishKit",
            ],
            path: "Sources/LungfishTwelveSUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishTwelveSUITests",
            dependencies: ["LungfishTwelveSUI", "LungfishKit", "LungfishTestSupport"],
            path: "Tests/LungfishTwelveSUITests"
        ),

        // MARK: - LungfishRNASeqUI (RNA-seq results UI leaf)
        .target(
            name: "LungfishRNASeqUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishRNASeqUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishRNASeqUITests",
            dependencies: ["LungfishRNASeqUI", "LungfishKit", "LungfishIO", "LungfishWorkflow", "LungfishCLI", "LungfishTestSupport"],
            path: "Tests/LungfishRNASeqUITests"
        ),

        .target(
            name: "LungfishPangenomeUI",
            dependencies: ["LungfishCore", "LungfishIO", "LungfishKit", "LungfishWorkflow"],
            exclude: ["AGENTS.md"],
            resources: [.process("Examples")]
        ),
        .testTarget(
            name: "LungfishPangenomeUITests",
            dependencies: ["LungfishPangenomeUI", "LungfishIO", "LungfishWorkflow", "LungfishTestSupport"]
        ),

        // MARK: - LungfishAlignmentUI (Alignment results UI leaf)
        .target(
            name: "LungfishAlignmentUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishAlignmentUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishAlignmentUITests",
            dependencies: ["LungfishAlignmentUI", "LungfishKit", "LungfishIO", "LungfishTestSupport"],
            path: "Tests/LungfishAlignmentUITests"
        ),

        // MARK: - LungfishAssemblyUI (Assembly results UI leaf)
        .target(
            name: "LungfishAssemblyUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishAssemblyUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishAssemblyUITests",
            dependencies: ["LungfishAssemblyUI", "LungfishKit", "LungfishTestSupport"],
            path: "Tests/LungfishAssemblyUITests"
        ),

        // MARK: - LungfishNvdUI (NVD results UI leaf)
        .target(
            name: "LungfishNvdUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishNvdUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishNvdUITests",
            dependencies: ["LungfishNvdUI", "LungfishKit", "LungfishTestSupport"],
            path: "Tests/LungfishNvdUITests"
        ),

        // MARK: - LungfishNaoMgsUI (NAO-MGS metagenomics results UI leaf)
        .target(
            name: "LungfishNaoMgsUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishNaoMgsUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishNaoMgsUITests",
            dependencies: ["LungfishNaoMgsUI", "LungfishKit", "LungfishTestSupport"],
            path: "Tests/LungfishNaoMgsUITests"
        ),

        // MARK: - LungfishTaxTriageUI (TaxTriage metagenomics results UI leaf)
        .target(
            name: "LungfishTaxTriageUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishTaxTriageUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishTaxTriageUITests",
            dependencies: ["LungfishTaxTriageUI", "LungfishKit", "LungfishTestSupport"],
            path: "Tests/LungfishTaxTriageUITests"
        ),

        // MARK: - LungfishEsVirituUI (EsViritu metagenomics results UI leaf)
        .target(
            name: "LungfishEsVirituUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishEsVirituUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishEsVirituUITests",
            dependencies: ["LungfishEsVirituUI", "LungfishKit", "LungfishTestSupport"],
            path: "Tests/LungfishEsVirituUITests"
        ),

        // MARK: - LungfishTaxonomyUI (Kraken2 taxonomy and CZ-ID results UI leaf)
        .target(
            name: "LungfishTaxonomyUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishTaxonomyUI",
            exclude: ["AGENTS.md"]
        ),

        // MARK: - LungfishGenotypeUI (MHC Genotype results UI leaf)
        .target(
            name: "LungfishGenotypeUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishGenotypeUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishGenotypeUITests",
            dependencies: ["LungfishGenotypeUI", "LungfishKit", "LungfishTestSupport", .product(name: "ViewInspector", package: "ViewInspector")],
            path: "Tests/LungfishGenotypeUITests"
        ),

        // MARK: - LungfishPhylogeneticsUI (Phylogenetic tree viewer UI leaf)
        .target(
            name: "LungfishPhylogeneticsUI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishKit",
            ],
            path: "Sources/LungfishPhylogeneticsUI",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishPhylogeneticsUITests",
            dependencies: ["LungfishPhylogeneticsUI", "LungfishKit", "LungfishIO", "LungfishWorkflow", "LungfishTestSupport"],
            path: "Tests/LungfishPhylogeneticsUITests"
        ),

        // MARK: - LungfishApp
        .target(
            name: "LungfishApp",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishWorkflowTwelveS",
                "LungfishOperations",
                "LungfishKit",
                "LungfishTwelveSUI",
                "LungfishPangenomeUI",
                "LungfishAlignmentUI",
                "LungfishAssemblyUI",
                "LungfishNvdUI",
                "LungfishNaoMgsUI",
                "LungfishTaxTriageUI",
                "LungfishEsVirituUI",
                "LungfishGenotypeUI",
                "LungfishPhylogeneticsUI",
                "LungfishRNASeqUI",
                "LungfishTaxonomyUI",
            ],
            path: "Sources/LungfishApp",
            exclude: ["AGENTS.md"],
            resources: [
                .process("Resources/Assets.xcassets"),
                .copy("Resources/Help"),
                .copy("Resources/HelpBook/Lungfish.help"),
                .copy("Resources/Images"),
            ]
        ),
        .testTarget(
            name: "LungfishAppTests",
            dependencies: ["LungfishApp", "LungfishPangenomeUI", "LungfishOperations", "LungfishKit", "LungfishCLI", "LungfishNvdUI", "LungfishNaoMgsUI", "LungfishTaxTriageUI", "LungfishEsVirituUI", "LungfishGenotypeUI", "LungfishPhylogeneticsUI", "LungfishTaxonomyUI", "LungfishWorkflowTwelveS", "LungfishTestSupport", "LungfishKitTestSupport", .product(name: "ViewInspector", package: "ViewInspector")],
            path: "Tests/LungfishAppTests",
            resources: [
                .copy("Fixtures")
            ]
        ),
        .testTarget(
            name: "LungfishAppViewTests",
            dependencies: ["LungfishApp", "LungfishOperations", "LungfishKit", "LungfishCLI", "LungfishNvdUI", "LungfishNaoMgsUI", "LungfishTaxTriageUI", "LungfishEsVirituUI", "LungfishGenotypeUI", "LungfishPhylogeneticsUI", "LungfishTaxonomyUI", "LungfishTestSupport", "LungfishKitTestSupport", .product(name: "ViewInspector", package: "ViewInspector")],
            path: "Tests/LungfishAppViewTests"
        ),
        .testTarget(
            name: "LungfishAppWorkflowTests",
            dependencies: ["LungfishApp", "LungfishWorkflow", "LungfishWorkflowTwelveS", "LungfishTestSupport", "LungfishKitTestSupport"],
            path: "Tests/LungfishAppWorkflowTests"
        ),

        // MARK: - Lungfish (Executable)
        .executableTarget(
            name: "Lungfish",
            dependencies: [
                "LungfishApp",
                "LungfishCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Lungfish",
            exclude: ["AGENTS.md"],
            resources: [
                .copy("AppIcon.icns"),
            ]
        ),

        // MARK: - LungfishCLI (Command-Line Interface)
        .target(
            name: "LungfishCLI",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishWorkflowTwelveS",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/LungfishCLI",
            exclude: ["AGENTS.md"]
        ),
        .executableTarget(
            name: "LungfishCLIExecutable",
            dependencies: ["LungfishCLI"],
            path: "Sources/LungfishCLIExecutable",
            exclude: ["AGENTS.md"]
        ),
        .testTarget(
            name: "LungfishCLITests",
            dependencies: ["LungfishCLI", "LungfishIO", "LungfishWorkflowTwelveS", "LungfishTestSupport"],
            path: "Tests/LungfishCLITests"
        ),

        // MARK: - Integration Tests
        .testTarget(
            name: "LungfishIntegrationTests",
            dependencies: [
                "LungfishCore",
                "LungfishIO",
                "LungfishWorkflow",
                "LungfishCLI",
                "LungfishApp",
                "LungfishTestSupport",
            ],
            path: "Tests/LungfishIntegrationTests",
            resources: [
                .copy("Fixtures")
            ]
        ),
    ]
)
