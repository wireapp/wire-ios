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

enum WrittenEarlierHint {

    /// How much earlier than it was sent a message must have been written to show when it was written.
    static let threshold: TimeInterval = 5 * 60

}

extension ZMConversationMessage {

    /// When the sender wrote the message, if that was noticeably earlier than it was sent, e.g. because the
    /// message waited until the sender was online again.
    ///
    /// The sender's client claims this time, so it's only shown as a hint. It's ignored if it's later than the
    /// time the server received the message.
    var writtenEarlierDate: Date? {
        guard
            let writtenDate = (self as? SwiftConversationMessage)?.clientCreatedAt,
            let serverTimestamp,
            serverTimestamp.timeIntervalSince(writtenDate) >= WrittenEarlierHint.threshold
        else {
            return nil
        }
        return writtenDate
    }

    /// The time the message was written, plus a short date if it was written on another day than it was sent.
    func formattedWrittenEarlierDate() -> String? {
        guard let writtenDate = writtenEarlierDate, let serverTimestamp else {
            return nil
        }

        if Calendar.current.isDate(writtenDate, inSameDayAs: serverTimestamp) {
            return Message.shortTimeFormatter.string(from: writtenDate)
        } else {
            return Message.shortDateTimeFormatter.string(from: writtenDate)
        }
    }

    func formattedOriginalReceivedDate() -> String? {
        guard let timestamp = serverTimestamp else {
            return nil
        }

        let formattedDate: String

        if Calendar.current.isDateInToday(timestamp) {
            formattedDate = Message.shortTimeFormatter.string(from: timestamp)
            return L10n.Localizable.Content.Message.Reply.OriginalTimestamp.time(formattedDate)

        } else {
            formattedDate = Message.shortDateFormatter.string(from: timestamp)
            return L10n.Localizable.Content.Message.Reply.OriginalTimestamp.date(formattedDate)
        }
    }

    func formattedReceivedTime() -> String? {
        serverTimestamp.map(Message.shortTimeFormatter.string(from:))
    }

    func formattedReceivedDateTime() -> String? {
        serverTimestamp.map(formattedDate)
    }

    func formattedEditedDate() -> String? {
        updatedAt.map(formattedDate)
    }

    func formattedDate(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            Message.shortTimeFormatter.string(from: date)
        } else {
            Message.shortDateTimeFormatter.string(from: date)
        }
    }

    func formattedAccessibleMessageDetails() -> String? {
        guard let serverTimestamp else {
            return nil
        }
        let formattedTimestamp = Message.spellOutDateTimeFormatter.string(from: serverTimestamp)
        let sendDate = L10n.Localizable.MessageDetails.subtitleSendDate(formattedTimestamp)

        var accessibleMessageDetails = sendDate

        if let writtenTimestamp = writtenEarlierDate {
            let formattedWrittenTimestamp = Message.spellOutDateTimeFormatter.string(from: writtenTimestamp)
            let writtenDate = L10n.Localizable.MessageDetails.subtitleWrittenDate(formattedWrittenTimestamp)

            accessibleMessageDetails += ("\n" + writtenDate)
        }

        if let editTimestamp = updatedAt {
            let formattedEditTimestamp = Message.spellOutDateTimeFormatter.string(from: editTimestamp)
            let editDate = L10n.Localizable.MessageDetails.subtitleEditDate(formattedEditTimestamp)

            accessibleMessageDetails += ("\n" + editDate)
        }

        return accessibleMessageDetails
    }

}
