//
//  WindowVisibilityTests.swift
//  AmethystTests
//

@testable import Amethyst
import AppKit
import CoreGraphics
import Foundation
import Nimble
import Quick

private final class ReleaseCountingDelegate: MouseStateKeeperDelegate {
    var releases = 0
    func recommendMainPaneRatio(_ ratio: CGFloat) {}
    func swapDraggedWindowWithDropzone(_ draggedWindow: TestWindow) {}
    func mouseButtonReleased() { releases += 1 }
}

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

        describe("the once-a-second check during a mouse gesture") {
            let now = Date()

            it("reflows while no button is down") {
                expect(MouseState<TestWindow>.pointing.holdsReflow(at: now, threshold: 0.15)).to(beFalse())
            }

            it("waits while a button is down or a window is dragged") {
                expect(MouseState<TestWindow>.clicking.holdsReflow(at: now, threshold: 0.15)).to(beTrue())
                expect(MouseState<TestWindow>.dragging.holdsReflow(at: now, threshold: 0.15)).to(beTrue())
            }

            it("waits just after a drag, while its move may still arrive") {
                let state = MouseState<TestWindow>.doneDragging(atTime: now.addingTimeInterval(-0.05))
                expect(state.holdsReflow(at: now, threshold: 0.15)).to(beTrue())
            }

            it("reflows once a finished drag has settled") {
                let state = MouseState<TestWindow>.doneDragging(atTime: now.addingTimeInterval(-1))
                expect(state.holdsReflow(at: now, threshold: 0.15)).to(beFalse())
            }
        }

        describe("a released mouse button") {
            func event(_ type: NSEvent.EventType) -> NSEvent {
                return NSEvent.mouseEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 0
                )!
            }

            it("tells the delegate after a click, which may have closed another app's window") {
                let delegate = ReleaseCountingDelegate()
                let keeper = MouseStateKeeper(delegate: delegate)
                keeper.handleMouseEvent(anEvent: event(.leftMouseDown))
                expect(delegate.releases).to(equal(0))
                keeper.handleMouseEvent(anEvent: event(.leftMouseUp))
                expect(delegate.releases).to(equal(1))
            }

            it("tells the delegate after a drag too") {
                let delegate = ReleaseCountingDelegate()
                let keeper = MouseStateKeeper(delegate: delegate)
                keeper.handleMouseEvent(anEvent: event(.leftMouseDown))
                keeper.handleMouseEvent(anEvent: event(.leftMouseDragged))
                keeper.handleMouseEvent(anEvent: event(.leftMouseUp))
                expect(delegate.releases).to(equal(1))
            }
        }
    }
}
