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

extension ZMMessage: SwiftConversationMessage {

    public var expirationReason: ExpirationReason? {
        guard
            isExpired,
            let reasonCode = expirationReasonCode,
            let reason = ExpirationReason(rawValue: reasonCode.intValue)
        else {
            return nil
        }

        return reason
    }

    public var failedToSendUsers: [UserType] {
        guard let recipients = failedToSendRecipients else {
            return []
        }
        return Array(recipients)
    }

    public var clientCreatedAt: Date? {
        switch self {
        case let message as ZMClientMessage:
            message.underlyingMessage?.clientCreatedAt
        case let message as ZMAssetClientMessage:
            message.underlyingMessage?.clientCreatedAt
        default:
            nil
        }
    }

}
