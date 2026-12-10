//
//  AudioConverterTests.swift
//  Audio TagTests
//
//  Runs the real FFmpegKit conversions and M4A tagging on generated files.
//

import Foundation
import AVFoundation
import Testing
@testable import Audio_Tag

struct AudioConverterTests {

    /// A folder with an apostrophe and a space in its name, to catch argument-quoting bugs.
    private func makeFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Don't Stop \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 0.5 s of 16-bit mono silence as a WAV file.
    private func makeWAV(in dir: URL) throws -> URL {
        let samples = 22_050, bytes = samples * 2
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(44_100); u32(88_200); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes); d.append(Data(count: bytes))
        let url = dir.appendingPathComponent("It's a song.wav")
        try d.write(to: url)
        return url
    }

    private func commonValue(_ url: URL, _ key: AVMetadataKey) async throws -> String? {
        let items = try await AVURLAsset(url: url).load(.commonMetadata)
        return try await items.first { $0.commonKey == key }?.load(.stringValue)
    }

    @Test func convertsWAVToM4AAndMP3() async throws {
        let dir = try makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = try makeWAV(in: dir)

        let m4a = dir.appendingPathComponent("It's a song.m4a")
        try await AudioConverter.toM4A(input: wav, output: m4a)
        #expect(FileManager.default.fileExists(atPath: m4a.path))

        let mp3 = dir.appendingPathComponent("It's a song.mp3")
        try await AudioConverter.toMP3(input: m4a, output: mp3)
        #expect(FileManager.default.fileExists(atPath: mp3.path))
    }

    @Test func tagsM4AInPlaceAndCleansUpTempFile() async throws {
        let dir = try makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m4a = dir.appendingPathComponent("It's a song.m4a")
        try await AudioConverter.toM4A(input: try makeWAV(in: dir), output: m4a)

        try await AudioConverter.tagM4A(file: m4a, title: "Don't \"Quote\" Me", artist: "Artist", album: nil,
                                        year: nil, albumArtist: nil, trackNumber: nil, genre: nil, coverArt: nil)
        #expect(try await commonValue(m4a, .commonKeyTitle) == "Don't \"Quote\" Me")
        #expect(try await commonValue(m4a, .commonKeyArtist) == "Artist")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".tmp.") }
        #expect(leftovers.isEmpty)
    }

    @Test func failureReportsAnError() async throws {
        let dir = try makeFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let missing = dir.appendingPathComponent("missing.wav")
        await #expect(throws: (any Error).self) {
            try await AudioConverter.toMP3(input: missing, output: dir.appendingPathComponent("out.mp3"))
        }
    }
}
