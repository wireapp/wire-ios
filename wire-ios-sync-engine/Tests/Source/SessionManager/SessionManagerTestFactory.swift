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
import WireFoundation
import WireLoggingSupport
import WireNetwork
import WireSystem
import WireTransport

@testable import WireSyncEngine

@MainActor
enum SessionManagerTestFactory {

    static func make(
        delegate: SessionManagerDelegate,
        configuration: SessionManagerConfiguration = SessionManagerConfiguration(),
        environment: WireTransport.BackendEnvironment? = nil
    ) throws -> SessionManager {
        let url = URL(string: "https://example.com")!
        let environment = environment ?? WireTransport.BackendEnvironment(
            title: "Test backend",
            trustData: [],
            environmentType: .default,
            endpoints: BackendEndpoints(
                backendURL: url,
                backendWSURL: url,
                blackListURL: url,
                teamsURL: url,
                accountsURL: url,
                websiteURL: url,
                countlyURL: nil
            ),
            proxySettings: nil,
            certificateTrust: ServerCertificateTrust(trustData: [], currentDateProvider: .system)
        )

        return try SessionManager(
            currentAppVersion: "1.0.0",
            currentBuildNumber: "1",
            cookieStorage: CookieStorage(cookieEncryptionKey: Data(repeating: 0, count: 32)),
            mediaManager: MockMediaManager(),
            delegate: delegate,
            application: ApplicationMock(),
            defaultEnvironment: BackendEnvironment2(environment),
            environment: environment,
            configuration: configuration,
            detector: MockJailbreakDetector(),
            pushTokenService: MockPushTokenService(),
            callKitManager: MockCallKitManager(),
            sharedUserDefaults: .temporary(),
            minTLSVersion: nil,
            deleteUserLogs: {},
            analyticsServiceConfiguration: nil,
            countlyProvider: { fatalError("Analytics is disabled for this test") },
            logFilesProvider: LogFilesProvidingMock(),
            backgroundTaskExecuter: PassthroughTaskExecuter()
        )
    }
}
