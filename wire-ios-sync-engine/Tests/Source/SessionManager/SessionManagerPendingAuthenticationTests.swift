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

import WireDataModel
import WireTransport
import WireTransportSupport

@testable import WireSyncEngine
@testable import WireSyncEngineSupport

final class SessionManagerPendingAuthenticationTests: ZMUserSessionTestsBase {

    @MainActor
    func testCompletingAuthenticationWakesRegistrationAfterDeliveringCredentialsToAnExistingSession() async throws {
        let delegate = MockSessionManagerDelegate()
        delegate
            .sessionManagerWillLogoutAccountIDEnvironmentErrorUserSessionCanBeTornDown_MockMethod = { _, _, _, _ in }
        let manager = try SessionManagerTestFactory.make(delegate: delegate, environment: backendEnvironment)
        let userSession = try XCTUnwrap(sut)
        let account = userSession.account
        let email = "pending@example.com"
        let credentials = UserEmailCredentials(email: email, password: "password")
        account.loginCredentials = LoginCredentials(emailAddress: email, usesCompanyLogin: false)
        ZMUser.selfUser(in: uiMOC).remoteIdentifier = account.userIdentifier
        let previousAccount = manager.accountManager.selectedAccount
        manager.accountManager.addAndSelect(account)
        defer {
            manager.accountManager.remove(account)
            if let previousAccount {
                manager.accountManager.select(previousAccount)
            }
            try? backendEnvironment.cookieStorage(for: account).removeCookies()
        }

        try cookieStorage.storeCookies(validCookies)
        try backendEnvironment.cookieStorage(for: account).storeCookies(validCookies)
        manager.configure(session: userSession, for: account)
        manager.markNetworkSessionsAsReady(false)
        manager.setActiveUserSession(userSession)
        syncMOC.performGroupedAndWait {
            let selfUser = ZMUser.selfUser(in: self.syncMOC)
            selfUser.remoteIdentifier = account.userIdentifier
            selfUser.emailAddress = email
            userSession.applicationStatusDirectory.clientRegistrationStatus.didFail(toRegisterClient: NSError
                .userSessionError(code: .needsPasswordToRegisterClient, userInfo: nil))
        }
        await uiMOC.perform(schedule: .enqueued) {}
        XCTAssertNotNil(userSession.pendingClientRegistrationError)

        let unauthenticatedSession = manager.activeUnauthenticatedSession
        unauthenticatedSession.authenticationStatus.prepareForLogin(with: credentials)
        let requestsAvailable = expectation(forNotification: .requestAvailableNotification, object: nil) { _ in
            let deliveredCredentials = userSession.applicationStatusDirectory.clientRegistrationStatus.emailCredentials
            return deliveredCredentials?.email == credentials.email &&
                deliveredCredentials?.password == credentials.password
        }

        manager.session(session: unauthenticatedSession, createdAccount: account)

        await fulfillment(of: [requestsAvailable], timeout: 2)
        XCTAssertTrue(manager.activeUserSession === userSession)
        XCTAssertNil(userSession.pendingClientRegistrationError)
    }

    @MainActor
    func testSwitchingToAnExpiredAccountAndBackRestoresPendingClientRegistration() async throws {
        let delegate = MockSessionManagerDelegate()
        delegate.sessionManagerWillOpenAccountFromUserSessionCanBeTornDown_MockMethod = { _, _, completion in
            completion()
        }
        delegate
            .sessionManagerWillLogoutAccountIDEnvironmentErrorUserSessionCanBeTornDown_MockMethod = { _, _, _, _ in }
        let manager = try SessionManagerTestFactory.make(delegate: delegate, environment: backendEnvironment)
        let pendingAccount = sut.account
        let credentials = LoginCredentials(emailAddress: "pending@example.com", usesCompanyLogin: false)
        pendingAccount.loginCredentials = credentials
        ZMUser.selfUser(in: uiMOC).remoteIdentifier = pendingAccount.userIdentifier
        let expiredAccount = Account(
            userName: "Expired",
            userIdentifier: UUID(),
            loginCredentials: LoginCredentials(emailAddress: "expired@example.com", usesCompanyLogin: false)
        )
        let previousAccount = manager.accountManager.selectedAccount
        manager.accountManager.addAndSelect(expiredAccount)
        manager.accountManager.addAndSelect(pendingAccount)
        defer {
            manager.accountManager.remove(pendingAccount)
            manager.accountManager.remove(expiredAccount)
            if let previousAccount {
                manager.accountManager.select(previousAccount)
            }
            try? backendEnvironment.cookieStorage(for: pendingAccount).removeCookies()
            try? backendEnvironment.cookieStorage(for: expiredAccount).removeCookies()
        }

        // The account has a valid cookie but no registered client. The other account's cookie has expired.
        try cookieStorage.storeCookies(validCookies)
        try backendEnvironment.cookieStorage(for: pendingAccount).storeCookies(validCookies)
        var expiredCookieProperties = try XCTUnwrap(validCookies.first?.properties)
        expiredCookieProperties[.expires] = Date.distantPast
        let expiredCookie = try XCTUnwrap(HTTPCookie(properties: expiredCookieProperties))
        try backendEnvironment.cookieStorage(for: expiredAccount).storeCookies([expiredCookie])
        XCTAssertTrue(backendEnvironment.isAuthenticated(pendingAccount))
        XCTAssertFalse(backendEnvironment.isAuthenticated(expiredAccount))
        XCTAssertFalse(sut.isLoggedIn)
        manager.configure(session: sut, for: pendingAccount)
        manager.markNetworkSessionsAsReady(false)
        manager.setActiveUserSession(sut)

        let error = NSError.userSessionError(
            code: .needsPasswordToRegisterClient,
            userInfo: credentials.dictionaryRepresentation
        )
        syncMOC.performGroupedAndWait {
            let selfUser = ZMUser.selfUser(in: self.syncMOC)
            selfUser.remoteIdentifier = pendingAccount.userIdentifier
            selfUser.emailAddress = credentials.emailAddress
            self.sut.applicationStatusDirectory.clientRegistrationStatus.didFail(toRegisterClient: error)
        }
        await uiMOC.perform(schedule: .enqueued) {}

        await select(expiredAccount, in: manager)
        XCTAssertEqual(manager.accountManager.selectedAccount, expiredAccount)

        // No new registration error is emitted here: the existing session is still waiting for its password.
        await select(pendingAccount, in: manager)

        let callbacks = delegate.sessionManagerWillLogoutAccountIDEnvironmentErrorUserSessionCanBeTornDown_Invocations
        XCTAssertEqual(callbacks.map(\.accountID), [
            pendingAccount.userIdentifier,
            expiredAccount.userIdentifier,
            pendingAccount.userIdentifier
        ])
        XCTAssertEqual(callbacks.map { ($0.error as NSError?)?.userSessionErrorCode }, [
            .needsPasswordToRegisterClient,
            .accessTokenExpired,
            .needsPasswordToRegisterClient
        ])
        let restoredError = try XCTUnwrap(callbacks.last?.error as NSError?)
        XCTAssertEqual(restoredError.userInfo[ZMUserLoginCredentialsKey] as? LoginCredentials, credentials)
        XCTAssertTrue(manager.activeUserSession === sut)
        XCTAssertTrue(manager.backgroundUserSessions[pendingAccount.userIdentifier] === sut)
        XCTAssertEqual(manager.activeUnauthenticatedSession.accountId, pendingAccount.userIdentifier)
    }

    func testTearingDownTheSessionClearsItsPendingRegistrationError() {
        let accountID = sut.account.userIdentifier
        ZMUser.selfUser(in: uiMOC).remoteIdentifier = accountID
        sut.didFailToRegisterSelfUserClient(error: NSError.userSessionError(
            code: .needsPasswordToRegisterClient,
            userInfo: nil
        ))
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertNotNil(sut.pendingClientRegistrationError)

        sut.tearDown()

        XCTAssertNil(sut.pendingClientRegistrationError)
    }

    func testProvidingCredentialsClearsThePendingPasswordError() {
        ZMUser.selfUser(in: uiMOC).remoteIdentifier = sut.account.userIdentifier
        sut.didFailToRegisterSelfUserClient(error: NSError.userSessionError(
            code: .needsPasswordToRegisterClient,
            userInfo: nil
        ))
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
        XCTAssertNotNil(sut.pendingClientRegistrationError)

        syncMOC.performGroupedAndWait {
            self.sut.setEmailCredentials(UserEmailCredentials(email: "pending@example.com", password: "password"))
        }

        XCTAssertNil(sut.pendingClientRegistrationError)
    }

    func testProvidingCredentialsKeepsOtherPendingRegistrationErrors() {
        ZMUser.selfUser(in: uiMOC).remoteIdentifier = sut.account.userIdentifier
        sut.didFailToRegisterSelfUserClient(error: NSError.userSessionError(
            code: .canNotRegisterMoreClients,
            userInfo: nil
        ))
        XCTAssertTrue(waitForAllGroupsToBeEmpty(withTimeout: 0.5))

        syncMOC.performGroupedAndWait {
            self.sut.setEmailCredentials(UserEmailCredentials(email: "pending@example.com", password: "password"))
        }

        XCTAssertEqual(sut.pendingClientRegistrationError?.userSessionErrorCode, .canNotRegisterMoreClients)
    }

    @MainActor
    private func select(_ account: Account, in manager: SessionManager) async {
        await withCheckedContinuation { continuation in
            manager.select(account) { _ in
                continuation.resume()
            }
        }
    }
}
