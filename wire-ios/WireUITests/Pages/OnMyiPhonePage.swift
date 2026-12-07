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

import WireLocators
import XCTest

class OnMyiPhonePage: PageModel {

    override var pageMainElement: XCUIElement {
        onMyiPhonePageLabel
    }

    var onMyiPhonePageLabel: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label IN %@",
            [
                Locators.OnMyiPhonePage.onMyiPhoneLabel.rawValue,
                Locators.OnMyiPhonePage.onMyiPhoneActionsMenu.rawValue
            ]
        )).firstMatch
    }

    var saveButton: XCUIElement {
        app.buttons[Locators.OnMyiPhonePage.save.rawValue]
    }

    var searchField: XCUIElement {
        app.searchFields[Locators.OnMyiPhonePage.search.rawValue]
    }

    var backupFile: (String) -> XCUIElement {
        { name in
            let predicate = NSPredicate(format: "identifier CONTAINS %@", name)
            return self.app.cells.matching(predicate).firstMatch
        }
    }

    func tapSaveButtonOnMyiPhonePage() throws -> BackupOrRestorePage {
        try save()
        return try BackupOrRestorePage()
    }

    func save() throws {
        let location = app.cells[Locators.OnMyiPhonePage.onMyiPhoneLocation.rawValue]
        if !saveButton.exists || !saveButton.isEnabled {
            guard location.waitForExistence(timeout: 10) else {
                throw RuntimeError("On My iPhone did not appear in the Files picker")
            }
            guard location.waitAndTap() else {
                throw RuntimeError("On My iPhone could not be opened in the Files picker")
            }
        }
        guard saveButton.waitAndTap(requireEnabled: true) else {
            throw RuntimeError("Save did not become tappable in the Files picker")
        }
    }

    func selectBackupFileWithPassword(withName name: String) throws -> SetPasswordPage {
        XCTAssertTrue(
            backupFile(name).waitForExistence(timeout: 15),
            "Backup file \(name) not listed in the Files picker"
        )
        backupFile(name).tap()
        return try SetPasswordPage()
    }

    func selectBackupFileWithoutPassword(withName name: String) throws -> BackupOrRestorePage {
        XCTAssertTrue(
            backupFile(name).waitForExistence(timeout: 15),
            "Backup file \(name) not listed in the Files picker"
        )
        backupFile(name).tap()
        return try BackupOrRestorePage()
    }
}
