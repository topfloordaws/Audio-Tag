//
//  Audio_TagApp.swift
//  Audio Tag
//
//  Created by Dawson Pham on 6/24/25.
//

import SwiftUI

@main
struct Audio_TagApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            // Replaces the default "New" menu item with Open Folder and Refresh
            CommandGroup(replacing: .newItem) {
                Button("Open Folder...") { NotificationCenter.default.post(name: .openFolder, object: nil) }
                    .keyboardShortcut("o", modifiers: [.command])
                Button("Refresh") { NotificationCenter.default.post(name: .refreshFolder, object: nil) }
                    .keyboardShortcut("r", modifiers: [.command])

                // Ignores the tag cache and reads every file again (last resort if the list looks stale).
                Button("Reload All Tags") { NotificationCenter.default.post(name: .reloadAllTags, object: nil) }
                    .keyboardShortcut("r", modifiers: [.command, .option])
            }
            
            CommandGroup(after: .textEditing) {
                Button("Find…") { NotificationCenter.default.post(name: .find, object: nil) }
                    .keyboardShortcut("f", modifiers: [.command])
            }

            // Includes standard View menu commands like Toggle Sidebar/Fullscreen
            SidebarCommands()
        }
    }
}

/// Menu commands, received by ContentView.
extension Notification.Name {
    static let openFolder    = Notification.Name("OpenFolderMenuAction")
    static let refreshFolder = Notification.Name("RefreshFolderMenuAction")
    static let reloadAllTags = Notification.Name("ReloadAllTagsMenuAction")
    static let find          = Notification.Name("FindMenuAction")
}
