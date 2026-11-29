//
//  CGSpacesInfoTests.swift
//  AmethystTests
//
//  Created by Don Patterson on 10/16/26.
//  Copyright © 2026 Ian Ynda-Hummel. All rights reserved.
//

@testable import Amethyst
import Foundation
import Nimble
import Quick
import Silica
import SwiftyJSON

class CGSpacesInfoTests: QuickSpec {
    override func spec() {
        describe("the screen for a Space") {
            let first = TestScreen(frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))
            let second = TestScreen(frame: CGRect(x: 1000, y: 0, width: 1000, height: 1000))

            func description(of screen: TestScreen, spaces: [Int]) -> JSON {
                return JSON([
                    "Display Identifier": screen.screenID()!,
                    "Current Space": ["ManagedSpaceID": spaces[0], "type": 0],
                    "Spaces": spaces.map { ["ManagedSpaceID": $0, "type": 0] }
                ])
            }

            beforeEach {
                TestScreen.screensHaveSeparateSpaces = true
                TestScreen.availableScreens = [first, second]
                TestScreen.descriptions = [description(of: first, spaces: [11, 12]), description(of: second, spaces: [21, 22])]
            }

            afterEach {
                TestScreen.screensHaveSeparateSpaces = true
                TestScreen.availableScreens = []
                TestScreen.descriptions = []
            }

            it("is the screen of the display that lists the Space") {
                expect(CGSpacesInfo<TestWindow>.screenForSpaceID(12)).to(equal(first))
                expect(CGSpacesInfo<TestWindow>.screenForSpaceID(21)).to(equal(second))
            }

            it("is unknown for a Space no display lists") {
                expect(CGSpacesInfo<TestWindow>.screenForSpaceID(99)).to(beNil())
            }

            it("is unknown when displays share their Spaces") {
                TestScreen.screensHaveSeparateSpaces = false
                expect(CGSpacesInfo<TestWindow>.screenForSpaceID(12)).to(beNil())
            }
        }

        describe("the number of a Space") {
            let screenDescription = JSON([
                "Display Identifier": "display",
                "Spaces": [
                    ["ManagedSpaceID": 11, "type": 0],
                    ["ManagedSpaceID": 12, "type": 4],
                    ["ManagedSpaceID": 13, "type": 0],
                    ["ManagedSpaceID": 14, "type": 0]
                ]
            ])

            it("counts only the user Spaces before it on its display") {
                expect(CGSpacesInfo<TestWindow>.userSpaceNumber(of: Space(id: 11, type: CGSSpaceTypeUser, uuid: ""), inScreenDescription: screenDescription)).to(equal(1))
                expect(CGSpacesInfo<TestWindow>.userSpaceNumber(of: Space(id: 13, type: CGSSpaceTypeUser, uuid: ""), inScreenDescription: screenDescription)).to(equal(2))
                expect(CGSpacesInfo<TestWindow>.userSpaceNumber(of: Space(id: 14, type: CGSSpaceTypeUser, uuid: ""), inScreenDescription: screenDescription)).to(equal(3))
            }

            it("is unknown for a full-screen Space and for a Space the display does not list") {
                expect(CGSpacesInfo<TestWindow>.userSpaceNumber(of: Space(id: 12, type: CGSSpaceType(rawValue: 4), uuid: ""), inScreenDescription: screenDescription)).to(beNil())
                expect(CGSpacesInfo<TestWindow>.userSpaceNumber(of: Space(id: 99, type: CGSSpaceTypeUser, uuid: ""), inScreenDescription: screenDescription)).to(beNil())
            }
        }

        describe("the screen containing a frame") {
            let first = TestScreen(frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))
            let second = TestScreen(frame: CGRect(x: 1000, y: 0, width: 1000, height: 1000))

            beforeEach {
                TestScreen.availableScreens = [first, second]
            }

            afterEach {
                TestScreen.availableScreens = []
            }

            it("is the screen whose display holds the whole frame") {
                expect(TestScreen.screen(containing: CGRect(x: 100, y: 100, width: 200, height: 200))).to(equal(first))
                expect(TestScreen.screen(containing: CGRect(x: 1200, y: 100, width: 100, height: 100))).to(equal(second))
            }

            it("is unknown for a frame straddling two displays") {
                expect(TestScreen.screen(containing: CGRect(x: 900, y: 100, width: 200, height: 200))).to(beNil())
            }

            it("is unknown for a frame outside every display or with no frame at all") {
                expect(TestScreen.screen(containing: CGRect(x: 5000, y: 100, width: 100, height: 100))).to(beNil())
                expect(TestScreen.screen(containing: CGRect.null)).to(beNil())
            }
        }
    }
}
