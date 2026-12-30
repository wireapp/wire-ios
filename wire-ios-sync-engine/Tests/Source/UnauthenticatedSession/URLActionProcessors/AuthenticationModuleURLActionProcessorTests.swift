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

import XCTest
@testable import WireSyncEngine

final class AuthenticationModuleURLActionProcessorTests: XCTestCase {

    private var sut: AuthenticationModuleURLActionProcessor!
    private var backendSwitches: [URL] = []
    private var ssoLogins: [UUID] = []

    override func setUp() {
        super.setUp()
        backendSwitches = []
        ssoLogins = []
        sut = AuthenticationModuleURLActionProcessor(
            handleBackendSwitch: { [weak self] in self?.backendSwitches.append($0) },
            handleSSOLogin: { [weak self] in self?.ssoLogins.append($0) }
        )
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    func testThatAccessBackendActionRequestsBackendSwitch() throws {
        // given
        let url = try XCTUnwrap(URL(string: "https://example.com/config.json"))

        // when
        sut.process(urlAction: .accessBackend(configurationURL: url), delegate: nil)

        // then
        XCTAssertEqual(backendSwitches, [url])
        XCTAssertTrue(ssoLogins.isEmpty)
    }

    func testThatStartCompanyLoginActionRequestsSSOLogin() {
        // given
        let code = UUID()

        // when
        sut.process(urlAction: .startCompanyLogin(code: code), delegate: nil)

        // then
        XCTAssertEqual(ssoLogins, [code])
        XCTAssertTrue(backendSwitches.isEmpty)
    }

    func testThatOtherActionsAreIgnored() {
        // when
        sut.process(urlAction: .startLogin, delegate: nil)

        // then
        XCTAssertTrue(ssoLogins.isEmpty)
        XCTAssertTrue(backendSwitches.isEmpty)
    }

}
