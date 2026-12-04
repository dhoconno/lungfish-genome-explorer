// AnnotationDatabase+BundleTracks.swift - The one reader of a bundle's annotation databases, which names each track it could not read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

/// ANNOT-EXPORT-MISSING-TRACK (BIO-EXPORT-MISSING-TRACK-17). A bundle's manifest can list an annotation track whose
/// database is missing or cannot be read. Every route that writes a bundle's annotations, the GFF3 export, the sequence
/// export with annotations, the extraction to a new bundle, the drawer's table export and iVar's codon merging, opens
/// the databases through this one reader, so each knows by name the tracks it leaves out and says so.
extension AnnotationDatabase {
    /// A listed annotation track whose database is missing, lies outside the bundle or cannot be opened, so a route
    /// that writes the bundle's annotations leaves its features out.
    public struct LeftOutTrack: Sendable, Equatable, Hashable, Codable {
        /// The manifest's track id.
        public let id: String
        /// The track's name as the sidebar and the drawer show it.
        public let name: String
        /// True when the database was refused for a schema newer than this version reads, which only a newer version of
        /// Lungfish writes, so the fix is to update Lungfish and not to import again. Nil for every other reason, and
        /// absent from the JSON of runs that never wrote it.
        public let madeByNewerVersion: Bool?
        /// True for a variant track, which an extraction leaves out when its database cannot be read or its copy fails, so
        /// the words call it a variant track with variants and not an annotation track with annotations. Nil for an
        /// annotation track, and absent from the JSON of runs that never wrote it.
        public let isVariantTrack: Bool?
        /// Why the copy of this track into the new bundle failed, when its database opened and the copy then failed for a
        /// reason other than a newer schema, so the words say it could not be copied and the fix is to extract again and
        /// not to import again. Nil for every other reason, and absent from the JSON of runs that never wrote it.
        public let copyFailure: String?
        /// True when the database path leaves the bundle, such as `../shared.db`, so no route reads it and the words say it
        /// is outside the source bundle (CONVERT-IVAR-REFUSE-ESCAPING-DB-PATH). Nil otherwise, and absent from older JSON.
        public let outsideBundle: Bool?

        public init(
            id: String, name: String, madeByNewerVersion: Bool? = nil, isVariantTrack: Bool? = nil, copyFailure: String? = nil,
            outsideBundle: Bool? = nil
        ) {
            self.id = id
            self.name = name
            self.madeByNewerVersion = madeByNewerVersion
            self.isVariantTrack = isVariantTrack
            self.copyFailure = copyFailure
            self.outsideBundle = outsideBundle
        }

        /// One line for this track, in the drawer's words (`AnnotationDrawerIndexHandoff.trackNotInTableLine`).
        /// `place` names what the route wrote, such as "file", "bundle" or "table".
        public func line(notIn place: String) -> String {
            "\(name): \(reason(notIn: place)), so its \(isVariantTrack == true ? "variants" : "annotations") are not in this \(place)."
        }

        /// Why this track's database is not in what the route wrote, without the track's name, such as "its annotation
        /// database is missing or cannot be read". The record keeps it beside the name (`LeftOutWords.reasonsProvenanceKey`).
        /// `outsideBundle` is true for a track whose database path leaves the source bundle, which no route reads.
        public func reason(notIn place: String, outsideBundle: Bool = false) -> String {
            let matter = madeByNewerVersion == true
                ? "was made by a newer version of Lungfish"
                : (copyFailure.map { "could not be copied into this \(place) (\($0))" }
                    ?? (outsideBundle || self.outsideBundle == true
                        ? "is outside the source bundle and was not read" : "is missing or cannot be read"))
            return "its \(isVariantTrack == true ? "variant" : "annotation") database \(matter)"
        }

        /// This track as `convert` words it when it read several bundles, followed by the bundle it is missing from,
        /// so two bundles that each lack a track of one name stay two names. It is the form the app's batch export
        /// uses for a file, "name (file)".
        public func named(inBundle bundle: String) -> LeftOutTrack {
            LeftOutTrack(
                id: id, name: "\(name) (\(bundle))", madeByNewerVersion: madeByNewerVersion, isVariantTrack: isVariantTrack,
                copyFailure: copyFailure, outsideBundle: outsideBundle
            )
        }
    }

    /// One track a caller lists, with the database file it names, or nil when the path leaves the bundle.
    public struct ListedTrack: Sendable {
        public let id: String
        public let name: String
        public let url: URL?

        public init(id: String, name: String, url: URL?) {
            self.id = id
            self.name = name
            self.url = url
        }
    }

    /// A listed track whose database opened.
    public struct OpenedTrack: Sendable {
        public let id: String
        public let name: String
        public let url: URL
        public let database: AnnotationDatabase
    }

    /// The databases of a bundle's listed tracks: those that opened, in the manifest's order, and by name each one
    /// that could not be read.
    public struct BundleTracks: Sendable {
        public let opened: [OpenedTrack]
        public let leftOut: [LeftOutTrack]

        /// Whether the manifest lists tracks with databases and none of them could be read.
        public var noneCouldBeRead: Bool { opened.isEmpty && !leftOut.isEmpty }
    }

    /// The tracks of `manifest` that name an annotation database, in the manifest's order. A path that leaves the
    /// bundle keeps its track with no file, so the reader leaves it out by name.
    public static func listedTracks(bundleURL: URL, manifest: BundleManifest) -> [ListedTrack] {
        manifest.annotations.compactMap { track in
            guard let path = track.databasePath else { return nil }
            let url = try? BundleManifest.validatedBundleMemberURL(
                for: path, in: bundleURL, field: "annotations[\(track.id)].databasePath"
            )
            return ListedTrack(id: track.id, name: track.name, url: url)
        }
    }

    /// Opens the database of every track `manifest` lists with a database path, in the manifest's order. A missing
    /// file, a path that leaves the bundle and a file SQLite cannot open each leave the track out by name.
    public static func openBundleTracks(bundleURL: URL, manifest: BundleManifest) -> BundleTracks {
        openTracks(listedTracks(bundleURL: bundleURL, manifest: manifest))
    }

    /// Opens the database of each listed track, in order, and names each one that could not be read.
    public static func openTracks(_ listed: [ListedTrack]) -> BundleTracks {
        var opened: [OpenedTrack] = []
        var leftOut: [LeftOutTrack] = []
        for track in listed {
            guard let url = track.url, FileManager.default.fileExists(atPath: url.path) else {
                leftOut.append(LeftOutTrack(id: track.id, name: track.name, outsideBundle: track.url == nil ? true : nil))
                continue
            }
            do {
                let database = try AnnotationDatabase(url: url)
                opened.append(OpenedTrack(id: track.id, name: track.name, url: url, database: database))
            } catch {
                leftOut.append(LeftOutTrack(id: track.id, name: track.name, madeByNewerVersion: isNewerSchema(error) ? true : nil))
            }
        }
        return BundleTracks(opened: opened, leftOut: leftOut)
    }

    /// Whether `error` is the reader's refusal of a database whose `schema_version` is newer than the one it reads
    /// ("Unsupported schema_version 99; expected 4"), whether the annotation reader or the variant reader refused it. An
    /// older schema and every other reason are not.
    public static func isNewerSchema(_ error: Error) -> Bool {
        let message: String
        if case AnnotationDatabaseError.invalidSchema(let found) = error {
            message = found
        } else if case VariantDatabaseError.invalidSchema(let found) = error {
            message = found
        } else {
            return false
        }
        guard message.hasPrefix("Unsupported schema_version") else { return false }
        let numbers = message.split { !$0.isNumber }.compactMap { Int($0) }
        return numbers.count == 2 && numbers[0] > numbers[1]
    }
}

/// The words every route shows when it leaves out tracks whose databases could not be read, in the drawer's style
/// (`AnnotationDrawerIndexHandoff.swift`), so the app and `lungfish-cli` say one thing. It is nested, as the reader's
/// types are, so the module's list of public types does not move.
extension AnnotationDatabase {
    public enum LeftOutWords {
        /// The remedy, the drawer's line for a track whose database could not be read.
        public static let remedy = "Reopen the bundle, and if this repeats, import those annotations again."

        /// The record's key, an array of the left-out tracks' names in the manifest's order.
        public static let provenanceKey = "left_out_tracks"

        /// The record's second key, one reason for each name under ``provenanceKey``, in the same order, for a route that
        /// can say why (the extraction to a new bundle).
        public static let reasonsProvenanceKey = "left_out_track_reasons"

        /// The step to repeat once the remedy is done. A file, a bundle or a table that left a track out is already
        /// written and stays incomplete until the person makes it again, which the remedy alone does not say. It is
        /// "Then extract again." for a bundle and "Then export again." for anything else a route writes. A route that
        /// is a command of its own, such as `convert`, names it in `step`, so the CLI never points at a step it lacks.
        public static func again(notIn place: String, step: String? = nil) -> String {
            "Then \(step ?? (place == "bundle" ? "extract" : "export")) again."
        }

        /// The track names, joined for a sentence.
        public static func names(_ tracks: [AnnotationDatabase.LeftOutTrack]) -> String {
            tracks.map(\.name).joined(separator: ", ")
        }

        /// The sentence a completion message ends with, or nil when no track was left out. `place` names what the route
        /// wrote, such as "file", "bundle" or "table", and sets the step it ends on (``again(notIn:step:)``).
        public static func summary(
            _ tracks: [AnnotationDatabase.LeftOutTrack], notIn place: String, step: String? = nil
        ) -> String? {
            guard !tracks.isEmpty else { return nil }
            // A track whose database opened and whose copy failed needs another extraction and no import, so it has its own sentence.
            let notCopied = tracks.filter { $0.copyFailure != nil }
            var parts = kinds(tracks.filter { $0.copyFailure == nil }).map { kind -> String in
                let one = kind.tracks.count == 1
                let noun = kind.variant ? "variant" : "annotation"
                let lead = one
                    ? "1 \(noun) track is not in this \(place), because its \(noun) database \(matter(kind.newer, one, outside: kind.outside))"
                    : "\(kind.tracks.count) \(noun) tracks are not in this \(place), because their \(noun) databases \(matter(kind.newer, one, outside: kind.outside))"
                return "\(lead): \(names(kind.tracks)). \(kind.variant && !kind.newer ? variantRemedy : fix(kind.newer, outside: kind.outside))"
            }
            parts += [false, true].compactMap { variant -> String? in
                let failed = notCopied.filter { ($0.isVariantTrack == true) == variant }
                guard !failed.isEmpty else { return nil }
                let noun = variant ? "variant" : "annotation"
                let lead = failed.count == 1
                    ? "1 \(noun) track is not in this \(place), because its \(noun) database could not be copied into this \(place)"
                    : "\(failed.count) \(noun) tracks are not in this \(place), because their \(noun) databases could not be copied into this \(place)"
                return "\(lead): \(failed.map { "\($0.name) (\($0.copyFailure ?? ""))" }.joined(separator: ", "))."
            }
            // A remedy comes first and the step to repeat follows it. A copy that failed needs the step alone.
            return parts.joined(separator: " ") + " " + (notCopied.count == tracks.count ? "Extract again." : again(notIn: place, step: step))
        }

        /// The remedy for a database a newer version of Lungfish made, which only an update fixes.
        public static let updateRemedy = "Update Lungfish and open the bundle again."

        /// The remedy for a variant track whose database could not be read, which names the variants and not the annotations.
        public static let variantRemedy = "Reopen the bundle, and if this repeats, import those variants again."
        /// The remedy for a database whose path leaves the bundle, which reopening never fixes (CONVERT-IVAR-REFUSE-ESCAPING-DB-PATH).
        public static let outsideRemedy = "Import those annotations into this bundle again and remove the old track."

        /// The tracks in the kinds that need a different sentence or remedy, the annotation tracks before the variant tracks
        /// and, in each, the databases a newer version of Lungfish made after the rest. A kind with no track is left out.
        private static func kinds(
            _ tracks: [AnnotationDatabase.LeftOutTrack]
        ) -> [(tracks: [AnnotationDatabase.LeftOutTrack], newer: Bool, variant: Bool, outside: Bool)] {
            // A database outside the bundle comes after the missing ones of its kind and before a newer version's.
            [false, true].flatMap { variant in [(false, false), (false, true), (true, false)].map { (variant, $0.0, $0.1) } }
                .map { variant, newer, outside in
                    (
                        tracks: tracks.filter {
                            ($0.isVariantTrack == true) == variant && ($0.madeByNewerVersion == true) == newer
                                && ($0.outsideBundle == true) == outside
                        },
                        newer: newer, variant: variant, outside: outside
                    )
                }.filter { !$0.tracks.isEmpty }
        }

        /// What is the matter with the database of one track or of several. `outside` is a database path that leaves the
        /// bundle (CONVERT-IVAR-REFUSE-ESCAPING-DB-PATH).
        public static func matter(_ newer: Bool, _ one: Bool, outside: Bool = false) -> String {
            outside
                ? (one ? "is" : "are") + " outside the source bundle"
                : newer
                ? (one ? "was" : "were") + " made by a newer version of Lungfish"
                : (one ? "is" : "are") + " missing or cannot be read"
        }

        /// What the person does about a kind of left-out track.
        public static func fix(_ newer: Bool, outside: Bool = false) -> String {
            newer ? updateRemedy : outside ? outsideRemedy : remedy
        }

        /// `message`, then the summary when a track was left out.
        public static func message(
            _ message: String, leftOut tracks: [AnnotationDatabase.LeftOutTrack], notIn place: String, step: String? = nil
        ) -> String {
            guard let summary = summary(tracks, notIn: place, step: step) else { return message }
            let base = message.hasSuffix(".") ? message : message + "."
            return "\(base) \(summary)"
        }

        /// One standard error line per left-out track.
        public static func standardErrorLines(_ tracks: [AnnotationDatabase.LeftOutTrack], notIn place: String) -> [String] {
            tracks.map { "warning: " + $0.line(notIn: place) }
        }

        /// Writes one standard error line per left-out track.
        public static func writeStandardErrorLines(_ tracks: [AnnotationDatabase.LeftOutTrack], notIn place: String) {
            for line in standardErrorLines(tracks, notIn: place) {
                FileHandle.standardError.write(Data((line + "\n").utf8))
            }
        }

        /// The refusal when no annotation could be read and a listed database is missing or cannot be read (BIO item 6).
        /// It names the left-out tracks and claims no total, since a track whose database opened and holds no feature is
        /// not left out and is not in the count. It keeps the remedy alone, since nothing was written.
        public static func noneCouldBeRead(sourceName: String, _ tracks: [AnnotationDatabase.LeftOutTrack]) -> String {
            let parts = kinds(tracks).map { kind -> String in
                let one = kind.tracks.count == 1
                let subject = one ? "The annotation database of 1 track" : "The annotation databases of \(kind.tracks.count) tracks"
                return "\(subject) \(matter(kind.newer, one, outside: kind.outside)): \(names(kind.tracks)). \(fix(kind.newer, outside: kind.outside))"
            }
            return "No annotations could be read from \(sourceName). Nothing was written. " + parts.joined(separator: " ")
        }

        /// The not-found words of Go to Gene when some tracks were not searched. They keep the remedy alone, since
        /// nothing was written.
        public static func notSearched(_ tracks: [AnnotationDatabase.LeftOutTrack]) -> String? {
            guard !tracks.isEmpty else { return nil }
            return kinds(tracks).map { kind -> String in
                let one = kind.tracks.count == 1
                let lead = one
                    ? "1 annotation track was not searched, because its annotation database \(matter(kind.newer, one, outside: kind.outside))"
                    : "\(kind.tracks.count) annotation tracks were not searched, because their annotation databases \(matter(kind.newer, one, outside: kind.outside))"
                return "\(lead): \(names(kind.tracks)). \(fix(kind.newer, outside: kind.outside))"
            }.joined(separator: " ")
        }
    }
}
