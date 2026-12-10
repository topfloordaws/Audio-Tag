//
//  ContentView.swift
//  Audio Tag
//
//  Created by Dawson Pham on 6/24/25.
//

import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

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
    
    var dateCreatedString: String {
        guard let dateCreated else { return "" }
        return DateFormatter.localizedString(from: dateCreated, dateStyle: .short, timeStyle: .none)
    }
    var dateModifiedString: String {
        guard let dateModified else { return "" }
        return DateFormatter.localizedString(from: dateModified, dateStyle: .short, timeStyle: .none)
    }

    var id: URL { url }
}

struct TagValues: Hashable {
    var title, artist, album, albumArtist, track, genre, yearRecorded, comment: String
}

// NSImage to JPEG Data helper for artwork copying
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

struct ContentView: View {
    @State private var fileItems:           [FileMetadata] = []
    @State private var selectedIDs:         Set<URL>       = []
    @State private var status:              String         = ""
    @State private var isShowingCoverPicker                = false
    @State private var coverTargetURL:      URL?           = nil
    @State private var currentFolder:       URL?           = nil
    @State private var copiedTags: FileMetadata?           = nil
    @State private var sortOrder:           [KeyPathComparator<FileMetadata>] = []
    // for loading popup
    @State private var isLoading = false
    /// Bumped by every loadFiles call; an older load that finishes late is discarded.
    @State private var loadGeneration = 0
    /// Files with a save in progress (a second save of the same file waits for the first).
    @State private var savingURLs: Set<URL> = []
    @State private var filesLoaded = 0
    @State private var filesTotal = 0
    // for search
    @State private var searchText: String = ""
    @State private var isSearching: Bool = false
    // for output folder saving
    @State private var outputFolder: URL? = nil
    // for audio playback
    @State private var player: AVPlayer? = nil
    @State private var isPlaying: Bool = false
    @State private var duration: Double = 0     // seconds
    @State private var currentTime: Double = 0  // seconds
    @State private var isUserSeeking = false    // disables timer update during user drag
    
    // for error handling
    @State private var showingErrorAlert: Bool = false
    @State private var alertMessage: String = ""
    
    // for clear tags safety check
    @State private var showingClearTagsAlert: Bool = false
    @State private var fileToClear: FileMetadata? = nil

    /// Conversion outputs being written right now (lowercased paths: APFS is case-insensitive by default).
    @State private var pendingOutputs: Set<String> = []
    /// Bumped by every Copy Tags, so an earlier copy that finishes late doesn't replace a newer one.
    @State private var copyGeneration = 0
    
    var filteredItems: [FileMetadata] {
        if searchText.isEmpty { return fileItems }
        let q = searchText.lowercased()
        return fileItems.filter { file in
            file.url.lastPathComponent.lowercased().contains(q)
            || file.title.lowercased().contains(q)
            || file.artist.lowercased().contains(q)
            || file.album.lowercased().contains(q)
            || file.albumArtist.lowercased().contains(q)
        }
    }

    var body: some View {
        ZStack {
            // Invisible buttons to act as Native Keyboard Shortcuts for File operations
            Button("") { pickFolder() }
                .keyboardShortcut("o", modifiers: .command)
                .hidden()
            
            Button("") {
                if let folder = currentFolder { Task { await loadFiles(in: folder) } }
            }
            .keyboardShortcut("r", modifiers: .command)
            .hidden()

            HSplitView {
                // Left Pane
                ZStack {
                    Color(NSColor.windowBackgroundColor)
                        .ignoresSafeArea()
                    
                    Group {
                        if currentFolder == nil {
                            VStack {
                                Spacer()
                                Button("Browse Folder", action: pickFolder)
                                    .buttonStyle(.bordered)
                                    .controlSize(.large)
                                Spacer()
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 16) {
                                if selectedIDs.count == 1, let sel = selectedIDs.first,
                                   let file = fileItems.first(where: { $0.id == sel }) {
                                    metadataEditor(for: file)
                                } else if selectedIDs.count > 1 {
                                    BatchMetadataEditor(selected: selectedIDs, applyTags: applyBatch)
                                    // Fresh, empty batch fields for each new multi-selection.
                                    .id(selectedIDs)
                                } else {
                                    Spacer()
                                }
                                
                                Text(status).foregroundColor(.secondary)

                                if isSearching {
                                    HStack {
                                        TextField("Search...", text: $searchText)
                                            .textFieldStyle(RoundedBorderTextFieldStyle())
                                            .onSubmit { isSearching = false }
                                            .onExitCommand {
                                                isSearching = false
                                                searchText = ""
                                            }
                                        Button("Cancel") {
                                            isSearching = false
                                            searchText = ""
                                        }
                                    }
                                }
                                
                                // Centered Conversion Buttons and Output Path
                                VStack(spacing: 8) {
                                    HStack {
                                        Spacer()
                                        Button("→ MP3") { convertSelection(toExt: "mp3") }
                                        Button("→ M4A") { convertSelection(toExt: "m4a") }
                                        Button("Set Output") {
                                            let panel = NSOpenPanel()
                                            panel.canChooseFiles = false
                                            panel.canChooseDirectories = true
                                            panel.allowsMultipleSelection = false
                                            if panel.runModal() == .OK, let url = panel.url {
                                                outputFolder = url
                                            }
                                        }
                                        Spacer()
                                    }

                                    if let outputFolder = outputFolder {
                                        Text("Saving to: \(outputFolder.path)")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .frame(maxWidth: .infinity, alignment: .center)
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(NSColor.textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                    .padding(12)
                }
                .frame(width: 320) // Locked width for Xcode-style static sidebar
                
                // Right Pane
                VStack {
                    Table(filteredItems, selection: $selectedIDs, sortOrder: $sortOrder) {
                        TableColumn("Filename", value: \.url.lastPathComponent) { item in
                            Text(item.url.lastPathComponent)
                                .contextMenu {
                                    Button("Copy Tags") { copyTags(item) }
                                    Button("Paste Tags") {
                                        if let copied = copiedTags, copied.url != item.url {
                                            pasteTags(onto: item)
                                        }
                                    }
                                    .disabled(copiedTags == nil || copiedTags?.url == item.url)
                                    
                                    Button("Clear Tags") {
                                        fileToClear = item
                                        showingClearTagsAlert = true
                                    }
                                }
                        }
                            .width(min: 100, ideal: 200, max: 300)
                        TableColumn("Title",         value: \.title)
                        TableColumn("Artist",        value: \.artist)
                        TableColumn("Album",         value: \.album)
                        TableColumn("Album Artist",  value: \.albumArtist)
                        TableColumn("Track",         value: \.track)
                            .width(min: 40, ideal: 52, max: 60)
                        TableColumn("Genre",         value: \.genre)
                            .width(min: 60, ideal: 70, max: 80)
                        TableColumn("Year Recorded", value: \.yearRecorded)
                            .width(min: 60, ideal: 90, max: 140)
                        TableColumn("Date Created", value: \.sortableDateCreated) { item in
                            Text(item.dateCreatedString)
                        }
                            .width(min: 60, ideal: 80, max: 140)
                        TableColumn("Date Modified", value: \.sortableDateModified) { item in
                            Text(item.dateModifiedString)
                        }
                            .width(min: 60, ideal: 80, max: 140)

                    }
                    .onChange(of: sortOrder) { _, newValue in
                        fileItems.sort(using: newValue)
                    }
                    .onChange(of: selectedIDs) { _, newSelection in
                        // The player belongs to the selected file's editor; don't leave it playing unseen.
                        stopPlayback()
                        if newSelection.count == 1, let url = newSelection.first {
                            Task { await loadArtworkIfNeeded(for: url) }
                        }
                    }
                    .frame(minWidth: 790)
                }
                .frame(minWidth: 600, maxWidth: .infinity)
            }
            .frame(minWidth: 1000, minHeight: 500)
            .onAppear {
                NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "f" {
                        isSearching = true
                        return nil // Prevents default handling
                    }
                    if isSearching && event.keyCode == 53 { // 53 is Escape key
                        isSearching = false
                        searchText = ""
                        return nil
                    }
                    return event
                }
                NotificationCenter.default.addObserver(forName: NSNotification.Name("OpenFolderMenuAction"), object: nil, queue: .main) { _ in
                    pickFolder()
                }
                NotificationCenter.default.addObserver(forName: NSNotification.Name("RefreshFolderMenuAction"), object: nil, queue: .main) { _ in
                    if let folder = currentFolder { Task { await loadFiles(in: folder) } }
                }
                NotificationCenter.default.addObserver(forName: NSNotification.Name("ReloadAllTagsMenuAction"), object: nil, queue: .main) { _ in
                    if let folder = currentFolder { Task { await loadFiles(in: folder, ignoreCache: true) } }
                }
            }
            if isLoading {
                Color.black.opacity(0.3)
                    .ignoresSafeArea()
                VStack(spacing: 10) {
                    if filesTotal > 0 {
                        // Clamp: a total of 0 (still counting) or a stale count would trigger
                        // SwiftUI's "out-of-bounds progress value" warning.
                        ProgressView("Indexing Files…", value: Double(min(filesLoaded, filesTotal)), total: Double(filesTotal))
                            .progressViewStyle(.linear)
                            .frame(width: 200)
                            .transaction { $0.animation = nil }
                        Text("\(min(filesLoaded, filesTotal)) of \(filesTotal) files")
                            .foregroundColor(.secondary)
                            .font(.callout)
                    } else {
                        ProgressView("Locating Files…")
                            .progressViewStyle(.linear)
                            .frame(width: 200)
                    }
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.windowBackgroundColor)))
                .shadow(radius: 8)
            }
        }
        .alert("Error Encountered", isPresented: $showingErrorAlert) {
            Button("OK", role: .cancel) {
                if status == "Update failed" || status == "Conversion failed" {
                    status = "Ready"
                }
            }
        } message: {
            Text(alertMessage)
        }
        .alert("Are you sure you want to clear the tags of this file?", isPresented: $showingClearTagsAlert, presenting: fileToClear) { file in
            Button("Yes", role: .destructive) {
                clearTags(for: file)
            }
            Button("No", role: .cancel) {}
        }
    }

    // MARK: – Folder picker

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles           = false
        panel.canChooseDirectories     = true
        panel.allowsMultipleSelection  = false
        panel.allowedContentTypes      = [.folder]
        if panel.runModal() == .OK, let url = panel.url {
            currentFolder = url
            Task { await loadFiles(in: url) }
        }
    }

    // MARK: - CONCURRENT LOADING (Lazy/Parallel Indexing)

    /// - Parameter ignoreCache: read every file from disk (the fresh results still refill the cache).
    private func loadFiles(in folder: URL, ignoreCache: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration
        await MainActor.run {
            self.fileItems = []
            self.filesLoaded = 0
            self.filesTotal = 0
            self.isLoading = true
            self.status = "Locating files..."
        }

        let keys: [URLResourceKey] = [.creationDateKey] + TagCache.stampKeys
        let (urls, cache) = await Task.detached {
            let exts = ["mp3", "m4a", "wav"]
            let urls = (try? FileManager.default
                .contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)
                .filter { exts.contains($0.pathExtension.lowercased()) }
            ) ?? []
            // Only cache on drives that reliably report changes; elsewhere every file is read each time.
            return (urls, TagCache.canCache(folder) ? TagCache.load() : nil)
        }.value
        guard generation == loadGeneration else { return }  // a newer load started
        var tagCache = cache ?? TagCache()
        let useCache = cache != nil

        // Files whose modification date and size match the cache reuse their cached tags;
        // only new or changed files are read from disk.
        var localItems: [FileMetadata] = []
        localItems.reserveCapacity(urls.count)
        var toRead: [(url: URL, stamp: TagCache.Stamp?)] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))  // prefetched by contentsOfDirectory
            let stamp = useCache ? TagCache.Stamp(values) : nil
            if !ignoreCache, let stamp, var item = tagCache.lookup(url, stamp: stamp) {
                item.dateCreated = values?.creationDate
                item.dateModified = values?.contentModificationDate
                localItems.append(item)
            } else {
                toRead.append((url, stamp))
            }
        }

        let cachedCount = localItems.count
        await MainActor.run {
            self.filesTotal = urls.count
            self.filesLoaded = cachedCount
            self.status = "Indexing..."
        }

        await withTaskGroup(of: (FileMetadata?, TagCache.Stamp?).self) { group in
            let maxConcurrentTasks = 8
            var index = 0

            func addNext() {
                let (url, stamp) = toRead[index]
                group.addTask { (await Self.extractMetadata(for: url), stamp) }
                index += 1
            }
            while index < min(maxConcurrentTasks, toRead.count) { addNext() }

            // Publish progress about 100 times per folder instead of once per file,
            // so the UI isn't flooded with redraws on large folders.
            let progressStep = max(1, urls.count / 100)
            var finished = cachedCount
            for await (result, stamp) in group {
                if let meta = result {
                    localItems.append(meta)
                    if let stamp { tagCache.store(meta, stamp: stamp) }
                }
                finished += 1
                if generation == loadGeneration, finished % progressStep == 0 || finished == urls.count {
                    self.filesLoaded = finished
                }

                if index < toRead.count { addNext() }
            }
        }

        let countBefore = tagCache.count
        tagCache.prune(folder: folder, keeping: urls)
        if useCache && (!toRead.isEmpty || tagCache.count != countBefore) {
            let finalCache = tagCache
            Task.detached(priority: .utility) { finalCache.save() }
        }

        guard generation == loadGeneration else { return }
        // Apply global state mutation exactly once
        await MainActor.run {
            self.fileItems = localItems
            if !self.sortOrder.isEmpty {
                self.fileItems.sort(using: self.sortOrder)
            }
            self.isLoading = false
            self.status = "Ready: \(self.fileItems.count) files"
        }
    }

    /// Reads one file's tags. `nonisolated` so it runs on a background thread: as a `View`
    /// method it would otherwise run on the main actor, serializing the reads and blocking the UI.
    nonisolated private static func extractMetadata(for url: URL) async -> FileMetadata? {
        var item = FileMetadata(url: url)
        let resourceKeys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        let resourceValues = try? url.resourceValues(forKeys: Set(resourceKeys))
        item.dateCreated = resourceValues?.creationDate
        item.dateModified = resourceValues?.contentModificationDate

        let ext = url.pathExtension.lowercased()

        if ext == "mp3" {
            let tags = MP3Tagger.readAllTags(path: url.path)
            item.title        = tags.title
            item.artist       = tags.artist
            item.album        = tags.album
            item.albumArtist  = tags.albumArtist
            item.track        = tags.track > 0 ? "\(tags.track)" : ""
            item.genre        = tags.genre
            item.yearRecorded = tags.year > 0 ? "\(tags.year)" : ""
            item.comment      = tags.comment
            item.savedValues  = item.tagValues
        } else {
            let asset = AVURLAsset(url: url)
            if let common = try? await asset.load(.commonMetadata) {
                item.title = (try? await common.first(where: { $0.commonKey == AVMetadataKey.commonKeyTitle })?.load(.stringValue)) ?? ""
                item.artist = (try? await common.first(where: { $0.commonKey == AVMetadataKey.commonKeyArtist })?.load(.stringValue)) ?? ""
                item.album = (try? await common.first(where: { $0.commonKey == AVMetadataKey.commonKeyAlbumName })?.load(.stringValue)) ?? ""
            }
            item.savedValues = item.tagValues
        }

        return item
    }

    /// The artwork embedded in the file, if any.
    nonisolated private static func embeddedArtwork(_ url: URL) async -> Data? {
        guard let common = try? await AVURLAsset(url: url).load(.commonMetadata),
              let item = common.first(where: { $0.commonKey == .commonKeyArtwork })
        else { return nil }
        return try? await item.load(.dataValue)
    }

    private func loadArtworkIfNeeded(for url: URL) async {
        guard let idx = fileItems.firstIndex(where: { $0.url == url }),
              fileItems[idx].artwork == nil, !fileItems[idx].artworkCleared else { return }
        let version = fileItems[idx].artworkVersion
        guard let data = await Self.embeddedArtwork(url), let image = NSImage(data: data) else { return }
        // Re-check after the await: don't overwrite artwork picked, pasted or cleared in the meantime.
        guard let i = fileItems.firstIndex(where: { $0.url == url }),
              fileItems[i].artwork == nil, fileItems[i].artworkVersion == version
        else { return }
        fileItems[i].artwork = image
    }

    // MARK: – Metadata editor UI

    @ViewBuilder
    private func metadataEditor(for file: FileMetadata) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                Text("Title")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.title, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            Group {
                Text("Artist")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.artist, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            Group {
                Text("Album")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.album, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            Group {
                Text("Album Artist")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.albumArtist, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            Group {
                Text("Track")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.track, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            Group {
                Text("Genre")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.genre, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            Group {
                Text("Year")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.yearRecorded, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            Group {
                Text("Comment")
                    .font(.subheadline).foregroundColor(.secondary).padding(.leading, 4)
                TextField("", text: binding(for: \.comment, in: file))
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }
            
            // Artwork Section
            Group {
                if let img = file.artwork {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 200, height: 200) // Stabilized dimensions
                        .cornerRadius(8)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .contextMenu {
                            Button("Extract Artwork") {
                                extractArtwork(from: file)
                            }
                        }
                } else {
                    // Placeholder for missing artwork
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(NSColor.windowBackgroundColor))
                            .frame(width: 200, height: 200)
                        
                        Image(systemName: "music.note")
                            .font(.system(size: 64))
                            .foregroundColor(.secondary.opacity(0.3))
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                }
            }

            // Grouped Action Controls
            HStack(spacing: 12) {
                Spacer()
                Button("Edit Artwork") {
                    coverTargetURL = file.url
                    isShowingCoverPicker = true
                }
                .buttonStyle(.bordered)
                
                Button("Apply Tags") {
                    applyTags(to: file)
                }
                .buttonStyle(.bordered)
                // ⌘S, like Save elsewhere on macOS (and Mp3tag). Disabled with nothing to write,
                // so the shortcut can't rewrite a file unnecessarily.
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!file.hasUnsavedChanges || savingURLs.contains(file.url))
                .help("Apply Tags (⌘S)")
                Spacer()
            }
            .padding(.top, 4)

            if file.hasUnsavedChanges {
                Text("Unsaved changes · ⌘S to apply")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .frame(maxWidth: .infinity)
            }

            Spacer()
            
            // AUDIO PLAYER UI
            let audioURL = file.url
            HStack {
                Button(action: {
                    if isPlaying {
                        player?.pause()
                    } else {
                        if player == nil || (player?.currentItem?.asset as? AVURLAsset)?.url != audioURL {
                            player = AVPlayer(url: audioURL)
                            if let item = player?.currentItem {
                                Task {
                                    let durationSeconds = try? await item.asset.load(.duration).seconds
                                    await MainActor.run {
                                        duration = durationSeconds ?? 0
                                    }
                                }
                            }
                        }
                        player?.play()
                    }
                    isPlaying.toggle()
                }) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.title)
                }
                .buttonStyle(.plain)
                Button(action: stopPlayback) {
                    Image(systemName: "stop.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)
            }
            
            Slider(value: Binding(
                get: { currentTime },
                set: { newValue in
                    isUserSeeking = true
                    currentTime = newValue
                }
            ), in: 0...max(duration, 1), onEditingChanged: { editing in
                if !editing, let player = player {
                    let seekTime = CMTime(seconds: currentTime, preferredTimescale: 600)
                    player.seek(to: seekTime)
                    isUserSeeking = false
                }
            })
            .accentColor(.blue)
            .disabled(duration == 0)
            
            HStack {
                Text(timeString(currentTime)).font(.caption.monospacedDigit())
                Spacer()
                Text(timeString(duration)).font(.caption.monospacedDigit())
            }

        }
        .fileImporter(isPresented: $isShowingCoverPicker,
                      allowedContentTypes: [.image],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result,
                  let picked = urls.first,
                  let idx = fileItems.firstIndex(where: { $0.url == coverTargetURL })
            else { return }

            // 1. Request strict system permission to read the selected file
            guard picked.startAccessingSecurityScopedResource() else { return }
            // Ensure we relinquish the permission when done
            defer { picked.stopAccessingSecurityScopedResource() }

            guard let raw = try? Data(contentsOf: picked), let img = NSImage(data: raw) else { return }
            // ID3 and MP4 cover art should be PNG or JPEG; convert anything else (HEIC, GIF, TIFF...) to JPEG.
            let isPNGOrJPEG = [UTType.png, .jpeg].contains { UTType(filenameExtension: picked.pathExtension)?.conforms(to: $0) == true }
            guard let data = isPNGOrJPEG ? raw : img.toJPEGData() else { return }
            fileItems[idx].artwork        = img
            fileItems[idx].artworkData    = data
            fileItems[idx].artworkMime    = imageMime(data)
            fileItems[idx].artworkURL     = writeTempArtwork(data)
            fileItems[idx].artworkChanged = true
            fileItems[idx].artworkVersion += 1
        }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in
            if let player = player, !isUserSeeking {
                currentTime = player.currentTime().seconds
            }
        }
    }
    
    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "--:--" }
        let sec = Int(seconds)
        let min = sec / 60
        let rem = sec % 60
        return String(format: "%d:%02d", min, rem)
    }

    private func binding<Value>(
        for keyPath: WritableKeyPath<FileMetadata, Value>,
        in element: FileMetadata
    ) -> Binding<Value> {
        guard let idx = fileItems.firstIndex(of: element) else {
            return .constant(element[keyPath: keyPath])
        }
        return Binding(
            get:  { fileItems[idx][keyPath: keyPath] },
            set:  { fileItems[idx][keyPath: keyPath] = $0 }
        )
    }

    private func stopPlayback() {
        player?.pause()
        player = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    /// Writes `item`'s tags to its file. Runs off the main thread for MP3, via FFmpeg for M4A/WAV.
    private func writeTags(_ item: FileMetadata) async throws {
        switch item.url.pathExtension.lowercased() {
        case "mp3":
            // Don't save (or show as saved) a track/year that can't be written as a number.
            guard let track = tagNumber(item.track), let year = tagNumber(item.yearRecorded, max: 9999) else {
                throw TagWriteError("Track and Year must be numbers (Track can also be like 3/12). Nothing was saved.")
            }
            // MP3 fields hold the file's full tag state, so write them as shown: an empty field clears that tag.
            let ok = await Task.detached {
                MP3Tagger.updateTags(
                    path: item.url.path, title: item.title, artist: item.artist, album: item.album,
                    albumArtist: item.albumArtist, track: track, year: year, genre: item.genre,
                    comment: item.comment, coverData: item.artworkData, coverMime: item.artworkMime,
                    clearArtwork: item.artworkCleared
                )
            }.value
            if !ok { throw TagWriteError("MP3 tag update failed.") }

        case "m4a":
            try await AudioConverter.tagM4A(
                file:        item.url,
                title:       item.title.isEmpty        ? nil : item.title,
                artist:      item.artist.isEmpty       ? nil : item.artist,
                album:       item.album.isEmpty        ? nil : item.album,
                year:        item.yearRecorded.isEmpty ? nil : item.yearRecorded,
                albumArtist: item.albumArtist.isEmpty  ? nil : item.albumArtist,
                trackNumber: item.track.isEmpty        ? nil : item.track,
                genre:       item.genre.isEmpty        ? nil : item.genre,
                coverArt:    item.artworkURL
            )

        case "wav":
            try await AudioConverter.tagWAV(
                file:        item.url,
                title:       item.title.isEmpty        ? nil : item.title,
                artist:      item.artist.isEmpty       ? nil : item.artist,
                album:       item.album.isEmpty        ? nil : item.album,
                year:        item.yearRecorded.isEmpty ? nil : item.yearRecorded,
                trackNumber: item.track.isEmpty        ? nil : item.track,
                genre:       item.genre.isEmpty        ? nil : item.genre
            )

        default:
            throw TagWriteError("Unsupported file type: \(item.url.pathExtension.uppercased())")
        }
    }

    private func applyTags(to item: FileMetadata) {
        guard !savingURLs.contains(item.url) else { return }
        stopPlayback()  // the file is about to be rewritten
        savingURLs.insert(item.url)
        status = "Tagging…"
        Task {
            defer { savingURLs.remove(item.url) }
            do {
                try await writeTags(item)
                markSaved(item)
                status = "Tags updated"
            } catch {
                alertMessage = error.localizedDescription
                showingErrorAlert = true
                status = "Update failed"
            }
        }
    }

    /// Applies the batch editor's values to `urls`: shows them in the editor right away, then writes the
    /// files one at a time and reports once all are done.
    private func applyBatch(_ urls: Set<URL>, _ batch: TagValues, _ image: NSImage?) {
        let cover = image?.toJPEGData()
        let coverURL = cover.flatMap(writeTempArtwork)  // one temp file for the whole batch

        func overlay(_ item: inout FileMetadata) {
            var v = item.tagValues
            if !batch.title.isEmpty        { v.title = batch.title }
            if !batch.artist.isEmpty       { v.artist = batch.artist }
            if !batch.album.isEmpty        { v.album = batch.album }
            if !batch.albumArtist.isEmpty  { v.albumArtist = batch.albumArtist }
            if !batch.track.isEmpty        { v.track = batch.track }
            if !batch.genre.isEmpty        { v.genre = batch.genre }
            if !batch.yearRecorded.isEmpty { v.yearRecorded = batch.yearRecorded }
            if !batch.comment.isEmpty      { v.comment = batch.comment }
            item.tagValues = v
            if let cover, let image {
                item.artwork = image; item.artworkData = cover; item.artworkMime = "image/jpeg"
                item.artworkURL = coverURL; item.artworkChanged = true; item.artworkCleared = false
            }
        }

        // Other unsaved edits to these files stay pending in the editor.
        for i in fileItems.indices where urls.contains(fileItems[i].url) {
            overlay(&fileItems[i])
            if cover != nil { fileItems[i].artworkVersion += 1 }
        }

        stopPlayback()
        status = "Tagging \(urls.count) files…"
        Task {
            var failures: [String] = []
            for url in urls.sorted(by: { $0.path < $1.path }) {
                guard let i = fileItems.firstIndex(where: { $0.url == url }) else { continue }
                guard !savingURLs.contains(url) else {
                    failures.append("\(url.lastPathComponent): a save was already in progress")
                    continue
                }
                // Write only the batch fields on top of what's in the file *now* (built at write time, so a
                // save made while the batch was running isn't undone).
                var item = fileItems[i]
                if let saved = item.savedValues { item.tagValues = saved }
                item.artworkData = nil; item.artworkURL = nil; item.artworkMime = nil; item.artworkCleared = false
                overlay(&item)

                savingURLs.insert(url)
                do {
                    try await writeTags(item)
                    markSaved(item)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
                savingURLs.remove(url)
            }
            status = "Updated \(urls.count - failures.count) of \(urls.count) files"
            if !failures.isEmpty {
                alertMessage = failures.joined(separator: "\n")
                showingErrorAlert = true
            }
        }
    }

    /// Records that `written` (the item as it was when the save started) is now in the file.
    private func markSaved(_ written: FileMetadata) {
        guard let i = fileItems.firstIndex(where: { $0.url == written.url }) else { return }
        fileItems[i].savedValues = written.tagValues
        // Only clear the artwork flags if the artwork wasn't changed again while an async save was running
        // (every new pick or paste writes to a fresh temp URL).
        if fileItems[i].artworkURL == written.artworkURL && fileItems[i].artworkCleared == written.artworkCleared {
            fileItems[i].artworkChanged = false
            fileItems[i].artworkCleared = false
        }
    }

    private func clearTags(for target: FileMetadata) {
        guard let idx = fileItems.firstIndex(where: { $0.url == target.url }) else { return }
        fileItems[idx].tagValues = TagValues(title: "", artist: "", album: "", albumArtist: "",
                                             track: "", genre: "", yearRecorded: "", comment: "")
        fileItems[idx].artwork = nil; fileItems[idx].artworkURL = nil
        fileItems[idx].artworkData = nil; fileItems[idx].artworkMime = nil
        fileItems[idx].artworkCleared = true
        fileItems[idx].artworkVersion += 1
        applyTags(to: fileItems[idx])
    }

    /// Parses a track/year field for MP3 writing: blank → 0 (clear), "3" or "3/12" → 3,
    /// anything else (e.g. "/12", "3/x", "abc", negatives, above `max`) → nil (rejected).
    private func tagNumber(_ text: String, max: Int32 = .max) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2, let n = Int32(parts[0]), n >= 0, n <= max else { return nil }
        if parts.count == 2, Int(parts[1]) == nil { return nil }
        return Int(n)
    }

    /// Copies the row's tags and artwork. Loads the artwork from the file if it isn't loaded yet
    /// (it is only loaded when a row is selected).
    private func copyTags(_ item: FileMetadata) {
        copyGeneration += 1
        let generation = copyGeneration
        Task {
            var meta = item
            // Pending picked/pasted artwork is in artworkData; otherwise take the file's own (original bytes).
            if meta.artworkData == nil && !item.artworkCleared {
                meta.artworkData = await Self.embeddedArtwork(item.url)
            }
            meta.artworkMime = meta.artworkData.map(imageMime)
            if generation == copyGeneration { copiedTags = meta }
        }
    }

    private func pasteTags(onto target: FileMetadata) {
        guard let idx = fileItems.firstIndex(where: { $0.url == target.url }), let source = copiedTags else { return }
        fileItems[idx].tagValues = source.tagValues
        if let data = source.artworkData, let image = NSImage(data: data) {
            fileItems[idx].artwork = image
            fileItems[idx].artworkData = data
            fileItems[idx].artworkMime = imageMime(data)
            fileItems[idx].artworkURL = writeTempArtwork(data)
            fileItems[idx].artworkChanged = true
            fileItems[idx].artworkVersion += 1
        }
        selectedIDs = [target.url]
    }

    private func convertSelection(toExt ext: String) {
        let sources = fileItems.filter { selectedIDs.contains($0.id) }.map(\.url)
        // Same-format conversion would just re-encode (and, without an output folder, overwrite the source).
        let toConvert = sources.filter { $0.pathExtension.lowercased() != ext }
        guard !toConvert.isEmpty else {
            status = "Already \(ext.uppercased())"
            return
        }
        for url in toConvert {
            convert(url, to: reserveOutputURL(for: url, ext: ext))
        }
    }

    /// `name.ext` in the output folder (or next to the source), or `name 2.ext`, `name 3.ext`… if that
    /// file exists or another conversion is already writing to it. Never overwrites.
    private func reserveOutputURL(for source: URL, ext: String) -> URL {
        let folder = outputFolder ?? source.deletingLastPathComponent()
        let stem = source.deletingPathExtension().lastPathComponent
        var candidate = folder.appendingPathComponent(stem).appendingPathExtension(ext)
        var n = 2
        while pendingOutputs.contains(candidate.path.lowercased()) || FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem) \(n)").appendingPathExtension(ext)
            n += 1
        }
        pendingOutputs.insert(candidate.path.lowercased())
        return candidate
    }

    private func convert(_ url: URL, to out: URL) {
        status = "⏳ Converting"
        Task {
            defer { pendingOutputs.remove(out.path.lowercased()) }
            do {
                if out.pathExtension == "mp3" {
                    try await AudioConverter.toMP3(input: url, output: out)
                } else {
                    try await AudioConverter.toM4A(input: url, output: out)
                }
                status = "Saved \(out.lastPathComponent)"
                addConvertedFile(url: out)
            } catch {
                alertMessage = error.localizedDescription; showingErrorAlert = true; status = "Conversion failed"
            }
        }
    }
    
    private func addConvertedFile(url: URL) {
        guard let folder = currentFolder, url.deletingLastPathComponent() == folder else { return }
        guard !fileItems.contains(where: { $0.url == url }) else { return }
        // Read the converted file's tags: blank fields mean "clear" when MP3 tags are applied,
        // so listing it with empty metadata would let one edit erase tags the file already has.
        Task {
            guard let newItem = await Self.extractMetadata(for: url) else { return }
            await MainActor.run {
                guard !fileItems.contains(where: { $0.url == url }) else { return }
                fileItems.append(newItem); fileItems.sort(using: sortOrder)
            }
        }
    }
    
    private func extractArtwork(from file: FileMetadata) {
        guard let imgData = file.artworkData ?? file.artwork?.toJPEGData() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.title.isEmpty ? "CoverArt" : "\(file.title)_CoverArt"
        panel.allowedContentTypes = file.artworkMime == "image/png" ? [.png] : [.jpeg]
        if panel.runModal() == .OK, let url = panel.url {
            try? imgData.write(to: url)
        }
    }
}

struct BatchMetadataEditor: View {
    let selected: Set<URL>
    /// Applies the non-empty fields (and artwork, if picked) to the selected files.
    var applyTags: (Set<URL>, TagValues, NSImage?) -> Void

    @State private var title = ""; @State private var artist = ""; @State private var album = ""
    @State private var albumArtist = ""; @State private var track = ""; @State private var genre = ""
    @State private var yearRecorded = ""; @State private var comment = ""
    @State private var artwork: NSImage? = nil; @State private var showCoverPicker = false
    @State private var showApplyConfirm = false

    private var hasBatchChanges: Bool {
        artwork != nil || ![title, artist, album, albumArtist, track, genre, yearRecorded, comment].allSatisfy(\.isEmpty)
    }

    /// Empties the batch fields once they've been applied, so ⌘S can't write them again.
    private func resetFields() {
        title = ""; artist = ""; album = ""; albumArtist = ""
        track = ""; genre = ""; yearRecorded = ""; comment = ""
        artwork = nil
    }

    /// e.g. "Album, Year, Artwork" for the confirmation message.
    private var changedFieldNames: String {
        let fields: [(String, String)] = [("Title", title), ("Artist", artist), ("Album", album),
                                          ("Album Artist", albumArtist), ("Track", track), ("Genre", genre),
                                          ("Year", yearRecorded), ("Comment", comment)]
        var names = fields.filter { !$0.1.isEmpty }.map(\.0)
        if artwork != nil { names.append("Artwork") }
        return names.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Editing \(selected.count) files").font(.headline)
            Group {
                TextField("Title (blank to skip)", text: $title).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Artist (blank to skip)", text: $artist).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Album (blank to skip)", text: $album).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Album Artist (blank to skip)", text: $albumArtist).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Track (blank to skip)", text: $track).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Genre (blank to skip)", text: $genre).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Year (blank to skip)", text: $yearRecorded).textFieldStyle(RoundedBorderTextFieldStyle())
                TextField("Comment (blank to skip)", text: $comment).textFieldStyle(RoundedBorderTextFieldStyle())
            }
            
            Group {
                if let img = artwork {
                    Image(nsImage: img).resizable().scaledToFit().frame(width: 200, height: 200).cornerRadius(8).padding(.vertical, 8).frame(maxWidth: .infinity)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(Color(NSColor.windowBackgroundColor)).frame(width: 200, height: 200)
                        Image(systemName: "music.note").font(.system(size: 64)).foregroundColor(.secondary.opacity(0.3))
                    }.padding(.vertical, 8).frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 12) {
                Spacer()
                Button("Edit Artwork") { showCoverPicker = true }.buttonStyle(.bordered)
                // Writes many files at once, so ask first. Return/Enter confirms the dialog.
                Button("Apply to All") { showApplyConfirm = true }
                    .buttonStyle(.bordered)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!hasBatchChanges)
                    .help("Apply to All (⌘S)")
                Spacer()
            }
        }
        .padding(.top, 16)
        .fileImporter(isPresented: $showCoverPicker, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let picked = urls.first,
                  picked.startAccessingSecurityScopedResource() else { return }
            defer { picked.stopAccessingSecurityScopedResource() }
            if let ns = NSImage(contentsOf: picked) { artwork = ns }
        }
        .alert("Apply tags to \(selected.count) files?", isPresented: $showApplyConfirm) {
            Button("Apply") { applyBatchTags(); resetFields() }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will overwrite \(changedFieldNames) in every selected file.")
        }
    }

    private func applyBatchTags() {
        applyTags(selected, TagValues(title: title, artist: artist, album: album, albumArtist: albumArtist,
                                      track: track, genre: genre, yearRecorded: yearRecorded, comment: comment),
                  artwork)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View { ContentView() }
}
