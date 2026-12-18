import XCTest
@testable import LungfishWorkflow

final class PluginPackRegistryTests: XCTestCase {

    func testOlivarRequirementDisplayNameUsesTheProjectSpelling() throws {
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first { $0.id == "pcr-primer-design" })
        let requirement = try XCTUnwrap(pack.toolRequirements.first { $0.id == "olivar" })
        XCTAssertEqual(requirement.displayName, "Olivar")
        XCTAssertFalse(pack.description.contains("OliVar"))
        XCTAssertTrue(pack.description.contains("Olivar"))
    }

    func testRequiredSetupPackIsLungfishTools() {
        let pack = PluginPack.requiredSetupPack

        XCTAssertEqual(pack.id, "lungfish-tools")
        XCTAssertEqual(pack.name, "Third-Party Tools")
        XCTAssertTrue(pack.isRequiredBeforeLaunch)
        XCTAssertTrue(pack.isActive)
        XCTAssertEqual(
            pack.packages,
            [
                "nextflow", "snakemake", "bbtools", "fastp", "deacon",
                "samtools", "bcftools", "htslib", "seqkit", "cutadapt",
                "trim_galore", "vsearch", "pigz", "zstd", "xz", "sra-tools", "ucsc-bedgraphtobigwig", "pysam", "openpyxl",
            ]
        )
    }

    /// Projects open with the built-in viewers before any install
    /// (WelcomeWindowController), so the pack must not claim to gate
    /// creating or opening a project. The fallback pack (lock manifest
    /// unreadable) leads with the same sentence.
    func testRequiredSetupPackDescriptionSaysItGatesAnalysesNotProjects() {
        let pack = PluginPack.requiredSetupPack
        XCTAssertEqual(pack.description, PluginPack.requiredSetupDescription)
        XCTAssertTrue(pack.description.contains("run analyses"), pack.description)
        XCTAssertFalse(pack.description.lowercased().contains("create or open"), pack.description)

        struct LockUnavailable: Error {}
        let fallback = PluginPack.makeRequiredSetupPack { throw LockUnavailable() }
        XCTAssertTrue(fallback.description.hasPrefix(PluginPack.requiredSetupDescription), fallback.description)
        XCTAssertFalse(fallback.description.lowercased().contains("create or open"), fallback.description)
    }

    func testRequiredSetupPackDefinesPerToolChecks() {
        let pack = PluginPack.requiredSetupPack
        let environments = pack.toolRequirements.map(\.environment)

        XCTAssertEqual(environments, [
            "nextflow", "snakemake", "bbtools", "fastp", "deacon",
            "samtools", "bcftools", "htslib", "seqkit", "cutadapt",
            "trim_galore", "vsearch", "pigz", "zstd", "xz", "sra-tools", "ucsc-bedgraphtobigwig", "pysam", "openpyxl",
            "deacon-panhuman", "deacon-ribokmers",
        ])
        XCTAssertEqual(pack.estimatedSizeMB, 2700)
        XCTAssertEqual(
            pack.toolRequirements.first(where: { $0.environment == "bbtools" })?.installPackages,
            ["bioconda::bbmap=40.02=he046917_0"]
        )
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "bbtools" })?.executables, [
            "clumpify.sh", "bbduk.sh", "bbmerge.sh",
            "repair.sh", "tadpole.sh", "reformat.sh", "bbmap.sh", "mapPacBio.sh", "java",
        ])
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "fastp" })?.executables, ["fastp"])
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "deacon" })?.executables, ["deacon"])
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "trim_galore" })?.executables, ["trim_galore"])
        XCTAssertEqual(
            pack.toolRequirements.first(where: { $0.environment == "deacon-panhuman" })?.displayName,
            "Human Read Removal Data"
        )
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "deacon-panhuman" })?.executables, [])
        XCTAssertEqual(
            pack.toolRequirements.first(where: { $0.environment == "deacon-ribokmers" })?.displayName,
            "Ribosomal RNA Removal Data"
        )
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "deacon-ribokmers" })?.executables, [])
    }

    func testRequiredSetupPackMatchesPinnedManagedToolLock() throws {
        let lock = try ManagedToolLock.loadFromBundle()
        let pack = PluginPack.requiredSetupPack

        XCTAssertEqual(lock.packID, "lungfish-tools")
        XCTAssertEqual(lock.displayName, "Third-Party Tools")
        XCTAssertEqual(pack.name, lock.displayName)
        XCTAssertEqual(pack.packages, lock.tools.map(\.environment))
        XCTAssertEqual(lock.tools.count, 19)
        XCTAssertEqual(lock.managedData.count, 2)
    }

    func testRequiredSetupPackFallsBackWhenManagedToolLockCannotLoad() throws {
        let pack = PluginPack.makeRequiredSetupPack {
            throw NSError(
                domain: "PluginPackRegistryTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "missing test lock"]
            )
        }

        XCTAssertEqual(pack.id, "lungfish-tools")
        XCTAssertEqual(pack.name, "Third-Party Tools")
        XCTAssertTrue(pack.isRequiredBeforeLaunch)
        XCTAssertTrue(pack.isActive)
        XCTAssertTrue(pack.description.contains("missing test lock"))
        XCTAssertEqual(pack.packages, ["managed-tool-lock-manifest"])

        let requirement = try XCTUnwrap(pack.toolRequirements.first)
        XCTAssertEqual(requirement.id, "managed-tool-lock-manifest")
        XCTAssertEqual(requirement.displayName, "Managed tool lock manifest")
        XCTAssertEqual(requirement.environment, "lungfish-tools-lock")
        XCTAssertEqual(requirement.executables, ["third-party-tools-lock.json"])
    }

    func testFullLengthMHCGenotypingPackDefinesSavontAndBlastnOnly() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.builtInPack(id: "full-length-mhc-genotyping"))

        XCTAssertEqual(pack.name, "Full-length MHC Genotyping")
        XCTAssertEqual(pack.category, "Specialized Workflows")
        XCTAssertTrue(pack.isActive)
        XCTAssertEqual(pack.packages, ["savont", "blast"])
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["savont", "blast"])

        let savont = try XCTUnwrap(pack.toolRequirements.first { $0.id == "savont" })
        XCTAssertEqual(savont.installPackages, [try XCTUnwrap(manifest.packTool(packID: "full-length-mhc-genotyping", id: "savont")).packageSpec])
        XCTAssertEqual(savont.executables, ["savont"])
        XCTAssertEqual(savont.smokeTest?.arguments, ["--help"])

        let blast = try XCTUnwrap(pack.toolRequirements.first { $0.id == "blast" })
        XCTAssertEqual(blast.installPackages, [try XCTUnwrap(manifest.packTool(packID: "full-length-mhc-genotyping", id: "blast")).packageSpec])
        XCTAssertEqual(blast.executables, ["blastn"])
        XCTAssertEqual(blast.smokeTest?.executable, "blastn")
        XCTAssertEqual(blast.smokeTest?.arguments, ["-help"])
    }

    func testRequiredSetupPackExposesPinnedAboutMetadata() throws {
        let pack = PluginPack.requiredSetupPack

        let nextflow = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "nextflow" }))
        XCTAssertEqual(nextflow.version, "26.04.6")
        XCTAssertEqual(nextflow.license, "Apache-2.0")
        XCTAssertEqual(nextflow.sourceURL, "https://github.com/nextflow-io/nextflow")

        let bcftools = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "bcftools" }))
        XCTAssertEqual(bcftools.version, "1.24")
        XCTAssertEqual(bcftools.license, "GPL")
        XCTAssertEqual(bcftools.sourceURL, "https://github.com/samtools/bcftools")

        XCTAssertNil(pack.toolRequirements.first(where: { $0.id == "ucsc-bedtobigbed" }))

        let ucscBedGraphToBigWig = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "ucsc-bedgraphtobigwig" }))
        XCTAssertEqual(ucscBedGraphToBigWig.version, "482")
        XCTAssertEqual(ucscBedGraphToBigWig.license, "Varies; see https://genome.ucsc.edu/license")
        XCTAssertEqual(ucscBedGraphToBigWig.sourceURL, "https://genome.ucsc.edu/goldenPath/help/bigWig.html")

        let pysam = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "pysam" }))
        XCTAssertEqual(pysam.displayName, "pysam")
        XCTAssertEqual(pysam.environment, "pysam")
        XCTAssertEqual(pysam.installPackages, ["bioconda::pysam=0.24.0=py310hf7cbfa5_1"])
        XCTAssertEqual(pysam.executables, ["python"])
        XCTAssertEqual(pysam.smokeTest?.executable, "python")
        XCTAssertEqual(pysam.smokeTest?.arguments, ["-c", "import pysam; print(pysam.__version__)"])
        XCTAssertEqual(pysam.smokeTest?.requiredOutputSubstring, "0.24.0")
        XCTAssertEqual(pysam.version, "0.24.0")
        XCTAssertEqual(pysam.license, "MIT")
        XCTAssertEqual(pysam.sourceURL, "https://github.com/pysam-developers/pysam")

        let openpyxl = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "openpyxl" }))
        XCTAssertEqual(openpyxl.displayName, "openpyxl")
        XCTAssertEqual(openpyxl.environment, "openpyxl")
        XCTAssertEqual(openpyxl.installPackages, ["conda-forge::openpyxl=3.1.5=py312h2a925e6_3"])
        XCTAssertEqual(openpyxl.executables, ["python"])
        XCTAssertEqual(openpyxl.smokeTest?.executable, "python")
        XCTAssertEqual(openpyxl.smokeTest?.arguments, ["-c", "import openpyxl; print(openpyxl.__version__)"])
        XCTAssertEqual(openpyxl.smokeTest?.requiredOutputSubstring, "3.1.5")
        XCTAssertEqual(openpyxl.version, "3.1.5")
        XCTAssertEqual(openpyxl.license, "MIT")
        XCTAssertEqual(openpyxl.sourceURL, "https://openpyxl.readthedocs.io/")
    }

    func testMetagenomicsPackDefinesSmokeChecksForVisibleTools() {
        guard let pack = PluginPack.activeOptionalPacks.first(where: { $0.id == "metagenomics" }) else {
            XCTFail("Expected active metagenomics pack")
            return
        }
        let environments = pack.toolRequirements.map(\.environment)

        XCTAssertEqual(environments, ["kraken2", "bracken", "esviritu", "ribodetector"])
        XCTAssertTrue(pack.toolRequirements.allSatisfy { $0.smokeTest != nil })
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "esviritu" })?.executables, ["EsViritu"])
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "ribodetector" })?.executables, ["ribodetector_cpu"])
    }

    func testMetagenomicsPackPinsExactToolMetadata() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "metagenomics" }))

        let kraken2 = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "kraken2" }))
        XCTAssertEqual(kraken2.installPackages, [try XCTUnwrap(manifest.packTool(packID: "metagenomics", id: "kraken2")).packageSpec])

        let bracken = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "bracken" }))
        // Bracken is the one pack tool that does NOT install its manifest packageSpec:
        // it installs a build toolchain and compiles v3.1 from a source overlay, because
        // bioconda's only arm64 build ships no driver. The manifest entry remains the
        // reconciler's conda fallback.
        XCTAssertEqual(bracken.version, "3.1")
        XCTAssertFalse(bracken.installPackages.contains(where: { $0.contains("bracken=") }))
        XCTAssertTrue(bracken.installPackages.contains(where: { $0.contains("python=") }))
        XCTAssertNotNil(bracken.sourceOverlay)
        XCTAssertEqual(bracken.license, "GPL-3.0")
        XCTAssertEqual(bracken.sourceURL, "https://github.com/jenniferlu717/Bracken")

        let esviritu = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "esviritu" }))
        XCTAssertEqual(esviritu.installPackages, [try XCTUnwrap(manifest.packTool(packID: "metagenomics", id: "esviritu")).packageSpec])

        let ribodetector = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "ribodetector" }))
        XCTAssertEqual(ribodetector.installPackages, [try XCTUnwrap(manifest.packTool(packID: "metagenomics", id: "ribodetector")).packageSpec])
        XCTAssertEqual(ribodetector.executables, ["ribodetector_cpu"])
        XCTAssertEqual(ribodetector.smokeTest?.executable, "ribodetector_cpu")
        XCTAssertEqual(ribodetector.smokeTest?.arguments, ["--help"])
        XCTAssertEqual(ribodetector.smokeTest?.requiredOutputSubstring, "usage:")
    }

    func testAssemblyPackDefinesSmokeChecksForVisibleTools() {
        guard let pack = PluginPack.activeOptionalPacks.first(where: { $0.id == "assembly" }) else {
            XCTFail("Expected active assembly pack")
            return
        }
        let environments = pack.toolRequirements.map(\.environment)

        XCTAssertEqual(environments, ["spades", "megahit", "skesa", "flye", "hifiasm"])
        XCTAssertTrue(pack.toolRequirements.allSatisfy { $0.smokeTest != nil })
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.environment == "spades" })?.executables, ["spades.py"])
    }

    func testAssemblyPackPinsExactToolMetadata() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "assembly" }))

        let spades = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "spades" }))
        XCTAssertEqual(spades.installPackages, [try XCTUnwrap(manifest.packTool(packID: "assembly", id: "spades")).packageSpec])

        let megahit = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "megahit" }))
        XCTAssertEqual(megahit.installPackages, [try XCTUnwrap(manifest.packTool(packID: "assembly", id: "megahit")).packageSpec])

        let skesa = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "skesa" }))
        XCTAssertEqual(skesa.installPackages, [try XCTUnwrap(manifest.packTool(packID: "assembly", id: "skesa")).packageSpec])

        let flye = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "flye" }))
        XCTAssertEqual(flye.installPackages, [try XCTUnwrap(manifest.packTool(packID: "assembly", id: "flye")).packageSpec])

        let hifiasm = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "hifiasm" }))
        XCTAssertEqual(hifiasm.installPackages, [try XCTUnwrap(manifest.packTool(packID: "assembly", id: "hifiasm")).packageSpec])
    }

    func testRequiredSetupPackUsesBoundedSnakemakeVersionSmokeProbe() {
        let pack = PluginPack.requiredSetupPack

        XCTAssertEqual(
            pack.toolRequirements.first(where: { $0.environment == "snakemake" })?.smokeTest?.arguments,
            ["--version"]
        )
    }

    func testRequiredSetupPackRequiresSeqkitSample2ForExactSubsampling() {
        let pack = PluginPack.requiredSetupPack
        let smokeTest = pack.toolRequirements.first(where: { $0.environment == "seqkit" })?.smokeTest

        XCTAssertEqual(smokeTest?.arguments, ["sample2", "--help"])
        XCTAssertEqual(smokeTest?.requiredOutputSubstring, "sample sequences by number or proportion")
    }

    func testRequiredSetupPackUsesUsageSmokeProbeForUcscTools() {
        let pack = PluginPack.requiredSetupPack

        XCTAssertNil(pack.toolRequirements.first(where: { $0.environment == "ucsc-bedtobigbed" }))

        let smokeTest = pack.toolRequirements.first(where: { $0.environment == "ucsc-bedgraphtobigwig" })?.smokeTest
        XCTAssertEqual(smokeTest?.arguments, [])
        XCTAssertEqual(smokeTest?.acceptedExitCodes, [255])
        XCTAssertEqual(smokeTest?.requiredOutputSubstring, "usage:")
    }

    func testReadMappingPackDefinesExpectedToolsAndMetadata() throws {
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "read-mapping" }))

        XCTAssertEqual(pack.name, "Read Mapping")
        XCTAssertEqual(pack.description, "Reference-guided mapping for short and long sequencing reads")
        XCTAssertEqual(pack.packages, ["minimap2", "bwa-mem2", "bowtie2"])
        XCTAssertEqual(pack.category, "Mapping")
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["minimap2", "bwa-mem2", "bowtie2"])
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "hisat2" }))
    }

    /// ADJ-PACK (Q-A3), RS-LOCK row 1. The two lock rows are the builds the RNA-seq reproduction installed, line 5 and
    /// line 53 of its explicit lock. The literals are written out here and never read back from the lock, so a drift in
    /// either file shows (docs/release/dependency-sweep.md, step 3).
    func testRNASeqLockRowsPinTheBuildsOfTheReproExplicitLock() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let explicit = try String(
            contentsOf: repoRoot.appendingPathComponent("scripts/repro/rnaseq/env/explicit-osx-arm64.txt"),
            encoding: .utf8
        )
        let lines = explicit.split(separator: "\n").map(String.init)
        let salmonLine = try XCTUnwrap(lines.first { $0.contains("/bioconda/osx-arm64/salmon-") })
        let gffreadLine = try XCTUnwrap(lines.first { $0.contains("/bioconda/osx-arm64/gffread-") })
        XCTAssertTrue(
            salmonLine.hasPrefix("https://conda.anaconda.org/bioconda/osx-arm64/salmon-2.11.0-hfc06a8d_0.conda#"),
            salmonLine
        )
        XCTAssertTrue(
            gffreadLine.hasPrefix("https://conda.anaconda.org/bioconda/osx-arm64/gffread-0.12.9-h551ac6c_0.conda#"),
            gffreadLine
        )

        let manifest = try ManagedToolLock.loadFromBundle()
        let salmon = try XCTUnwrap(manifest.packTool(packID: "rna-seq", id: "salmon"))
        XCTAssertEqual(salmon.packageSpec, "bioconda::salmon=2.11.0=hfc06a8d_0")
        XCTAssertEqual(salmon.version, "2.11.0")
        XCTAssertEqual(salmon.environment, "salmon")
        let gffread = try XCTUnwrap(manifest.packTool(packID: "rna-seq", id: "gffread"))
        XCTAssertEqual(gffread.packageSpec, "bioconda::gffread=0.12.9=h551ac6c_0")
        XCTAssertEqual(gffread.version, "0.12.9")
        XCTAssertEqual(gffread.environment, "gffread")

        // Pack tools only. The required set (the lock's tools rows) stays as it was.
        XCTAssertFalse(manifest.tools.contains { $0.id == "salmon" || $0.id == "gffread" })
        XCTAssertEqual(manifest.packTools.filter { $0.packID == "rna-seq" }.map(\.toolID), ["salmon", "gffread"])
    }

    /// ADJ-PACK (Q-A3), RS-LOCK row 2. The pack reaches the packaged CLI, holds the two locked tools and nothing else,
    /// and each smoke test requires the pinned version in the output.
    func testRNASeqPackIsActiveAndHoldsOnlySalmonAndGffreadAtTheirPins() throws {
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "rna-seq" }))

        XCTAssertTrue(pack.isActive)
        XCTAssertFalse(pack.isExperimental)
        XCTAssertEqual(pack.name, "RNA-Seq Analysis")
        XCTAssertEqual(
            pack.description,
            "Salmon transcript quantification and gffread transcript extraction for bulk RNA-seq on this Mac."
        )
        XCTAssertEqual(pack.category, "Transcriptomics")
        XCTAssertEqual(pack.estimatedSizeMB, 30)
        XCTAssertEqual(pack.packages, ["salmon", "gffread"])
        XCTAssertEqual(pack.requirements.map(\.environment), ["salmon", "gffread"])
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["salmon", "gffread"])
        XCTAssertTrue(PluginPack.visibleForCLI.contains { $0.id == "rna-seq" })
        XCTAssertTrue(PluginPack.visibleForApp(experimentalFeaturesEnabled: false).contains { $0.id == "rna-seq" })
        XCTAssertFalse(PluginPack.experimentalOptionalPacks.contains { $0.id == "rna-seq" })

        let salmon = try XCTUnwrap(pack.toolRequirements.first { $0.id == "salmon" })
        XCTAssertEqual(salmon.installPackages, ["bioconda::salmon=2.11.0=hfc06a8d_0"])
        XCTAssertEqual(salmon.executables, ["salmon"])
        XCTAssertEqual(salmon.version, "2.11.0")
        XCTAssertEqual(salmon.smokeTest?.executable, "salmon")
        XCTAssertEqual(salmon.smokeTest?.arguments, ["--version"])
        XCTAssertEqual(salmon.smokeTest?.acceptedExitCodes, [0])
        XCTAssertEqual(salmon.smokeTest?.requiredOutputSubstring, "salmon 2.11.0")

        let gffread = try XCTUnwrap(pack.toolRequirements.first { $0.id == "gffread" })
        XCTAssertEqual(gffread.installPackages, ["bioconda::gffread=0.12.9=h551ac6c_0"])
        XCTAssertEqual(gffread.executables, ["gffread"])
        XCTAssertEqual(gffread.version, "0.12.9")
        XCTAssertEqual(gffread.smokeTest?.executable, "gffread")
        XCTAssertEqual(gffread.smokeTest?.arguments, ["--version"])
        XCTAssertEqual(gffread.smokeTest?.acceptedExitCodes, [0])
        XCTAssertEqual(gffread.smokeTest?.requiredOutputSubstring, "0.12.9")

        // Neither tool joins the required set, and no requirement of the pack is an unpinned package name.
        let requiredIDs = Set(PluginPack.requiredSetupPack.toolRequirements.map(\.id))
        XCTAssertFalse(requiredIDs.contains("salmon") || requiredIDs.contains("gffread"))
        XCTAssertTrue(pack.toolRequirements.allSatisfy { $0.installPackages.first?.hasPrefix("bioconda::") == true })
    }

    func testReadMappingPackUsesUsageProbeForBwaMem2() throws {
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "read-mapping" }))
        let bwaMem2 = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "bwa-mem2" }))

        XCTAssertEqual(bwaMem2.smokeTest?.executable, "bwa-mem2")
        XCTAssertEqual(bwaMem2.smokeTest?.arguments, [])
        XCTAssertEqual(bwaMem2.smokeTest?.acceptedExitCodes, [1])
        XCTAssertEqual(bwaMem2.smokeTest?.requiredOutputSubstring, "Usage: bwa-mem2")
    }

    func testVariantCallingPackDefinesViralToolMetadata() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "variant-calling" }))

        XCTAssertEqual(pack.description, "Viral BAM variant calling from bundle-owned alignment tracks")
        XCTAssertEqual(pack.packages, ["lofreq", "ivar", "medaka", "clair3"])
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["lofreq", "ivar", "medaka", "clair3"])
        XCTAssertTrue(pack.toolRequirements.allSatisfy { $0.smokeTest != nil })

        let lofreq = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "lofreq" }))
        XCTAssertEqual(lofreq.installPackages, [try XCTUnwrap(manifest.packTool(packID: "variant-calling", id: "lofreq")).packageSpec])

        let ivar = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "ivar" }))
        XCTAssertEqual(ivar.installPackages, [try XCTUnwrap(manifest.packTool(packID: "variant-calling", id: "ivar")).packageSpec])

        let medaka = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "medaka" }))
        XCTAssertEqual(medaka.installPackages, [try XCTUnwrap(manifest.packTool(packID: "variant-calling", id: "medaka")).packageSpec])

        let clair3 = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "clair3" }))
        XCTAssertEqual(clair3.installPackages, [try XCTUnwrap(manifest.packTool(packID: "variant-calling", id: "clair3")).packageSpec])
        XCTAssertEqual(clair3.executables, ["run_clair3.sh"])
    }

    func testVariantCallingPackUsesVersionProbeForLofreq() throws {
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "variant-calling" }))
        let lofreq = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "lofreq" }))

        XCTAssertEqual(lofreq.smokeTest?.arguments, ["version"])
        XCTAssertEqual(lofreq.smokeTest?.acceptedExitCodes, [0])
        XCTAssertEqual(lofreq.smokeTest?.requiredOutputSubstring, "version:")
    }

    func testGATKCorePackDefinesPinnedBiocondaToolMetadata() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.experimentalOptionalPacks.first(where: { $0.id == "gatk-core" }))

        XCTAssertEqual(pack.name, "GATK Core")
        XCTAssertTrue(pack.isExperimental)
        XCTAssertEqual(pack.description, "GATK4 command construction and dry-run support for human germline workflows")
        XCTAssertEqual(pack.category, "Variant Calling")
        XCTAssertEqual(pack.packages, ["gatk4"])
        XCTAssertEqual(pack.estimatedSizeMB, 600)
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["gatk-core"])

        let gatk = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "gatk4" }))
        XCTAssertEqual(gatk.displayName, "GATK4")
        XCTAssertEqual(gatk.environment, "gatk-core")
        XCTAssertEqual(gatk.installPackages, [try XCTUnwrap(manifest.packTool(packID: "gatk-core", id: "gatk4")).packageSpec])
        XCTAssertEqual(gatk.executables, ["gatk"])
        XCTAssertEqual(gatk.smokeTest?.executable, "gatk")
        XCTAssertEqual(gatk.smokeTest?.arguments, ["--version"])
        XCTAssertEqual(gatk.smokeTest?.requiredOutputSubstring, "The Genome Analysis Toolkit")
    }

    func testPhasingPackDefinesWhatsHapForPhasedVariantPlans() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.experimentalOptionalPacks.first(where: { $0.id == "phasing" }))

        XCTAssertEqual(pack.name, "Variant Phasing")
        XCTAssertTrue(pack.isExperimental)
        XCTAssertEqual(pack.category, "Variant Calling")
        XCTAssertEqual(pack.packages, ["whatshap"])
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["phasing"])

        let whatshap = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "whatshap" }))
        XCTAssertEqual(whatshap.displayName, "WhatsHap")
        XCTAssertEqual(whatshap.installPackages, [try XCTUnwrap(manifest.packTool(packID: "phasing", id: "whatshap")).packageSpec])
        XCTAssertEqual(whatshap.executables, ["whatshap"])
        XCTAssertEqual(whatshap.smokeTest?.arguments, ["--version"])
    }

    func testWastewaterSurveillancePackIsExperimentalAndDefinesFreyja() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.experimentalOptionalPacks.first(where: { $0.id == "wastewater-surveillance" }))

        XCTAssertEqual(pack.name, "Wastewater Surveillance")
        XCTAssertTrue(pack.isExperimental)
        XCTAssertTrue(pack.packages.contains("freyja"))
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["freyja", "ivar", "pangolin", "nextclade", "minimap2"])
        XCTAssertFalse(pack.packages.contains("nextflow"))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "nextflow" || $0.environment == "nextflow" }))
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.id == "freyja" })?.environment, "freyja")
        XCTAssertEqual(
            pack.toolRequirements.first(where: { $0.id == "freyja" })?.installPackages,
            [try XCTUnwrap(manifest.packTool(packID: "wastewater-surveillance", id: "freyja")?.packageSpec)]
        )
        XCTAssertEqual(pack.toolRequirements.first(where: { $0.id == "freyja" })?.executables, ["freyja"])
        XCTAssertNotNil(pack.toolRequirements.first(where: { $0.id == "pangolin" }))
    }

    func testOptionalPacksDoNotDuplicateRequiredSetupTools() {
        let requiredToolIDs = Set(PluginPack.requiredSetupPack.toolRequirements.map(\.id))
        let requiredEnvironments = Set(PluginPack.requiredSetupPack.toolRequirements.map(\.environment))
        let optionalPacks = PluginPack.builtIn.filter { $0.kind == .optionalTools }

        for pack in optionalPacks {
            XCTAssertTrue(
                pack.toolRequirements.allSatisfy {
                    !requiredToolIDs.contains($0.id) && !requiredEnvironments.contains($0.environment)
                },
                "\(pack.id) should not include tools from the required setup pack"
            )
        }
    }

    func testAmpliconGenotypingPackIsNotBuiltIn() {
        XCTAssertNil(PluginPack.builtInPack(id: "amplicon-genotyping"))
        XCTAssertFalse(PluginPack.builtIn.contains { $0.id == "amplicon-genotyping" })
    }

    func testActiveOptionalPacksExposeReadMappingFullLengthMHCVariantCallingAssemblyAndMetagenomics() {
        XCTAssertEqual(PluginPack.activeOptionalPacks.map(\.id), [
            "read-mapping",
            "pangenomics",
            "full-length-mhc-genotyping",
            "pcr-primer-design",
            "variant-calling",
            "assembly",
            "multiple-sequence-alignment",
            "phylogenetics",
            "metagenomics",
            "rna-seq",
            "single-cell",
        ])
    }

    func testPCRPrimerDesignPackDefinesFourPinnedToolsInDistinctEnvironments() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first { $0.id == "pcr-primer-design" })

        XCTAssertEqual(pack.name, "PCR Primer Design")
        XCTAssertEqual(pack.category, "Specialized Workflows")
        XCTAssertTrue(pack.isActive)
        XCTAssertEqual(pack.packages, ["primer3", "primalscheme3", "olivar", "varvamp"])
        XCTAssertEqual(
            Set(pack.toolRequirements.map(\.id)),
            Set(["primer3", "primalscheme3", "olivar", "varvamp"])
        )
        XCTAssertEqual(Set(pack.toolRequirements.map(\.environment)).count, 4)
        XCTAssertTrue(pack.description.contains("Primer3"))
        XCTAssertTrue(pack.description.contains("PrimalScheme"))

        let requirement = try XCTUnwrap(pack.toolRequirements.first { $0.id == "primer3" })
        XCTAssertEqual(pack.toolRequirements.count, 4)
        XCTAssertEqual(requirement.id, "primer3")
        XCTAssertEqual(requirement.environment, "primer3")
        XCTAssertEqual(requirement.installPackages, [
            try XCTUnwrap(manifest.packTool(packID: "pcr-primer-design", id: "primer3")).packageSpec
        ])
        XCTAssertEqual(requirement.executables, ["primer3_core"])
        XCTAssertEqual(requirement.version, "2.6.1")
        XCTAssertEqual(requirement.license, "GPL-2.0-or-later")
        XCTAssertEqual(requirement.sourceURL, "https://github.com/primer3-org/primer3")
        XCTAssertEqual(requirement.smokeTest?.executable, "primer3_core")
        XCTAssertEqual(requirement.smokeTest?.arguments, ["--about"])
        XCTAssertEqual(requirement.smokeTest?.acceptedExitCodes, [0])
        XCTAssertEqual(requirement.smokeTest?.requiredOutputSubstring, "libprimer3 release 2.6.1")

        let olivar = try XCTUnwrap(pack.toolRequirements.first { $0.id == "olivar" })
        XCTAssertEqual(olivar.environment, "olivar")
        XCTAssertEqual(olivar.installPackages, ["bioconda::olivar=1.3.3=pyhdfd78af_3"])
        XCTAssertEqual(olivar.version, "1.3.3")
        XCTAssertEqual(olivar.executables, ["olivar"])
        XCTAssertEqual(olivar.smokeTest?.arguments, ["--help"])
        XCTAssertEqual(olivar.smokeTest?.timeoutSeconds, 60)
        XCTAssertEqual(olivar.explicitLock?.resource, "olivar-osx-arm64-explicit.txt")
        XCTAssertEqual(olivar.explicitLock?.sha256, "5d6b712936440e761f8366cf35b709db0a5d676efed728577af20f33a5f2510a")

        let varvamp = try XCTUnwrap(pack.toolRequirements.first { $0.id == "varvamp" })
        XCTAssertEqual(varvamp.environment, "varvamp")
        XCTAssertEqual(varvamp.installPackages, ["bioconda::varvamp=1.3.2=pyhdfd78af_0"])
        XCTAssertEqual(varvamp.version, "1.3.2")
        XCTAssertEqual(varvamp.executables, ["varvamp"])
        XCTAssertEqual(varvamp.smokeTest?.arguments, ["--help"])
        XCTAssertEqual(varvamp.smokeTest?.timeoutSeconds, 60)
        XCTAssertEqual(varvamp.explicitLock?.resource, "varvamp-osx-arm64-explicit.txt")
        XCTAssertEqual(varvamp.explicitLock?.sha256, "c193411672d8a9a63e45a9431242707d42c23f1b562e89c3abd099aade200afd")
    }

    func testPCRPrimerDesignPackDefinesTypedPrimalScheme3PythonRuntime() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let spec = try XCTUnwrap(
            manifest.packTool(packID: "pcr-primer-design", id: "primalscheme3")
        )
        let runtime = try XCTUnwrap(spec.pythonRuntime)
        XCTAssertEqual(runtime.distributionName, "primalscheme3")
        XCTAssertEqual(runtime.version, "3.3.0+lge.5")
        XCTAssertEqual(runtime.pythonABI, "cp312")
        XCTAssertEqual(runtime.platform, "osx-arm64")
        XCTAssertEqual(runtime.basePackageSpecs, [
            "conda-forge::python=3.12.11=hc22306f_0_cpython",
            "conda-forge::pip=25.2=pyh8b19718_0",
            "bioconda::primer3-py=2.3.1=py312h76eea60_0",
        ])
        XCTAssertEqual(
            runtime.requirementsResource,
            "primalscheme3-osx-arm64-py312-requirements.txt"
        )
        XCTAssertEqual(runtime.requirementsSHA256.count, 64)
        let wheel = try XCTUnwrap(runtime.releaseWheelSource)
        XCTAssertEqual(
            wheel.url.absoluteString,
            "https://github.com/dhoconno/primalscheme3-lge/releases/download/v3.3.0-lge.5/primalscheme3-3.3.0+lge.5-py3-none-any.whl")
        XCTAssertEqual(wheel.sha256, "ab8453c4a4b19cbd96794b1e4997fad4538f714eacdea77528c46df59f7b4066")
        XCTAssertEqual(wheel.sourceRevision, "858a341ab7435fa54a9f1c0b1f10e525f8b3ef2a")
        XCTAssertEqual(wheel.upstreamRevision, "dd13ec5cb1cf375f052640355c73101c0c4bf839")

        let pack = try XCTUnwrap(
            PluginPack.activeOptionalPacks.first { $0.id == "pcr-primer-design" }
        )
        let requirement = try XCTUnwrap(
            pack.toolRequirements.first { $0.id == "primalscheme3" }
        )
        XCTAssertEqual(requirement.pythonRuntime, runtime)
        XCTAssertEqual(requirement.installPackages, runtime.basePackageSpecs)
        XCTAssertEqual(requirement.executables, ["primalscheme3"])
        XCTAssertEqual(requirement.displayName, "PrimalScheme")
        XCTAssertEqual(requirement.version, "3.3.0+lge.5")
        XCTAssertEqual(requirement.license, "GPL-3.0")
        XCTAssertEqual(requirement.smokeTest?.arguments, ["--version"])
        XCTAssertEqual(
            requirement.smokeTest?.requiredOutputSubstring,
            "PrimalScheme3-LGE version: 3.3.0+lge.5")
    }

    func testPrimerExplicitLocksRejectUnsafeURLsAndChecksumMismatch() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let lock = try XCTUnwrap(manifest.explicitLock(
            packID: "pcr-primer-design", toolID: "olivar"))
        XCTAssertNoThrow(try lock.validatedResourceURL())
        XCTAssertThrowsError(try lock.validateContents(Data("""
        @EXPLICIT
        http://conda.anaconda.org/bioconda/noarch/olivar.conda#8c8fd0a48a09f959210ee8024e721256
        """.utf8)))
        let mismatch = ManagedCondaExplicitLockSpec(
            packID: lock.packID,
            toolID: lock.toolID,
            platform: lock.platform,
            resource: lock.resource,
            sha256: String(repeating: "0", count: 64)
        )
        XCTAssertThrowsError(try mismatch.validatedResourceURL())
    }

    func testExperimentalOptionalPacksAreExcludedFromReleaseVisiblePacks() {
        XCTAssertEqual(PluginPack.experimentalOptionalPacks.map(\.id), [
            "gatk-core",
            "phasing",
            "wastewater-surveillance",
        ])
        XCTAssertFalse(PluginPack.activeOptionalPacks.contains(where: { $0.isExperimental }))
    }

    func testOptionalPacksCanIncludeExperimentalWhenRequested() {
        XCTAssertEqual(PluginPack.activeOptionalPacks(includeExperimental: true).map(\.id), [
            "read-mapping",
            "pangenomics",
            "full-length-mhc-genotyping",
            "pcr-primer-design",
            "variant-calling",
            "gatk-core",
            "phasing",
            "assembly",
            "multiple-sequence-alignment",
            "phylogenetics",
            "metagenomics",
            "wastewater-surveillance",
            "rna-seq",
            "single-cell",
        ])
    }

    func testActiveMetagenomicsPackUsesUnifiedClassifierDescription() throws {
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "metagenomics" }))

        XCTAssertEqual(
            pack.description,
            "Taxonomic classification and pathogen detection from metagenomic samples"
        )
    }

    func testMetagenomicsBrackenRequirementUsesPinnedManagedSourceOverlay() throws {
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "metagenomics" }))
        let bracken = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "bracken" }))
        let overlay = try XCTUnwrap(bracken.sourceOverlay)

        XCTAssertEqual(bracken.version, "3.1")
        XCTAssertEqual(bracken.executables, ["bracken", "bracken-build"])
        XCTAssertFalse(bracken.installPackages.contains("bioconda::bracken=1.0.0"))
        XCTAssertFalse(bracken.installPackages.contains(where: { $0.contains("bracken=") }))
        XCTAssertEqual(overlay.kind, .bracken)
        XCTAssertEqual(overlay.version, "3.1")
        XCTAssertEqual(
            overlay.sourceURL,
            URL(string: "https://github.com/jenniferlu717/Bracken/archive/refs/tags/v3.1.tar.gz")!
        )
        XCTAssertEqual(
            overlay.sha256,
            "c0a35331a8aac1e0dbb14c2a92c4de6f89f0aac540101c05c2eec54032107560"
        )
        XCTAssertTrue(bracken.installPackages.contains(where: { $0.contains("python=") }))
        XCTAssertTrue(bracken.installPackages.contains(where: { $0.contains("cxx-compiler") }))
        XCTAssertTrue(bracken.installPackages.contains(where: { $0.contains("llvm-openmp") }))
    }

    func testVisibleCLIPacksIncludeRequiredAndActiveOptional() {
        XCTAssertEqual(PluginPack.visibleForCLI.map(\.id), [
            "lungfish-tools",
            "read-mapping",
            "pangenomics",
            "full-length-mhc-genotyping",
            "pcr-primer-design",
            "variant-calling",
            "assembly",
            "multiple-sequence-alignment",
            "phylogenetics",
            "metagenomics",
            "rna-seq",
            "single-cell",
        ])
    }

    func testMultipleSequenceAlignmentPackOnlyIncludesImplementedMAFFTTool() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "multiple-sequence-alignment" }))

        XCTAssertEqual(pack.name, "Multiple Sequence Alignment")
        XCTAssertEqual(pack.packages, ["mafft"])
        XCTAssertEqual(pack.category, "Phylogenetics")
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["mafft"])
        XCTAssertTrue(pack.toolRequirements.allSatisfy { $0.smokeTest != nil })

        let mafft = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "mafft" }))
        XCTAssertEqual(mafft.installPackages, [try XCTUnwrap(manifest.packTool(packID: "multiple-sequence-alignment", id: "mafft")).packageSpec])

        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "seqkit" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "muscle" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "clustalo" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "famsa" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "trimal" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "clipkit" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "goalign" }))
    }

    func testPhylogeneticsPackOnlyIncludesImplementedIQTreeTool() throws {
        let manifest = try ManagedToolLock.loadFromBundle()
        let pack = try XCTUnwrap(PluginPack.activeOptionalPacks.first(where: { $0.id == "phylogenetics" }))

        XCTAssertEqual(pack.description, "Infer, annotate, and inspect native Apple Silicon phylogenetic trees")
        XCTAssertEqual(pack.packages, ["iqtree"])
        XCTAssertEqual(pack.toolRequirements.map(\.environment), ["iqtree"])
        XCTAssertTrue(pack.toolRequirements.allSatisfy { $0.smokeTest != nil })
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "newick_utils" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "nextclade" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "usher" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "fasttree" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "raxml-ng" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "treetime" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "gotree" }))
        XCTAssertFalse(pack.toolRequirements.contains(where: { $0.id == "treeswift" }))

        let iqtree = try XCTUnwrap(pack.toolRequirements.first(where: { $0.id == "iqtree" }))
        XCTAssertEqual(iqtree.installPackages, [try XCTUnwrap(manifest.packTool(packID: "phylogenetics", id: "iqtree")).packageSpec])
    }
}
