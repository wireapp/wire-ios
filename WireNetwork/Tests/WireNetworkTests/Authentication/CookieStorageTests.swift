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
import Security
import Testing
import WireFoundation

@testable import WireNetwork

struct CookieStorageTests {

    @Test
    func deletingMissingCookiesSucceedsAndClearsCachedCredentials() throws {
        let id = UUID()
        let cache = CookieStorageCache()
        cache.set(.init(cookies: [], epoch: UUID()), for: id)
        let storage = CookieStorage(
            cookieEncryptionKey: Data(repeating: 0, count: 32),
            keychain: DeletionKeychain(status: errSecItemNotFound),
            cache: cache
        )
        try storage.removeCookies(userID: id)
        try storage.removeCookies(userID: id)
        #expect(cache.get(for: id) == nil)
    }

    @Test
    func deletionFailureIsReportedAndClearsCachedCredentials() {
        let id = UUID()
        let cache = CookieStorageCache()
        cache.set(.init(cookies: [], epoch: UUID()), for: id)
        let storage = CookieStorage(
            cookieEncryptionKey: Data(repeating: 0, count: 32),
            keychain: DeletionKeychain(status: errSecInteractionNotAllowed),
            cache: cache
        )
        #expect(throws: (any Error).self) { try storage.removeCookies(userID: id) }
        #expect(cache.get(for: id) == nil)
    }

    private struct DeletionKeychain: KeychainProtocol {
        let status: OSStatus
        func addItem(query: Set<KeychainQueryItem>) throws {}
        func updateItem(query: Set<KeychainQueryItem>, attributesToUpdate: Set<KeychainQueryItem>) throws {}
        func fetchItem<T>(query: Set<KeychainQueryItem>) throws -> T? { nil }
        func deleteItem(query: Set<KeychainQueryItem>) throws { throw KeychainError.errorStatus(status) }
    }
}
