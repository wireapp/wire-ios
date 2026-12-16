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
@testable import WireDataModel

final class EntityActionTests: XCTestCase {
    private final class Context: NSObject, NotificationContext {}

    private struct TestAction: EntityAction {
        enum Failure: Error { case failed }
        typealias Result = Int
        var resultHandler: ResultHandler?
    }

    private final class Handler: EntityActionHandler {
        private let lock = NSLock()
        private var action: TestAction?
        let received = XCTestExpectation(description: "action received")

        func performAction(_ action: TestAction) {
            lock.withLock { self.action = action }
            received.fulfill()
        }

        func succeed() {
            var action = lock.withLock { self.action }
            action?.succeed(with: 42)
        }
    }

    func testLogoutCancelsPendingActionAndIgnoresLateResponse() async {
        let context = Context()
        let handler = Handler()
        let token = TestAction.registerHandler(handler, context: context)
        defer { withExtendedLifetime(token) {} }
        let cancelled = expectation(description: "action cancelled")
        let task = Task {
            var action = TestAction()
            do {
                _ = try await action.perform(in: context)
                XCTFail("Expected cancellation")
            } catch is CancellationError {
                cancelled.fulfill()
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
        await fulfillment(of: [handler.received], timeout: 2)
        context.cancelPendingEntityActions()
        context.cancelPendingEntityActions()
        await fulfillment(of: [cancelled], timeout: 2)
        handler.succeed()
        await task.value
    }

    func testLogoutRejectsNewActions() async {
        let context = Context()
        let handler = Handler()
        handler.received.isInverted = true
        let token = TestAction.registerHandler(handler, context: context)
        defer { withExtendedLifetime(token) {} }
        context.cancelPendingEntityActions()
        var action = TestAction()
        do {
            _ = try await action.perform(in: context)
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected: no request is submitted after logout.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        await fulfillment(of: [handler.received], timeout: 0.1)
    }

    func testTaskCancellationReleasesActionWait() async {
        let context = Context()
        let handler = Handler()
        let token = TestAction.registerHandler(handler, context: context)
        defer { withExtendedLifetime(token) {} }
        let cancelled = expectation(description: "action cancelled")
        let task = Task {
            var action = TestAction()
            do {
                _ = try await action.perform(in: context)
                XCTFail("Expected cancellation")
            } catch is CancellationError {
                cancelled.fulfill()
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
        await fulfillment(of: [handler.received], timeout: 2)
        task.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        handler.succeed()
        await task.value
    }

    func testLogoutDoesNotCancelAnotherAccountsAction() async throws {
        let context = Context()
        let handler = Handler()
        let token = TestAction.registerHandler(handler, context: context)
        defer { withExtendedLifetime(token) {} }
        let task = Task {
            var action = TestAction()
            return try await action.perform(in: context)
        }
        await fulfillment(of: [handler.received], timeout: 2)
        Context().cancelPendingEntityActions()
        handler.succeed()
        let result = try await task.value
        XCTAssertEqual(result, 42)
    }
}
