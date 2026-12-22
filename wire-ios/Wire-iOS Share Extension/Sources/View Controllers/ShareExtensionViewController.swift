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
import WireCoreCrypto
import WireDataModel
import WireFoundation
import WireUtilities

/// The entry point of the share extension, named in `NSExtensionPrincipalClass` of the `Info.plist`.
///
/// Shows the compose screen and the screens pushed from it.
final class ShareExtensionViewController: UINavigationController {

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        setup()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        setup()
    }

    private func setup() {
        DeveloperOverrides.storage = .shared()
        DeveloperFlag.storage = .applicationGroup
        WireAnalytics.setup(for: .shareExtension)
        CoreCrypto.registerLogger()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The extension context is only available to this view controller, so it's passed on.
        setViewControllers([ComposeViewController(extensionContext: extensionContext)], animated: false)
    }
}
