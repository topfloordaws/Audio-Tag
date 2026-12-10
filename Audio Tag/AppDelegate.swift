//
//  AppDelegate.swift
//  Audio Tag
//
//  Created by Dawson Pham on 7/3/25.
//

import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Remember the window's size and position between launches (AppKit saves and restores it).
        guard let window = NSApp.windows.first else { return }
        window.setFrameAutosaveName("MainWindow")
        // One-time migration of the frame saved by earlier versions.
        if let old = UserDefaults.standard.string(forKey: "mainWindowFrame") {
            window.setFrame(NSRectFromString(old), display: true)
            UserDefaults.standard.removeObject(forKey: "mainWindowFrame")
        }
    }
}
