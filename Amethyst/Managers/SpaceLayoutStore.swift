//
//  SpaceLayoutStore.swift
//  Amethyst
//

import Foundation

/// The kind of display a Space is on. Layouts are kept per kind rather than per display, so a Space keeps its layout when one external display is swapped for another.
enum DisplayKind: String {
    case builtIn = "built-in"
    case external

    init(isBuiltin: Bool) {
        self = isBuiltin ? .builtIn : .external
    }
}

/// A Space as its layout is looked up: the kind of display it is on, and its number among that display's user Spaces.
struct SpaceLayoutKey: Hashable {
    let displayKind: DisplayKind
    let spaceNumber: Int

    var storageKey: String {
        return "\(displayKind.rawValue):\(spaceNumber)"
    }
}

/**
 The layout of every Space, by display kind and Space number.

 A layout picked by hand is saved at once and lasts until it is picked again, so it outlives the Space itself and a quit that never ran `applicationWillTerminate`. A Space with no saved choice takes the default that `space-layouts` gives its number.
 */
final class SpaceLayoutStore {
    static let shared = SpaceLayoutStore(defaults: .standard)
    static let defaultsKey = "space-layout-choices"

    /// The layout of a Space past the end of its display kind's list, or whose listed layout is not in `layouts`.
    static let fallbackLayoutKey = "floating"

    private let defaults: UserDefaults
    // Hotkeys and notifications reach the store from more than one queue, and each save rewrites the whole dictionary.
    private let queue = DispatchQueue(label: "SpaceLayoutStore")

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /**
     The layout key of the Space `key` names.

     - Parameters:
        - key: The Space.
        - configuredDefaults: The `space-layouts` setting: for each display kind, the layout of Spaces 1, 2 and so on.

     - Returns:
     The layout picked by hand for the Space, else its default from `configuredDefaults`, else `fallbackLayoutKey` past the end of that list. `nil` when nothing was picked and the display kind has no list.
     */
    func layoutKey(for key: SpaceLayoutKey, configuredDefaults: [String: [String]]) -> String? {
        if let choice = queue.sync(execute: { choices()[key.storageKey] }) {
            return choice
        }

        guard let defaultLayoutKeys = configuredDefaults[key.displayKind.rawValue] else {
            return nil
        }

        let index = key.spaceNumber - 1
        return defaultLayoutKeys.indices.contains(index) ? defaultLayoutKeys[index] : SpaceLayoutStore.fallbackLayoutKey
    }

    func save(_ layoutKey: String, for key: SpaceLayoutKey) {
        queue.sync {
            var updatedChoices = choices()
            updatedChoices[key.storageKey] = layoutKey
            defaults.set(updatedChoices, forKey: SpaceLayoutStore.defaultsKey)
        }
    }

    func reset() {
        queue.sync {
            defaults.removeObject(forKey: SpaceLayoutStore.defaultsKey)
        }
    }

    private func choices() -> [String: String] {
        return defaults.dictionary(forKey: SpaceLayoutStore.defaultsKey) as? [String: String] ?? [:]
    }
}
