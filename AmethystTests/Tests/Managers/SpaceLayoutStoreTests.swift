//
//  SpaceLayoutStoreTests.swift
//  AmethystTests
//

@testable import Amethyst
import Nimble
import Quick
import Silica

private final class QuietDelegate: ScreenManagerDelegate {
    typealias Window = TestWindow

    func applyWindowLimit(forScreenManager screenManager: ScreenManager<QuietDelegate>, minimizingIn range: (Int) -> Range<Int>) {}
    func activeWindowSet(forScreenManager screenManager: ScreenManager<QuietDelegate>, on screen: TestScreen) -> WindowSet<TestWindow> {
        return WindowSet<TestWindow>(windows: [], isWindowWithIDActive: { _ in true }, isWindowWithIDFloating: { _ in false }, windowForID: { _ in nil })
    }
    func onReflowInitiation() {}
    func onReflowCompletion() {}
}

class SpaceLayoutStoreTests: QuickSpec {
    override func spec() {
        var suiteName = ""
        var defaults: UserDefaults!
        var store: SpaceLayoutStore!

        beforeEach {
            suiteName = "SpaceLayoutStoreTests-\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suiteName)
            store = SpaceLayoutStore(defaults: defaults)
        }

        afterEach {
            defaults.removePersistentDomain(forName: suiteName)
        }

        describe("the store") {
            let configured = ["built-in": ["wide", "bsp"], "external": ["bsp"]]

            it("gives a Space the default of its display kind and number") {
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 1), configuredDefaults: configured)).to(equal("wide"))
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2), configuredDefaults: configured)).to(equal("bsp"))
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .external, spaceNumber: 1), configuredDefaults: configured)).to(equal("bsp"))
            }

            it("floats a Space past the end of its display kind's list") {
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 3), configuredDefaults: configured)).to(equal("floating"))
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .external, spaceNumber: 2), configuredDefaults: configured)).to(equal("floating"))
            }

            it("gives no layout to a display kind with no list") {
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .external, spaceNumber: 1), configuredDefaults: ["built-in": ["wide"]])).to(beNil())
            }

            it("prefers a saved choice to the default, for that display kind and number only") {
                store.save("tall", for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2))

                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2), configuredDefaults: configured)).to(equal("tall"))
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .external, spaceNumber: 2), configuredDefaults: configured)).to(equal("floating"))
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 1), configuredDefaults: configured)).to(equal("wide"))
            }

            it("keeps saved choices in the defaults it was given, so a new store reads them") {
                store.save("tall", for: SpaceLayoutKey(displayKind: .external, spaceNumber: 4))

                let reopened = SpaceLayoutStore(defaults: defaults)
                expect(reopened.layoutKey(for: SpaceLayoutKey(displayKind: .external, spaceNumber: 4), configuredDefaults: configured)).to(equal("tall"))
                expect(defaults.dictionary(forKey: SpaceLayoutStore.defaultsKey) as? [String: String]).to(equal(["external:4": "tall"]))
            }

            it("keeps a main pane ratio per display, Space number and layout, in the defaults it was given") {
                store.saveMainPaneRatio(0.7, of: "tall", displayID: "left", spaceNumber: 2)
                store.saveMainPaneRatio(0.3, of: "tall", displayID: "right", spaceNumber: 2)

                let reopened = SpaceLayoutStore(defaults: defaults)
                expect(reopened.mainPaneRatio(of: "tall", displayID: "left", spaceNumber: 2)).to(equal(0.7))
                expect(reopened.mainPaneRatio(of: "tall", displayID: "right", spaceNumber: 2)).to(equal(0.3))
                expect(reopened.mainPaneRatio(of: "wide", displayID: "left", spaceNumber: 2)).to(beNil())
                expect(reopened.mainPaneRatio(of: "tall", displayID: "left", spaceNumber: 1)).to(beNil())
            }

            it("forgets every choice on reset") {
                store.save("tall", for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2))
                store.saveMainPaneRatio(0.7, of: "tall", displayID: "left", spaceNumber: 2)
                store.reset()

                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2), configuredDefaults: configured)).to(equal("bsp"))
                expect(store.mainPaneRatio(of: "tall", displayID: "left", spaceNumber: 2)).to(beNil())
            }
        }

        describe("a screen manager") {
            var storage: TestConfigurationStorage!
            var configuration: UserConfiguration!
            var screen: TestScreen!

            func userSpace(_ id: Int) -> Space {
                return Space(id: id, type: CGSSpaceTypeUser, uuid: UUID().uuidString)
            }

            func screenManager() -> ScreenManager<QuietDelegate> {
                return ScreenManager<QuietDelegate>(screen: screen, delegate: QuietDelegate(), userConfiguration: configuration, spaceLayoutStore: store)
            }

            beforeEach {
                storage = TestConfigurationStorage()
                configuration = UserConfiguration(storage: storage)
                configuration.setLayoutKeys(["tall", "wide", "bsp", "floating"])
                storage.set(["built-in": ["wide", "bsp", "fullscreen"], "external": ["bsp"]], forKey: .spaceLayouts)
                screen = TestScreen(frame: CGRect(origin: .zero, size: CGSize(width: 2000, height: 1000)), isBuiltin: true)
            }

            it("takes the default layout of its display kind and Space number") {
                let manager = screenManager()

                manager.updateSpace(to: userSpace(1), number: 2)
                expect(manager.currentLayout?.layoutKey).to(equal("bsp"))
                expect(manager.spaceLayoutKey).to(equal(SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2)))

                manager.updateSpace(to: userSpace(2), number: 1)
                expect(manager.currentLayout?.layoutKey).to(equal("wide"))
            }

            it("floats a Space past the list, and one whose default is not among its layouts") {
                let manager = screenManager()

                manager.updateSpace(to: userSpace(1), number: 4)
                expect(manager.currentLayout?.layoutKey).to(equal("floating"))

                manager.updateSpace(to: userSpace(2), number: 3)
                expect(manager.currentLayout?.layoutKey).to(equal("floating"))
            }

            it("floats a Space whose layout is not among its layouts even when floating is not among them either, and keeps floating out of the cycle") {
                configuration.setLayoutKeys(["tall", "wide", "bsp"])
                let manager = screenManager()

                manager.updateSpace(to: userSpace(1), number: 4)
                expect(manager.currentLayout?.layoutKey).to(equal("floating"))
                expect(manager.layoutsInfo.map { $0.key }).to(equal(["tall", "wide", "bsp"]))
                expect(manager.layoutsInfo.filter { $0.isSelected }).to(beEmpty())

                manager.updateSpace(to: userSpace(2), number: 3)
                expect(manager.currentLayout?.layoutKey).to(equal("floating"))

                manager.cycleLayoutForward()
                expect(manager.currentLayout?.layoutKey).to(equal("tall"))

                manager.updateSpace(to: userSpace(3), number: 5)
                manager.cycleLayoutBackward()
                expect(manager.currentLayout?.layoutKey).to(equal("bsp"))

                manager.updateSpace(to: userSpace(4), number: 1)
                expect(manager.currentLayout?.layoutKey).to(equal("wide"))
            }

            it("takes the first layout when its display kind has no list") {
                storage.set(["external": ["bsp"]], forKey: .spaceLayouts)
                let manager = screenManager()

                manager.updateSpace(to: userSpace(1), number: 2)
                expect(manager.currentLayout?.layoutKey).to(equal("tall"))
            }

            it("saves a selected layout at once, and a recreated Space with the same number takes it") {
                let manager = screenManager()
                manager.updateSpace(to: userSpace(1), number: 2)
                manager.selectLayout("tall")

                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2), configuredDefaults: [:])).to(equal("tall"))

                let other = screenManager()
                other.updateSpace(to: userSpace(9), number: 2)
                expect(other.currentLayout?.layoutKey).to(equal("tall"))
            }

            func ratio(_ manager: ScreenManager<QuietDelegate>, of layoutKey: String) -> CGFloat? {
                manager.selectLayout(layoutKey)
                return (manager.currentLayout as? PanedLayout)?.mainPaneRatio
            }

            it("saves a main pane ratio set by hand at once, and the same layout on a recreated Space with the same display and number takes it") {
                let manager = screenManager()
                manager.updateSpace(to: userSpace(1), number: 2)
                manager.selectLayout("tall")
                manager.updateCurrentLayout { ($0 as? PanedLayout)?.recommendMainPaneRatio(0.7) }

                let other = screenManager()
                other.updateSpace(to: userSpace(9), number: 2)
                expect(ratio(other, of: "tall")).to(equal(0.7))
                expect(ratio(other, of: "wide")).to(equal(0.5))

                other.updateSpace(to: userSpace(10), number: 1)
                expect(ratio(other, of: "tall")).to(equal(0.5))
            }

            it("keeps the ratios of two displays of the same kind apart") {
                let manager = screenManager()
                manager.updateSpace(to: userSpace(1), number: 2)
                manager.selectLayout("tall")
                manager.updateCurrentLayout { ($0 as? PanedLayout)?.recommendMainPaneRatio(0.7) }

                screen = TestScreen(frame: CGRect(origin: .zero, size: CGSize(width: 2000, height: 1000)), isBuiltin: true)
                let other = screenManager()
                other.updateSpace(to: userSpace(2), number: 2)
                expect(ratio(other, of: "tall")).to(equal(0.5))
            }

            it("gives a Space moved to a number with no saved ratio the layout's initial ratio") {
                let manager = screenManager()
                let space = userSpace(1)
                manager.updateSpace(to: space, number: 2)
                manager.selectLayout("tall")
                manager.updateCurrentLayout { ($0 as? PanedLayout)?.recommendMainPaneRatio(0.7) }

                manager.updateSpace(to: space, number: 1)
                expect(ratio(manager, of: "tall")).to(equal(0.5))

                manager.updateSpace(to: space, number: 2)
                expect(ratio(manager, of: "tall")).to(equal(0.7))
            }

            it("neither saves nor restores a ratio on a Space that is not a user Space") {
                let manager = screenManager()
                manager.updateSpace(to: Space(id: 5, type: CGSSpaceType(rawValue: 4), uuid: "full-screen"), number: nil)
                manager.selectLayout("tall")
                manager.updateCurrentLayout { ($0 as? PanedLayout)?.recommendMainPaneRatio(0.7) }

                expect(defaults.dictionary(forKey: SpaceLayoutStore.ratiosDefaultsKey)).to(beNil())
            }

            it("saves a layout reached by cycling") {
                let manager = screenManager()
                manager.updateSpace(to: userSpace(1), number: 1)
                manager.cycleLayoutForward()

                expect(manager.currentLayout?.layoutKey).to(equal("bsp"))
                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 1), configuredDefaults: [:])).to(equal("bsp"))
            }

            it("keeps the layout that is already on when its key is pressed again") {
                let manager = screenManager()
                manager.updateSpace(to: userSpace(1), number: 1)

                manager.selectLayout("tall")
                manager.selectLayout("bsp")
                manager.selectLayout("bsp")

                expect(manager.currentLayout?.layoutKey).to(equal("bsp"))
            }

            it("neither looks up nor saves a Space that is not a user Space") {
                let manager = screenManager()
                manager.updateSpace(to: userSpace(1), number: 2)

                manager.updateSpace(to: Space(id: 5, type: CGSSpaceType(rawValue: 4), uuid: "full-screen"), number: nil)
                expect(manager.spaceLayoutKey).to(beNil())
                expect(manager.currentLayout?.layoutKey).to(equal("bsp"))

                manager.selectLayout("tall")
                expect(defaults.dictionary(forKey: SpaceLayoutStore.defaultsKey)).to(beNil())
            }

            it("looks the layout up again when the display kind changes on the same Space") {
                let manager = screenManager()
                let space = userSpace(1)
                manager.updateSpace(to: space, number: 1)
                expect(manager.currentLayout?.layoutKey).to(equal("wide"))

                screen.isBuiltin = false
                manager.updateSpace(to: space, number: 1)
                expect(manager.spaceLayoutKey).to(equal(SpaceLayoutKey(displayKind: .external, spaceNumber: 1)))
                expect(manager.currentLayout?.layoutKey).to(equal("bsp"))

                manager.updateSpace(to: space, number: 2)
                expect(manager.currentLayout?.layoutKey).to(equal("floating"))
            }
        }

        describe("a Space's main window") {
            it("names the app of each Space by number, with an empty entry or one past the end naming none") {
                let storage = TestConfigurationStorage()
                storage.set(["company.example.one", "", "com.Example.Three"], forKey: .spaceMainWindows)
                let configuration = UserConfiguration(storage: storage)

                expect(configuration.mainApplication(forSpaceNumber: 1)).to(equal("company.example.one"))
                expect(configuration.mainApplication(forSpaceNumber: 2)).to(beNil())
                expect(configuration.mainApplication(forSpaceNumber: 3)).to(equal("com.Example.Three"))
                expect(configuration.mainApplication(forSpaceNumber: 4)).to(beNil())
                expect(configuration.mainApplication(forSpaceNumber: 0)).to(beNil())
            }

            it("names none when the setting is missing") {
                expect(UserConfiguration(storage: TestConfigurationStorage()).mainApplication(forSpaceNumber: 1)).to(beNil())
            }

            it("stops naming one once the setting is taken out of the config file") {
                let storage = TestConfigurationStorage()
                storage.set(["company.example.one"], forKey: .spaceMainWindows)
                let configuration = UserConfiguration(storage: storage)
                configuration.configurationYAML = ["layouts": ["tall"]]
                configuration.loadConfiguration()

                expect(configuration.mainApplication(forSpaceNumber: 1)).to(beNil())
            }

            it("keeps a lookup that answers differently the second time from listing a window twice") {
                var calls = 0
                let ordered = mainWindowsFirst(["x"], mainApplication: "a") { _ -> String? in
                    calls += 1
                    return calls == 1 ? "a" : nil
                }
                expect(ordered).to(equal(["x"]))
            }

            it("puts the main app's windows first and keeps the order within each group") {
                let windows = [("x", "b"), ("y", "a"), ("z", "b"), ("w", "A")]
                let ordered = mainWindowsFirst(windows, mainApplication: "a") { $0.1 }
                expect(ordered.map { $0.0 }).to(equal(["y", "w", "x", "z"]))
            }

            it("keeps the order when the Space has no main app or the app's bundle is unknown") {
                let windows = [("x", "b"), ("y", "a")]
                expect(mainWindowsFirst(windows, mainApplication: nil) { $0.1 }.map { $0.0 }).to(equal(["x", "y"]))
                expect(mainWindowsFirst(windows, mainApplication: "a") { _ in nil }.map { $0.0 }).to(equal(["x", "y"]))
            }

            it("stores a Space's order in the slots its windows hold and leaves other windows in place") {
                expect(placing(["a", "b", "y", "x"], into: ["y", "o", "x", "a", "p", "b"])).to(equal(["a", "o", "b", "y", "p", "x"]))
                expect(placing([String](), into: ["o"])).to(equal(["o"]))
            }
        }
    }
}
