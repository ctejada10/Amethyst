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

/// Records, for each write, whether it ran on the main thread.
private final class ThreadRecordingDefaults: UserDefaults {
    private let lock = NSLock()
    private var writes: [Bool] = []

    var writesOnMainThread: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return writes
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.lock()
        writes.append(Thread.isMainThread)
        lock.unlock()
        super.set(value, forKey: defaultName)
    }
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

            it("forgets every choice on reset") {
                store.save("tall", for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2))
                store.reset()

                expect(store.layoutKey(for: SpaceLayoutKey(displayKind: .builtIn, spaceNumber: 2), configuredDefaults: configured)).to(equal("bsp"))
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

            it("picks and saves a layout on the main queue, where Space changes run, whichever queue asked") {
                let recordingSuite = "SpaceLayoutStoreTests-threads-\(UUID().uuidString)"
                let recording = ThreadRecordingDefaults(suiteName: recordingSuite)!
                defer { recording.removePersistentDomain(forName: recordingSuite) }
                let manager = ScreenManager<QuietDelegate>(screen: screen, delegate: QuietDelegate(), userConfiguration: configuration, spaceLayoutStore: SpaceLayoutStore(defaults: recording))
                manager.updateSpace(to: userSpace(1), number: 1)

                DispatchQueue.global(qos: .userInitiated).async {
                    manager.cycleLayoutForward()
                    manager.cycleLayoutBackward()
                    manager.selectLayout("tall")
                }

                expect(recording.writesOnMainThread).toEventually(equal([true, true, true]))
                expect(manager.currentLayout?.layoutKey).to(equal("tall"))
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
    }
}
