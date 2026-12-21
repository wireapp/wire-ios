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
#if DEBUG
    import SwiftUI
#endif

private final class MultilineLinkControl: UIControl {
    init(title: String) {
        super.init(frame: .zero)

        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = ColorTheme.Buttons.Primary.enabled
        label.numberOfLines = 0
        label.attributedText = NSAttributedString(
            string: title,
            attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]
        )
        label.isAccessibilityElement = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
        isAccessibilityElement = true
        accessibilityLabel = title
    }

    override func accessibilityActivate() -> Bool {
        sendActions(for: .touchUpInside)
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class CallSecurityExplainerViewController: UIViewController {

    private let scrim = UIControl()
    private let sheet = UIView()
    private let scrollView = UIScrollView()
    private let titleLabel = UILabel()
    private let contentStack = UIStackView()
    private weak var sourceView: UIView?
    private var isClosing = false

    static func show(in parent: UIViewController, sourceView: UIView) {
        guard !parent.children.contains(where: { $0 is Self }) else { return }
        let controller = CallSecurityExplainerViewController()
        controller.sourceView = sourceView
        // Keep the explainer in the call hierarchy so call termination and
        // changes to the call UI can close or reposition it with the call.
        parent.addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        parent.view.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: parent.view.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor)
        ])
        controller.didMove(toParent: parent)
        controller.animateIn()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityViewIsModal = true
        scrim.backgroundColor = ColorTheme.Backgrounds.transparentDark
        scrim.isAccessibilityElement = false
        scrim.addTarget(self, action: #selector(close), for: .touchUpInside)

        sheet.backgroundColor = ColorTheme.Backgrounds.background
        sheet.layer.cornerRadius = 16
        sheet.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheet.clipsToBounds = true

        let grabber = UIView()
        grabber.backgroundColor = ColorTheme.Base.secondaryText
        grabber.layer.cornerRadius = 2
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(close))
        swipe.direction = .down
        swipe.delegate = self
        sheet.addGestureRecognizer(swipe)
        scrollView.panGestureRecognizer.require(toFail: swipe)

        [scrim, sheet, grabber, scrollView].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        [scrim, sheet].forEach(view.addSubview)
        [grabber, scrollView].forEach(sheet.addSubview)

        let sheetWidth = sheet.widthAnchor.constraint(equalTo: view.widthAnchor)
        sheetWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrim.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrim.topAnchor.constraint(equalTo: view.topAnchor),
            scrim.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sheet.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sheet.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sheet.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor),
            sheet.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            sheet.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            sheetWidth,
            grabber.topAnchor.constraint(equalTo: sheet.topAnchor, constant: 8),
            grabber.centerXAnchor.constraint(equalTo: sheet.centerXAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 32),
            grabber.heightAnchor.constraint(equalToConstant: 4),
            scrollView.topAnchor.constraint(equalTo: grabber.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: sheet.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: sheet.safeAreaLayoutGuide.bottomAnchor)
        ])
        setupContent()
    }

    private func setupContent() {
        let icon = UIImageView(image: UIImage(systemName: "checkmark.shield.fill"))
        icon.tintColor = ColorTheme.Base.positive
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.isAccessibilityElement = false

        titleLabel.text = L10n.Localizable.Call.Security.intro
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = ColorTheme.Backgrounds.onBackground
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        let titleRow = UIStackView(arrangedSubviews: [icon, titleLabel])
        titleRow.alignment = .top
        titleRow.spacing = 8
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20)
        ])

        let body = UILabel()
        body.text = L10n.Localizable.Call.Security.explainerBody
        body.font = .preferredFont(forTextStyle: .body)
        body.adjustsFontForContentSizeCategory = true
        body.textColor = ColorTheme.Base.secondaryText
        body.numberOfLines = 0

        let link = MultilineLinkControl(title: L10n.Localizable.Call.Security.explainerLink)
        link.accessibilityTraits = .link
        link.accessibilityIdentifier = Locators.OngoingCallPage.securityExplainerLink.rawValue
        link.addTarget(self, action: #selector(openLink), for: .touchUpInside)
        link.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

        contentStack.axis = .vertical
        contentStack.spacing = 8
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        [titleRow, body, link].forEach(contentStack.addArrangedSubview)
        scrollView.addSubview(contentStack)
        let fittingHeight = scrollView.heightAnchor.constraint(equalTo: contentStack.heightAnchor, constant: 20)
        fittingHeight.priority = .defaultHigh - 1
        NSLayoutConstraint.activate([
            fittingHeight,
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 8),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.trailingAnchor,
                constant: -20
            ),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -12),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -40)
        ])
    }

    private func animateIn() {
        view.superview?.layoutIfNeeded()
        guard !UIAccessibility.isReduceMotionEnabled else {
            UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
            return
        }
        scrim.alpha = 0
        sheet.transform = CGAffineTransform(translationX: 0, y: sheet.bounds.height)
        UIView.animate(withDuration: 0.2, animations: {
            self.scrim.alpha = 1
            self.sheet.transform = .identity
        }, completion: { [weak self] _ in
            guard let self, !self.isClosing else { return }
            UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
        })
    }

    @objc
    func close() {
        guard !isClosing else { return }
        isClosing = true
        let remove = {
            self.willMove(toParent: nil)
            self.view.removeFromSuperview()
            self.removeFromParent()
            if let sourceView = self.sourceView, sourceView.window != nil {
                UIAccessibility.post(notification: .screenChanged, argument: sourceView)
            }
        }
        if UIAccessibility.isReduceMotionEnabled {
            remove()
        } else {
            UIView.animate(withDuration: 0.15, delay: 0, options: .beginFromCurrentState, animations: {
                self.scrim.alpha = 0
                self.sheet.transform = CGAffineTransform(translationX: 0, y: self.sheet.bounds.height)
            }, completion: { _ in remove() })
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    @objc
    private func openLink() {
        WireURLs.shared.callEncryptionInfoURL.open(from: self)
    }
}

extension CallSecurityExplainerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top
    }
}

#if DEBUG
    #Preview("Call security explainer") {
        let parent = UIViewController()
        parent.view.backgroundColor = ColorTheme.Backgrounds.backgroundVariant
        CallSecurityExplainerViewController.show(in: parent, sourceView: parent.view)
        return parent
    }
#endif
