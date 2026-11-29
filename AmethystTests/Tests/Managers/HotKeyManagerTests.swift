//
//  HotKeyManagerTests.swift
//  Amethyst
//
//  Created by Ian Ynda-Hummel on 4/18/17.
//  Copyright © 2017 Ian Ynda-Hummel. All rights reserved.
//

@testable import Amethyst
import Nimble
import Quick
import Silica

class HotKeyManagerTests: QuickSpec {
    override func spec() {
        describe("hotKeyNameToDefaultsKey") {
            it("has the right number of screens") {
                let keyMapping = HotKeyManager<SIApplication>.hotKeyNameToDefaultsKey()
                let screenCommands = keyMapping.filter { $0[1].hasPrefix(CommandKey.focusScreenPrefix.rawValue) }
                expect(screenCommands.count).to(equal(7))
            }
        }

        describe("layout commands") {
            it("run on the main queue, where Space changes run, whichever queue the hot key fires on") {
                let ran = DispatchSemaphore(value: 0)
                var ranOnMainThread = false
                let command = HotKeyManager<SIApplication>.onMainQueue {
                    ranOnMainThread = Thread.isMainThread
                    ran.signal()
                }

                DispatchQueue.global(qos: .userInitiated).async(execute: command)

                // Spins this thread's run loop, so the main queue drains whether or not the test runs on the main thread.
                var finished = false
                let deadline = Date().addingTimeInterval(5)
                while !finished && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
                    finished = ran.wait(timeout: .now()) == .success
                }

                expect(finished).to(beTrue())
                expect(ranOnMainThread).to(beTrue())
            }
        }
    }
}
