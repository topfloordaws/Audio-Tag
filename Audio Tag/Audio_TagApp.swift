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
                Button("Open Folder...") {
                    NotificationCenter.default.post(name: NSNotification.Name("OpenFolderMenuAction"), object: nil)
                }
                .keyboardShortcut("o", modifiers: [.command])
                
                Button("Refresh") {
                    NotificationCenter.default.post(name: NSNotification.Name("RefreshFolderMenuAction"), object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command])

                // Ignores the tag cache and reads every file again (last resort if the list looks stale).
                Button("Reload All Tags") {
                    NotificationCenter.default.post(name: NSNotification.Name("ReloadAllTagsMenuAction"), object: nil)
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
            }
            
            // Includes standard View menu commands like Toggle Sidebar/Fullscreen
            SidebarCommands()
        }
    }
}
