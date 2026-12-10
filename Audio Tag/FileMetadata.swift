//
//  FileMetadata.swift
//  Audio Tag
//
//  The file list's row model and small helpers shared by the views.
//

import AppKit

struct FileMetadata: Identifiable, Hashable {
    let url: URL
    var title:        String = ""
    var artist:       String = ""
    var album:        String = ""
    var albumArtist:  String = ""
    var track:        String = ""
    var genre:        String = ""
    var yearRecorded: String = ""
    var comment:      String = ""
    var artwork:      NSImage? = nil
    var artworkURL:   URL?     = nil
    var artworkData:  Data?    = nil
    var artworkMime:  String?  = nil
    /// Set by Clear Tags so the next apply removes embedded artwork (a nil `artwork` alone may just mean "not loaded yet").
    var artworkCleared: Bool   = false
    /// Set when new artwork is picked or pasted and not yet written to the file.
    var artworkChanged: Bool   = false
    /// Bumped on every artwork edit (pick, paste, clear, batch), so a slow artwork read started
    /// before the edit can tell its result is stale.
    var artworkVersion: Int    = 0
    /// Text tags as last read from or written to the file; nil if unknown.
    var savedValues:  TagValues? = nil

    var tagValues: TagValues {
        get {
            TagValues(title: title, artist: artist, album: album, albumArtist: albumArtist,
                      track: track, genre: genre, yearRecorded: yearRecorded, comment: comment)
        }
        set {
            title = newValue.title; artist = newValue.artist; album = newValue.album
            albumArtist = newValue.albumArtist; track = newValue.track; genre = newValue.genre
            yearRecorded = newValue.yearRecorded; comment = newValue.comment
        }
    }
    /// True when the editor shows something the file doesn't have yet; Apply Tags is disabled otherwise.
    var hasUnsavedChanges: Bool { savedValues != tagValues || artworkChanged || artworkCleared }

    var dateCreated:  Date?    = nil
    var dateModified: Date?    = nil

    var sortableDateCreated: Date { dateCreated ?? .distantPast }
    var sortableDateModified: Date { dateModified ?? .distantPast }

    var id: URL { url }
}

struct TagValues: Hashable {
    var title = "", artist = "", album = "", albumArtist = "", track = "", genre = "", yearRecorded = "", comment = ""

    /// The editable fields, in display order (drives both editors).
    static let fields: [(label: String, keyPath: WritableKeyPath<TagValues, String>)] = [
        ("Title", \.title), ("Artist", \.artist), ("Album", \.album), ("Album Artist", \.albumArtist),
        ("Track", \.track), ("Genre", \.genre), ("Year", \.yearRecorded), ("Comment", \.comment),
    ]
}

extension NSImage {
    func toJPEGData(compression: CGFloat = 0.95) -> Data? {
        guard let tiff = self.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: compression])
    }
}

/// MIME type for image bytes we embed: PNG if it has the PNG signature, otherwise JPEG.
func imageMime(_ data: Data) -> String {
    data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
}

/// Writes artwork bytes to a uniquely named temp file (FFmpeg needs a file path to embed cover art).
func writeTempArtwork(_ data: Data) -> URL? {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(imageMime(data) == "image/png" ? "png" : "jpg")
    return (try? data.write(to: url)) == nil ? nil : url
}

struct TagWriteError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
