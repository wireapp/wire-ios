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
import GenericMessageProtocol

extension ZMOTRMessage {

    /// How long a message waits for the network before it fails and has to be retried manually.
    public static let maxPendingDuration: TimeInterval = 2 * 60 // TEMP for QA, release value: 7 * 24 * 60 * 60

    /// Until when the message waits for the network. Until the message is sent, its server timestamp is the
    /// time it was created or last retried after its deadline passed. An edit reuses the message it edits, so
    /// its period starts when it was edited instead.
    public var pendingDeadline: Date? {
        pendingPeriodStart?.addingTimeInterval(Self.maxPendingDuration)
    }

    /// Whether the message waited for the network longer than `maxPendingDuration`.
    public var hasPassedPendingDeadline: Bool {
        pendingDeadline.map { $0 <= .now } ?? false
    }

    /// Starts a new period of waiting for the network when the user retries a message whose deadline passed.
    ///
    /// The period of an edit isn't touched, because the server timestamp is the one of the edited message,
    /// and retrying an edit applies it again, which sets a new edit time.
    func restartPendingPeriodIfPassed() {
        guard !isEdit, hasPassedPendingDeadline else { return }
        serverTimestamp = Date()
    }

    private var pendingPeriodStart: Date? {
        if isEdit {
            return (self as? ZMClientMessage)?.updatedTimestamp
        }
        return serverTimestamp
    }

    private var isEdit: Bool {
        guard let clientMessage = self as? ZMClientMessage, case .edited? = clientMessage.underlyingMessage?.content
        else { return false }
        return true
    }
}
