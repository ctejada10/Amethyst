//
//  WindowVisibilityTests.swift
//  AmethystTests
//

@testable import Amethyst
import Nimble
import Quick

class WindowVisibilityTests: QuickSpec {
    override func spec() {
        describe("tracked windows going on or off screen") {
            it("changes when a tracked window leaves the screen without being destroyed") {
                expect(WindowVisibility.trackedWindowsChanged(tracked: [1, 2], before: [1, 2, 7], after: [1, 7])).to(beTrue())
            }

            it("changes when a tracked window comes back on screen") {
                expect(WindowVisibility.trackedWindowsChanged(tracked: [1, 2], before: [1], after: [1, 2])).to(beTrue())
            }

            it("changes when an app's last window leaves the screen") {
                expect(WindowVisibility.trackedWindowsChanged(tracked: [3], before: [3, 9], after: [9])).to(beTrue())
            }

            it("does not change when only untracked windows come and go") {
                expect(WindowVisibility.trackedWindowsChanged(tracked: [1, 2], before: [1, 2, 7], after: [1, 2, 8])).to(beFalse())
            }

            it("does not change when nothing moved") {
                expect(WindowVisibility.trackedWindowsChanged(tracked: [1, 2], before: [1, 2], after: [1, 2])).to(beFalse())
            }
        }
    }
}
