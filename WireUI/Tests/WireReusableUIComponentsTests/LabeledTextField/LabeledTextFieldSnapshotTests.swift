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
import WireTestingPackage
import XCTest

@testable import WireReusableUIComponents

final class LabeledTextFieldSnapshotTests: XCTestCase {

    private var snapshotHelper: SnapshotHelper!

    @MainActor
    override func setUp() async throws {
        snapshotHelper = .init()
            .withSnapshotDirectory(SnapshotTestReferenceImageDirectory)
    }

    override func tearDown() {
        snapshotHelper = nil
    }

    @MainActor
    func testEnabled() {
        snapshotHelper.verifyLightAndDark(matching: makeField(isEnabled: true))
    }

    @MainActor
    func testDisabled() {
        snapshotHelper.verifyLightAndDark(matching: makeField(isEnabled: false))
    }

    @MainActor
    private func makeField(isEnabled: Bool) -> some View {
        LabeledTextField(
            placeholder: "Enter email",
            title: "Email",
            string: .constant("original@example.com"),
            keyboardType: .emailAddress,
            textContentType: .username
        )
        .disabled(!isEnabled)
        .frame(width: 320)
        .padding(16)
        .background(ColorTheme.Backgrounds.surface.color)
    }

}
