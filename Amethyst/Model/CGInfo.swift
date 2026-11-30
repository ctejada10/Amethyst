//
//  CGInfo.swift
//  Amethyst
//
//  Created by Ian Ynda-Hummel on 3/29/19.
//  Copyright © 2019 Ian Ynda-Hummel. All rights reserved.
//

import Foundation
import Silica
import SwiftyJSON

/// Windows info as taken from the underlying system.
struct CGWindowsInfo<Window: WindowType> {
    /// An array of dictionaries of window information
    let descriptions: [[String: AnyObject]]

    /**
     - Parameters:
     - options: Any options for getting info.
     - windowID: ID of window to find windows relative to. 0 gets all windows.
     */
    init?(options: CGWindowListOption, windowID: CGWindowID) {
        guard let cfWindowDescriptions = CGWindowListCopyWindowInfo(options, windowID) else {
            return nil
        }

        guard let windowDescriptions = cfWindowDescriptions as? [[String: AnyObject]] else {
            return nil
        }

        self.descriptions = windowDescriptions
    }

    /**
     - Returns:
     The set of windows that are currently active.
     */
    func activeIDs() -> Set<CGWindowID> {
        var ids: Set<CGWindowID> = Set()

        for windowDescription in descriptions {
            guard let windowID = windowDescription[kCGWindowNumber as String] as? NSNumber else {
                continue
            }

            ids.insert(CGWindowID(windowID.uint64Value))
        }

        return ids
    }

    static func windowIDsArray(_ window: Window) -> NSArray {
        return [NSNumber(value: window.cgID() as UInt32)] as NSArray
    }

    static func windowSpace(_ window: Window) -> Int? {
        let windowIDsArray = CGWindowsInfo.windowIDsArray(window)

        guard let cfSpaces = CGSCopySpacesForWindows(CGSMainConnectionID(), kCGSAllSpacesMask, windowIDsArray)?.takeRetainedValue() else {
            return nil
        }

        guard let spaces = cfSpaces as NSArray as? [NSNumber] else {
            return nil
        }

        guard !spaces.isEmpty else {
            return nil
        }

        return spaces.first?.intValue
    }
}

struct CGScreensInfo<Window: WindowType> {
    typealias Screen = Window.Screen

    let descriptions: [JSON]

    init?() {
        guard let descriptions = Screen.screenDescriptions() else {
            return nil
        }

        self.descriptions = descriptions
    }

    func space(at index: Int) -> Space {
        return CGSpacesInfo<Window>.space(fromScreenDescription: descriptions[index])
    }
}

struct CGSpacesInfo<Window: WindowType> {
    typealias Screen = Window.Screen

    static func spacesForAllScreens(includeOnlyUserSpaces: Bool = false) -> [Space]? {
        guard let screenDescriptions = Screen.screenDescriptions() else {
            return nil
        }

        guard !screenDescriptions.isEmpty else {
            return nil
        }

        let spaces = screenDescriptions.map { screenDescription -> [Space] in
            return allSpaces(fromScreenDescription: screenDescription) ?? []
        }.reduce([], {acc, spaces in acc + spaces})

        if includeOnlyUserSpaces {
            return spaces.filter { $0.type == CGSSpaceTypeUser }
        }

        return spaces
    }

    static func spacesForScreen(_ screen: Screen, includeOnlyUserSpaces: Bool = false) -> [Space]? {
        guard let screenDescriptions = Screen.screenDescriptions() else {
            return nil
        }

        guard !screenDescriptions.isEmpty else {
            return nil
        }

        let screenID = screen.screenID()
        let spaces: [Space]?

        if Screen.screensHaveSeparateSpaces {
            spaces = screenDescriptions
                .first { $0["Display Identifier"].string == screenID }
                .flatMap { screenDescription -> [Space]? in
                    return allSpaces(fromScreenDescription: screenDescription)
                }
        } else {
            spaces = allSpaces(fromScreenDescription: screenDescriptions[0])
        }

        if includeOnlyUserSpaces {
            return spaces?.filter { $0.type == CGSSpaceTypeUser }
        }

        return spaces
    }

    static func spacesForFocusedScreen() -> [Space]? {
        guard let focusedWindow = Window.currentlyFocused(), let screen = focusedWindow.screen() else {
            return nil
        }

        return spacesForScreen(screen)
    }

    static func currentSpaceForScreen(_ screen: Screen) -> Space? {
        return currentScreenDescription(for: screen).map { space(fromScreenDescription: $0) }
    }

    /// The current Space of `screen` and its user Space number (see `userSpaceNumber`), both from one read of the display descriptions.
    static func currentSpaceAndNumber(forScreen screen: Screen) -> (Space, Int?)? {
        guard let screenDescription = currentScreenDescription(for: screen) else {
            return nil
        }

        let currentSpace = space(fromScreenDescription: screenDescription)
        return (currentSpace, userSpaceNumber(of: currentSpace, inScreenDescription: screenDescription))
    }

    private static func currentScreenDescription(for screen: Screen) -> JSON? {
        guard let screenDescriptions = Screen.screenDescriptions(), let screenID = screen.screenID() else {
            return nil
        }

        guard screenDescriptions.count > 0 else {
            return nil
        }

        if Screen.screensHaveSeparateSpaces {
            return screenDescriptions.first { $0["Display Identifier"].string == screenID }
        }

        return screenDescriptions[0]
    }

    static func currentFocusedSpace() -> Space? {
        guard let focusedWindow = Window.currentlyFocused(), let screen = focusedWindow.screen() else {
            return nil
        }

        return currentSpaceForScreen(screen)
    }

    static func screenForSpace(space: Space) -> Screen? {
        return Screen.availableScreens.first { spacesForScreen($0)?.contains { $0.id == space.id } ?? false }
    }

    /**
     The screen of the display that the Space with `id` belongs to.

     - Returns:
     The screen, or `nil` when no display lists the Space or when displays share their Spaces, since then a Space names no display.
     */
    static func screenForSpaceID(_ id: CGSSpaceID) -> Screen? {
        guard Screen.screensHaveSeparateSpaces, let screenDescriptions = Screen.screenDescriptions() else {
            return nil
        }

        let screenDescription = screenDescriptions.first { screenDescription in
            allSpaces(fromScreenDescription: screenDescription)?.contains { $0.id == id } ?? false
        }

        guard let screenID = screenDescription?["Display Identifier"].string else {
            return nil
        }

        return Screen.availableScreens.first { $0.screenID() == screenID }
    }

    static func space(fromScreenDescription screenDictionary: JSON) -> Space {
        return space(fromSpaceDescription: screenDictionary["Current Space"])
    }

    static func space(fromSpaceDescription spaceDictionary: JSON) -> Space {
        let id: CGSSpaceID = spaceDictionary["ManagedSpaceID"].intValue
        let type = CGSSpaceType(rawValue: spaceDictionary["type"].uInt32Value)
        let uuid = spaceDictionary["uuid"].stringValue
        return Space(id: id, type: type, uuid: uuid)
    }

    /**
     The number of `space` on the display that `screenDictionary` describes: its 1-based position among that display's user Spaces, as Mission Control numbers its desktops.

     - Returns:
     The number, or `nil` for a Space that is not a user Space, such as a full-screen app, or that the display does not list.
     */
    static func userSpaceNumber(of space: Space, inScreenDescription screenDictionary: JSON) -> Int? {
        guard space.type == CGSSpaceTypeUser, let spaces = allSpaces(fromScreenDescription: screenDictionary) else {
            return nil
        }

        return spaces.filter { $0.type == CGSSpaceTypeUser }.firstIndex { $0.id == space.id }.map { $0 + 1 }
    }

    static func allSpaces(fromScreenDescription screenDictionary: JSON) -> [Space]? {
        return screenDictionary["Spaces"].array?.map {
            space(fromSpaceDescription: $0)
        }
    }
}
