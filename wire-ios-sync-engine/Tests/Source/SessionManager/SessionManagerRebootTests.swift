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

import UIKit
import WireDataModel
import WireFoundation
import WireLoggingSupport
import WireNetwork
import WireSystem
import WireTransport
import XCTest

@testable import WireSyncEngine
@testable import WireSyncEngineSupport

final class SessionManagerRebootTests: XCTestCase {

    @MainActor
    func testRebootLogoutPreservesTheAccountBeforeLoadingAUserSession() async throws {
        let previousBootTime = SessionManager.previousSystemBootTime
        SessionManager.previousSystemBootTime = .distantPast
        defer {
            if let previousBootTime {
                SessionManager.previousSystemBootTime = previousBootTime
            } else {
                ZMKeychain.deleteAllKeychainItems(withAccountName: SessionManager.previousSystemBootTimeContainer)
            }
        }

        let delegate = MockSessionManagerDelegate()
        delegate
            .sessionManagerWillLogoutAccountIDEnvironmentErrorUserSessionCanBeTornDown_MockMethod = { _, _, _, _ in }
        let sut = try SessionManagerTestFactory.make(
            delegate: delegate,
            configuration: SessionManagerConfiguration(authenticateAfterReboot: true)
        )
        let previousAccount = sut.accountManager.selectedAccount
        let credentials = LoginCredentials(emailAddress: "reboot@example.com", usesCompanyLogin: false)
        let account = Account(userName: "Reboot", userIdentifier: UUID(), loginCredentials: credentials)
        sut.accountManager.addAndSelect(account)
        defer {
            sut.accountManager.remove(account)
            if let previousAccount {
                sut.accountManager.select(previousAccount)
            }
        }

        XCTAssertNil(sut.activeUserSession)

        await sut.start(connectionOptions: UIScene.ConnectionOptions())

        let callbacks = delegate.sessionManagerWillLogoutAccountIDEnvironmentErrorUserSessionCanBeTornDown_Invocations
        XCTAssertEqual(callbacks.count, 1)
        let callback = try XCTUnwrap(callbacks.first)
        XCTAssertEqual(callback.accountID, account.userIdentifier)
        let error = try XCTUnwrap(callback.error as NSError?)
        XCTAssertEqual(error.userSessionErrorCode, .needsAuthenticationAfterReboot)
        XCTAssertEqual(error.userInfo[ZMUserLoginCredentialsKey] as? LoginCredentials, credentials)
        XCTAssertEqual(sut.activeUnauthenticatedSession.accountId, account.userIdentifier)
        XCTAssertEqual(sut.accountManager.selectedAccount, account)
        XCTAssertNil(sut.activeUserSession)
    }

}
