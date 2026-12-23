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

import WireAuthenticationUI

final class MockRouter: Router {

    public var navigate_Invocations: [any Hashable] = []
    public var modalPresent_Invocations: [any Hashable] = []
    public var alert_Invocations: [Alert] = []
    public var dismissSheet_InvocationCount = 0
    public var popToRoot_InvocationCount = 0

    func popToRoot() {
        popToRoot_InvocationCount += 1
    }

    func pop() {}

    func navigate(to destination: some Hashable) {
        navigate_Invocations.append(destination)
    }

    func presentSheet(_ modalDestination: some Hashable) {
        modalPresent_Invocations.append(modalDestination)
    }

    func presentAlert(_ alert: Alert) {
        alert_Invocations.append(alert)
    }

    func dismissSheet() {
        dismissSheet_InvocationCount += 1
    }

}
