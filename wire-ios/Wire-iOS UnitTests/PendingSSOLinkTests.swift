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

final class PendingSSOLinkTests: XCTestCase {

    private let ssoURL = URL(string: "wire://start-sso/wire-3f2b8c1e-5d47-4a96-9e0b-7c1d2a6f8b34")!

    func testSSOLinkReceivedWhileInactiveIsDeliveredOnceOnActivation() {
        var pending = SceneDelegate.PendingSSOLink()

        XCTAssertTrue(pending.deferIfNeeded(ssoURL, activationState: .foregroundInactive))
        XCTAssertEqual(pending.takeURL(), ssoURL)
        XCTAssertNil(pending.takeURL())
    }

    func testClearedSSOLinkIsNotDelivered() {
        var pending = SceneDelegate.PendingSSOLink()

        XCTAssertTrue(pending.deferIfNeeded(ssoURL, activationState: .foregroundInactive))
        pending.clear()
        XCTAssertNil(pending.takeURL())
    }

    func testSSOLinkReceivedWhileActiveIsNotDeferred() {
        var pending = SceneDelegate.PendingSSOLink()

        XCTAssertFalse(pending.deferIfNeeded(ssoURL, activationState: .foregroundActive))
        XCTAssertNil(pending.takeURL())
    }

    func testBackendLinkReceivedWhileInactiveIsNotDeferred() throws {
        var pending = SceneDelegate.PendingSSOLink()
        let url = try XCTUnwrap(URL(string: "wire://access/?config=https%3A%2F%2Fexample.com%2Fconfig.json"))

        XCTAssertFalse(pending.deferIfNeeded(url, activationState: .foregroundInactive))
        XCTAssertNil(pending.takeURL())
    }
}
