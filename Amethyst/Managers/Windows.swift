//
//  Windows.swift
//  Amethyst
//
//  Created by Ian Ynda-Hummel on 9/15/19.
//  Copyright © 2019 Ian Ynda-Hummel. All rights reserved.
//

import AppKit
import Foundation
import Silica

/**
 Collects the tracked windows that went on or off screen without telling Amethyst, such as an Electron app ordering its window out on close and keeping it alive.

 Many paths read the on-screen list and reflow only their own display, so a change one read sees is kept until a reflow of every display takes it.
 */
struct WindowVisibilityChanges {
    private var windowIDs: Set<CGWindowID> = []

    /**
     Records the tracked windows whose visibility differs between two on-screen snapshots.

     - Parameters:
        - tracked: The IDs of the windows Amethyst tracks.
        - before: The IDs of the windows on screen in the earlier snapshot.
        - after: The IDs of the windows on screen now.
     */
    mutating func record(tracked: Set<CGWindowID>, before: Set<CGWindowID>, after: Set<CGWindowID>) {
        windowIDs.formUnion(tracked.intersection(before.symmetricDifference(after)))
    }

    /// Whether a tracked window went on or off screen since the last take, forgetting the changes.
    mutating func take() -> Bool {
        defer { windowIDs.removeAll() }
        return !windowIDs.isEmpty
    }
}

/// Puts the windows of `mainApplication` first, matching bundle identifiers without case, and keeps the order within each group.
func mainWindowsFirst<Item>(_ windows: [Item], mainApplication: String?, bundleIdentifier: (Item) -> String?) -> [Item] {
    guard let mainApplication else {
        return windows
    }
    var main: [Item] = [], rest: [Item] = []
    for window in windows {
        if bundleIdentifier(window)?.caseInsensitiveCompare(mainApplication) == .orderedSame {
            main.append(window)
        } else {
            rest.append(window)
        }
    }
    return main + rest
}

/// The window a swap moves into the main pane: the one traded with the first window of `order`, or nil when neither is first.
func windowTakingMainPane<Item: Equatable>(in order: [Item], swapping window: Item, with otherWindow: Item) -> Item? {
    if order.first == otherWindow {
        return window
    }
    return order.first == window ? otherWindow : nil
}

/// Moves the first window that `isChosen` picks to the front and keeps the order of the rest.
func chosenWindowFirst<Item>(_ windows: [Item], isChosen: (Item) -> Bool) -> [Item] {
    guard let index = windows.firstIndex(where: isChosen) else {
        return windows
    }
    var ordered = windows
    ordered.insert(ordered.remove(at: index), at: 0)
    return ordered
}

extension WindowManager {
    class Windows {
        private(set) var windows: [Window] = []
        private(set) var lastMainWindows: [CGSSpaceID: Window?] = [:]
        // Hotkeys read the cache on a background queue while the main queue rewrites it, so both go through this lock.
        private let activeIDLock = NSLock()
        private var activeIDCache: Set<CGWindowID> = Set()
        private var visibilityChanges = WindowVisibilityChanges()
        private var deactivatedPIDs: Set<pid_t> = Set()
        private var floatingMap: [Window.WindowID: Bool] = [:]
        /// The bundle identifier whose windows take the main pane of the user Space with a given number, set by the window manager.
        var mainApplication: (Int) -> String? = { _ in nil }
        // swap-main runs on a background queue while the main queue lists windows, so both go through this lock.
        private let chosenMainLock = NSLock()
        /// The window a swap put in the main pane of a Space, ahead of that Space's main app.
        private var chosenMainWindows: [CGSSpaceID: Window.WindowID] = [:]

        func chooseMainWindow(_ window: Window, forSpace space: CGSSpaceID) {
            chosenMainLock.lock()
            defer { chosenMainLock.unlock() }
            chosenMainWindows[space] = window.id()
        }

        private func chosenMainWindow(forSpace space: CGSSpaceID) -> Window.WindowID? {
            chosenMainLock.lock()
            defer { chosenMainLock.unlock() }
            return chosenMainWindows[space]
        }

        // MARK: Window Filters

        func window(withID id: Window.WindowID) -> Window? {
            return windows.first { $0.id() == id }
        }

        func windows(forApplicationWithPID applicationPID: pid_t) -> [Window] {
            return windows.filter { $0.pid() == applicationPID }
        }

        func windows(onScreen screen: Screen) -> [Window] {
            return windows.filter { $0.screen() == screen }
        }

        func activeWindows(onScreen screen: Screen) -> [Window] {
            guard let screenID = screen.screenID() else {
                return []
            }

            // The Space and its number come from one read, so the main app always matches the windows listed.
            guard let current = CGSpacesInfo<Window>.currentSpaceAndNumber(forScreen: screen) else {
                log.warning("Could not find a space for screen: \(screenID)")
                return []
            }
            let (currentSpace, spaceNumber) = current

            let screenWindows = windows.filter { window in
                let space = CGWindowsInfo.windowSpace(window)

                guard let windowScreen = window.screen(), currentSpace.id == space else {
                    return false
                }

                let isActive = self.isWindowActive(window)
                let isHidden = self.isWindowHidden(window)
                let isFloating = self.isWindowFloating(window)

                return windowScreen.screenID() == screen.screenID() && isActive && !isHidden && !isFloating
            }

            guard let application = spaceNumber.flatMap(mainApplication) else {
                return screenWindows
            }
            let ordered = mainWindowsFirst(screenWindows, mainApplication: application) { window in
                NSRunningApplication(processIdentifier: window.pid())?.bundleIdentifier
            }
            let chosen = chosenMainWindow(forSpace: currentSpace.id)
            return chosenWindowFirst(ordered) { $0.id() == chosen }
        }

        /// Whether `window` belongs to the main app of the current Space on its screen.
        func isMainWindow(_ window: Window) -> Bool {
            guard let screen = window.screen(),
                  let spaceNumber = CGSpacesInfo<Window>.currentSpaceAndNumber(forScreen: screen)?.1,
                  let application = mainApplication(spaceNumber) else {
                return false
            }
            return NSRunningApplication(processIdentifier: window.pid())?.bundleIdentifier?.caseInsensitiveCompare(application) == .orderedSame
        }

        func activeWindowOnCurrentScreen(atIndex: Int) -> Window? {
            guard let focusedWindow = Window.currentlyFocused(),
                  let currentScreen = focusedWindow.screen() else {
                return nil
            }
            let activeWindows = activeWindows(onScreen: currentScreen)

            return activeWindows.indices.contains(atIndex) ? activeWindows[atIndex] : nil
        }

        // MARK: Adding and Removing

        func add(window: Window, atFront shouldInsertAtFront: Bool) {
            if shouldInsertAtFront {
                if let currentFocusedSpace = CGSpacesInfo<Window>.currentFocusedSpace(),
                   let firstActiveWindow = activeWindowOnCurrentScreen(atIndex: 0) {
                    lastMainWindows[currentFocusedSpace.id] = firstActiveWindow
                }

                windows.insert(window, at: 0)
            } else {
                windows.append(window)
            }
        }

        func add(window: Window, afterWindow otherWindow: Window) -> Bool {
            guard let otherWindowIndex = windows.firstIndex(of: otherWindow) else {
                return false
            }

            windows.insert(window, at: otherWindowIndex)

            return true
        }

        func remove(window: Window) {
            for (_, lastMainWindow) in lastMainWindows where lastMainWindow?.id() == window.id() {
                if let currentFocusedSpace = CGSpacesInfo<Window>.currentFocusedSpace() {
                    let secondWindow = activeWindowOnCurrentScreen(atIndex: 1)
                    lastMainWindows[currentFocusedSpace.id] = secondWindow
                }
            }

            guard let windowIndex = windows.firstIndex(where: { $0.id() == window.id() }) else {
                return
            }

            windows.remove(at: windowIndex)
        }

        /**
         Swaps the stored instance of an already-tracked window for `window`, which has
         the same identity but a fresh AX element. Order and floating state are untouched.
         See `WindowManager.refreshTrackedWindow` for why elements go stale.

         - Returns: The replaced instance, or `nil` if the window is untracked or already
         stored as this exact element.
         */
        func refreshWindow(_ window: Window) -> Window? {
            guard let index = windows.firstIndex(where: { $0.id() == window.id() }),
                  windows[index] != window else {
                return nil
            }

            let staleWindow = windows[index]
            windows[index] = window
            return staleWindow
        }

        /// Replaces `window` in the tracking order with `otherWindow`, dropping `window`.
        @discardableResult func replace(window: Window, withWindow otherWindow: Window) -> Bool {
            if let currentFocusedSpace = CGSpacesInfo<Window>.currentFocusedSpace(),
               let firstActiveWindow = activeWindowOnCurrentScreen(atIndex: 0) {
                if firstActiveWindow == window || firstActiveWindow == otherWindow {
                    lastMainWindows[currentFocusedSpace.id] = firstActiveWindow
                }
            }

            guard let windowIndex = windows.firstIndex(of: window) else {
                windows.append(otherWindow)
                return false
            }

            let otherWindowIndex = windows.firstIndex(of: otherWindow)
            windows[windowIndex] = otherWindow

            if let otherWindowIndex {
                windows.remove(at: otherWindowIndex)
            }

            return true
        }

        @discardableResult func swap(window: Window, withWindow otherWindow: Window) -> Bool {
            if let currentFocusedSpace = CGSpacesInfo<Window>.currentFocusedSpace(),
               let firstActiveWindow = activeWindowOnCurrentScreen(atIndex: 0) {
                if firstActiveWindow.id() == window.id() || firstActiveWindow.id() == otherWindow.id() {
                    lastMainWindows[currentFocusedSpace.id] = firstActiveWindow
                }
            }

            if windows.firstIndex(of: window) == nil {
                windows.append(window)
            }

            guard let windowIndex = windows.firstIndex(of: window), let otherWindowIndex = windows.firstIndex(of: otherWindow) else {
                return false
            }

            guard windowIndex != otherWindowIndex else {
                return false
            }

            windows[windowIndex] = otherWindow
            windows[otherWindowIndex] = window

            return true
        }

        // MARK: Window States

        func isWindowTracked(_ window: Window) -> Bool {
            return windows.contains(where: { $0.id() == window.id() })
        }

        func isWindowActive(_ window: Window) -> Bool {
            guard window.isActive() else {
                return false
            }
            return activeIDs().contains(window.cgID())
        }

        private func activeIDs() -> Set<CGWindowID> {
            activeIDLock.lock()
            defer { activeIDLock.unlock() }
            return activeIDCache
        }

        func isWindowHidden(_ window: Window) -> Bool {
            return deactivatedPIDs.contains(window.pid())
        }

        func isWindowFloating(_ window: Window) -> Bool {
            return floatingMap[window.id()] ?? false
        }

        func setFloating(_ floating: Bool, forWindow window: Window) {
            floatingMap[window.id()] = floating
        }

        func activateApplication(withPID pid: pid_t) {
            deactivatedPIDs.remove(pid)
        }

        func deactivateApplication(withPID pid: pid_t) {
            deactivatedPIDs.insert(pid)
        }

        /// Reads which windows are on screen again, and records the tracked windows that went on or off screen.
        func regenerateActiveIDCache() {
            let trackedIDs = Set(windows.map { $0.cgID() })
            // The read happens under the lock too, so a refresh that read earlier can't publish after one that read later.
            activeIDLock.lock()
            defer { activeIDLock.unlock() }
            let windowDescriptions = CGWindowsInfo<Window>(options: .optionOnScreenOnly, windowID: CGWindowID(0))
            let currentActiveIDs = windowDescriptions?.activeIDs() ?? Set()
            visibilityChanges.record(tracked: trackedIDs, before: activeIDCache, after: currentActiveIDs)
            activeIDCache = currentActiveIDs
        }

        /// Whether a tracked window went on or off screen since the last call.
        func takeVisibilityChanges() -> Bool {
            activeIDLock.lock()
            defer { activeIDLock.unlock() }
            return visibilityChanges.take()
        }

        // MARK: Window Sets

        func windowSet(forWindowsOnScreen screen: Screen) -> WindowSet<Window> {
            return windowSet(forWindows: windows(onScreen: screen))
        }

        func windowSet(forActiveWindowsOnScreen screen: Screen) -> WindowSet<Window> {
            return windowSet(forWindows: activeWindows(onScreen: screen))
        }

        func windowSet(forWindows windows: [Window]) -> WindowSet<Window> {
            let layoutWindows: [LayoutWindow<Window>] = windows.map {
                LayoutWindow(id: $0.id(), frame: $0.frame(), isFocused: $0.isFocused())
            }

            let snapshotFloatingMap = floatingMap
            let snapshotActiveIDCache = activeIDs()
            let snapshotWindowsByID = Dictionary(uniqueKeysWithValues: windows.map { ($0.id(), $0) })

            return WindowSet<Window>(
                windows: layoutWindows,
                isWindowWithIDActive: { id -> Bool in
                    guard let window = snapshotWindowsByID[id] else {
                        return false
                    }
                    return window.isActive() && snapshotActiveIDCache.contains(window.cgID())
                },
                isWindowWithIDFloating: { windowID -> Bool in
                    return snapshotFloatingMap[windowID] ?? false
                },
                windowForID: { windowID -> Window? in
                    return snapshotWindowsByID[windowID]
                }
            )
        }
    }
}
