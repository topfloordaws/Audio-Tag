//
//  BatchMetadataEditor.swift
//  Audio Tag
//
//  Editor shown when several files are selected: non-empty fields are applied to all of them.
//

import SwiftUI

struct BatchMetadataEditor: View {
    let selected: Set<URL>
    /// Applies the non-empty fields (and artwork, if picked) to the selected files.
    var applyTags: (Set<URL>, TagValues, NSImage?) -> Void

    @State private var values = TagValues()
    @State private var artwork: NSImage? = nil
    @State private var showCoverPicker = false
    @State private var showApplyConfirm = false

    /// Labels of the fields that will be written, e.g. ["Album", "Year", "Artwork"].
    private var changedFields: [String] {
        TagValues.fields.filter { !values[keyPath: $0.keyPath].isEmpty }.map(\.label)
            + (artwork == nil ? [] : ["Artwork"])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Editing \(selected.count) files").font(.headline)
            ForEach(TagValues.fields, id: \.label) { field in
                TextField("\(field.label) (blank to skip)", text: $values[dynamicMember: field.keyPath])
                    .textFieldStyle(RoundedBorderTextFieldStyle())
            }

            ArtworkPreview(image: artwork)

            HStack(spacing: 12) {
                Spacer()
                Button("Edit Artwork") { showCoverPicker = true }.buttonStyle(.bordered)
                // Writes many files at once, so ask first. Return/Enter confirms the dialog.
                Button("Apply to All") { showApplyConfirm = true }
                    .buttonStyle(.bordered)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(changedFields.isEmpty)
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
            Button("Apply") {
                applyTags(selected, values, artwork)
                // Empty the fields once applied, so ⌘S can't write them again.
                values = TagValues()
                artwork = nil
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will overwrite \(changedFields.joined(separator: ", ")) in every selected file.")
        }
    }
}

/// Cover art at a fixed size, or a placeholder note when there is none.
struct ArtworkPreview: View {
    let image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(width: 200, height: 200)
                    .cornerRadius(8)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(NSColor.windowBackgroundColor))
                    .frame(width: 200, height: 200)
                    .overlay(Image(systemName: "music.note").font(.system(size: 64))
                        .foregroundColor(.secondary.opacity(0.3)))
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }
}
