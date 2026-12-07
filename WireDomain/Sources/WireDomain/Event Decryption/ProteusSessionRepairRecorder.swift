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
import WireCoreCrypto
import WireDataModel
import WireLogging

/// Records broken Proteus sessions detected in the notification service extension, so the main app can repair them.
///
/// The extension can't schedule the repair itself: a running app doesn't see the flag the extension saves (see
/// `ProteusSessionRepairScheduler`). Once the extension has processed an event, the app doesn't receive it anymore, so
/// the app wouldn't detect the broken session by itself either. This type stores the sender client in the `Journal`,
/// which is shared with the app. The app schedules the repair after its next incremental sync, applying the same
/// limit of one repair per client within an interval.

struct ProteusSessionRepairRecorder: ProteusSessionRepairScheduling {

    private let journal: Journal

    init(journal: Journal) {
        self.journal = journal
    }

    func scheduleRepairIfNeeded(
        for error: ProteusService.DecryptionError,
        senderUserID: UUID,
        senderClientID: String
    ) async {
        guard ProteusSessionRepairScheduler.indicatesBrokenSession(error) else {
            return
        }

        journal.addValue(
            ProteusSessionRepairScheduler.attemptKey(senderUserID: senderUserID, senderClientID: senderClientID),
            for: .proteusSessionsPendingRepair
        )

        WireLogger.proteus.info(
            "recorded broken session with client \(senderClientID.redactedAndTruncated()) for repair in the app",
            attributes: .safePublic
        )
    }

}
