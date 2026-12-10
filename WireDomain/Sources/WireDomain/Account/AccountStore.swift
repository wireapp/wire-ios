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
import WireDataModel
import WireLogging
import WireNetwork
import WireSystem

private let log = WireLogger(tag: "Accounts")

/// Persistence layer for `Account` objects.
/// Objects are stored in files named after their identifier like this:
///
/// ```
/// - Root url passed to init
///     - Accounts
///         - 47B3C313-E3FA-4DE4-8DBE-5BBDB6A0A14B
///         - 0F5771BB-2103-4E45-9ED2-E7E6B9D46C0F
/// ```

struct AccountStore: Sendable {

    private let directory: URL
    private let fileManager = { @Sendable in FileManager.default }

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Create a new `AccountStore`.
    ///
    /// `Account` objects will be stored in a subdirectory of the passed in url.
    /// - parameter root: The root url in which the storage will use to store its data

    init(directory: URL) throws {
        self.directory = directory
        try fileManager().createAndProtectDirectory(at: directory)
    }

    // MARK: - Fetch

    /// Fetch all stored accounts.
    ///
    /// - returns: All accounts stored in this `AccountStore`.

    func fetchAllAccounts() -> Set<Account> {
        guard let pendingDeletions = try? fetchPendingDeletionTokens() else { return [] }
        return Set(listAccountIDs().subtracting(pendingDeletions.keys).compactMap(fetchAccount))
    }

    /// Fetch a single account.
    ///
    /// - parameter id: The `UUID` of the user the account belongs to.
    /// - returns: The `Account` if it exists.

    func fetchAccount(with id: UUID) -> Account? {
        let url = url(for: id)

        guard
            let data = try? Data(contentsOf: url),
            let storedAccount = try? decoder.decode(
                StoredAccount.self,
                from: data
            )
        else {
            return nil
        }

        return Account(storedAccount)
    }

    // MARK: - Store

    /// Store an `Account`.
    ///
    /// If the account already exists, it will be overwritten.
    ///
    /// - parameter account: The account to store.
    /// - returns: Whether the operation was successful.

    @discardableResult
    func storeAccount(_ account: Account) -> Bool {
        guard !isPendingDeletion(account.userIdentifier) else { return false }

        do {
            let storedAccount = StoredAccount(account)
            let url = url(for: account.userIdentifier)
            let data = try encoder.encode(storedAccount)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            let accountDescription = account.safeForLoggingDescription
            let errorDescription = error.safeForLoggingDescription
            log.error("Unable to store account \(accountDescription), error: \(errorDescription)")
            return false
        }
    }

    // MARK: - Delete

    /// Delete an `Account`.
    ///
    /// - parameter account: The account which should be deleted.
    /// - returns: `false` if the account cannot be found or cannot be deleted otherwise `true`.

    @discardableResult
    func deleteAccount(_ account: Account) -> Bool {
        do {
            try fileManager().removeItem(at: url(for: account.userIdentifier))
            return true
        } catch CocoaError.fileNoSuchFile {
            // Already deleted, nothing to do, and no need to log a spurious error.
            return false
        } catch {
            let accountDescription = account.safeForLoggingDescription
            let errorDescription = error.safeForLoggingDescription
            log.error("Unable to delete account \(accountDescription), error: \(errorDescription)")
            return false
        }
    }

    func beginDeletion(of accountID: UUID) throws -> UUID {
        if let existingToken = try fetchPendingDeletionTokens()[accountID] {
            return existingToken
        }

        let directory = pendingDeletionDirectory
        try fileManager().createAndProtectDirectory(at: directory)
        let token = UUID()
        try Data(token.uuidString.utf8).write(to: pendingDeletionURL(for: accountID), options: .atomic)
        return token
    }

    func completeDeletion(of account: Account, token: UUID) throws {
        let accountURL = url(for: account.userIdentifier)
        let pendingDeletions = try fetchPendingDeletionTokens()

        guard let currentToken = pendingDeletions[account.userIdentifier] else {
            guard !fileManager().fileExists(atPath: accountURL.path) else {
                throw Failure.deletionWasNotStarted
            }
            return
        }

        guard currentToken == token else {
            throw Failure.staleDeletionToken
        }

        do {
            try fileManager().removeItem(at: accountURL)
        } catch CocoaError.fileNoSuchFile {
            // The account registry entry was already removed by a previous attempt.
        }

        do {
            try fileManager().removeItem(at: pendingDeletionURL(for: account.userIdentifier))
        } catch CocoaError.fileNoSuchFile {
            // The deletion intent was already cleared by a previous attempt.
        }
    }

    func isPendingDeletion(_ accountID: UUID) -> Bool {
        (try? fetchPendingDeletionTokens()[accountID] != nil) ?? true
    }

    func pendingDeletionTokens() throws -> [UUID: UUID] {
        try fetchPendingDeletionTokens()
    }

    private func fetchPendingDeletionTokens() throws -> [UUID: UUID] {
        let names: [String]
        do {
            names = try fileManager().contentsOfDirectory(atPath: pendingDeletionDirectory.path)
        } catch CocoaError.fileReadNoSuchFile {
            return [:]
        } catch {
            log.error("failed to list pending account deletions, error: \(error.safeForLoggingDescription)")
            throw error
        }

        return try names.reduce(into: [UUID: UUID]()) { result, name in
            guard let accountID = UUID(uuidString: name) else { return }
            do {
                let data = try Data(contentsOf: pendingDeletionURL(for: accountID))
                guard let tokenString = String(data: data, encoding: .utf8),
                      let token = UUID(uuidString: tokenString) else {
                    throw Failure.invalidDeletionToken(accountID)
                }
                result[accountID] = token
            } catch {
                log.error("failed to read pending deletion for \(accountID), error: \(error.safeForLoggingDescription)")
                throw error
            }
        }
    }

    // MARK: - Delete

    /// Delete the persistence layer of an `AccountStore` from the file system.
    ///
    /// Mostly useful for cleaning up after tests or for complete account resets.
    ///
    /// - parameter directory: The url of the store that should be deleted.

    @discardableResult
    static func delete(directory: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: directory)
            return true
        } catch {
            log.error("Unable to remove all accounts, error: \(error.safeForLoggingDescription)")
            return false
        }
    }

    // MARK: - Private Helper

    private func listAccountIDs() -> Set<UUID> {
        do {
            let paths = try fileManager().contentsOfDirectory(atPath: directory.path)
            let ids = paths.compactMap(UUID.init(uuidString:))
            return Set(ids)
        } catch {
            log.error("failed to list account ids, error: \(error.safeForLoggingDescription)")
            return []
        }
    }

    private func url(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString)
    }

    private var pendingDeletionDirectory: URL {
        directory.appendingPathComponent(".pending-deletions", isDirectory: true)
    }

    private func pendingDeletionURL(for id: UUID) -> URL {
        pendingDeletionDirectory.appendingPathComponent(id.uuidString)
    }

    enum Failure: Error, Equatable {
        case deletionWasNotStarted
        case invalidDeletionToken(UUID)
        case staleDeletionToken
    }

}

private extension Error {

    var safeForLoggingDescription: String {
        (self as NSError).safeForLoggingDescription
    }

}
