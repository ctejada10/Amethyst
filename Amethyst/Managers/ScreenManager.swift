//
//  ScreenManager.swift
//  Amethyst
//
//  Created by Ian Ynda-Hummel on 12/23/15.
//  Copyright © 2015 Ian Ynda-Hummel. All rights reserved.
//

import Cocoa
import Foundation
import Silica

/// Records reflow requests that were dropped before any window moved.
/// Information about a layout for display in menus
struct LayoutMenuItemInfo {
    let key: String
    let name: String
    let isSelected: Bool
}

protocol ScreenManagerDelegate: AnyObject {
    associatedtype Window: WindowType
    func applyWindowLimit(forScreenManager screenManager: ScreenManager<Self>, minimizingIn range: (_ windowCount: Int) -> Range<Int>)
    func activeWindowSet(forScreenManager screenManager: ScreenManager<Self>, on screen: Window.Screen) -> WindowSet<Window>
    func onReflowInitiation()
    func onReflowCompletion()
}

final class ScreenManager<Delegate: ScreenManagerDelegate>: NSObject, Codable {
    typealias Window = Delegate.Window
    typealias Screen = Window.Screen

    enum CodingKeys: String, CodingKey {
        case layoutsBySpaceUUID
    }

    weak var delegate: Delegate?

    private(set) var screen: Screen?
    private(set) var space: Space?
    /// The display kind and number of `space`, which pick its layout. `nil` while `space` is not a user Space.
    private(set) var spaceLayoutKey: SpaceLayoutKey?

    /// The last window that has been focused on the screen. This value is updated by the notification observations in
    /// `ObserveApplicationNotifications`.
    private(set) var lastFocusedWindow: Window?
    private let userConfiguration: UserConfiguration
    private let spaceLayoutStore: SpaceLayoutStore

    private let reflowOperationDispatchQueue = DispatchQueue(
        label: "ScreenManager.reflowOperationQueue",
        qos: .utility,
        attributes: [],
        autoreleaseFrequency: .inherit,
        target: nil
    )
    private let reflowOperationQueue = OperationQueue()

    private var layouts: [Layout<Window>] = []
    private var layoutsBySpaceUUID: [String: [Layout<Window>]] = [:]
    private var currentLayoutIndex: Int = 0
    /// The built-in Floating layout, on while the Space's layout is not among `layouts`. It is kept out of the cycle.
    private var fallbackLayout: Layout<Window>?
    var currentLayout: Layout<Window>? {
        if let fallbackLayout {
            return fallbackLayout
        }
        guard !layouts.isEmpty else {
            return nil
        }
        return layouts[currentLayoutIndex]
    }

    /// Returns layout info for all layouts in this screen manager, including selection state
    var layoutsInfo: [LayoutMenuItemInfo] {
        return layouts.enumerated().map { index, layout in
            LayoutMenuItemInfo(
                key: layout.layoutKey,
                name: layout.layoutName,
                isSelected: fallbackLayout == nil && index == currentLayoutIndex
            )
        }
    }

    private let layoutNameWindowController: LayoutNameWindowController
    private lazy var layoutHUD = LayoutHUD()

    init(screen: Screen, delegate: Delegate, userConfiguration: UserConfiguration, spaceLayoutStore: SpaceLayoutStore = .shared) {
        self.screen = screen
        self.delegate = delegate
        self.userConfiguration = userConfiguration
        self.spaceLayoutStore = spaceLayoutStore

        layoutNameWindowController = LayoutNameWindowController(windowNibName: "LayoutNameWindow")

        super.init()

        layouts = LayoutType.layoutsWithConfiguration(userConfiguration)

        reflowOperationQueue.underlyingQueue = reflowOperationDispatchQueue
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let layoutsBySpaceUUID = try values.decode([String: [[String: Data]]].self, forKey: .layoutsBySpaceUUID)

        self.userConfiguration = UserConfiguration.shared
        self.layoutsBySpaceUUID = try layoutsBySpaceUUID.mapValues { keyedLayouts -> [Layout<Window>] in
            return try ScreenManager<Delegate>.decodedLayouts(from: keyedLayouts, userConfiguration: UserConfiguration.shared)
        }

        layoutNameWindowController = LayoutNameWindowController(windowNibName: "LayoutNameWindow")
        spaceLayoutStore = .shared

        super.init()

        layouts = LayoutType.layoutsWithConfiguration(userConfiguration)

        reflowOperationQueue.underlyingQueue = reflowOperationDispatchQueue
    }

    /**
     Takes the list of layouts and inserts decoded layouts where appropriate.

     - Parameters:
        - encodedLayouts: A list of encoded layouts to be restored.
        - userConfiguration: User configuration defining the list of layouts.
     */
    static func decodedLayouts(from encodedLayouts: [[String: Data]], userConfiguration: UserConfiguration) throws -> [Layout<Window>] {
        let layouts: [Layout<Window>] = LayoutType.layoutsWithConfiguration(userConfiguration)
        var decodedLayouts: [Layout<Window>] = encodedLayouts.compactMap { layout in
            guard let keyData = layout["key"], let key = String(data: keyData, encoding: .utf8) else {
                return nil
            }

            guard let data = layout["data"] else {
                return nil
            }

            do {
                return try LayoutType<Window>.decoded(data: data, key: key)
            } catch {
                log.error("Failed to to decode layout: \(key)")
            }

            return nil
        }

        // Yes this is quadratic, but if your layout list is long enough for that to be significant what are you even doing?
        return layouts.map { layout -> Layout<Window> in
            guard let decodedLayoutIndex = decodedLayouts.firstIndex(where: { $0.layoutKey == layout.layoutKey }) else {
                return layout
            }

            return decodedLayouts.remove(at: decodedLayoutIndex)
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        let layoutsBySpaceUUID = try self.layoutsBySpaceUUID.mapValues { layouts in
            return try layouts.map { layout -> [String: Data] in
                let layoutKey = layout.layoutKey.data(using: .utf8)!
                let encodedLayout = try LayoutType.encoded(layout: layout)
                return ["key": layoutKey, "data": encodedLayout]
            }
        }
        try values.encode(layoutsBySpaceUUID, forKey: .layoutsBySpaceUUID)
    }

    func updateScreen(to screen: Screen) {
        self.screen = screen
    }

    /**
     Moves the screen manager to `space` and gives it the layout of its display kind and number, and the main pane ratios saved for its display and number.

     - Parameters:
        - space: The Space now current on the screen.
        - number: The number of `space` among the user Spaces of its display, or `nil` when it is not a user Space.

     Nothing changes when the Space, its number and the display kind are all as before. A Space that is not a user Space keeps the current layout and is never looked up or saved.
     */
    func updateSpace(to space: Space, number: Int?) {
        let spaceLayoutKey = number.flatMap { number in
            screen.map { SpaceLayoutKey(displayKind: DisplayKind(isBuiltin: $0.isBuiltin), spaceNumber: number) }
        }

        guard space != self.space || spaceLayoutKey != self.spaceLayoutKey else {
            return
        }

        self.space = space
        self.spaceLayoutKey = spaceLayoutKey

        if let layouts = layoutsBySpaceUUID[space.uuid] {
            self.layouts = layouts
        } else {
            self.layouts = LayoutType.layoutsWithConfiguration(userConfiguration)
            layoutsBySpaceUUID[space.uuid] = layouts
        }

        guard let spaceLayoutKey else {
            if !layouts.indices.contains(currentLayoutIndex) {
                currentLayoutIndex = 0
            }
            return
        }

        if let ratioSpace {
            for layout in layouts {
                guard let panedLayout = Self.ratioLayout(layout) else {
                    continue
                }
                // A Space moved to a slot with no saved ratio goes back to the layout's initial ratio rather than keep its old slot's.
                let ratio = spaceLayoutStore.mainPaneRatio(of: layout.layoutKey, displayID: ratioSpace.displayID, spaceNumber: ratioSpace.spaceNumber)
                    ?? (LayoutType<Window>.layoutForKey(layout.layoutKey) as? PanedLayout)?.mainPaneRatio
                if let ratio {
                    panedLayout.recommendMainPaneRatio(ratio)
                }
            }
        }

        fallbackLayout = nil
        guard let layoutKey = spaceLayoutStore.layoutKey(for: spaceLayoutKey, configuredDefaults: userConfiguration.spaceLayouts()) else {
            currentLayoutIndex = 0
            return
        }

        if let index = layouts.firstIndex(where: { $0.layoutKey == layoutKey }) {
            currentLayoutIndex = index
        } else {
            fallbackLayout = LayoutType<Window>.layoutForKey(SpaceLayoutStore.fallbackLayoutKey)
        }
    }

    func distributeEvent(_ change: Change<Window>) {
        switch change {
        case let .add(window: window):
            lastFocusedWindow = window
        case let .focusChanged(window):
            lastFocusedWindow = window
        case let .remove(window):
            if lastFocusedWindow == window {
                lastFocusedWindow = nil
            }
        case .windowSwap, .applicationActivate, .applicationDeactivate, .spaceChange, .layoutChange, .tabChange, .none, .unknown:
            break
        }

        log.debug("Screen: \(screen?.screenID() ?? "unknown") reflow -- Window Change: \(change)")

        guard let space, let layouts = layoutsBySpaceUUID[space.uuid] else {
            log.warning("Trying to distribute an event to a screen with no space")
            return
        }

        for layout in layouts {
            if let layout = layout as? StatefulLayout {
                layout.updateWithChange(change)
            }
        }
    }

    func setNeedsReflow() {
        reflowOperationQueue.cancelAllOperations()

        log.debug("Screen: \(screen?.screenID() ?? "unknown") reflow")

        DispatchQueue.main.async {
            self.minimizeWindows()
            self.reflow()
        }
    }

    private func minimizeWindows() {
        let mainPaneCount = (currentLayout as? PanedLayout)?.mainPaneCount ?? 0

        guard UserConfiguration.shared.tilingEnabled, let windowLimit = UserConfiguration.shared.windowMaxCount() else {
            return
        }
        let shouldInsertAtFront = UserConfiguration.shared.sendNewWindowsToMainPane()
        delegate?.applyWindowLimit(forScreenManager: self, minimizingIn: { windowCount in
            if windowLimit > windowCount {
                // Not enough windows to minimize.
                return 0 ..< 0
            }
            if !(currentLayout is PanedLayout) {
                // Minimize from the back, for layouts like floating/fullscreen.
                if shouldInsertAtFront {
                    return windowLimit ..< windowCount
                } else {
                    return 0 ..< windowCount - windowLimit
                }
            }
            if windowLimit <= mainPaneCount {
                // Don't minimize main panes. This allowing varying main pane count to pin windows.
                guard windowCount >= mainPaneCount else {return 0 ..< 0}
                return mainPaneCount ..< windowCount
            }
            // Minimize the oldest non-main panes.
            if shouldInsertAtFront {
                return windowLimit ..< windowCount
            } else {
                return mainPaneCount ..< windowCount + mainPaneCount - windowLimit
            }
        })
    }

    private func reflow() {
        guard let screen = screen else {
            logSkippedReflow("the screen manager has no screen")
            return
        }

        let screenID = screen.screenID() ?? "unknown"

        guard userConfiguration.tilingEnabled else {
            logSkippedReflow("tiling is disabled", on: screenID)
            return
        }

        guard space?.type == CGSSpaceTypeUser else {
            logSkippedReflow("the current Space is not a user Space", on: screenID, expected: true)
            return
        }

        // During rapid Space transitions, activation/focus notifications can arrive before
        // this screen manager updates its tracked Space. Skip reflow if state is stale.
        let currentSpace = CGSpacesInfo<Window>.currentSpaceForScreen(screen)
        guard let currentSpace = currentSpace, currentSpace.id == space?.id else {
            let tracked = space.map { String($0.id) } ?? "none"
            let current = currentSpace.map { String($0.id) } ?? "none"
            logSkippedReflow("the tracked Space \(tracked) is not the current Space \(current)", on: screenID)
            return
        }

        guard let windows = delegate?.activeWindowSet(forScreenManager: self, on: screen) else {
            logSkippedReflow("no window set is available", on: screenID)
            return
        }

        guard let layout = currentLayout else {
            logSkippedReflow("no layout is selected", on: screenID)
            return
        }

        guard let frameAssignments = layout.frameAssignments(windows, on: screen) else {
            logSkippedReflow("the \(layout.layoutName) layout produced no frame assignments", on: screenID)
            return
        }

        // TODO: fix mff
//        let mouseFollowsFocus = userConfiguration.mouseFollowsFocus()

        let completeOperation = BlockOperation()

        // The complete operation should execute the completion delegate call
        completeOperation.addExecutionBlock { [unowned completeOperation, weak self] in
            if completeOperation.isCancelled {
                return
            }

            DispatchQueue.main.async {
                self?.delegate?.onReflowCompletion()
                // TODO: fix mff
//                if mouseFollowsFocus {
//                    if case .windowSwap(let window, _) = event {
//                        window.focus()
//                    }
//                }
            }
        }

        // The completion should be dependent on all assignments finishing
        frameAssignments.forEach { completeOperation.addDependency($0) }

        // Start the operation
        delegate?.onReflowInitiation()
        reflowOperationQueue.addOperations(frameAssignments, waitUntilFinished: false)
        reflowOperationQueue.addOperation(completeOperation)
    }

    /// Logs why a reflow request was dropped: as a warning, or as information for an expected drop such as a full-screen Space being frontmost.
    private func logSkippedReflow(_ reason: String, on screenID: String = "unknown", expected: Bool = false) {
        let message = "Reflow skipped on screen \(screenID): \(reason)"
        if expected {
            log.info(message)
        } else {
            log.warning(message)
        }
    }

    func updateCurrentLayout(_ updater: (Layout<Window>) -> Void) {
        guard let layout = currentLayout else {
            return
        }
        let panedLayout = Self.ratioLayout(layout)
        let oldRatio = panedLayout?.mainPaneRatio
        updater(layout)
        if let ratioSpace, let panedLayout, panedLayout.mainPaneRatio != oldRatio {
            spaceLayoutStore.saveMainPaneRatio(panedLayout.mainPaneRatio, of: layout.layoutKey, displayID: ratioSpace.displayID, spaceNumber: ratioSpace.spaceNumber)
        }
        setNeedsReflow()
    }

    /// Where the current Space's main pane ratios are saved: its display and its number there. `nil` while the Space is not a user Space.
    private var ratioSpace: (displayID: String, spaceNumber: Int)? {
        guard let spaceLayoutKey, let displayID = screen?.screenID() else {
            return nil
        }
        return (displayID, spaceLayoutKey.spaceNumber)
    }

    /// `layout` as a layout whose main pane ratio is saved per Space. A custom layout keeps its ratio in its own script state, and its `mainPaneRatio` is always 1, so it is left out.
    private static func ratioLayout(_ layout: Layout<Window>) -> PanedLayout? {
        return layout is CustomLayout<Window> ? nil : layout as? PanedLayout
    }

    /// Cycles to the next layout. From the fallback layout, that is the first one.
    func cycleLayoutForward() {
        setCurrentLayoutIndex(fallbackLayout == nil ? (currentLayoutIndex + 1) % layouts.count : 0)
    }

    /// Cycles to the previous layout. From the fallback layout, that is the last one.
    func cycleLayoutBackward() {
        let index = fallbackLayout == nil ? currentLayoutIndex : layouts.count
        setCurrentLayoutIndex((index == 0 ? layouts.count : index) - 1)
    }

    /// Selects the layout `layoutString` names. Selecting the layout that is already on keeps it.
    func selectLayout(_ layoutString: String) {
        guard let layoutIndex = layouts.firstIndex(where: { $0.layoutKey == layoutString }) else {
            return
        }

        setCurrentLayoutIndex(layoutIndex)
    }

    /// Makes the layout at `index` current, saves it as the choice of the current Space's display kind and number, and reflows.
    private func setCurrentLayoutIndex(_ index: Int) {
        guard layouts.indices.contains(index) else {
            return
        }

        currentLayoutIndex = index
        fallbackLayout = nil
        setNeedsReflow()

        if let spaceLayoutKey {
            spaceLayoutStore.save(layouts[index].layoutKey, for: spaceLayoutKey)
        }
    }

    func shrinkMainPane() {
        guard let panedLayout = currentLayout as? PanedLayout else {
            return
        }
        panedLayout.shrinkMainPane()
    }

    func expandMainPane() {
        guard let panedLayout = currentLayout as? PanedLayout else {
            return
        }
        panedLayout.expandMainPane()
    }

    func nextWindowIDCounterClockwise() -> Window.WindowID? {
        guard let layout = currentLayout as? StatefulLayout else {
            return nil
        }

        return layout.nextWindowIDCounterClockwise()
    }

    func nextWindowIDClockwise() -> Window.WindowID? {
        guard let statefulLayout = currentLayout as? StatefulLayout else {
            return nil
        }

        return statefulLayout.nextWindowIDClockwise()
    }

    /// What the layout HUD shows for the current layout, or `nil` when there is none.
    func layoutHUDContent() -> LayoutHUD.Content? {
        return currentLayout.map { LayoutHUD.content(forLayoutKey: $0.layoutKey, layoutName: $0.layoutName) }
    }

    /// Shows the current layout's tile at the bottom of this screen, whatever enables-layout-hud says, since only display-current-layout asks for it.
    func displayLayoutHUD() {
        guard space?.type == CGSSpaceTypeUser, let content = layoutHUDContent(), let screenID = screen?.screenID() else {
            return
        }

        DispatchQueue.main.async {
            // The display can go away before the main queue gets here; then there is no tile to show.
            guard let nsScreen = AMScreen.availableScreen(withID: screenID)?.screen else {
                return
            }
            self.layoutHUD.show(content, on: nsScreen)
        }
    }

    /// Shows whether tiling is enabled or disabled, following the same preference as the layout HUD. The HUD window is
    /// created and shown on the main thread, whichever thread toggled tiling.
    func displayTilingStateHUD() {
        guard userConfiguration.enablesLayoutHUD() else {
            return
        }

        let title = userConfiguration.tilingEnabled ? "Tiling Enabled" : "Tiling Disabled"
        DispatchQueue.main.async {
            self.displayCustomHUD(title: title)
        }
    }

    @objc func hideLayoutHUD(_ sender: AnyObject) {
        layoutNameWindowController.close()
    }

    func displayCustomHUD(title: String, description: String = "") {
        guard let screen = screen else {
            return
        }

        guard space?.type == CGSSpaceTypeUser else {
            return
        }

        defer {
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideLayoutHUD(_:)), object: nil)
            perform(#selector(hideLayoutHUD(_:)), with: nil, afterDelay: 0.6)
        }

        guard let layoutNameWindow = layoutNameWindowController.window as? LayoutNameWindow else {
            return
        }

        // Use new displayNotification method with dynamic sizing
        layoutNameWindow.displayNotification(title: title, description: description)

        // Center the window after resizing
        let screenFrame = screen.frame()
        let screenCenter = CGPoint(x: screenFrame.midX, y: screenFrame.midY)
        let windowOrigin = CGPoint(
            x: screenCenter.x - layoutNameWindow.frame.width / 2.0,
            y: screenCenter.y - layoutNameWindow.frame.height / 2.0
        )
        layoutNameWindow.setFrameOrigin(NSPointFromCGPoint(windowOrigin))

        layoutNameWindowController.showWindow(self)
    }
}

extension ScreenManager: Comparable {
    static func < (lhs: ScreenManager<Delegate>, rhs: ScreenManager<Delegate>) -> Bool {
        guard let lhsScreen = lhs.screen, let rhsScreen = rhs.screen else {
            return false
        }

        let originX1 = lhsScreen.frameWithoutDockOrMenu().origin.x
        let originX2 = rhsScreen.frameWithoutDockOrMenu().origin.x

        return originX1 < originX2
    }
}
