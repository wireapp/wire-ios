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
import WireDesign
import WireLocators

final class CallHeaderBar: UIView {

    enum SecurityState: Equatable {
        case connecting
        case intro
        case resting(duration: String)
        case updating(CallSecurityKeyUpdates.Message)

        var text: String {
            switch self {
            case .connecting: L10n.Localizable.Call.Security.connecting
            case .intro: L10n.Localizable.Call.Security.intro
            case let .resting(duration): L10n.Localizable.Call.Security.resting(duration)
            case let .updating(message): message.text
            }
        }

        var symbol: String {
            switch self {
            case .connecting: "arrow.clockwise"
            case .intro, .resting: "lock.fill"
            case .updating: "arrow.triangle.2.circlepath"
            }
        }
    }

    private let verticalStackView = UIStackView(axis: .vertical)
    private let titleLabel = DynamicFontLabel(style: .body2, color: ColorTheme.Backgrounds.onBackground)
    private let securityContent = UIStackView(axis: .horizontal)
    private let securityText = UIStackView(axis: .horizontal)
    private let securityLabel = DynamicFontLabel(style: .subline1, color: ColorTheme.Backgrounds.onBackground)
    private let securityDetail = DynamicFontLabel(style: .subline1, color: ColorTheme.Backgrounds.onBackground)
    private let securityIcon = UIImageView()
    private let infoIcon = UIImageView(image: UIImage(systemName: "info.circle"))
    private var securityState: SecurityState?
    let securityButton = UIButton(type: .custom)
    private let bitrateLabel = BitRateLabel(
        style: .subline1,
        color: ColorTheme.Base.secondaryText
    )
    let minimalizeButton = UIButton()

    init() {
        super.init(frame: .zero)
        setupViews()
        setupConstraints()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        backgroundColor = ColorTheme.Backgrounds.background
        minimalizeButton.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        minimalizeButton.tintColor = ColorTheme.Backgrounds.onBackground
        minimalizeButton.accessibilityLabel = L10n.Accessibility.Calling.HeaderBar.description
        minimalizeButton.accessibilityIdentifier = Locators.OngoingCallPage.minimizeCall.rawValue
        [minimalizeButton, titleLabel].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        verticalStackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(minimalizeButton)
        addSubview(verticalStackView)
        titleLabel.accessibilityTraits = .header
        titleLabel.lineBreakMode = .byTruncatingTail
        verticalStackView.alignment = .center
        verticalStackView.spacing = 0.0
        verticalStackView.addArrangedSubview(titleLabel)
        verticalStackView.setCustomSpacing(8, after: titleLabel)
        verticalStackView.addArrangedSubview(securityButton)
        setupSecurityButton()
        verticalStackView.addArrangedSubview(bitrateLabel)

        bitrateLabel.accessibilityIdentifier = "bitrate-indicator"
    }

    private func setupSecurityButton() {
        securityButton.isHidden = true
        securityButton.isAccessibilityElement = true
        securityButton.accessibilityTraits = .button
        securityContent.translatesAutoresizingMaskIntoConstraints = false
        securityContent.isUserInteractionEnabled = false
        securityContent.isLayoutMarginsRelativeArrangement = true
        securityContent.directionalLayoutMargins = .init(top: 3, leading: 6, bottom: 3, trailing: 6)
        securityContent.alignment = .center
        securityContent.spacing = 4
        securityContent.layer.cornerRadius = 6
        securityButton.addSubview(securityContent)

        for icon in [securityIcon, infoIcon] {
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption1)
            icon.adjustsImageSizeForAccessibilityContentSizeCategory = true
            icon.maximumContentSizeCategory = .extraExtraExtraLarge
            icon.setContentCompressionResistancePriority(.required, for: .horizontal)
            icon.isAccessibilityElement = false
        }
        securityLabel.isAccessibilityElement = false
        securityLabel.textAlignment = .center
        securityLabel.numberOfLines = 0

        securityDetail.isAccessibilityElement = false
        securityDetail.textAlignment = .center
        securityDetail.lineBreakMode = .byTruncatingMiddle
        securityDetail.setContentCompressionResistancePriority(.defaultHigh - 1, for: .horizontal)

        securityText.alignment = .center
        securityText.spacing = 4
        [securityLabel, securityDetail].forEach(securityText.addArrangedSubview)
        [securityIcon, securityText, infoIcon].forEach(securityContent.addArrangedSubview)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (header: CallHeaderBar, _) in
            header.updateSecurityTextLayout()
        }
        updateSecurityTextLayout()

        NSLayoutConstraint.activate([
            securityButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).withPriority(.defaultHigh),
            securityButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).withPriority(.defaultHigh),
            securityContent.leadingAnchor.constraint(equalTo: securityButton.leadingAnchor),
            securityContent.trailingAnchor.constraint(equalTo: securityButton.trailingAnchor),
            securityContent.centerYAnchor.constraint(equalTo: securityButton.centerYAnchor),
            securityContent.topAnchor.constraint(greaterThanOrEqualTo: securityButton.topAnchor),
            securityContent.bottomAnchor.constraint(lessThanOrEqualTo: securityButton.bottomAnchor),
            securityButton.widthAnchor.constraint(lessThanOrEqualTo: verticalStackView.widthAnchor)
        ])
    }

    private func updateSecurityTextLayout() {
        securityText.axis = traitCollection.preferredContentSizeCategory
            .isAccessibilityCategory ? .vertical : .horizontal
    }

    private func setupConstraints() {
        NSLayoutConstraint.activate([
            verticalStackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            verticalStackView.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 10.0),
            verticalStackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6.0),
            minimalizeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20.0),
            minimalizeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            minimalizeButton.widthAnchor.constraint(equalToConstant: 32.0),
            minimalizeButton.heightAnchor.constraint(equalToConstant: 32.0),
            verticalStackView.leadingAnchor.constraint(
                greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor,
                constant: 16
            ),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: minimalizeButton.trailingAnchor, constant: 6),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: verticalStackView.widthAnchor),
            verticalStackView.heightAnchor.constraint(greaterThanOrEqualToConstant: 32.0)
        ])
    }

    func updateConfiguration(configuration: CallStatusViewInputType, securityState: SecurityState?) {
        titleLabel.text = configuration.title
        bitrateLabel.isHidden = !configuration.shouldShowBitrateLabel
        bitrateLabel.bitRateStatus = BitRateStatus(configuration.isConstantBitRate)
        updateSecurityState(securityState)
    }

    private func updateSecurityState(_ state: SecurityState?) {
        guard state != securityState else { return }
        let previousState = securityState
        securityState = state
        securityButton.isHidden = state == nil
        guard let state else { return }

        securityButton.accessibilityIdentifier = state == .connecting
            ? Locators.OngoingCallPage.connectingSecurityStatusButton.rawValue
            : Locators.OngoingCallPage.securityStatusButton.rawValue
        securityButton.accessibilityLabel = state.text
        securityButton.accessibilityHint = L10n.Localizable.Call.Security.explainerLink

        let update = {
            self.updateSecurityText(state)
            self.securityIcon.image = UIImage(systemName: state.symbol)
            let green = ColorTheme.Classified.onPositive
            let neutral = ColorTheme.Backgrounds.onBackground
            self.securityIcon.tintColor = state == .connecting ? ColorTheme.Base.secondaryText : green
            self.infoIcon.tintColor = ColorTheme.Base.secondaryText
            switch state {
            case .connecting:
                self.securityLabel.textColor = ColorTheme.Base.secondaryText
                self.securityContent.backgroundColor = nil
                self.infoIcon.isHidden = true
            case .intro, .updating:
                self.securityLabel.textColor = green
                self.securityContent.backgroundColor = ColorTheme.Classified.positive
                self.infoIcon.isHidden = true
            case .resting:
                self.securityLabel.textColor = neutral
                self.securityContent.backgroundColor = nil
                self.infoIcon.isHidden = false
            }
        }
        if case .resting = previousState, case .resting = state {
            update()
        } else if previousState != nil, window != nil, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(
                with: securityContent,
                duration: 0.2,
                options: .transitionCrossDissolve,
                animations: update
            )
        } else {
            update()
        }
    }

    private func updateSecurityText(_ state: SecurityState) {
        let text = state.text
        securityLabel.text = text
        securityDetail.isHidden = true
        guard case .updating = state else { return }

        // Keep the detail independently truncatable when the localized title is at either end.
        let title = L10n.Localizable.Call.Security.updating
        let titleFirst = text.hasPrefix(title)
        guard titleFirst || text.hasSuffix(title) else { return }

        let detail = titleFirst ? text.dropFirst(title.count) : text.dropLast(title.count)
        securityLabel.text = title
        securityDetail.text = detail.trimmingCharacters(in: .whitespaces)
        securityText.removeArrangedSubview(securityDetail)
        securityText.insertArrangedSubview(securityDetail, at: titleFirst ? 1 : 0)
        securityDetail.isHidden = false
    }
}

extension CallSecurityKeyUpdates.Message {
    var text: String {
        typealias Security = L10n.Localizable.Call.Security
        return Security.updatingDetail(Security.updating, detail)
    }

    var detail: String {
        typealias Security = L10n.Localizable.Call.Security
        return switch self {
        case let .joined(name): Security.joined(name)
        case let .left(name): Security.left(name)
        case let .summary(joined, 0): Security.joinedCount(joined)
        case let .summary(0, left): Security.leftCount(left)
        case let .summary(joined, left): Security.mixedCount(joined, left)
        }
    }
}
