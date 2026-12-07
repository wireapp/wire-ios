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

import WireLogging
import WireUtilities
import XCTest
@testable import WireDataModel

class UserClientTestsSafeLogging: ZMBaseManagedObjectTest {
    func testUUIDLoggingUsesStableHashInsteadOfRawIdentifier() {
        let uuid = UUID(uuidString: "BD1DAF67-A953-4C6C-A00D-3D87B739DE99")!
        let description = uuid.safeForLoggingDescription
        XCTAssertEqual(description, uuid.transportString().readableHash)
        XCTAssertEqual(description.count, 8)
        XCTAssertNotEqual(description, uuid.transportString())
        XCTAssertNotEqual(description, UUID().safeForLoggingDescription)
        let qualifiedID = QualifiedID(uuid: uuid, domain: "example.com")
        XCTAssertEqual(qualifiedID.safeForLoggingDescription, "\(description) - example.com")
    }

    func testThatSafeRemoteIdentifierReturnsReadableRemoteIdentifier() {
        let uuid = UUID.create().transportString()
        syncMOC.performGroupedAndWait {
            let client = UserClient.insertNewObject(in: self.syncMOC)
            client.remoteIdentifier = uuid
            XCTAssertEqual(uuid, client.safeRemoteIdentifier.safeForLoggingDescription)

        }
        XCTAssert(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
    }

    func testThatSafeRemoteIdentifierReturnsNilStringIfRemoteIdentifierIsNil() {
        syncMOC.performGroupedAndWait {
            let client = UserClient.insertNewObject(in: self.syncMOC)
            XCTAssertEqual("nil", client.safeRemoteIdentifier.safeForLoggingDescription)
        }
        XCTAssert(waitForAllGroupsToBeEmpty(withTimeout: 0.5))
    }
}
