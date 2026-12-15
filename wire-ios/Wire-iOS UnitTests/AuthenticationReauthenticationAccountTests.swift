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
import WireSyncEngine
import XCTest

@testable import Wire

final class AuthenticationReauthenticationAccountTests: XCTestCase {

    func testStartingReauthenticationPreservesTheFlowAccountID() throws {
        let accountID = UUID()
        let statusProvider = AuthenticationStatusProvider(accountID: accountID, sharedUserSession: nil)
        let sut = AuthenticationStartReauthenticateErrorHandler()
        sut.statusProvider = statusProvider

        let errors: [UserSessionErrorCode] = [
            .accessTokenExpired,
            .clientDeletedRemotely,
            .needsAuthenticationAfterReboot,
            .needsPasswordToRegisterClient
        ]

        for errorCode in errors {
            let actions = sut.handleEvent(currentStep: .start, context: (nil, error(errorCode), 2))

            XCTAssertEqual(try reauthenticationAccountID(in: actions), accountID)
        }
    }

    func testStartingReauthenticationDoesNotInferAnAccountWhenTheFlowHasNoAccountID() {
        let statusProvider = AuthenticationStatusProvider(accountID: nil, sharedUserSession: nil)
        let sut = AuthenticationStartReauthenticateErrorHandler()
        sut.statusProvider = statusProvider

        XCTAssertNil(sut.handleEvent(currentStep: .start, context: (nil, error(.accessTokenExpired), 2)))
    }

    func testRegistrationFailureUsesItsAccountIDEvenWhenTheFlowBelongsToAnotherAccount() throws {
        let statusProvider = AuthenticationStatusProvider(accountID: UUID(), sharedUserSession: nil)
        let failedAccountID = UUID()
        let sut = AuthenticationNeedsReauthenticationErrorHandler()
        sut.statusProvider = statusProvider

        let actions = sut.handleEvent(
            currentStep: .wireAuthenticationModule,
            context: (error(.needsPasswordToRegisterClient), failedAccountID)
        )

        XCTAssertEqual(try reauthenticationAccountID(in: actions), failedAccountID)
    }

    private func error(_ code: UserSessionErrorCode) -> NSError {
        NSError.userSessionError(
            code: code,
            userInfo: [
                ZMUserLoginCredentialsKey: LoginCredentials(emailAddress: "test@example.com", usesCompanyLogin: false)
            ]
        )
    }

    private func reauthenticationAccountID(in actions: [AuthenticationCoordinatorAction]?) throws -> UUID {
        let accountIDs: [UUID] = try XCTUnwrap(actions).compactMap { action in
            guard case let .transition(.reauthenticate(accountID, _, _, _, _), _) = action else {
                return nil
            }
            return accountID
        }
        XCTAssertEqual(accountIDs.count, 1)
        return try XCTUnwrap(accountIDs.first)
    }

}
