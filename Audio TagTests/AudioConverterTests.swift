//
//  AudioConverterTests.swift
//  Audio TagTests
//
//  Runs the real FFmpegKit conversions on generated files.
//

import Foundation
import Testing
@testable import Audio_Tag

struct AudioConverterTests {

    @Test func convertsWAVToM4AAndMP3() async throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let wav = try TestFiles.wav(in: dir)

        let m4a = dir.appendingPathComponent("It's a song.m4a")
        try await AudioConverter.toM4A(input: wav, output: m4a)
        #expect(FileManager.default.fileExists(atPath: m4a.path))

        let mp3 = dir.appendingPathComponent("It's a song.mp3")
        try await AudioConverter.toMP3(input: m4a, output: mp3)
        #expect(FileManager.default.fileExists(atPath: mp3.path))
    }

    @Test func failureReportsAnError() async throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        await #expect(throws: (any Error).self) {
            try await AudioConverter.toMP3(input: dir.appendingPathComponent("missing.wav"),
                                           output: dir.appendingPathComponent("out.mp3"))
        }
    }
}
