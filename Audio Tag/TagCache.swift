//
//  TagCache.swift
//  Audio Tag
//
//  Remembers each file's tags between launches so reopening a folder only re-reads
//  files that changed since the last index.
//

import Foundation

/// On-disk cache of tag values, keyed by file path.
///
/// An entry is reused only while the file's stamp (modification date, size, status-change time
/// and file ID) matches what was recorded. The status-change time (ctime) is the key part: the
/// system updates it on every write and apps cannot set it back, so even editors that restore the
/// old modification date (e.g. Mp3tag's "preserve file modification time") are detected, as are
/// iCloud syncs. The file ID catches files replaced by a new one (save-to-temp-and-swap).
///
/// Only used on volumes that keep reliable ctimes and file IDs (see `canCache`).
struct TagCache {
    /// Resource keys a `Stamp` is built from; prefetch these when listing a folder.
    static let stampKeys: [URLResourceKey] = [
        .contentModificationDateKey, .attributeModificationDateKey, .fileSizeKey, .fileIdentifierKey,
    ]

    struct Stamp: Equatable {
        var modified: Double  // timeIntervalSinceReferenceDate; Doubles round-trip exactly through JSON
        var changed: Double
        var size: Int
        var fileID: UInt64

        init?(_ values: URLResourceValues?) {
            guard let modified = values?.contentModificationDate,
                  let changed = values?.attributeModificationDate,
                  let size = values?.fileSize,
                  let fileID = values?.fileIdentifier
            else { return nil }
            self.modified = modified.timeIntervalSinceReferenceDate
            self.changed = changed.timeIntervalSinceReferenceDate
            self.size = size
            self.fileID = fileID
        }
    }

    /// True for local Mac file systems (APFS, HFS+, including iCloud Drive), which keep a real
    /// status-change time and stable file IDs. Others (exFAT/FAT USB drives and SD cards, SMB/NFS
    /// shares, ...) may not, so changed files could look unchanged: those folders are never cached.
    static func canCache(_ folder: URL) -> Bool {
        let values = try? folder.resourceValues(forKeys: [.volumeTypeNameKey, .volumeIsLocalKey])
        guard values?.volumeIsLocal == true, let type = values?.volumeTypeName?.lowercased() else { return false }
        return type == "apfs" || type == "hfs"
    }

    private struct Entry: Codable {
        var modified: Double
        var changed: Double
        var size: Int
        var fileID: UInt64
        var title, artist, album, albumArtist, track, genre, yearRecorded, comment: String
    }

    private struct Stored: Codable {
        var version: Int
        var entries: [String: Entry]
    }

    /// Bump whenever the way tags are read changes, so caches written by older builds are discarded.
    private static let version = 4

    private var entries: [String: Entry] = [:]
    var count: Int { entries.count }

    private static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Audio Tag", isDirectory: true)
            .appendingPathComponent("TagCache.json")
    }

    private static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    /// Loads the cache from disk. A missing, unreadable, or outdated cache gives an empty one.
    static func load() -> TagCache {
        var cache = TagCache()
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == version
        else { return cache }
        cache.entries = stored.entries
        return cache
    }

    func save() {
        guard let url = Self.fileURL,
              let data = try? JSONEncoder().encode(Stored(version: Self.version, entries: entries))
        else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// The cached tags for `url`, or nil if the file is new or has changed since it was cached.
    func lookup(_ url: URL, stamp: Stamp) -> FileMetadata? {
        guard let e = entries[Self.key(url)],
              e.modified == stamp.modified, e.changed == stamp.changed,
              e.size == stamp.size, e.fileID == stamp.fileID
        else { return nil }
        var item = FileMetadata(url: url)
        item.title = e.title
        item.artist = e.artist
        item.album = e.album
        item.albumArtist = e.albumArtist
        item.track = e.track
        item.genre = e.genre
        item.yearRecorded = e.yearRecorded
        item.comment = e.comment
        item.savedValues = item.tagValues  // matches what's on disk, so not "unsaved"
        return item
    }

    /// Records tags read from disk. `stamp` must be taken before the read, so a file that changes
    /// mid-read is stored with its old stamp and gets read again next time.
    mutating func store(_ item: FileMetadata, stamp: Stamp) {
        entries[Self.key(item.url)] = Entry(
            modified: stamp.modified, changed: stamp.changed, size: stamp.size, fileID: stamp.fileID,
            title: item.title, artist: item.artist, album: item.album, albumArtist: item.albumArtist,
            track: item.track, genre: item.genre, yearRecorded: item.yearRecorded, comment: item.comment
        )
    }

    /// Drops entries for files that used to be directly in `folder` but no longer are
    /// (deleted, renamed, or moved), so the cache doesn't grow forever.
    mutating func prune(folder: URL, keeping urls: [URL]) {
        let folderPath = Self.key(folder)
        let present = Set(urls.map(Self.key))
        entries = entries.filter { path, _ in
            (path as NSString).deletingLastPathComponent != folderPath || present.contains(path)
        }
    }
}
