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
import WireSyncEngine
import WireTestingPackage
import XCTest

@testable import Wire

private final class CallSecurityExplainerSnapshotHost: UIViewController {
    var scrollToLink = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ColorTheme.Backgrounds.backgroundVariant
        UIView.performWithoutAnimation {
            CallSecurityExplainerViewController.show(in: self, sourceView: view)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scrollToLink, let scrollView = findScrollView(in: view) else { return }
        let bottom = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        scrollView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
    }

    private func findScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView { return scrollView }
        return view.subviews.lazy.compactMap { self.findScrollView(in: $0) }.first
    }
}

final class CallSecurityExplainerSnapshotTests: XCTestCase {
    private let size = CGSize(width: 375, height: 667)

    func testLight() {
        SnapshotHelper()
            .withUserInterfaceStyle(.light)
            .verify(matching: CallSecurityExplainerSnapshotHost(), size: size)
    }

    func testDark() {
        SnapshotHelper()
            .withUserInterfaceStyle(.dark)
            .verify(matching: CallSecurityExplainerSnapshotHost(), size: size)
    }

    func testLinkAtLargestTextSize() {
        let host = CallSecurityExplainerSnapshotHost()
        host.scrollToLink = true
        SnapshotHelper()
            .withUserInterfaceStyle(.light)
            .withPreferredContentSizeCategory(.accessibilityExtraExtraExtraLarge)
            .verify(matching: host, size: size)
    }
}

private struct CallHeaderSnapshotConfiguration: CallStatusViewInputType {
    let state: CallStatusViewState = .established(duration: 626)
    let title = "Marketing Team"
    let classification: SecurityClassification? = nil
    let isVideoCall = true
    let isConstantBitRate = false
    let userEnabledCBR = false
    let isForcedCBR = false
}

private final class CallHeaderSnapshotHost: UIViewController {
    private let state: CallHeaderBar.SecurityState

    init(state: CallHeaderBar.SecurityState) {
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ColorTheme.Backgrounds.background
        let header = CallHeaderBar()
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 90)
        ])
        header.updateConfiguration(configuration: CallHeaderSnapshotConfiguration(), securityState: state)
    }
}

final class CallHeaderSnapshotTests: XCTestCase {
    private let size = CGSize(width: 402, height: 90)

    func testResting() {
        SnapshotHelper()
            .withUserInterfaceStyle(.light)
            .verify(matching: CallHeaderSnapshotHost(state: .resting(duration: "10:26")), size: size)
    }

    func testKeyUpdate() {
        SnapshotHelper()
            .withUserInterfaceStyle(.light)
            .verify(matching: CallHeaderSnapshotHost(state: .updating(.joined("Deniz Agha"))), size: size)
    }
}
