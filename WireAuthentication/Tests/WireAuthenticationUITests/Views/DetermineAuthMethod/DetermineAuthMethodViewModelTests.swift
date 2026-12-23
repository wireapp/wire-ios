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
import WireAuthenticationAPI
import WireNetwork
import XCTest

@testable import WireAuthenticationUI

final class DetermineAuthMethodViewModelTests: XCTestCase, DetermineAuthMethodViewModel.Factory {

    private var router: MockRouter!
    private var bridge: WireAuthenticationBridge!
    private var sut: DetermineAuthMethodViewModel!

    /// The auth method returned by the determine-auth-method use case.
    private var stubbedAuthMethod: AuthenticationMethod = .onPremLogin(
        email: "mika@example.com",
        backendConfig: URL(string: "https://config.example.com")!
    )

    /// The backend the on-prem login resolves to (returned by the fetch-backend-config use case).
    private var stubbedTargetEnvironment: BackendEnvironment2!

    /// The inputs passed to the determine-auth-method use case.
    private var submittedInputs: [String] = []
    private var onSubmit: () -> Void = {}

    /// The user ID returned by the SSO login use case stub.
    private var stubbedSSOUserID = UUID()

    @MainActor
    override func setUp() async throws {
        router = MockRouter()
        bridge = WireAuthenticationBridge()
        submittedInputs = []
        onSubmit = {}
        stubbedTargetEnvironment = Self.backendEnvironment(host: "target.example.com")
        stubbedSSOUserID = UUID()
    }

    override func tearDown() {
        router = nil
        bridge = nil
        sut = nil
    }

    // MARK: - Tests

    @MainActor
    func test_multibackendDisabled_differentBackend_isBlocked() async {
        // given an account already exists on a different backend
        makeSUT(
            allowsMultipleBackends: false,
            existingBackendHosts: ["existing.example.com"]
        )
        stubbedTargetEnvironment = Self.backendEnvironment(host: "target.example.com")

        // when
        await sut.submitEmailOrSSOCode()

        // then the switch is blocked
        XCTAssertEqual(sut.alert, .switchBackendBlocked)
        XCTAssertNil(sut.modalDestination)
    }

    @MainActor
    func test_multibackendDisabled_sameBackend_isAllowed() async {
        // given an account already exists on the same backend
        makeSUT(
            allowsMultipleBackends: false,
            existingBackendHosts: ["target.example.com"]
        )
        stubbedTargetEnvironment = Self.backendEnvironment(host: "target.example.com")

        // when
        await sut.submitEmailOrSSOCode()

        // then the confirmation is presented
        XCTAssertNil(sut.alert)
        assertSwitchBackendConfirmationPresented()
    }

    @MainActor
    func test_multibackendDisabled_noExistingAccounts_isAllowed() async {
        // given no other account exists yet
        makeSUT(
            allowsMultipleBackends: false,
            existingBackendHosts: []
        )
        stubbedTargetEnvironment = Self.backendEnvironment(host: "target.example.com")

        // when
        await sut.submitEmailOrSSOCode()

        // then switching the single backend is allowed
        XCTAssertNil(sut.alert)
        assertSwitchBackendConfirmationPresented()
    }

    @MainActor
    func test_multibackendEnabled_differentBackend_isAllowed() async {
        // given multibackend support is enabled and an account exists on a different backend
        makeSUT(
            allowsMultipleBackends: true,
            existingBackendHosts: ["existing.example.com"]
        )
        stubbedTargetEnvironment = Self.backendEnvironment(host: "target.example.com")

        // when
        await sut.submitEmailOrSSOCode()

        // then the confirmation is presented
        XCTAssertNil(sut.alert)
        assertSwitchBackendConfirmationPresented()
    }

    @MainActor
    func test_multibackendDisabled_cloudLoginOnDifferentBackend_isBlocked() async {
        // given an account exists on a different backend and the user logs in via email on the
        // default (flow) backend
        stubbedAuthMethod = .loginViaEmail(email: "mika@example.com", didDetectDomainConflict: false)
        makeSUT(
            allowsMultipleBackends: false,
            existingBackendHosts: ["existing.example.com"]
        )

        // when
        await sut.submitEmailOrSSOCode()

        // then the login is blocked
        XCTAssertEqual(sut.alert, .switchBackendBlocked)
        XCTAssertTrue(router.navigate_Invocations.isEmpty)
    }

    @MainActor
    func test_multibackendDisabled_loginOnSameBackend_isAllowed() async {
        // given an account exists on the same backend as the flow environment
        stubbedAuthMethod = .loginViaEmail(email: "mika@example.com", didDetectDomainConflict: false)
        makeSUT(
            allowsMultipleBackends: false,
            existingBackendHosts: ["flow.example.com"]
        )

        // when
        await sut.submitEmailOrSSOCode()

        // then the login proceeds
        XCTAssertNil(sut.alert)
        XCTAssertFalse(router.navigate_Invocations.isEmpty)
    }

    @MainActor
    func test_ssoLogin_whenAlreadyLoggedIn_showsAlreadyLoggedInAlert() async {
        // given the SSO flow returns a user ID that is already logged in
        let identityProviderID = UUID()
        stubbedAuthMethod = .loginViaSSO(code: identityProviderID, multiIngressIdentityProviderID: identityProviderID)
        let userID = stubbedSSOUserID
        makeSUT(
            allowsMultipleBackends: true,
            existingBackendHosts: [],
            isAccountAlreadyLoggedIn: { result in
                result.userID == userID && result.multiIngressIdentityProviderID == identityProviderID
            }
        )

        // when
        await sut.submitEmailOrSSOCode()

        // then an alert is shown instead of navigating
        XCTAssertEqual(sut.alert, .alreadyLoggedIn)
        XCTAssertTrue(router.navigate_Invocations.isEmpty)
    }

    @MainActor
    func test_ssoLogin_whenNotAlreadyLoggedIn_propagatesIdentityProviderIDAndNavigates() async {
        // given the SSO flow returns a user ID that is not yet logged in
        let identityProviderID = UUID()
        stubbedAuthMethod = .loginViaSSO(code: UUID(), multiIngressIdentityProviderID: identityProviderID)
        makeSUT(
            allowsMultipleBackends: true,
            existingBackendHosts: [],
            isAccountAlreadyLoggedIn: { _ in false }
        )

        // when
        await sut.submitEmailOrSSOCode()

        // then navigation proceeds normally
        XCTAssertNil(sut.alert)
        guard
            let destination = router.navigate_Invocations.first as? DetermineAuthMethodDestination,
            case let .noHistory(authenticationResult) = destination
        else {
            return XCTFail("Expected navigation to no-history")
        }
        XCTAssertEqual(authenticationResult.multiIngressIdentityProviderID, identityProviderID)
    }

    @MainActor
    func test_switchBackend_whenAlreadyLoggedIn_showsAlreadyLoggedInAlert() async {
        // given the on-prem SSO flow returns a user ID that is already logged in
        let userID = stubbedSSOUserID
        makeSUT(
            allowsMultipleBackends: true,
            existingBackendHosts: [],
            isAccountAlreadyLoggedIn: { result in result.userID == userID }
        )

        // when
        await sut.switchBackend(email: nil, environment: stubbedTargetEnvironment)

        // then an alert is shown instead of navigating
        XCTAssertEqual(sut.alert, .alreadyLoggedIn)
        XCTAssertTrue(router.navigate_Invocations.isEmpty)
    }

    @MainActor
    func test_switchBackend_whenNotAlreadyLoggedIn_navigates() async {
        // given the on-prem SSO flow returns a user ID that is not yet logged in
        makeSUT(
            allowsMultipleBackends: true,
            existingBackendHosts: [],
            isAccountAlreadyLoggedIn: { _ in false }
        )

        // when
        await sut.switchBackend(email: nil, environment: stubbedTargetEnvironment)

        // then navigation proceeds normally
        XCTAssertNil(sut.alert)
        XCTAssertFalse(router.navigate_Invocations.isEmpty)
    }

    // MARK: - SSO login requests

    @MainActor
    func test_ssoLoginRequested_startsSSOLoginWithCode() async {
        // given
        let code = UUID()
        stubbedAuthMethod = .loginViaSSO(code: code, multiIngressIdentityProviderID: code)
        makeSUT(allowsMultipleBackends: true, existingBackendHosts: [])
        let didSubmit = expectation(description: "did submit code")
        onSubmit = { didSubmit.fulfill() }

        // when
        bridge.sendInboundEvent(.ssoLoginRequested(code: code))
        await fulfillment(of: [didSubmit], timeout: 1)

        // then
        XCTAssertEqual(submittedInputs, ["wire-\(code.uuidString.lowercased())"])
        XCTAssertEqual(router.popToRoot_InvocationCount, 1)
    }

    @MainActor
    func test_ssoLoginRequested_whileConfirmingBackendSwitch_waitsForModalDismissal() async {
        // given
        makeSUT(allowsMultipleBackends: true, existingBackendHosts: [])
        await sut.submitEmailOrSSOCode()
        assertSwitchBackendConfirmationPresented()
        submittedInputs = []

        let code = UUID()
        stubbedAuthMethod = .loginViaSSO(code: code, multiIngressIdentityProviderID: code)

        // when
        bridge.sendInboundEvent(.ssoLoginRequested(code: code))
        await waitForPendingTasks()

        // then nothing is submitted until the modal is gone
        XCTAssertNil(sut.modalDestination)
        XCTAssertTrue(submittedInputs.isEmpty)

        // when
        let didSubmit = expectation(description: "did submit code")
        onSubmit = { didSubmit.fulfill() }
        sut.onModalDismissed()
        await fulfillment(of: [didSubmit], timeout: 1)

        // then
        XCTAssertEqual(submittedInputs, ["wire-\(code.uuidString.lowercased())"])
    }

    @MainActor
    func test_ssoLoginRequested_whileLoading_isIgnored() async {
        // given
        makeSUT(allowsMultipleBackends: true, existingBackendHosts: [], isLoading: true)

        // when
        bridge.sendInboundEvent(.ssoLoginRequested(code: UUID()))
        await waitForPendingTasks()

        // then
        assertSSOLoginRequestIgnored()
    }

    @MainActor
    func test_ssoLoginRequested_whenOnlyEmailLoginIsAllowed_isIgnored() async {
        // given
        makeSUT(allowsMultipleBackends: true, existingBackendHosts: [], overrideAllowEmailLoginOnly: true)

        // when
        bridge.sendInboundEvent(.ssoLoginRequested(code: UUID()))
        await waitForPendingTasks()

        // then
        assertSSOLoginRequestIgnored()
    }

    #if DEBUG
        func test_developerCredentialQRCode_parsesOwnerCredentials() {
            let payload = """
            Owner Email: owner@example.com
            Owner Username: owner123
            Owner Password: Apple@12345
            """

            let credentials = DeveloperCredentialQRCode(scannedCode: payload)

            XCTAssertEqual(credentials?.email, "owner@example.com")
            XCTAssertEqual(credentials?.password, "Apple@12345")
        }

        func test_developerCredentialQRCode_parsesMemberCredentials() {
            let payload = """
            Member Email: member@example.com
            Member Username: member123
            Member Password: Apple@12345
            """

            let credentials = DeveloperCredentialQRCode(scannedCode: payload)

            XCTAssertEqual(credentials?.email, "member@example.com")
            XCTAssertEqual(credentials?.password, "Apple@12345")
        }

        func test_developerCredentialQRCode_rejectsInvalidPayload() {
            let credentials = DeveloperCredentialQRCode(scannedCode: "Email: member@example.com")

            XCTAssertNil(credentials)
        }
    #endif

    // MARK: - Helpers

    @MainActor
    private func recordSubmission() {
        submittedInputs.append(sut.emailOrSSOCode)
        onSubmit()
    }

    /// Lets the main actor run the tasks that were enqueued before this call.
    @MainActor
    private func waitForPendingTasks() async {
        await Task { @MainActor in }.value
    }

    @MainActor
    private func assertSSOLoginRequestIgnored(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(submittedInputs.isEmpty, file: file, line: line)
        XCTAssertEqual(sut.emailOrSSOCode, "", file: file, line: line)
        XCTAssertEqual(router.popToRoot_InvocationCount, 0, file: file, line: line)
    }

    @MainActor
    private func makeSUT(
        allowsMultipleBackends: Bool,
        existingBackendHosts: Set<String>,
        emailOrSSOCode: String = "",
        isLoading: Bool = false,
        overrideAllowEmailLoginOnly: Bool = false,
        isAccountAlreadyLoggedIn: @escaping (AuthenticationResult) -> Bool = { _ in false }
    ) {
        sut = DetermineAuthMethodViewModel(
            factory: self,
            router: router,
            bridge: bridge,
            environment: Self.backendEnvironment(host: "flow.example.com"),
            existsAnotherAccount: !existingBackendHosts.isEmpty,
            allowsMultipleBackends: allowsMultipleBackends,
            existingBackendHosts: existingBackendHosts,
            isLoading: isLoading,
            isAccountAlreadyLoggedIn: isAccountAlreadyLoggedIn,
            overrideAllowEmailLoginOnly: overrideAllowEmailLoginOnly
        )
    }

    @MainActor
    private func assertSwitchBackendConfirmationPresented(
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .switchBackendConfirmation = sut.modalDestination else {
            XCTFail(
                "expected switchBackendConfirmation, got \(String(describing: sut.modalDestination))",
                file: file,
                line: line
            )
            return
        }
    }

    private static func backendEnvironment(host: String) -> BackendEnvironment2 {
        let url = URL(string: "https://\(host)")!
        return BackendEnvironment2(
            title: host,
            environmentType: .custom(url: url),
            config: .init(
                endpoints: .init(
                    restAPIURL: url,
                    websocketURL: url,
                    blacklistURL: url,
                    teamsURL: url,
                    accountsURL: url,
                    websiteURL: url,
                    countlyURL: nil
                ),
                pinnedKeys: [],
                proxyConfig: nil
            )
        )
    }

    // MARK: - DetermineAuthMethodViewModel.Factory

    var viewModel: DetermineAuthMethodViewModel { fatalError("not needed here") }

    func loginView(
        email: String?,
        didDetectDomainConflict: Bool,
        environment: BackendEnvironment2
    ) -> LoginViaEmailView {
        fatalError("not needed here")
    }

    func loginOrRegisterView(
        email: String?,
        didDetectDomainConflict: Bool,
        environment: BackendEnvironment2
    ) -> LoginViaEmailView {
        fatalError("not needed here")
    }

    func noHistoryView(result: AuthenticationResult) -> NoHistoryView {
        fatalError("not needed here")
    }

    func determineAuthMethodUseCase() async throws -> any DetermineAuthMethodUseCaseProtocol {
        await recordSubmission()
        return StubDetermineAuthMethodUseCase(method: stubbedAuthMethod)
    }

    func fetchBackendConfigUseCase() -> any FetchBackendConfigUseCaseProtocol {
        MockFetchBackendConfigUseCase(environment: stubbedTargetEnvironment)
    }

    func loginViaSSOUseCase(environment: BackendEnvironment2?) async throws -> any LoginViaSSOUseCaseProtocol {
        StubLoginViaSSOUseCase(userID: stubbedSSOUserID, environment: stubbedTargetEnvironment)
    }

    func validateEmailOrSSOCodeUseCase() -> any ValidateEmailOrSSOCodeUseCaseProtocol {
        StubValidateEmailOrSSOCodeUseCase()
    }

}

private struct StubDetermineAuthMethodUseCase: DetermineAuthMethodUseCaseProtocol {

    let method: AuthenticationMethod

    func invoke(emailOrSSOCode: String) async throws -> AuthenticationMethod {
        method
    }

}

private struct StubValidateEmailOrSSOCodeUseCase: ValidateEmailOrSSOCodeUseCaseProtocol {

    func invoke(input: String) throws -> ValidatedEmailOrSSOCode {
        .email(email: input, domain: "example.com")
    }

}

private struct StubLoginViaSSOUseCase: LoginViaSSOUseCaseProtocol {

    let userID: UUID
    let environment: BackendEnvironment2

    func invoke(code: UUID?) async throws -> AuthenticationResult {
        AuthenticationResult(
            userID: userID,
            cookies: [],
            accessToken: nil,
            emailCredentials: nil,
            backendEnvironment: environment,
            backendMetadata: ResolvedBackendMetadata(
                apiVersion: .v8,
                domain: "example.com",
                isFederationEnabled: false
            ),
            proxyCredentials: nil
        )
    }

}
