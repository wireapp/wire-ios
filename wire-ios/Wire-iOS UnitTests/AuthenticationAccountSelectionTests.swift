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
import XCTest

@testable import Wire

final class AuthenticationAccountSelectionTests: XCTestCase {

    private let first = Account(
        userName: "First",
        userIdentifier: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    )
    private let second = Account(
        userName: "Second",
        userIdentifier: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    )
    private let third = Account(
        userName: "Third",
        userIdentifier: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    )

    func testPrefersAuthenticatedAccount() {
        XCTAssertEqual(select(after: first, authenticatedAccount: third), third)
    }

    func testReauthenticationSkipsCurrentAccountWithValidCookie() {
        XCTAssertEqual(select(after: first, excluding: first, authenticatedAccount: first), second)
    }

    func testReauthenticationPrefersAnotherAuthenticatedAccountOverCurrentAccountWithValidCookie() {
        XCTAssertEqual(select(after: first, excluding: first, authenticatedAccounts: [first, third]), third)
    }

    func testReauthenticationDoesNotReturnTheOnlyAccountEvenWithValidCookie() {
        XCTAssertNil(select(from: [first], after: first, excluding: first, authenticatedAccount: first))
    }

    func testReauthenticationReturnsToSelectedAccountWhenAnotherAccountNeedsReauthentication() {
        XCTAssertEqual(select(after: first, excluding: second, authenticatedAccounts: [first, second]), first)
    }

    func testReauthenticationSkipsItsAccountWhenAnotherAccountIsSelected() {
        XCTAssertEqual(select(after: first, excluding: second, authenticatedAccounts: [second, third]), third)
    }

    func testReauthenticationExcludesItsAccountWhenNoneIsSelected() {
        XCTAssertEqual(select(after: nil, excluding: first, authenticatedAccount: first), second)
    }

    func testCancelingAddAccountReturnsToCurrentAuthenticatedAccount() {
        XCTAssertEqual(
            select(after: second, authenticatedAccounts: [first, second]),
            second
        )
    }

    func testCancelingAddAccountKeepsCurrentAccountEligibleWithoutValidCookie() {
        XCTAssertEqual(select(from: [first], after: first), first)
    }

    func testCyclesThroughAllExpiredAccounts() {
        XCTAssertEqual(select(after: first, excluding: first), second)
        XCTAssertEqual(select(after: second, excluding: second), third)
        XCTAssertEqual(select(after: third, excluding: third), first)
    }

    func testAlternatesBetweenTwoExpiredAccounts() {
        let accounts: Set<Account> = [first, second]
        XCTAssertEqual(select(from: accounts, after: first, excluding: first), second)
        XCTAssertEqual(select(from: accounts, after: second, excluding: second), first)
    }

    func testDoesNotReturnTheOnlyExpiredAccount() {
        XCTAssertNil(select(from: [first], after: first, excluding: first))
    }

    func testSelectsSavedAccountWhenNoneIsSelected() {
        XCTAssertEqual(select(after: nil), first)
    }

    func testSelectsSavedAccountWhenSelectedAccountWasRemoved() {
        XCTAssertEqual(select(from: [second, third], after: first), second)
    }

    func testReturnsNilWithoutSavedAccounts() {
        XCTAssertNil(select(from: [], after: nil))
    }

    private func select(
        from accounts: Set<Account>? = nil,
        after selectedAccount: Account?,
        excluding reauthenticatingAccount: Account? = nil,
        authenticatedAccount: Account? = nil,
        authenticatedAccounts: Set<Account> = []
    ) -> Account? {
        AuthenticationAccountSelection.accountToSelect(
            accounts: accounts ?? [first, second, third],
            selectedAccount: selectedAccount,
            excludingAccountID: reauthenticatingAccount?.userIdentifier,
            isAuthenticated: { $0 == authenticatedAccount || authenticatedAccounts.contains($0) }
        )
    }

}
