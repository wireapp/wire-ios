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

import Foundation

/// Presents changes to the people in a call. Times are monotonic seconds.
struct CallSecurityKeyUpdates {

    enum Message: Equatable {
        case joined(String)
        case left(String)
        case summary(joined: Int, left: Int)
    }

    private struct Event {
        let id: String
        let message: Message

        var isJoin: Bool {
            if case .joined = message { return true }
            return false
        }
    }

    private(set) var message: Message?
    private var people: [String: String]?
    private var pending: Event?
    private var counted: [Event] = []
    private var deadline: TimeInterval?
    private var quiet = false
    private var shownInRow = 0
    private var hiddenAt: TimeInterval?

    private let hold: TimeInterval = 4
    private let quietPeriod: TimeInterval = 30

    mutating func reset() {
        self = Self()
    }

    /// The first list and suppressed changes establish the baseline.
    mutating func update(people next: [String: String], at time: TimeInterval, suppressChanges: Bool = false) {
        tick(at: time)
        let previous = people
        people = next
        guard let previous, !suppressChanges else { return }

        for id in previous.keys.sorted() where next[id] == nil {
            enqueue(Event(id: id, message: .left(previous[id] ?? "")), at: time)
        }
        for id in next.keys.sorted() where previous[id] == nil {
            if !dropUnshownLeave(id: id) {
                enqueue(Event(id: id, message: .joined(next[id] ?? "")), at: time)
            }
        }
    }

    /// Advance scheduled transitions to the supplied time.
    mutating func tick(at time: TimeInterval) {
        while let deadline, deadline <= time {
            self.deadline = nil
            if quiet {
                if message != nil {
                    hide(at: deadline)
                    startQuiet(at: deadline)
                } else if counted.isEmpty {
                    quiet = false
                } else {
                    let events = counted
                    counted = []
                    let joins = events.filter(\.isJoin).count
                    let next: Message = events.count == 1
                        ? events[0].message
                        : .summary(joined: joins, left: events.count - joins)
                    show(next, at: deadline)
                }
            } else if let pending {
                self.pending = nil
                show(pending.message, at: deadline)
            } else {
                hide(at: deadline)
                if !counted.isEmpty { startQuiet(at: deadline) }
            }
        }
    }

    private mutating func show(_ next: Message, at time: TimeInterval) {
        message = next
        shownInRow += 1
        deadline = time + hold
    }

    private mutating func hide(at time: TimeInterval) {
        message = nil
        hiddenAt = time
    }

    private mutating func startQuiet(at time: TimeInterval) {
        quiet = true
        shownInRow = 0
        deadline = time + quietPeriod
    }

    private mutating func enqueue(_ event: Event, at time: TimeInterval) {
        if quiet {
            counted.append(event)
            return
        }
        if message == nil {
            if let hiddenAt, time - hiddenAt >= hold { shownInRow = 0 }
            if shownInRow < 2 {
                show(event.message, at: time)
            } else {
                counted.append(event)
                startQuiet(at: time)
            }
        } else if pending == nil, shownInRow < 2 {
            pending = event
        } else {
            counted.append(event)
        }
    }

    private mutating func dropUnshownLeave(id: String) -> Bool {
        if let pending, pending.id == id, !pending.isJoin {
            self.pending = nil
            return true
        }
        let count = counted.count
        counted.removeAll { $0.id == id && !$0.isJoin }
        return count != counted.count
    }
}
