//
// Wire
// Copyright (C) 2026 Wire Swiss GmbH
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see http://www.gnu.org/licenses/.
//

import XCTest

@testable import Wire

final class CallSecurityKeyUpdatesTests: XCTestCase {

    func testSuppressedChangesEstablishBaseline() {
        var updates = CallSecurityKeyUpdates()
        updates.update(people: [:], at: 0)
        updates.update(people: ["a": "Alice"], at: 2, suppressChanges: true)
        XCTAssertNil(updates.message)
        updates.update(people: ["a": "Alice", "b": "Bob"], at: 5)
        XCTAssertEqual(updates.message, .joined("Bob"))
        updates.reset()
        updates.update(people: ["b": "Bob"], at: 6)
        XCTAssertNil(updates.message)
    }

    func testTwoMessagesThenQuietAndRepeatedSummaries() {
        var updates = CallSecurityKeyUpdates()
        updates.update(people: [:], at: 0)
        updates.update(people: ["a": "Alice"], at: 10)
        updates.update(people: ["a": "Alice", "b": "Bob"], at: 11)
        updates.update(people: ["a": "Alice", "b": "Bob", "c": "Carol"], at: 12)
        updates.tick(at: 14)
        XCTAssertEqual(updates.message, .joined("Bob"))
        updates.tick(at: 18)
        XCTAssertNil(updates.message)
        updates.update(people: ["a": "Alice", "b": "Bob", "c": "Carol", "d": "Dan"], at: 20)
        updates.tick(at: 48)
        XCTAssertEqual(updates.message, .summary(joined: 2, left: 0))
        updates.update(people: ["a": "Alice", "b": "Bob", "c": "Carol"], at: 49)
        updates.tick(at: 52)
        XCTAssertNil(updates.message)
        updates.tick(at: 82)
        XCTAssertEqual(updates.message, .left("Dan"))
        updates.tick(at: 86)
        XCTAssertNil(updates.message)
    }

    func testUnshownLeaveAndReturnCancel() {
        var updates = CallSecurityKeyUpdates()
        updates.update(people: ["a": "Alice"], at: 0)
        updates.update(people: ["a": "Alice", "b": "Bob"], at: 10)
        updates.update(people: ["b": "Bob"], at: 11)
        updates.update(people: ["a": "Alice", "b": "Bob"], at: 12)
        updates.tick(at: 14)
        XCTAssertNil(updates.message)
    }

    func testShownLeaveAndReturnBothAppear() {
        var updates = CallSecurityKeyUpdates()
        updates.update(people: ["a": "Alice"], at: 0)
        updates.update(people: [:], at: 10)
        XCTAssertEqual(updates.message, .left("Alice"))
        updates.update(people: ["a": "Alice"], at: 11)
        updates.tick(at: 14)
        XCTAssertEqual(updates.message, .joined("Alice"))
        updates.tick(at: 18)
        XCTAssertNil(updates.message)
    }

    func testCooldownResetsAfterFourSecondsHidden() {
        var updates = CallSecurityKeyUpdates()
        updates.update(people: [:], at: 0)
        updates.update(people: ["a": "Alice"], at: 10)
        updates.update(people: ["a": "Alice", "b": "Bob"], at: 11)
        updates.tick(at: 18)
        updates.update(people: ["a": "Alice", "b": "Bob", "c": "Carol"], at: 22)
        XCTAssertEqual(updates.message, .joined("Carol"))
    }

    func testChangeDuringCooldownStartsQuietWhenLimitReached() {
        var updates = CallSecurityKeyUpdates()
        updates.update(people: [:], at: 0)
        updates.update(people: ["a": "Alice"], at: 10)
        updates.update(people: ["a": "Alice", "b": "Bob"], at: 11)
        updates.tick(at: 18)
        updates.update(people: ["a": "Alice", "b": "Bob", "c": "Carol"], at: 19)
        XCTAssertNil(updates.message)
        updates.tick(at: 49)
        XCTAssertEqual(updates.message, .joined("Carol"))
    }
}
