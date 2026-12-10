//
//  AudioConverter.swift
//  Audio Tag
//
//  Created by Dawson Pham on 6/24/25.
//

import Foundation
import ffmpegkit

/// Format conversion via FFmpegKit (tags are written with TagLib, see TagLib.swift).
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

    // MARK: - Helpers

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
