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
import UIKit
import WireDesign
import WireLocators

/// Keeps the successful send visible before returning to the host app.
struct ShareSuccessView: View {

    let onCompletion: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(ColorTheme.Base.positive.color)
                .accessibilityHidden(true)

            Text(L10n.ShareExtension.Sent.title)
                .font(.title2.bold())
                .foregroundStyle(ColorTheme.Backgrounds.onSurface.color)
                .accessibilityIdentifier(Locators.ShareExtensionPage.shareSucceeded.rawValue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ColorTheme.Backgrounds.surface.color.ignoresSafeArea())
        .task {
            UIAccessibility.post(notification: .screenChanged, argument: L10n.ShareExtension.Sent.title)
            // Complete the request even if the task is cancelled, so the extension never stays open.
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 3 : 1.5))
            onCompletion()
        }
    }
}
