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

import UIKit
import WireCommonComponents
import WireDesign
import WireFoundation
import WireLocators
import WireSyncEngine

// MARK: - ReactionToggle

final class ReactionToggle: UIControl {

    // MARK: - Properties

    typealias ButtonColors = SemanticColors.Button

    private let emojiLabel = DynamicFontLabel(
        fontSpec: .mediumRegularFont,
        color: SemanticColors.Label.textDefault
    )

    private let counterLabel = DynamicFontLabel(
        fontSpec: .mediumSemiboldFont,
        color: SemanticColors.Label.textDefault
    )

    private var onToggle: (() -> Void)?
    private var accentColor: WireAccentColor?
    private var userSession: UserSession
    private var accentColorChangeHandler: AccentColorChangeHandler?

    var isToggled: Bool {
        didSet {
            guard oldValue != isToggled else { return }
            updateAppearance(accentColor: accentColor)
            updateAccessibilityState()
        }
    }

    // MARK: - Life cycle

    init(
        emoji: Emoji.ID,
        count: UInt,
        isToggled: Bool = false,
        userSession: UserSession,
        onToggle: (() -> Void)? = nil
    ) {
        self.onToggle = onToggle
        self.accentColor = userSession.selfUser.wireAccentColor
        self.userSession = userSession
        self.isToggled = isToggled

        super.init(frame: .zero)

        emojiLabel.text = emoji
        counterLabel.text = String(count)

        let stackView = UIStackView(arrangedSubviews: [emojiLabel, counterLabel])

        stackView.axis = .horizontal
        stackView.distribution = .fill
        stackView.alignment = .center
        stackView.spacing = 4
        stackView.setContentCompressionResistancePriority(.required, for: .horizontal)
        stackView.setContentCompressionResistancePriority(.required, for: .vertical)
        stackView.isUserInteractionEnabled = false

        addSubview(stackView)
        stackView.fitIn(
            view: self,
            insets: UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        )

        translatesAutoresizingMaskIntoConstraints = false

        layer.borderWidth = 1
        layer.masksToBounds = true

        updateAppearance(accentColor: accentColor)
        addTarget(self, action: #selector(didToggle), for: .touchUpInside)

        setupAccessibility(value: emoji)
        addAccentColorChangeObserver(userSession: userSession)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Methods

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        layer.cornerRadius = rect.height / 2.0
    }

    private func addAccentColorChangeObserver(userSession: UserSession?) {
        guard accentColorChangeHandler == nil, let userSession else { return }
        accentColorChangeHandler = AccentColorChangeHandler
            .addObserver(userSession: userSession) { [weak self] color in
                self?.updateAppearance(accentColor: color?.accentColor)
            }
    }

    private func updateAppearance(accentColor: WireAccentColor?) {
        if isToggled {
            backgroundColor = ColorTheme.Base.primaryVariant(accentColor ?? .default)
            layer.borderColor = ColorTheme.Base.primary(accentColor ?? .default).cgColor
            counterLabel.textColor = SemanticColors.Label.textDefault
        } else {
            backgroundColor = ButtonColors.backgroundReactionNormal
            layer.borderColor = ButtonColors.borderReactionNormal.cgColor
            counterLabel.textColor = ColorTheme.Base.secondaryText
        }
    }

    // MARK: - Actions

    @objc
    private func didToggle() {
        onToggle?()
    }

    // MARK: - Accessibility

    private func setupAccessibility(value: String) {
        isAccessibilityElement = true
<<<<<<< HEAD
        accessibilityIdentifier = Locators.ActiveConversationPage.reactionOnMessageIdentifier(emoji: value)
=======
        accessibilityIdentifier = "value: \(value), count: \(count)"
        accessibilityLabel = value
        accessibilityValue = String(count)
        updateAccessibilityState()
    }

    private func updateAccessibilityState() {
        accessibilityTraits.insert(.button)
        if isToggled {
            accessibilityTraits.insert(.selected)
        } else {
            accessibilityTraits.remove(.selected)
        }
        accessibilityHint = isToggled
            ? L10n.Accessibility.Reaction.removeHint
            : L10n.Accessibility.Reaction.addHint
    }

    override func accessibilityActivate() -> Bool {
        guard isEnabled else { return false }
        sendActions(for: .touchUpInside)
        return true
>>>>>>> a84204b9d3 (fix: expose reactions and group-start information accessibly - WPB-14757 (#5483))
    }

}
