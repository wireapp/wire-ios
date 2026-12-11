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

import Combine
import Foundation
import SwiftUI
import WireAuthentication
import WireDataModel
import WireDomain
import WireLogging
import WireSyncEngine

// A temporary bridging object to allow the new WireAuthentication flow inside
// the existing AuthenticationController flow.
final class AuthenticationHostingController<Content: View>: UIHostingController<Content>,
    AuthenticationCoordinatedViewController {

    weak var authenticationCoordinator: AuthenticationCoordinator?
    private let bridge: WireAuthenticationBridge
    private let reauthenticatingAccountID: UUID?
    private var cancellables = Set<AnyCancellable>()

    init(
        rootView: Content,
        bridge: WireAuthenticationBridge,
        reauthenticatingAccountID: UUID?,
        authenticationCoordinator: AuthenticationCoordinator?
    ) {
        self.authenticationCoordinator = authenticationCoordinator
        self.bridge = bridge
        self.reauthenticatingAccountID = reauthenticatingAccountID
        super.init(rootView: rootView)

        bridge.outboundEvents.sink { [weak authenticationCoordinator, weak self] event in
            switch event {
            case let .userAuthenticated(context):
                authenticationCoordinator?.eventResponderChain.handleEvent(
                    ofType: .wireAuthenticationModuleComplete(context)
                )
            case .exitFlowRequested:
                self?.selectAccount()
            case let .logoutRequested(deleteData):
                authenticationCoordinator?.eventResponderChain.handleEvent(
                    ofType: .logoutRequested(deleteData: deleteData)
                )
            }
        }
        .store(in: &cancellables)

        authenticationCoordinator?.unauthenticatedSession.appendURLActionProcessors(
            handleBackendSwitch: { url in
                bridge.sendInboundEvent(.backendSwitchRequested(configURL: url))
            }
        )

        NotificationCenter.default
            .publisher(for: AccountManagerDidUpdateAccountsNotificationName)
            .compactMap { $0.object as? AccountManager }
            .sink { accountManager in
                let numberOfAccounts = accountManager.numberOfAccounts
                bridge.sendInboundEvent(.updateAnotherAccountExistence(newValue: numberOfAccounts > 0))

            }
            .store(in: &cancellables)
    }

    private func selectAccount(completion: (() -> Void)? = nil) {
        guard
            let sessionManager = SessionManager.shared,
            let account = AuthenticationAccountSelection.accountToSelect(
                accounts: sessionManager.accountManager.accounts,
                selectedAccount: sessionManager.accountManager.selectedAccount,
                excludingAccountID: reauthenticatingAccountID,
                isAuthenticated: BackendEnvironment.shared.isAuthenticated
            )
        else {
            WireLogger.authentication.error("WireAuthentication requested exit but no account to go back to")
            return
        }

        sessionManager.select(account, completion: { _ in
            completion?()
        })
    }

    @available(*, unavailable)
    @MainActor @preconcurrency
    dynamic required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func executeErrorFeedbackAction(_ feedbackAction: AuthenticationErrorFeedbackAction) {
        // no op
    }

    func displayError(_ error: any Error) {
        let localizedError = error as? any LocalizedError
        bridge.sendInboundEvent(.authenticationFailed(
            title: localizedError?.errorDescription ?? error.localizedDescription,
            message: localizedError?.failureReason ?? ""
        ))
    }

    func didRewindToThisView() {
        bridge.sendInboundEvent(.didRewindToThisView)
    }

}

/// Chooses an account to return to when leaving authentication.
enum AuthenticationAccountSelection {

    static func accountToSelect(
        accounts: Set<Account>,
        selectedAccount: Account?,
        excludingAccountID: UUID?,
        isAuthenticated: (Account) -> Bool
    ) -> Account? {
        // The account manager stores a set. Use a stable order so every account can be reached.
        var orderedAccounts = accounts.sorted { $0.userIdentifier.uuidString < $1.userIdentifier.uuidString }
        if let selectedAccount,
           let selectedIndex = orderedAccounts.firstIndex(of: selectedAccount) {
            orderedAccounts = Array(orderedAccounts[selectedIndex...]) + Array(orderedAccounts[..<selectedIndex])
        }

        // A valid cookie doesn't mean the account being reauthenticated has finished client registration.
        orderedAccounts.removeAll { $0.userIdentifier == excludingAccountID }

        return orderedAccounts.first(where: isAuthenticated) ?? orderedAccounts.first
    }

}
