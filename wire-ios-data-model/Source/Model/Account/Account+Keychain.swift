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

public extension Account {

    /// Delete the keychain items associated with the account.

    func deleteKeychainItems() throws {
        let item = AppLockController.PasscodeKeychainItem(userId: userIdentifier)
        var firstError: Error?
        for remove in [
            { try Keychain.deleteItem(item) },
            { try RemoveCoreCryptoKeysUseCase().invoke(userID: self.userIdentifier) },
            { try RemoveEARKeysUseCase().removeKeys(accountID: self.userIdentifier) }
        ] {
            do { try remove() } catch { firstError = firstError ?? error }
        }
        if let firstError { throw firstError }
    }

}
