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
        NSApp.windows.first?.setFrameAutosaveName("MainWindow")
    }
}
