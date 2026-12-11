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
import WireFoundation

public struct LabeledTextField: View {
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric private var fieldHeight: CGFloat = 48

    private let isMandatory: Bool
    private let placeholder: String?
    private let title: String?
    private let keyboardType: UIKeyboardType
    private let textContentType: UITextContentType?
    private let autocapitalizationType: UITextAutocapitalizationType
    private let trailingAccessory: AnyView?

    @Environment(\.isClipboardEnabled) private var isClipboardEnabled
    @FocusState var isFocused: Bool
    @Binding private var string: String

    public init(
        isMandatory: Bool = false,
        placeholder: String?,
        title: String?,
        string: Binding<String>,
        keyboardType: UIKeyboardType = .default,
        textContentType: UITextContentType? = nil,
        autocapitalizationType: UITextAutocapitalizationType = .none,
        trailingAccessory: AnyView? = nil
    ) {
        self.isMandatory = isMandatory
        self.placeholder = placeholder
        self.title = title
        self._string = string
        self.keyboardType = keyboardType
        self.textContentType = textContentType
        self.autocapitalizationType = autocapitalizationType
        self.trailingAccessory = trailingAccessory
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                (
                    isMandatory ? (
                        Text(title) +
                            Text(verbatim: " *")
                            .foregroundColor(ColorTheme.Base.requiredField.color)
                    ) : Text(title)
                )
                .foregroundStyle(titleColor)
                .font(for: .h4)
            }
            HStack(spacing: 0) {
                if isEnabled {
                    ContextMenuControllableTextField(
                        text: $string,
                        placeholder: placeholder ?? "",
                        isContextMenuAllowed: isClipboardEnabled,
                        keyboardType: keyboardType,
                        textContentType: textContentType,
                        autocapitalizationType: autocapitalizationType,
                        textColor: UIColor(labelColor)
                    )
                    .font(for: .body1)
                    .focused($isFocused)
                    .frame(height: fieldHeight)
                } else {
                    // AutoFill can modify a disabled UITextField, so use a non-input view instead.
                    Text(verbatim: string.isEmpty ? placeholder ?? "" : string)
                        .font(for: .body1)
                        .foregroundStyle(labelColor)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(Text(title ?? placeholder ?? ""))
                        .accessibilityValue(Text(verbatim: string.isEmpty ? placeholder ?? "" : string))
                        .accessibilityIdentifier("LabeledTextField.disabledText")
                }
                if !string.isEmpty, isEnabled {
                    Button(action: {
                        string = ""
                    }, label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(ColorTheme.Buttons.Secondary.onEnabled.color)
                            .frame(width: 16, height: 16)
                            .padding(16)
                    })
                }
                if let trailingAccessory {
                    trailingAccessory
                }
            }
            .padding(.leading, 16)
            .frame(height: fieldHeight)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(labelBackgroundColor)
                    .stroke(labelBorderColor, lineWidth: 1)
            }
        }
    }

    private var titleColor: Color {
        if isEnabled, isFocused {
            return ColorTheme.Base.onPrimaryVariant.color
        }
        if isEnabled {
            return ColorTheme.Base.labelTitle.color
        }
        return ColorTheme.Base.labelTitle.color
    }

    private var labelColor: Color {
        isEnabled ? .primaryText : ColorTheme.Base.onDisabled.color
    }

    private var labelBackgroundColor: Color {
        isEnabled ? .clear : ColorTheme.Backgrounds.background.color
    }

    private var labelBorderColor: Color {
        if isEnabled, isFocused {
            return ColorTheme.Base.onPrimaryVariant.color
        }
        if isEnabled {
            return ColorTheme.Strokes.outline.color
        }
        return ColorTheme.Strokes.outline.color
    }
}

#Preview {
    LabeledTextField(
        isMandatory: false,
        placeholder: nil,
        title: nil,
        string: .constant("")
    )
    .padding()
    LabeledTextField(
        isMandatory: false,
        placeholder: "Placeholder",
        title: "Some Title",
        string: .constant("")
    )
    .padding()
    LabeledTextField(
        isMandatory: true,
        placeholder: "Placeholder",
        title: "Some Title",
        string: .constant("")
    )
    .padding()
    LabeledTextField(
        isMandatory: true,
        placeholder: "Placeholder",
        title: "Some Title",
        string: .constant("Lorem ipsum dolor sit amet, consectetur [...]")
    )
    .padding()
    LabeledTextField(
        isMandatory: true,
        placeholder: "Placeholder",
        title: "Some Title",
        string: .constant("Lorem ipsum dolor sit amet, consectetur [...]")
    )
    .padding()
    .disabled(true)
}
