//
//  AudioConverter.swift
//  Audio Tag
//
//  Created by Dawson Pham on 6/24/25.
//

import Foundation
import ffmpegkit

struct AudioConverter {

    func robustM4AToMP3(
        input: URL,
        output: URL,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let cmd = """
        -y -i '\(input.path)' -map 0:a -map 0:v? \
        -codec:a libmp3lame -q:a 2 \
        -c:v copy \
        -disposition:v attached_pic \
        -id3v2_version 3 \
        '\(output.path)'
        """
        FFmpegKit.executeAsync(cmd) { session in
            guard let session = session,
                  session.getReturnCode()?.isValueSuccess() == true
            else {
                let logs = session?.getAllLogsAsString() ?? "conversion failed"
                DispatchQueue.main.async {
                    completion(.failure(NSError(
                        domain: "FFmpegKit",
                        code: Int(session?.getReturnCode()?.getValue() ?? -1),
                        userInfo: [NSLocalizedDescriptionKey: logs]
                    )))
                }
                return
            }
            DispatchQueue.main.async {
                completion(.success(()))
            }
        }
    }

    // Converts any audio file (WAV and MP3) → M4A (AAC 192 kbps), keeping the cover art.
    func toM4A(
        input: URL,
        output: URL,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        // Without the explicit maps and stream copy, FFmpeg tries to re-encode an MP3's cover image as
        // video and the conversion fails.
        let cmd = """
        -y -i '\(input.path)' -map 0:a -map 0:v? \
        -codec:a aac -b:a 192k \
        -c:v copy -disposition:v attached_pic \
        '\(output.path)'
        """
        FFmpegKit.executeAsync(cmd) { session in
            guard let session = session else {
                return completion(.failure(NSError(domain: "FFmpegKit", code: -1)))
            }
            if session.getReturnCode()?.isValueSuccess() == true {
                completion(.success(()))
            } else {
                let logs = session.getAllLogsAsString() ?? ""
                let code = Int(session.getReturnCode()?.getValue() ?? -1)
                let err  = NSError(
                    domain: "FFmpegKit",
                    code: code,
                    userInfo: [NSLocalizedDescriptionKey: logs]
                )
                completion(.failure(err))
            }
        }
    }

    // In-place metadata tagging for M4A
    func tagM4A(
        file: URL,
        title: String?,
        artist: String?,
        album: String?,
        year: String?,
        albumArtist: String?,
        trackNumber: String?,
        genre: String?,
        coverArt: URL?,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        var args = ["-y", "-i", file.path]
        if let cover = coverArt {
            args += ["-i", cover.path, "-map", "0", "-map", "1"]
        }
        if let t = title       { args += ["-metadata", "title=\(t)"] }
        if let a = artist      { args += ["-metadata", "artist=\(a)"] }
        if let al = album      { args += ["-metadata", "album=\(al)"] }
        if let y = year        { args += ["-metadata", "date=\(y)"] }
        if let aa = albumArtist{ args += ["-metadata", "album_artist=\(aa)"] }
        if let tn = trackNumber{ args += ["-metadata", "track=\(tn)"] }
        if let g = genre       { args += ["-metadata", "genre=\(g)"] }

        args += ["-c", "copy"]
        let tmp = file.deletingPathExtension()
                   .appendingPathExtension("tmp.m4a")
        args += [tmp.path]

        let cmd = args.map { "\"\($0)\"" }.joined(separator: " ")
        FFmpegKit.executeAsync(cmd) { session in
            guard let s = session, s.getReturnCode()?.isValueSuccess() == true else {
                try? FileManager.default.removeItem(at: tmp)
                let log = session?.getAllLogsAsString() ?? "unknown"
                return completion(.failure(NSError(
                    domain: "FFmpegKit", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: log]
                )))
            }
            do {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: tmp)
                completion(.success(()))
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                completion(.failure(error))
            }
        }
    }

    // In-place metadata tagging for WAV (RIFF INFO tags)
    func tagWAV(
        file: URL,
        title: String?,
        artist: String?,
        album: String?,
        year: String?,
        albumArtist: String?,
        trackNumber: String?,
        genre: String?,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        var args = ["-y", "-i", file.path]
        if let t = title       { args += ["-metadata", "title=\(t)"] }
        if let a = artist      { args += ["-metadata", "artist=\(a)"] }
        if let al = album      { args += ["-metadata", "album=\(al)"] }
        if let y = year        { args += ["-metadata", "date=\(y)"] }
        if let tn = trackNumber{ args += ["-metadata", "track=\(tn)"] }
        if let g = genre       { args += ["-metadata", "genre=\(g)"] }

        args += ["-c", "copy"]
        let tmp = file.deletingPathExtension()
                   .appendingPathExtension("tmp.wav")
        args += [tmp.path]

        let cmd = args.map { "\"\($0)\"" }.joined(separator: " ")
        FFmpegKit.executeAsync(cmd) { session in
            guard let s = session, s.getReturnCode()?.isValueSuccess() == true else {
                try? FileManager.default.removeItem(at: tmp)
                let log = session?.getAllLogsAsString() ?? "unknown"
                return completion(.failure(NSError(
                    domain: "FFmpegKit", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: log]
                )))
            }
            do {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: tmp)
                completion(.success(()))
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                completion(.failure(error))
            }
        }
    }
}
