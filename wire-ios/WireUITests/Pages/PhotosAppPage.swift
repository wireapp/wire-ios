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

class PhotosAppPage: PageModel {
    private let photosApp: XCUIApplication
    private let timeout: TimeInterval = 5
    private let conversationTimeout: TimeInterval = 10

    override var pageMainElement: XCUIElement {
        photosApp.windows.firstMatch
    }

    init(photosApp: XCUIApplication) throws {
        self.photosApp = photosApp
        try super.init()
    }

    var continueButtonOnWhatsNewPhotosApp: XCUIElement {
        photosApp.buttons[Locators.PhotosAppPage.continueButton.rawValue].firstMatch
    }

    var imageTile: XCUIElement {
        photosApp.images[Locators.PhotosAppPage.imageTile.rawValue].firstMatch
    }

    var shareButton: XCUIElement {
        photosApp.buttons
            .matching(identifier: Locators.PhotosAppPage.shareButton.rawValue)
            .firstMatch
    }

    var shareToWireApp: XCUIElement {
        photosApp.cells[Locators.ShareExtensionPage.wire.rawValue].firstMatch
    }

    var chooseConversation: XCUIElement {
        photosApp.descendants(matching: .any)[Locators.ShareExtensionPage.chooseConversations.rawValue].firstMatch
    }

    var sendButton: XCUIElement {
        photosApp.buttons[Locators.ShareExtensionPage.sendButtonOnShareExtension.rawValue].firstMatch
    }

    var messageField: XCUIElement {
        photosApp.textFields[Locators.ShareExtensionPage.messageField.rawValue].firstMatch
    }

    var shareExtensionSearchField: XCUIElement {
        photosApp.searchFields.allElementsBoundByIndex.first(where: \.isHittable)
            ?? photosApp.searchFields.firstMatch
    }

    var selectImage: XCUIElement {
        photosApp.buttons[Locators.PhotosAppPage.select.rawValue].firstMatch
    }

    func accountCell(named name: String) -> XCUIElement {
        let accountName = photosApp.staticTexts[name].firstMatch
        if accountName.exists {
            return accountName
        }

        return photosApp.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR identifier == %@", name, name))
            .firstMatch
    }

    func conversationCell(named name: String) -> XCUIElement {
        let exactCell = photosApp.cells.matching(NSPredicate(format: "label == %@", name)).firstMatch
        if exactCell.exists {
            return exactCell
        }

        let exactText = photosApp.staticTexts[name].firstMatch
        if exactText.exists {
            return exactText
        }

        return photosApp.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ OR identifier == %@", name, name))
            .firstMatch
    }

    @discardableResult
    func selectConversation(name: String) -> XCUIElement {
        let conversationCell = conversationCell(named: name)
        XCTAssertTrue(
            conversationCell.waitForExistence(timeout: conversationTimeout),
            "Conversation '\(name)' didn't show up"
        )
        return conversationCell
    }

    @discardableResult
    func continueWhatsNewIfPresent() throws -> PhotosAppPage {
        if continueButtonOnWhatsNewPhotosApp.waitForExistence(timeout: timeout) {
            continueButtonOnWhatsNewPhotosApp.tap()
        }
        return self
    }

    @discardableResult
    func selectImageFromPhotos() throws -> PhotosAppPage {
        try continueWhatsNewIfPresent()
        XCTAssertTrue(imageTile.waitForExistence(timeout: 10))
        selectImage.tap()
        // NOTE: Tap the center via coordinates because Photos grid cells are often not directly hittable in UITests
        imageTile
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .tap()

        return self
    }

    @discardableResult
    func shareImageToWire() throws -> PhotosAppPage {
        XCTAssertTrue(
            shareButton.waitAndTap(timeout: timeout),
            "Share button didn't show up or wasn't tappable"
        )
        XCTAssertTrue(
            shareToWireApp.waitAndTap(timeout: timeout),
            "Wire share extension didn't show up or wasn't tappable"
        )
        return self
    }

    @discardableResult
    func addMessage(_ message: String) -> PhotosAppPage {
        let field = messageField
        XCTAssertTrue(
            field.waitForExistence(timeout: timeout),
            "Share extension message field didn't show up"
        )
        XCTAssertTrue(
            field.waitAndTap(timeout: timeout),
            "Share extension message field wasn't tappable"
        )
        field.typeText(message)

        let typedMessage = (field.value as? String) ?? field.label
        XCTAssertTrue(
            typedMessage.contains(message),
            "Share extension message wasn't typed"
        )
        return self
    }

    private func scrollIfNeeded() {
        _ = chooseConversation.waitForExistence(timeout: 1.0)
        guard !chooseConversation.isHittable else { return }
        guard messageField.exists else { return }
        messageField.swipeUp()
    }

    func chooseConversationAndSend(name: String, message: String) throws {
        scrollIfNeeded()
        XCTAssertTrue(
            chooseConversation.waitAndTap(),
            "Choose conversation didn't show up or wasn't tappable"
        )

        let conversationToSend = selectConversation(name: name)
        XCTAssertTrue(conversationToSend.waitAndTap(timeout: timeout), "Conversation '\(name)' wasn't tappable")
        addMessage(message)
        sendButton.waitAndTap()

        XCTAssertTrue(
            photosApp.staticTexts[Locators.ShareExtensionPage.shareSucceeded.rawValue]
                .waitForExistence(timeout: 30),
            "A successful share should display a confirmation before dismissing"
        )
        XCTAssertFalse(
            sendButton.waitForExistence(timeout: 5)
        )
    }
}
