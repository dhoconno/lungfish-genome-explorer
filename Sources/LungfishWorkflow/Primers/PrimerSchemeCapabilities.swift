// PrimerSchemeCapabilities.swift - Which readers of primer schemes can use a scheme, and why not
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// A reader of primer schemes (L6 SCHEME-CAPS, claude/CHAIR.md Q2). Each one needs more of a scheme than the one before.
public enum PrimerSchemeConsumer: String, CaseIterable, Sendable {
    /// The amplicon downsampler, which needs a BED its reader takes (`AmpliconPrimerScheme`).
    case downsample
    /// BAM primer trim, which needs one sequence and a direction for every primer, because iVar matches primers to reads
    /// by position and ignores the BED's sequence names (REV-F10 B2, PRIMER-BED-NO-STRAND-WRONG-TRIM).
    case bamTrim
    /// Viral Recon, which also needs every sequence to be MN908947.3 or a name its staging renames to MN908947.3.
    case viralRecon
}

/// Why a reader cannot use a primer scheme. ``words`` is the line a picker shows under "Why isn't my scheme listed?".
public enum PrimerSchemeRefusal: Sendable, Equatable {
    /// The scheme's BED cannot be read, or the downsampler's reader refuses it, in the reader's own words.
    case unreadable(String)
    /// The scheme covers these sequences, in order: the reference's contigs, or the BED's column 1 names.
    case severalSequences([String])
    /// A primer line has no strand in column 6 and its name ends in no direction. `line` counts from 1.
    case primerWithoutDirection(primer: String, line: Int)
    /// The primers sit on a consensus sequence the scheme's designer drew, such as varVAMP's `ambiguous_consensus`.
    case consensusSequence(String)
    /// The primers sit on this sequence, which is not Viral Recon's reference.
    case otherGenome(String)

    /// One sentence on why the scheme cannot be used, about the scheme as "It".
    public var words: String {
        let reference = ViralReconReferenceCatalog.canonicalAccession
        switch self {
        case .unreadable(let detail):
            return detail
        case .severalSequences(let names):
            return "It covers \(names.count) sequences."
        case .primerWithoutDirection(let primer, let line):
            return "Its primer \(primer) on line \(line) has no strand, and its name ends in no direction such as _LEFT."
        case .consensusSequence:
            return "It is drawn on a consensus sequence, not \(reference)."
        case .otherGenome(let name):
            return "Its primers sit on \(name), not \(reference)."
        }
    }
}

/// Whether one reader can use one primer scheme, and why not.
public struct PrimerSchemeCapability: Sendable, Equatable {
    public let consumer: PrimerSchemeConsumer
    /// Nil when the reader can use the scheme.
    public let refusal: PrimerSchemeRefusal?

    public init(consumer: PrimerSchemeConsumer, refusal: PrimerSchemeRefusal?) {
        self.consumer = consumer
        self.refusal = refusal
    }

    public var isUsable: Bool { refusal == nil }

    /// ``PrimerSchemeRefusal/words``, nil when the reader can use the scheme.
    public var reason: String? { refusal?.words }
}

/// The one decision of which readers can use a primer scheme (claude/CHAIR.md Q2). Every scheme picker and
/// `workflow run nf-core/viralrecon` ask it, so a picker never lists a scheme its run then refuses. It stores nothing in
/// the manifest.
///
/// The sequences of a scheme are the contigs its manifest names, else the names in its BED's column 1, else its
/// canonical accession, as ``PrimerSchemeResolver`` reads them. Several sequences are refused when either the manifest or
/// the BED names more than one, as the resolver refuses them. A call reads the BED, and for the downsampler the reference
/// too, so a picker calls ``capabilities(of:for:)`` or ``builtInCapabilities(for:)``, which run off the main actor.
public enum PrimerSchemeCapabilities {
    /// A scheme and whether one reader can use it.
    public struct Entry: Sendable {
        public let scheme: PrimerSchemeBundle
        public let capability: PrimerSchemeCapability
    }

    /// The names Viral Recon's staging puts in column 1 as MN908947.3: MN908947.3 and its declared equivalents
    /// (``ViralReconReferenceCatalog/equivalentAccessions``), compared as ``PrimerSchemeResolver/accessionsMatch(_:_:)``
    /// compares them. NC_045512.2 is the RefSeq record of the same 29,903 bases.
    public static var viralReconSequenceNames: [String] {
        [ViralReconReferenceCatalog.canonicalAccession] + ViralReconReferenceCatalog.equivalentAccessions.sorted()
    }

    /// Whether `consumer` can use the scheme `bundle`, from its manifest, its BED and, for the downsampler, its
    /// reference. Reads files, so call it off the main actor.
    public static func capability(of bundle: PrimerSchemeBundle, for consumer: PrimerSchemeConsumer) -> PrimerSchemeCapability {
        capability(of: bundle.manifest, bedURL: bundle.bedURL, referenceURL: bundle.referenceURL, for: consumer)
    }

    /// Whether `consumer` can use the scheme of `manifest`. With no `bedURL` only the manifest is read, so the call does
    /// no I/O and the BED's checks are left to the run. The downsampler needs the BED and refuses without it.
    public static func capability(
        of manifest: PrimerSchemeManifest,
        bedURL: URL?,
        referenceURL: URL? = nil,
        for consumer: PrimerSchemeConsumer
    ) -> PrimerSchemeCapability {
        let bed = bedURL.map(BEDFacts.init(url:))
        if let unreadable = bed?.unreadable { return PrimerSchemeCapability(consumer: consumer, refusal: unreadable) }
        let contigs = manifest.referenceFasta?.contigs.map(\.name) ?? []
        let bedNames = bed?.sequences ?? []
        let named = !contigs.isEmpty ? contigs : !bedNames.isEmpty ? bedNames : [manifest.canonicalAccession]
        let several = Set(contigs).count > 1 ? contigs : bedNames.count > 1 ? bedNames : []
        return PrimerSchemeCapability(
            consumer: consumer,
            refusal: refusal(for: consumer, sequences: named.filter { !$0.isEmpty }, several: several, bed: bed,
                             bedURL: bedURL, referenceURL: referenceURL, viralReconTakes: stagingRenamesToReference))
    }

    /// True when Viral Recon's staging puts `name` in column 1 as MN908947.3 (``viralReconSequenceNames``).
    static func stagingRenamesToReference(_ name: String) -> Bool {
        viralReconSequenceNames.contains { PrimerSchemeResolver.accessionsMatch($0, name) }
    }

    /// Whether `consumer` can use a primer BED given alone, as `workflow run nf-core/viralrecon` gets it in `primer_bed`.
    /// Nothing renames its sequences, so Viral Recon takes only a BED on MN908947.3 itself, the name in its reference.
    public static func capability(ofBEDAt url: URL, for consumer: PrimerSchemeConsumer) -> PrimerSchemeCapability {
        let bed = BEDFacts(url: url)
        if let unreadable = bed.unreadable { return PrimerSchemeCapability(consumer: consumer, refusal: unreadable) }
        return PrimerSchemeCapability(
            consumer: consumer,
            refusal: refusal(for: consumer, sequences: bed.sequences, several: bed.sequences.count > 1 ? bed.sequences : [],
                             bed: bed, bedURL: url, referenceURL: nil,
                             viralReconTakes: { $0 == ViralReconReferenceCatalog.canonicalAccession }))
    }

    /// Each of `bundles` with whether `consumer` can use it, in the order given, worked out off the main actor.
    public static func capabilities(of bundles: [PrimerSchemeBundle], for consumer: PrimerSchemeConsumer) async -> [Entry] {
        await Task.detached(priority: .userInitiated) {
            bundles.map { Entry(scheme: $0, capability: capability(of: $0, for: consumer)) }
        }.value
    }

    /// Every built-in scheme with whether `consumer` can use it, in name order. The list is read once
    /// (``AmpliconPrimerSchemeResolver/builtInSchemes()``) and each reader's answers are worked out once, off the main
    /// actor, since the built-in folder does not change while LGE runs.
    public static func builtInCapabilities(for consumer: PrimerSchemeConsumer) async -> [Entry] {
        await Task.detached(priority: .userInitiated) {
            switch consumer {
            case .downsample: return builtInDownsample
            case .bamTrim: return builtInBAMTrim
            case .viralRecon: return builtInViralRecon
            }
        }.value
    }

    private static let builtInDownsample = builtIn(for: .downsample)
    private static let builtInBAMTrim = builtIn(for: .bamTrim)
    private static let builtInViralRecon = builtIn(for: .viralRecon)

    private static func builtIn(for consumer: PrimerSchemeConsumer) -> [Entry] {
        AmpliconPrimerSchemeResolver.builtInSchemes().map { Entry(scheme: $0, capability: capability(of: $0, for: consumer)) }
    }

    private static func refusal(
        for consumer: PrimerSchemeConsumer,
        sequences: [String],
        several: [String],
        bed: BEDFacts?,
        bedURL: URL?,
        referenceURL: URL?,
        viralReconTakes: (String) -> Bool
    ) -> PrimerSchemeRefusal? {
        switch consumer {
        case .downsample:
            guard let bedURL, let bed else { return .unreadable("No primer BED was given.") }
            return downsampleRefusal(bedURL: bedURL, text: bed.text, referenceURL: referenceURL)
        case .bamTrim:
            if !several.isEmpty { return .severalSequences(several) }
            return bed?.undirected.map { .primerWithoutDirection(primer: $0.name, line: $0.line) }
        case .viralRecon:
            if !several.isEmpty { return .severalSequences(several) }
            if sequences.isEmpty { return .unreadable("Its primer BED names no primer.") }
            if let other = sequences.first(where: { !viralReconTakes($0) }) {
                return other.range(of: "consensus", options: .caseInsensitive) != nil
                    ? .consensusSequence(other) : .otherGenome(other)
            }
            return bed?.undirected.map { .primerWithoutDirection(primer: $0.name, line: $0.line) }
        }
    }

    /// The downsampler's reader on the BED, against the reference when there is one. Without one the reader still
    /// checks the BED, and the run checks the reference the person gives.
    private static func downsampleRefusal(bedURL: URL, text: String, referenceURL: URL?) -> PrimerSchemeRefusal? {
        let name = "\(bedURL.deletingLastPathComponent().lastPathComponent)/\(bedURL.lastPathComponent)"
        do {
            if let referenceURL {
                _ = try AmpliconPrimerScheme.load(bed: bedURL, reference: referenceURL, bedName: name)
            } else {
                _ = try AmpliconPrimerScheme(bedText: text, fileName: name)
            }
            return nil
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    /// What one read of a BED gives every check: its text, its column 1 names and its primers with no direction.
    private struct BEDFacts {
        let text: String
        let sequences: [String]
        let undirected: (name: String, line: Int)?
        let unreadable: PrimerSchemeRefusal?

        init(url: URL) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                self.text = ""
                sequences = []
                undirected = nil
                unreadable = .unreadable("\(url.lastPathComponent) could not be read as text.")
                return
            }
            self.text = text
            sequences = PrimerSchemeResolver.primerSequenceNames(in: text)
            undirected = PrimerSchemeResolver.strandlessPrimerLines(in: text).undirected.first
            unreadable = nil
        }
    }
}
