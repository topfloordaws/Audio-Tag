//
//  AudioConverter.swift
//  Audio Tag
//
//  Created by Dawson Pham on 6/24/25.
//

import Foundation
import ffmpegkit

/// Format conversion and M4A/WAV tag writing via FFmpegKit.
enum AudioConverter {

    /// Any supported file → MP3 (LAME VBR quality 2), keeping the cover art, ID3v2.3 tags.
    static func toMP3(input: URL, output: URL) async throws {
        try await run(["-y", "-i", input.path, "-map", "0:a", "-map", "0:v?",
                       "-codec:a", "libmp3lame", "-q:a", "2",
                       "-c:v", "copy", "-disposition:v", "attached_pic",
                       "-id3v2_version", "3", output.path])
    }

    /// Any supported file → M4A (AAC 192 kbps), keeping the cover art. Without the explicit maps and
    /// stream copy, FFmpeg tries to re-encode an MP3's cover image as video and the conversion fails.
    static func toM4A(input: URL, output: URL) async throws {
        try await run(["-y", "-i", input.path, "-map", "0:a", "-map", "0:v?",
                       "-codec:a", "aac", "-b:a", "192k",
                       "-c:v", "copy", "-disposition:v", "attached_pic", output.path])
    }

    /// Rewrites an M4A's tags (nil = leave unchanged). `coverArt` replaces the cover.
    static func tagM4A(file: URL, title: String?, artist: String?, album: String?, year: String?,
                       albumArtist: String?, trackNumber: String?, genre: String?, coverArt: URL?) async throws {
        var args = ["-y", "-i", file.path]
        if let coverArt { args += ["-i", coverArt.path, "-map", "0", "-map", "1"] }
        args += metadataArgs(title: title, artist: artist, album: album, year: year,
                             albumArtist: albumArtist, trackNumber: trackNumber, genre: genre)
        args += ["-c", "copy"]
        try await rewrite(file, args: args)
    }

    /// Rewrites a WAV's RIFF INFO tags (nil = leave unchanged).
    static func tagWAV(file: URL, title: String?, artist: String?, album: String?, year: String?,
                       trackNumber: String?, genre: String?) async throws {
        var args = ["-y", "-i", file.path]
        args += metadataArgs(title: title, artist: artist, album: album, year: year,
                             albumArtist: nil, trackNumber: trackNumber, genre: genre)
        args += ["-c", "copy"]
        try await rewrite(file, args: args)
    }

    // MARK: - Helpers

    private static func metadataArgs(title: String?, artist: String?, album: String?, year: String?,
                                     albumArtist: String?, trackNumber: String?, genre: String?) -> [String] {
        let fields = [("title", title), ("artist", artist), ("album", album), ("date", year),
                      ("album_artist", albumArtist), ("track", trackNumber), ("genre", genre)]
        return fields.flatMap { key, value in value.map { ["-metadata", "\(key)=\($0)"] } ?? [] }
    }

    /// Writes FFmpeg's output to a temp file next to `file`, then swaps it over the original.
    /// The swap creates a new file, which is what makes Spotify's Local Files pick up the change at once.
    private static func rewrite(_ file: URL, args: [String]) async throws {
        // Unique name, so two saves of the same file can't clobber each other's temp file.
        let tmp = file.deletingPathExtension()
            .appendingPathExtension("\(UUID().uuidString.prefix(8)).tmp.\(file.pathExtension)")
        do {
            try await run(args + [tmp.path])
            _ = try FileManager.default.replaceItemAt(file, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    /// Runs FFmpeg with an argument list (no shell quoting, so any filename works).
    private static func run(_ args: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            FFmpegKit.execute(withArgumentsAsync: args) { session in
                if let session, ReturnCode.isSuccess(session.getReturnCode()) {
                    continuation.resume()
                } else {
                    // The full log is long; the last few lines hold the actual error.
                    let log = session?.getAllLogsAsString() ?? ""
                    let tail = log.split(separator: "\n").suffix(3).joined(separator: "\n")
                    continuation.resume(throwing: TagWriteError(tail.isEmpty ? "FFmpeg failed." : tail))
                }
            }
        }
    }
}
