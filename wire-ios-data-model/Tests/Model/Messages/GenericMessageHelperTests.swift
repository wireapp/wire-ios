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

import GenericMessageProtocol
import XCTest

@testable import WireDataModel

class GenericMessageHelperTests: XCTestCase {

    func testCreatingADataTransferMessageWithATrackingIdentifier() {
        // Given
        let id = UUID.create()

        // When
        let sut = DataTransfer(trackingIdentifier: id)

        // Then
        XCTAssertEqual(sut.trackingIdentifier.identifier, id.transportString())
    }

    // MARK: - Client creation time

    func testThatANewMessageHasAClientCreationTime() throws {
        // Given
        let before = Date.now.addingTimeInterval(-1)

        // When
        let sut = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())

        // Then
        let createdAt = try XCTUnwrap(sut.clientCreatedAt)
        XCTAssertGreaterThanOrEqual(createdAt, before)
        XCTAssertLessThanOrEqual(createdAt, Date.now.addingTimeInterval(1))
    }

    func testThatANewEphemeralMessageHasAClientCreationTime() {
        // When
        let sut = GenericMessage(
            content: Text(content: "Hello"),
            nonce: UUID.create(),
            expiresAfterTimeInterval: 10
        )

        // Then
        XCTAssertTrue(sut.hasClientCreatedAtMillis)
    }

    func testThatSettingTheClientCreationTimeStoresMilliseconds() {
        // Given
        var sut = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())

        // When
        sut.setClientCreatedAt(Date(timeIntervalSince1970: 1_700_000_000.123))

        // Then
        XCTAssertEqual(sut.clientCreatedAtMillis, 1_700_000_000_123)
    }

    func testThatItKeepsTheEarlierClientCreationTimeOfTheSameMessage() {
        // Given
        let nonce = UUID.create()
        var existing = GenericMessage(content: Text(content: "Hello"), nonce: nonce)
        existing.setClientCreatedAt(Date(timeIntervalSince1970: 1000))
        var sut = GenericMessage(content: Text(content: "Hello, with link preview"), nonce: nonce)
        sut.setClientCreatedAt(Date(timeIntervalSince1970: 2000))

        // When
        sut.keepEarlierClientCreatedAt(from: existing)

        // Then
        XCTAssertEqual(sut.clientCreatedAtMillis, 1_000_000)
    }

    func testThatItKeepsItsOwnClientCreationTimeIfItIsEarlier() {
        // Given
        let nonce = UUID.create()
        var existing = GenericMessage(content: Text(content: "Hello"), nonce: nonce)
        existing.setClientCreatedAt(Date(timeIntervalSince1970: 2000))
        var sut = GenericMessage(content: Text(content: "Hello"), nonce: nonce)
        sut.setClientCreatedAt(Date(timeIntervalSince1970: 1000))

        // When
        sut.keepEarlierClientCreatedAt(from: existing)

        // Then
        XCTAssertEqual(sut.clientCreatedAtMillis, 1_000_000)
    }

    func testThatItDoesNotTakeTheClientCreationTimeOfADifferentMessage() {
        // Given
        var existing = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())
        existing.setClientCreatedAt(Date(timeIntervalSince1970: 1000))
        var sut = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())
        sut.setClientCreatedAt(Date(timeIntervalSince1970: 2000))

        // When
        sut.keepEarlierClientCreatedAt(from: existing)

        // Then
        XCTAssertEqual(sut.clientCreatedAtMillis, 2_000_000)
    }

    func testThatItClearsTheClientCreationTimeIfTheSameMessageHadNone() {
        // Given
        let nonce = UUID.create()
        var existing = GenericMessage(content: Text(content: "Hello"), nonce: nonce)
        existing.clearClientCreatedAtMillis()
        var sut = GenericMessage(content: Text(content: "Hello"), nonce: nonce)
        sut.setClientCreatedAt(Date(timeIntervalSince1970: 2000))

        // When
        sut.keepEarlierClientCreatedAt(from: existing)

        // Then
        XCTAssertFalse(sut.hasClientCreatedAtMillis)
    }

    func testThatCopyingTheClientCreationTimeTakesOverTheTime() {
        // Given
        var original = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())
        original.setClientCreatedAt(Date(timeIntervalSince1970: 1000))
        var sut = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())

        // When
        sut.copyClientCreatedAt(from: original)

        // Then
        XCTAssertEqual(sut.clientCreatedAtMillis, 1_000_000)
    }

    func testThatCopyingTheClientCreationTimeClearsItIfTheOriginalHasNone() {
        // Given
        var original = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())
        original.clearClientCreatedAtMillis()
        var sut = GenericMessage(content: Text(content: "Hello"), nonce: UUID.create())

        // When
        sut.copyClientCreatedAt(from: original)

        // Then
        XCTAssertFalse(sut.hasClientCreatedAtMillis)
    }

    func testThatAnObfuscatedMessageKeepsTheClientCreationTime() throws {
        // Given
        var sut = GenericMessage(
            content: Text(content: "Hello"),
            nonce: UUID.create(),
            expiresAfterTimeInterval: 10
        )
        sut.setClientCreatedAt(Date(timeIntervalSince1970: 1000))

        // When
        let obfuscated = try XCTUnwrap(sut.obfuscatedMessage())

        // Then
        XCTAssertEqual(obfuscated.clientCreatedAtMillis, 1_000_000)
    }

}
