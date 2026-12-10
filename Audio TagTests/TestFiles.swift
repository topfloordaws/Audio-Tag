//
//  TestFiles.swift
//  Audio TagTests
//
//  Generated audio fixtures in a temp folder whose name contains an apostrophe and spaces.
//

import Foundation
@testable import Audio_Tag

enum TestFiles {
    /// A fresh folder; delete it when done.
    static func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Don't Stop \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 0.5 s of 16-bit mono silence as a WAV file.
    static func wav(in dir: URL, name: String = "It's a song") throws -> URL {
        let samples = 22_050, bytes = samples * 2
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(44_100); u32(88_200); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes); d.append(Data(count: bytes))
        let url = dir.appendingPathComponent(name).appendingPathExtension("wav")
        try d.write(to: url)
        return url
    }

    /// A short M4A (converted from a generated WAV with FFmpegKit).
    static func m4a(in dir: URL) async throws -> URL {
        let wav = try wav(in: dir, name: "source")
        let url = dir.appendingPathComponent("It's a song.m4a")
        try await AudioConverter.toM4A(input: wav, output: url)
        try FileManager.default.removeItem(at: wav)
        return url
    }

    /// A tiny but valid MP3: 20 silent MPEG-1 Layer III frames (128 kbps, 44.1 kHz, 417 bytes each).
    static func mp3(in dir: URL) throws -> URL {
        var frame = Data([0xFF, 0xFB, 0x90, 0x64])
        frame.append(Data(count: 417 - 4))
        var data = Data()
        for _ in 0..<20 { data.append(frame) }
        let url = dir.appendingPathComponent("It's a song.mp3")
        try data.write(to: url)
        return url
    }

    /// An 8-byte PNG signature plus filler: enough for the taggers, which store the bytes as-is.
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])
}
