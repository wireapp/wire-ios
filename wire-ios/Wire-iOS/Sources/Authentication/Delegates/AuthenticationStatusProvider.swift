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
import WireSyncEngine

final class AuthenticationStatusProvider {

    /// The account that opened this authentication flow, if any.
    let accountID: UUID?

    private let _sharedUserSession: ZMUserSession?
    var sharedUserSession: ZMUserSession? {
        _sharedUserSession ?? ZMUserSession.shared()
    }

    var authenticatedUserWasRegisteredOnThisDevice: Bool {
        sharedUserSession?.registeredOnThisDevice == true
    }

    var authenticatedUserNeedsEmailCredentials: Bool {
        guard let emailAddress = selfUser?.emailAddress else { return false }
        return emailAddress.isEmpty
    }

    var selfUserProfile: UserProfileUpdateStatus? {
        sharedUserSession?.userProfile as? UserProfileUpdateStatus
    }

    var selfUser: UserType? {
        sharedUserSession?.providedSelfUser
    }

    var numberOfAccounts: Int {
        SessionManager.numberOfAccounts
    }

    init(accountID: UUID?, sharedUserSession: ZMUserSession?) {
        self.accountID = accountID
        self._sharedUserSession = sharedUserSession
    }
}
