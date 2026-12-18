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
        scrim.backgroundColor = SemanticColors.View.backgroundCallOverlay.withAlphaComponent(0.55)
        scrim.isAccessibilityElement = false
        scrim.addTarget(self, action: #selector(close), for: .touchUpInside)

        sheet.backgroundColor = SemanticColors.View.backgroundDefault
        sheet.layer.cornerRadius = 16
        sheet.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheet.clipsToBounds = true

        let grabber = UIView()
        grabber.backgroundColor = SemanticColors.Label.textCollectionSecondary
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
        icon.tintColor = SemanticColors.Icon.backgroundSecurityEnabledCheckMark
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.isAccessibilityElement = false

        titleLabel.text = L10n.Localizable.Call.Security.intro
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = SemanticColors.Label.textDefault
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
        body.textColor = SemanticColors.Label.textCollectionSecondary
        body.numberOfLines = 0

        let link = UIButton(type: .system)
        link.titleLabel?.font = .preferredFont(forTextStyle: .body)
        link.titleLabel?.adjustsFontForContentSizeCategory = true
        link.titleLabel?.numberOfLines = 0
        link.tintColor = ColorTheme.Buttons.Primary.enabled
        link.contentHorizontalAlignment = .leading
        link.setAttributedTitle(NSAttributedString(
            string: L10n.Localizable.Call.Security.explainerLink,
            attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]
        ), for: .normal)
        link.accessibilityTraits = .link
        link.accessibilityIdentifier = "call.security.explainer.link"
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
        guard let url =
            URL(string: "https://support.wire.com/hc/en-us/articles/203690732-Are-calls-end-to-end-encrypted") else {
            return
        }
        UIApplication.shared.open(url)
    }
}

extension CallSecurityExplainerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top
    }
}
