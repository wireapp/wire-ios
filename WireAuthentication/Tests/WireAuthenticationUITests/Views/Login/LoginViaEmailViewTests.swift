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

import SwiftUI
import WireAuthenticationAPI
import WireAuthenticationAPISupport
import WireNetwork
import WireTestingPackage
import XCTest

@testable import WireAuthenticationUI

final class LoginViaEmailViewTests: XCTestCase {

    private var snapshotHelper: SnapshotHelper!

    override func setUp() {
        snapshotHelper = .init()
            .withSnapshotDirectory(SnapshotTestReferenceImageDirectory)
    }

    override func tearDown() {
        snapshotHelper = nil
    }

    @MainActor
    func testInvalidCredentialsAtAccessibilitySize() async {
        await verifyInvalidCredentials(environment: MockDependencies().backendEnvironment)
    }

    @MainActor
    func testInvalidCredentialsAtAccessibilitySizeWithProxySettings() async {
        await verifyInvalidCredentials(environment: .fixture(
            proxyConfig: .init(host: "host", port: 111, needsAuthentication: true)
        ))
    }

    @MainActor
    private func verifyInvalidCredentials(
        environment: BackendEnvironment2,
        testName: String = #function,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let loginUseCase = MockLoginViaEmailUseCaseProtocol()
        loginUseCase.invokeEmailPasswordVerificationCode_MockError = LoginViaEmailUseCaseFailure.invalidCredentials

        var factory = FakeLoginViaEmailFactory(
            email: "foo@bar.com",
            environment: environment,
            canCreateAccount: environment.config.proxyConfig == nil,
            didDetectDomainConflict: false
        )
        factory.mockLoginViaEmailUseCase = loginUseCase
        let viewModel = factory.viewModel
        viewModel.password = "incorrect password"
        viewModel.proxyUsername = "proxy user"
        viewModel.proxyPassword = "proxy password"
        await viewModel.submitCredentials()
        XCTAssertTrue(viewModel.hasInvalidCredentials, file: file, line: line)
        XCTAssertNil(viewModel.alert, file: file, line: line)
        factory.mockViewModel = viewModel

        let screenBounds = UIScreen.main.bounds
        let view = NavigationStack {
            LoginViaEmailView(factory: factory)
        }
        .dynamicTypeSize(.accessibility1)
        // Capture the full proxy form so password focus cannot scroll the error out of the snapshot.
        .frame(
            width: screenBounds.width,
            height: screenBounds.height * (environment.config.proxyConfig == nil ? 1 : 2)
        )

        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: view, named: "accessibility1", testName: testName, file: file, line: line)
    }

    @MainActor
    func testColorSchemeVariantsWithCreateAccount() {
        let screenBounds = UIScreen.main.bounds

        let view = NavigationStack {
            LoginViaEmailView(factory: FakeLoginViaEmailFactory(
                email: "foo@bar.com",
                environment: MockDependencies().backendEnvironment,
                canCreateAccount: true,
                didDetectDomainConflict: false
            ))
        }
        .frame(width: screenBounds.width, height: screenBounds.height)

        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: view, named: "light")
        snapshotHelper
            .withUserInterfaceStyle(.dark)
            .verify(matching: view, named: "dark")
    }

    @MainActor
    func testDynamicTypeVariantsWithCreateAccount() {
        let screenBounds = UIScreen.main.bounds

        let view = NavigationStack {
            LoginViaEmailView(factory: FakeLoginViaEmailFactory(
                email: "foo@bar.com",
                environment: MockDependencies().backendEnvironment,
                canCreateAccount: true,
                didDetectDomainConflict: false
            ))
        }
        .frame(width: screenBounds.width, height: screenBounds.height)

        for dynamicTypeSize in DynamicTypeSize.allCases {
            snapshotHelper
                .verify(
                    matching: view.dynamicTypeSize(dynamicTypeSize),
                    named: "\(dynamicTypeSize)"
                )
        }
    }

    @MainActor
    func testColorSchemeVariantsWithoutCreateAccount() {
        let screenBounds = UIScreen.main.bounds
        let environment = BackendEnvironment2.fixture(environmentType: .staging)

        let view = NavigationStack {
            LoginViaEmailView(factory: FakeLoginViaEmailFactory(
                email: "foo@bar.com",
                environment: environment,
                canCreateAccount: false,
                didDetectDomainConflict: false
            ))
        }
        .frame(width: screenBounds.width, height: screenBounds.height)

        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: view, named: "light")
        snapshotHelper
            .withUserInterfaceStyle(.dark)
            .verify(matching: view, named: "dark")
    }

    @MainActor
    func testDynamicTypeVariantsWithoutCreateAccount() {
        let screenBounds = UIScreen.main.bounds
        let environment = BackendEnvironment2.fixture(environmentType: .staging)

        let view = NavigationStack {
            LoginViaEmailView(factory: FakeLoginViaEmailFactory(
                email: "foo@bar.com",
                environment: environment,
                canCreateAccount: false,
                didDetectDomainConflict: false
            ))
        }
        .frame(width: screenBounds.width, height: screenBounds.height)

        for dynamicTypeSize in DynamicTypeSize.allCases {
            snapshotHelper
                .verify(
                    matching: view.dynamicTypeSize(dynamicTypeSize),
                    named: "\(dynamicTypeSize)"
                )
        }
    }

    @MainActor
    func testColorSchemeVariantsWithProxySettings() {
        let screenBounds = UIScreen.main.bounds
        let environment = BackendEnvironment2.fixture(
            proxyConfig: .init(host: "host", port: 111, needsAuthentication: true)
        )

        let view = NavigationStack {
            LoginViaEmailView(factory: FakeLoginViaEmailFactory(
                email: "foo@bar.com",
                environment: environment,
                canCreateAccount: false,
                didDetectDomainConflict: false
            ))
        }
        .frame(width: screenBounds.width, height: screenBounds.height)

        snapshotHelper
            .withUserInterfaceStyle(.light)
            .verify(matching: view, named: "light")
        snapshotHelper
            .withUserInterfaceStyle(.dark)
            .verify(matching: view, named: "dark")
    }

    @MainActor
    func testDynamicTypeVariantsWithProxySettings() {
        let screenBounds = UIScreen.main.bounds
        let environment = BackendEnvironment2.fixture(
            proxyConfig: .init(host: "host", port: 111, needsAuthentication: true)
        )

        let view = NavigationStack {
            LoginViaEmailView(factory: FakeLoginViaEmailFactory(
                email: "foo@bar.com",
                environment: environment,
                canCreateAccount: false,
                didDetectDomainConflict: false
            ))
        }
        .frame(width: screenBounds.width, height: screenBounds.height)

        for dynamicTypeSize in DynamicTypeSize.allCases {
            snapshotHelper
                .verify(
                    matching: view.dynamicTypeSize(dynamicTypeSize),
                    named: "\(dynamicTypeSize)"
                )
        }
    }

}
