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

import WireCoreCrypto
import WireDataModel
import WireSystem
import XCTest

@testable import WireDomain

final class ProteusSessionRepairRecorderTests: XCTestCase {

    private var journal: Journal!
    private var sut: ProteusSessionRepairRecorder!

    private let senderUserID = UUID()
    private let senderClientID = "abcdef0123"

    override func setUp() {
        journal = Journal(userID: UUID(), storage: UserDefaults.temporary())
        sut = ProteusSessionRepairRecorder(journal: journal)
    }

    override func tearDown() {
        sut = nil
        journal = nil
    }

    func testItRecordsBrokenSessions() async {
        // When
        await sut.scheduleRepairIfNeeded(
            for: .failedToDecryptData(.Other(errorCode: 406)),
            senderUserID: senderUserID,
            senderClientID: senderClientID
        )

        // Then
        XCTAssertEqual(
            journal[.proteusSessionsPendingRepair],
            [ProteusSessionRepairScheduler.attemptKey(senderUserID: senderUserID, senderClientID: senderClientID)]
        )
        XCTAssertNil(journal[.proteusSessionRepairAttempts])
    }

    func testItDoesNotRecord_ErrorsThatAreNotABrokenSession() async {
        let errors: [ProteusService.DecryptionError] = [
            .failedToDecryptData(.DuplicateMessage),
            .failedToDecryptData(.RemoteIdentityChanged),
            .failedToEstablishSessionFromMessage(.Other(errorCode: 406))
        ]

        for error in errors {
            // When
            await sut.scheduleRepairIfNeeded(
                for: error,
                senderUserID: senderUserID,
                senderClientID: senderClientID
            )

            // Then
            XCTAssertTrue(journal[.proteusSessionsPendingRepair].isEmpty, "Unexpected record for \(error)")
        }
    }

}
