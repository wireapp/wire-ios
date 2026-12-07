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
import WireCallingUI
import WireDesign

struct WireMeetingsRootView: View {

    @State private var presentationState: WireMeetingsPresentationState

    private let viewModel: AllMeetingsViewModel

    init(
        viewModel: AllMeetingsViewModel,
        presentationState: WireMeetingsPresentationState
    ) {
        self.viewModel = viewModel
        self._presentationState = State(initialValue: presentationState)
    }

    var body: some View {
        let wireAccentColor = presentationState.wireAccentColor

        AllMeetingsView(viewModel: viewModel)
            .environment(\.wireAccentColor, wireAccentColor)
            .environment(\.canManageMeetings, presentationState.canManageMeetings)
            .tint(ColorTheme.Base.primary(wireAccentColor).color)
    }

}
