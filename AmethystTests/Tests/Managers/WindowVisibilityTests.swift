//
//  WindowVisibilityTests.swift
//  AmethystTests
//

@testable import Amethyst
import CoreGraphics
import Nimble
import Quick

class WindowVisibilityTests: QuickSpec {
    override func spec() {
        describe("tracked windows going on or off screen") {
            func changed(tracked: Set<CGWindowID>, before: Set<CGWindowID>, after: Set<CGWindowID>) -> Bool {
                var changes = WindowVisibilityChanges()
                changes.record(tracked: tracked, before: before, after: after)
                return changes.take()
            }

            it("changes when a tracked window leaves the screen without being destroyed") {
                expect(changed(tracked: [1, 2], before: [1, 2, 7], after: [1, 7])).to(beTrue())
            }

            it("changes when a tracked window comes back on screen") {
                expect(changed(tracked: [1, 2], before: [1], after: [1, 2])).to(beTrue())
            }

            it("changes when an app's last window leaves the screen") {
                expect(changed(tracked: [3], before: [3, 9], after: [9])).to(beTrue())
            }

            it("does not change when only untracked windows come and go") {
                expect(changed(tracked: [1, 2], before: [1, 2, 7], after: [1, 2, 8])).to(beFalse())
            }

            it("does not change when nothing moved") {
                expect(changed(tracked: [1, 2], before: [1, 2], after: [1, 2])).to(beFalse())
            }

            it("keeps a change that one read saw through later reads that saw none, until it is taken") {
                var changes = WindowVisibilityChanges()
                // The first display's window leaves the screen, then another read (a window added on the second display) sees nothing new.
                changes.record(tracked: [1, 2], before: [1, 2], after: [2])
                changes.record(tracked: [1, 2, 3], before: [2], after: [2, 3])
                changes.record(tracked: [1, 2, 3], before: [2, 3], after: [2, 3])

                expect(changes.take()).to(beTrue())
                expect(changes.take()).to(beFalse())
            }
        }
    }
}
