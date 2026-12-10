//
//  TagLib.swift
//  Audio Tag
//
//  Created by Dawson Pham on 7/11/25.
//

import Foundation

/// Reads and writes tags for MP3, M4A and WAV through the TagLib wrapper.
enum Tagger {
    /// Reads all tags. Track/year are 0 when absent.
    static func read(_ url: URL) -> AudioTags {
        url.path.withCString { url.pathExtension.lowercased() == "mp3" ? TLReadAllTags($0) : TLReadTags($0) }
    }

    /// The embedded front cover (or first picture), if any.
    static func artwork(_ url: URL) -> Data? {
        url.path.withCString { TLReadArtwork($0) }
    }

    /// Writes ID3v2.3 tags to an MP3, in place.
    ///
    /// - Text fields: `nil` leaves the field unchanged, `""` clears it.
    /// - `track` / `year`: `nil` leaves unchanged, `0` clears.
    /// - Artwork: non-empty `coverData` replaces it; otherwise `clearArtwork` removes it;
    ///   otherwise it is left unchanged.
    static func writeMP3(
        path: String,
        title: String?,
        artist: String?,
        album: String?,
        albumArtist: String?,
        track: Int?,
        year: Int?,
        genre: String?,
        comment: String?,
        coverData: Data? = nil,
        coverMime: String? = nil,
        clearArtwork: Bool = false
    ) -> Bool {
        // Out-of-range numbers leave the field unchanged instead of writing a clamped value.
        let trackValue = track.flatMap { Int32(exactly: $0) } ?? -1
        let yearValue  = year.flatMap { Int32(exactly: $0) } ?? -1
        return withCStrings([title, artist, album, albumArtist, genre, comment]) { c in
            withCover(coverData, coverMime) { bytes, count, mime in
                TLTagMP3(path, c[0], c[1], c[2], c[3], trackValue, c[4], yearValue, c[5],
                         bytes, Int32(count), mime, clearArtwork)
            }
        }
    }

    /// Writes tags to an M4A or WAV file. Text fields (track and year as typed, e.g. "3/12", "2024"):
    /// `nil` leaves the field unchanged, `""` clears it. Artwork rules as in `writeMP3`.
    ///
    /// The tags are written to a copy next to the file, which then replaces the original. The swap creates
    /// a new file, which is what makes Spotify's Local Files pick up the change at once.
    static func writeReplacing(
        _ url: URL,
        title: String?,
        artist: String?,
        album: String?,
        albumArtist: String?,
        track: String?,
        year: String?,
        genre: String?,
        comment: String?,
        coverData: Data? = nil,
        coverMime: String? = nil,
        clearArtwork: Bool = false
    ) throws {
        // Unique name, so two saves of the same file can't clobber each other's copy.
        let tmp = url.deletingPathExtension()
            .appendingPathExtension("\(UUID().uuidString.prefix(8)).tmp.\(url.pathExtension)")
        // Rewriting can need a full copy of the file; don't start without room for it (a full disk can
        // truncate the copy without TagLib reporting an error).
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .volumeAvailableCapacityForImportantUsageKey])
        if let free = values.volumeAvailableCapacityForImportantUsage, let size = values.fileSize,
           free < Int64(size) + 50_000_000 {
            throw TagWriteError("Not enough free disk space to save \(url.lastPathComponent).")
        }
        try FileManager.default.copyItem(at: url, to: tmp)  // a clone on APFS: instant, no extra space
        do {
            let ok = withCStrings([title, artist, album, albumArtist, track, genre, year, comment]) { c in
                withCover(coverData, coverMime) { bytes, count, mime in
                    TLWriteTags(tmp.path, c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7],
                                bytes, Int32(count), mime, clearArtwork)
                }
            }
            guard ok else { throw TagWriteError("Couldn't write the tags to \(url.lastPathComponent).") }
            // Only swap in a copy that still parses with the same audio length (e.g. a full disk can leave
            // it truncated without TagLib reporting an error).
            let length = url.path.withCString { TLAudioLengthMs($0) }
            guard length >= 0, tmp.path.withCString({ TLAudioLengthMs($0) }) == length else {
                throw TagWriteError("Writing the tags to \(url.lastPathComponent) failed; the file was not changed.")
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    // MARK: - C bridging

    /// Calls `body` with C copies of `strings` (nil stays NULL), valid for the whole call.
    private static func withCStrings<R>(_ strings: [String?], _ body: ([UnsafeMutablePointer<CChar>?]) -> R) -> R {
        let c = strings.map { $0.flatMap { strdup($0) } }
        defer { c.forEach { free($0) } }
        return body(c)
    }

    /// Calls `body` with the cover bytes, their count and MIME type, or (nil, 0, nil) when there is no cover.
    private static func withCover<R>(_ data: Data?, _ mime: String?,
                                     _ body: (UnsafeRawPointer?, Int, String?) -> R) -> R {
        guard let data, !data.isEmpty else { return body(nil, 0, nil) }
        // New artwork always needs a MIME type, or the wrapper would skip it (and with clearArtwork, delete instead).
        let mime = mime ?? "image/jpeg"
        return data.withUnsafeBytes { body($0.baseAddress, $0.count, mime) }
    }
}
