// ViewSwitchDeclaredLeaks+MappingResult.swift - The declared switches to and from the mapping result kind
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The mapping result kind joined the matrix in lane REFMAP, appended after the FASTA collection, so its pairs come at
// the end of the walk (ViewSwitchKinds.eulerCircuit) and no earlier line moved. A mapping result and a reference bundle
// share one class, so these pairs are the matrix's only read of a switch between them. Neither direction leaves a line.
// A `reference:` or `bamContext:` line declared here would be another bundle's reads on screen, an S1, so none may be.
// What stays is the route's chrome. Since UX-NVD-INSPECTOR-STALE a result route takes the bundle's own rows out of the
// Inspector, so no `bundle=` line stays either (lane FIX-VS), and since INSPECTOR-MAPPING-STATE-STAYS it takes the
// mapping state out, so Kraken2, EsViritu, TaxTriage and CZ ID after a mapping result declare nothing (lane W3-5).

extension ViewSwitchDeclaredLeaks {
    static let fromTheMappingResultKind: [DeclaredViewSwitchLeak] = [
        leak("Mapping result", to: ["FASTQ"], "NET-ALIGNMENT-SECTION-STAYS", [
            "+ inspectorBlocks: document, alignmentBundle, fastqMetadata, fastqPBAAArtifacts",
            "- inspectorBlocks: document, fastqMetadata, fastqPBAAArtifacts",
        ]),
        leak("FASTA document", to: ["Mapping result"], "NET-DOCUMENT-STAYS", [
            "+ document: ../k17-fasta/Inputs/MT192765.1.fasta",
        ]),
        leak("Mapping result", to: ["Quick Look"], "NET-INSPECTOR-DOCUMENT-STAYS, NET-ALIGNMENT-SECTION-STAYS, NET-PROVENANCE-STAYS, NET-DOCUMENT-STAYS", [
            "+ document: ../k17-fasta/Inputs/MT192765.1.fasta",
            "- status: Previewing: main.nf",
        ]),
        leak("Quick Look", to: ["Mapping result"], "NET-DOCUMENT-STAYS", [
            "+ document: ../k17-fasta/Inputs/MT192765.1.fasta",
        ]),
    ]
}
