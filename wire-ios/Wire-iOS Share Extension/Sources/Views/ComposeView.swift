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
import WireDesign
import WireLocators

/// The state displayed by `ComposeView`.
@Observable
final class ComposeViewModel {

    var text = ""

    /// `nil` hides the account row, e.g. if there is only one account.
    var accountName: String?

    /// `nil` if no conversation has been selected yet.
    var conversationName: String?

    var isPreviewVisible = false

    static let maximumMessageLength = 8000

    /// Below this number of remaining characters, the count is shown.
    private static let remainingCharactersThreshold = 30

    /// Only set when the text is close to or above the maximum length.
    var charactersRemaining: Int? {
        let remaining = Self.maximumMessageLength - text.trimmingCharacters(in: .whitespaces).count
        return remaining <= Self.remainingCharactersThreshold ? remaining : nil
    }

    var isTextTooLong: Bool {
        (charactersRemaining ?? 0) < 0
    }
}

/// The main screen of the share extension.
///
/// The account and conversation rows are placed above the message, so that the keyboard can't cover them.
struct ComposeView: View {

    @Bindable var model: ComposeViewModel

    let preview: PreviewImageView
    let onChooseAccount: () -> Void
    let onChooseConversation: () -> Void

    var body: some View {
        Form {
            Section {
                if let accountName = model.accountName {
                    row(
                        title: L10n.ShareExtension.ConversationSelection.account,
                        value: accountName,
                        action: onChooseAccount
                    )
                }

                row(
                    title: L10n.ShareExtension.ConversationSelection.title,
                    value: model.conversationName ?? L10n.ShareExtension.ConversationSelection.Empty.value,
                    action: onChooseConversation
                )
                .accessibilityIdentifier(Locators.ShareExtensionPage.chooseConversations.rawValue)
            }
            .listRowBackground(ColorTheme.Backgrounds.surface.color)

            Section {
                message
            }
            .listRowBackground(ColorTheme.Backgrounds.surface.color)
        }
        .scrollContentBackground(.hidden)
        .background(ColorTheme.Backgrounds.background.color)
    }

    private func row(title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                LabeledContent {
                    Text(value)
                        .foregroundStyle(ColorTheme.Base.secondaryText.color)
                } label: {
                    Text(title)
                        .foregroundStyle(ColorTheme.Backgrounds.onSurface.color)
                }

                Image(systemName: "chevron.forward")
                    .font(.footnote)
                    .foregroundStyle(ColorTheme.Base.secondaryText.color)
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var message: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                TextField(L10n.ShareExtension.Input.placeholder, text: $model.text, axis: .vertical)
                    .lineLimit(3...)
                    .foregroundStyle(ColorTheme.Backgrounds.onSurface.color)
                    .accessibilityIdentifier(Locators.ShareExtensionPage.messageField.rawValue)

                if let charactersRemaining = model.charactersRemaining {
                    Text(charactersRemaining, format: .number)
                        .font(.footnote)
                        .foregroundStyle(
                            charactersRemaining < 0
                                ? ColorTheme.Base.error.color
                                : ColorTheme.Base.secondaryText.color
                        )
                }
            }

            if model.isPreviewVisible {
                PreviewImage(view: preview)
                    .frame(width: PreviewDisplayMode.size.width, height: PreviewDisplayMode.size.height)
            }
        }
    }
}

/// Makes the existing `PreviewImageView` available in SwiftUI.
private struct PreviewImage: UIViewRepresentable {

    let view: PreviewImageView

    func makeUIView(context: Context) -> PreviewImageView {
        view
    }

    func updateUIView(_ uiView: PreviewImageView, context: Context) {}
}

#Preview {
    let model = ComposeViewModel()
    model.accountName = "Alice"
    model.isPreviewVisible = true

    let preview = PreviewImageView(frame: .zero)
    preview.image = UIImage(systemName: "photo")

    return ComposeView(
        model: model,
        preview: preview,
        onChooseAccount: {},
        onChooseConversation: {}
    )
}
