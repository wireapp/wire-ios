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
import Testing

@testable import WireMessagingData

struct WireDriveDirectUploadSessionLifetimeTests {

    @Test
    func invalidationReleasesSinkThatOwnsSession() async throws {
        let session = makeSession()
        var sink: SessionOwningSink? = SessionOwningSink(session: session)
        weak var weakSink = sink
        await session.setEventSink(try #require(sink))
        sink = nil
        #expect(weakSink != nil)

        await session.invalidate()

        #expect(weakSink == nil)
        await session.removeEventSink()
    }

    @Test
    func invalidatedSessionDoesNotRetainLateSink() async throws {
        let session = makeSession()
        await session.invalidate()
        var sink: SessionOwningSink? = SessionOwningSink(session: session)
        weak var weakSink = sink

        await session.setEventSink(try #require(sink))
        sink = nil

        #expect(weakSink == nil)
        await session.removeEventSink()
    }

    private func makeSession() -> WireDriveDirectUploadSession {
        WireDriveDirectUploadSession(
            identifier: "com.wire.tests.upload-lifetime-\(UUID().uuidString)",
            sharedContainerIdentifier: nil
        )
    }
}

private final class SessionOwningSink: WireDriveDirectUploadEventSink {
    let session: WireDriveDirectUploadSession

    init(session: WireDriveDirectUploadSession) {
        self.session = session
    }

    func handle(_ events: [WireDriveDirectUploadSessionEvent]) async {}
}
