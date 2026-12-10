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
import Testing
import WireDataModel

@testable import WireDomain

@Suite(.serialized)
final class AccountManagerTests {

    let root: URL
    let url: URL

    init() {
        self.root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )
        .first!
        .appendingPathComponent("AccountManagerTests")
        self.url = root.appendingPathComponent("Accounts")
    }

    deinit {
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func makeSUT() throws -> AccountManager {
        try AccountManager(
            currentAppVersion: "1.0.0",
            directory: url,
            defaults: .temporary()
        )
    }

    @Test("When first initializing there are no accounts")
    func whenFirstInitializingThereAreNoAccounts() throws {
        // Given
        let sut = try makeSUT()

        // Then
        #expect(sut.selectedAccount == nil)
        #expect(sut.hasAccounts == false)
    }

    @Test("It can add and remove an account")
    func itCanAddAndRemoveAnAccount() throws {
        // Given
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())

        // When
        sut.addOrUpdate(account)

        // Then
        #expect(sut.selectedAccount == nil)
        #expect(sut.accounts == [account])

        // When
        sut.remove(account)

        // Then
        #expect(sut.selectedAccount == nil)
        #expect(sut.accounts == [])
    }

    @Test("It can select an account")
    func itCanSelectAnAccount() throws {
        // Given
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())

        // When
        sut.addOrUpdate(account)
        sut.select(account)

        // Then
        #expect(sut.selectedAccount == account)
        #expect(sut.accounts == [account])
    }

    @Test("It can add and select an account")
    func itCanAddAndSelectAnAccount() throws {
        // Given
        let sut = try makeSUT()
        let account1 = Account(userName: "Alice", userIdentifier: UUID())
        let account2 = Account(userName: "Bob", userIdentifier: UUID())

        // When
        sut.addAndSelect(account1)

        // Then
        #expect(sut.selectedAccount == account1)
        #expect(sut.accounts == [account1])

        // When
        sut.addAndSelect(account2)

        // Then
        #expect(sut.selectedAccount == account2)
        #expect(sut.accounts == [account1, account2])
    }

    @Test("It can delete an account manager")
    func itCanDeleteAnAccountManager() throws {
        // Given
        do {
            let sut = try makeSUT()
            let account1 = Account(userName: "Alice", userIdentifier: UUID())
            let account2 = Account(userName: "Bob", userIdentifier: UUID(), teamName: "Wire")

            // When
            sut.addOrUpdate(account1)
            sut.addOrUpdate(account2)
            sut.select(account2)

            // Then
            #expect(sut.selectedAccount == account2)
            #expect(sut.accounts == [account1, account2])
        }

        // When
        AccountManager.delete(at: root)

        // Then
        do {
            let sut = try makeSUT()
            #expect(sut.selectedAccount == nil)
            #expect(sut.hasAccounts == false)
        }
    }

    @Test("It removes the selected account when it is removed")
    func itRemovesTheSelectedAccountWhenItIsRemoved() throws {
        // Given
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())

        // When
        sut.addOrUpdate(account)
        sut.select(account)

        // Then
        #expect(sut.selectedAccount == account)
        #expect(sut.accounts == [account])

        // When
        sut.remove(account)

        // Then
        #expect(sut.selectedAccount == nil)
        #expect(sut.hasAccounts == false)
    }

    @Test(arguments: [false, true])
    func deletingTwoAccountsNeverOffersThePendingAccount(reverseOrder: Bool) throws {
        let sut = try makeSUT()
        let alice = Account(userName: "Alice", userIdentifier: UUID())
        let bob = Account(userName: "Bob", userIdentifier: UUID())
        sut.addOrUpdate(alice)
        sut.addOrUpdate(bob)
        let first = reverseOrder ? bob : alice
        let second = reverseOrder ? alice : bob
        sut.select(first)

        try sut.beginDeletion(first)
        #expect(sut.accounts == [second])
        #expect(sut.inactiveAccounts == [second])
        sut.select(second)
        #expect(sut.inactiveAccounts.isEmpty)

        try sut.beginDeletion(second)
        #expect(sut.accounts.isEmpty)
        #expect(sut.inactiveAccounts.isEmpty)
        #expect(sut.selectedAccount == nil)
    }

    @Test("Pending account deletion hides the account and rejects late registration")
    func pendingAccountDeletionHidesAccountAndRejectsLateRegistration() throws {
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())
        sut.addAndSelect(account)

        let token = try sut.beginDeletion(account)

        #expect(sut.isPendingDeletion(account.userIdentifier))
        let pendingDeletions = try sut.pendingDeletions()
        #expect(pendingDeletions.map(\.account.userIdentifier) == [account.userIdentifier])
        #expect(pendingDeletions.map(\.token) == [token])
        #expect(sut.selectedAccount == nil)
        #expect(sut.accounts.isEmpty)
        #expect(sut.inactiveAccounts.isEmpty)
        #expect(sut.sortedAccounts().isEmpty)
        #expect(sut.account(with: account.userIdentifier) == nil)
        #expect(sut.totalUnreadCount == 0)
        #expect(sut.numberOfAccounts == 0)
        #expect(!sut.hasAccounts)

        sut.addAndSelect(account)

        #expect(sut.account(with: account.userIdentifier) == nil)
        #expect(sut.selectedAccount == nil)
        #expect(sut.isPendingDeletion(account.userIdentifier))
    }

    @Test("Pending account deletions survive manager recreation and missing registry entries")
    func pendingAccountDeletionSurvivesManagerRecreation() throws {
        let account = Account(userName: "Alice", userIdentifier: UUID())
        do {
            let sut = try makeSUT()
            sut.addOrUpdate(account)
            _ = try sut.beginDeletion(account)
        }

        let registryURL = url.appendingPathComponent(account.userIdentifier.uuidString)
        try FileManager.default.removeItem(at: registryURL)

        let restoredManager = try makeSUT()

        let pendingDeletions = try restoredManager.pendingDeletions()
        #expect(pendingDeletions.map(\.account.userIdentifier) == [account.userIdentifier])
        #expect(restoredManager.account(with: account.userIdentifier) == nil)
    }

    @Test("Completing account deletion removes the registry before clearing the marker")
    func completingAccountDeletionClearsPendingMarker() throws {
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())
        sut.addAndSelect(account)
        let token = try sut.beginDeletion(account)

        try sut.completeDeletion(account, token: token)
        try sut.completeDeletion(account, token: token)

        #expect(!sut.isPendingDeletion(account.userIdentifier))
        #expect(try sut.pendingDeletions().isEmpty)
        #expect(sut.account(with: account.userIdentifier) == nil)
        #expect(sut.selectedAccount == nil)
        #expect(!FileManager.default.fileExists(
            atPath: url.appendingPathComponent(account.userIdentifier.uuidString).path
        ))
    }

    @Test
    func completedDeletionRejectsStaleSelection() throws {
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())
        sut.addAndSelect(account)
        let token = try sut.beginDeletion(account)
        try sut.completeDeletion(account, token: token)

        sut.select(account)

        #expect(sut.selectedAccount == nil)
        #expect(sut.accounts.isEmpty)
    }

    @Test("A stale deletion completion cannot clear a newer deletion")
    func staleDeletionCompletionCannotClearNewDeletion() throws {
        let sut = try makeSUT()
        let firstAccount = Account(userName: "Alice", userIdentifier: UUID())
        sut.addAndSelect(firstAccount)
        let firstToken = try sut.beginDeletion(firstAccount)
        try sut.completeDeletion(firstAccount, token: firstToken)

        let secondAccount = Account(userName: "Alice", userIdentifier: firstAccount.userIdentifier)
        sut.addAndSelect(secondAccount)
        let secondToken = try sut.beginDeletion(secondAccount)

        let error = #expect(throws: AccountStore.Failure.self) {
            try sut.completeDeletion(firstAccount, token: firstToken)
        }
        #expect(error == .staleDeletionToken)
        #expect(sut.isPendingDeletion(secondAccount.userIdentifier))
        let pendingDeletions = try sut.pendingDeletions()
        #expect(pendingDeletions.map(\.token) == [secondToken])
    }

    @Test("Unreadable deletion marker storage hides accounts and reports recovery failure")
    func unreadableDeletionMarkerStorageFailsClosed() throws {
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())
        sut.addAndSelect(account)

        try Data("not a directory".utf8).write(to: url.appendingPathComponent(".pending-deletions"))

        #expect(throws: Error.self) {
            try sut.beginDeletion(account)
        }
        #expect(sut.accounts.isEmpty)
        #expect(sut.selectedAccount == nil)
        #expect(sut.account(with: account.userIdentifier) == nil)
        #expect(throws: Error.self) {
            try sut.pendingDeletions()
        }
    }

    @Test("Failed deletion completion leaves its marker and account registry for retry")
    func failedDeletionCompletionLeavesMarkerForRetry() throws {
        let sut = try makeSUT()
        let account = Account(userName: "Alice", userIdentifier: UUID())
        sut.addOrUpdate(account)
        let token = try sut.beginDeletion(account)
        let markerURL = url
            .appendingPathComponent(".pending-deletions", isDirectory: true)
            .appendingPathComponent(account.userIdentifier.uuidString)
        try Data("invalid token".utf8).write(to: markerURL, options: .atomic)

        let error = #expect(throws: AccountStore.Failure.self) {
            try sut.completeDeletion(account, token: token)
        }

        #expect(error == .invalidDeletionToken(account.userIdentifier))
        #expect(sut.isPendingDeletion(account.userIdentifier))
        #expect(sut.accounts.isEmpty)
        #expect(sut.account(with: account.userIdentifier) == nil)
        #expect(FileManager.default.fileExists(atPath: markerURL.path))
        #expect(FileManager.default.fileExists(
            atPath: url.appendingPathComponent(account.userIdentifier.uuidString).path
        ))
    }

    @Test("It updates exisiting account properties from store")
    func itUpdatesExisitingAccountPropertiesFromStore() throws {
        // Given
        let sut = try makeSUT()
        let accountID = UUID()
        let updatedIdentityProviderID = UUID()
        sut.addAndSelect(Account(userName: "Alice", userIdentifier: accountID))
        let account = try #require(sut.selectedAccount)

        // When
        let updatedAccount = Account(userName: "Bob", userIdentifier: accountID, teamName: "Wire")
        updatedAccount.lastSSOIdentityProviderID = updatedIdentityProviderID
        sut.addAndSelect(updatedAccount)

        // Then
        #expect(sut.selectedAccount === account)
        #expect(account.userIdentifier == accountID)
        #expect(account.userName == "Bob")
        #expect(account.teamName == "Wire")
        #expect(account.lastSSOIdentityProviderID == updatedIdentityProviderID)
    }

    @Test("It sorts accounts without team before accounts with team")
    func testThatItSortsAccountsWithoutTeamBeforeAccountsWithTeam() throws {
        // Given
        let sut = try makeSUT()
        let account1 = Account(userName: "Alice", userIdentifier: UUID())
        let account2 = Account(userName: "Alice", userIdentifier: UUID(), teamName: "Wire")

        // When
        sut.addOrUpdate(account2)
        sut.addOrUpdate(account1)

        // Then
        #expect(sut.sortedAccounts() == [account1, account2])
    }

    @Test("It sorts team accounts alphabetically")
    func itSortsTeamAccountsAlphabetically() throws {
        // Given
        let sut = try makeSUT()
        let account1 = Account(userName: "Alice", userIdentifier: UUID(), teamName: "Wire")
        let account2 = Account(userName: "Bob", userIdentifier: UUID(), teamName: "Wire")

        // When
        sut.addOrUpdate(account2)
        sut.addOrUpdate(account1)

        // Then
        #expect(sut.sortedAccounts() == [account1, account2])
    }

    @Test("It sorts accounts alphabetically")
    func itSortsAccountsAlphabetically() throws {
        // Given
        let sut = try makeSUT()
        let account1 = Account(userName: "Alice", userIdentifier: UUID())
        let account2 = Account(userName: "Bob", userIdentifier: UUID())
        let account3 = Account(userName: "Alice", userIdentifier: UUID(), teamName: "Wire")
        let account4 = Account(userName: "Bob", userIdentifier: UUID(), teamName: "Wire")

        // When
        sut.addOrUpdate(account4)
        sut.addOrUpdate(account2)

        // Then
        #expect(sut.sortedAccounts() == [account2, account4])

        // When
        sut.addOrUpdate(account3)

        // Then
        #expect(sut.sortedAccounts() == [account2, account3, account4])

        // When
        sut.addOrUpdate(account1)

        // Then
        #expect(sut.sortedAccounts() == [account1, account2, account3, account4])
    }

}
