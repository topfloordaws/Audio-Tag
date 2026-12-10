//
//  TaggerTests.swift
//  Audio TagTests
//
//  Round-trip tests for tag writing through the TagLib wrapper (MP3, M4A, WAV).
//

import Foundation
import AVFoundation
import Testing
@testable import Audio_Tag

struct TaggerTests {

    // MARK: - MP3

    private func writeAllMP3Fields(_ url: URL) -> Bool {
        Tagger.writeMP3(
            path: url.path, title: "Title", artist: "Artist", album: "Album", albumArtist: "Album Artist",
            track: 7, year: 2024, genre: "Rock", comment: "Comment",
            coverData: TestFiles.png, coverMime: "image/png"
        )
    }

    @Test func mp3WritesAndReadsAllFields() throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try TestFiles.mp3(in: dir)

        #expect(writeAllMP3Fields(url))
        let tags = Tagger.read(url)
        #expect(tags.title == "Title")
        #expect(tags.artist == "Artist")
        #expect(tags.album == "Album")
        #expect(tags.albumArtist == "Album Artist")
        #expect(tags.track == 7)
        #expect(tags.year == 2024)
        #expect(tags.genre == "Rock")
        #expect(tags.comment == "Comment")
        #expect(Tagger.artwork(url) == TestFiles.png)
    }

    @Test func mp3EmptyValuesClearEverything() throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try TestFiles.mp3(in: dir)
        #expect(writeAllMP3Fields(url))

        // What Clear Tags sends: empty strings, zeros, and the clear-artwork flag.
        #expect(Tagger.writeMP3(
            path: url.path, title: "", artist: "", album: "", albumArtist: "",
            track: 0, year: 0, genre: "", comment: "", clearArtwork: true
        ))
        let tags = Tagger.read(url)
        let texts = [tags.title, tags.artist, tags.album, tags.albumArtist, tags.genre, tags.comment]
        #expect(texts == Array(repeating: "", count: 6))
        #expect(tags.track == 0)
        #expect(tags.year == 0)
        #expect(Tagger.artwork(url) == nil)
    }

    @Test func mp3BlankingOneFieldClearsOnlyThatField() throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try TestFiles.mp3(in: dir)
        #expect(writeAllMP3Fields(url))

        #expect(Tagger.writeMP3(
            path: url.path, title: "", artist: nil, album: nil, albumArtist: nil,
            track: nil, year: nil, genre: nil, comment: nil
        ))
        let tags = Tagger.read(url)
        #expect(tags.title == "")
        #expect(tags.artist == "Artist")
        #expect(tags.track == 7)
        #expect(tags.year == 2024)
        #expect(Tagger.artwork(url) != nil)
    }

    // MARK: - M4A and WAV

    private let quotedTitle = "Don't \"Quote\" Me"

    private func writeAllFields(_ url: URL, cover: Data? = TestFiles.png) throws {
        try Tagger.writeReplacing(url, title: quotedTitle, artist: "Artist", album: "Album",
                                  albumArtist: "Album Artist", track: "3/12", year: "2024", genre: "Rock",
                                  comment: "Comment", coverData: cover, coverMime: "image/png")
    }

    /// Writes every field + artwork, reads them back, then clears everything.
    private func roundTrip(_ url: URL) throws {
        try writeAllFields(url)
        var tags = Tagger.read(url)
        #expect(tags.title == quotedTitle)
        #expect(tags.artist == "Artist")
        #expect(tags.album == "Album")
        #expect(tags.albumArtist == "Album Artist")
        #expect(tags.track == 3)
        #expect(tags.year == 2024)
        #expect(tags.genre == "Rock")
        #expect(tags.comment == "Comment")
        #expect(Tagger.artwork(url) == TestFiles.png)

        // nil leaves a field alone.
        try Tagger.writeReplacing(url, title: "New", artist: nil, album: nil, albumArtist: nil,
                                  track: nil, year: nil, genre: nil, comment: nil)
        tags = Tagger.read(url)
        #expect(tags.title == "New")
        #expect(tags.artist == "Artist")
        #expect(tags.track == 3)
        #expect(Tagger.artwork(url) == TestFiles.png)

        // Blank fields clear (this used to be impossible for M4A/WAV), and artwork can be removed.
        try Tagger.writeReplacing(url, title: "", artist: "", album: "", albumArtist: "", track: "", year: "",
                                  genre: "", comment: "", clearArtwork: true)
        tags = Tagger.read(url)
        let texts = [tags.title, tags.artist, tags.album, tags.albumArtist, tags.genre, tags.comment]
        #expect(texts == Array(repeating: "", count: 6))
        #expect(tags.track == 0)
        #expect(tags.year == 0)
        #expect(Tagger.artwork(url) == nil)

        // The temp copy was swapped in, not left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            .filter { $0.contains(".tmp.") }
        #expect(leftovers.isEmpty)
    }

    @Test func m4aWritesReadsAndClearsAllFields() async throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try await TestFiles.m4a(in: dir)
        try roundTrip(url)

        // Other apps (AVFoundation, which Apple Music and Finder use) see TagLib's M4A tags and cover too.
        try writeAllFields(url)
        let common = try await AVURLAsset(url: url).load(.commonMetadata)
        let title = try await common.first { $0.commonKey == .commonKeyTitle }?.load(.stringValue)
        #expect(title == quotedTitle)
        #expect(common.contains { $0.commonKey == .commonKeyArtwork })
    }

    @Test func wavWritesReadsAndClearsAllFields() throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try roundTrip(try TestFiles.wav(in: dir))
    }

    @Test func writeReplacingCreatesANewFile() throws {
        // A new file (new inode) is what makes Spotify's Local Files notice the change.
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = try TestFiles.wav(in: dir)
        func inode() throws -> Int { try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as! Int }
        let before = try inode()
        try writeAllFields(url, cover: nil)
        let after = try inode()
        #expect(after != before)
    }

    /// A file TagLib can't parse is rejected and left untouched. (The length check that guards against a
    /// truncated copy can't easily be triggered in a test.)
    @Test func unreadableFileIsLeftAlone() throws {
        let dir = try TestFiles.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("not audio.m4a")
        let junk = Data("this is not an M4A file".utf8)
        try junk.write(to: url)
        #expect(throws: (any Error).self) { try writeAllFields(url) }
        #expect(try Data(contentsOf: url) == junk)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".tmp.") }
        #expect(leftovers.isEmpty)
    }
}
