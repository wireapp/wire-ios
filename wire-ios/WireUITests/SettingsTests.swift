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

import XCTest

final class SettingsTests: WireUITestCase {

    override func setUpWithError() throws {
        if name.contains("testSetDefaultBrowserToOpenWeblinks_TC_8948") {
            // The simulator only has Safari, so pretending Chrome is installed to get the "Open links in" setting.
            uiTestConfig.mockInstalledBrowsers = ["chrome"]
        }
        if name.contains("testSetDefaultMapsAppToOpenCoordinates_TC_8949") {
            // The simulator only has Apple Maps, so pretending Google Maps is installed to get the "Maps" setting.
            uiTestConfig.mockGoogleMapsInstalled = true
        }
        try super.setUpWithError()
    }

    /// [messenger]
    @MainActor
    func testChangeAppThemeToSystemDarkOrLight_TC_8945() async throws {
        // GIVEN
        let user = try await UserHelper.default.createPersonalUser()

        // WHEN
        let optionsPage = try app.loginUser(email: user.email, password: user.password)
            .acceptPopup()
            .openSettings()
            .openOptionsMenu()
            // THEN - system theme is selected by default as light
            .verifyTheme(.system)

        let themeSettingsPage = try optionsPage
            .openThemeSettings()
            .selectTheme(.dark)
            .backToOptions()
            // THEN - dark theme is selected
            .verifyTheme(.dark)

        _ = try themeSettingsPage
            .openThemeSettings()
            .selectTheme(.light)
            .backToOptions()
            // THEN - light theme is selected
            .verifyTheme(.light)
    }

    /// [messenger]
    @MainActor
    func testAddAndViewDisplayPicture_TC_8939_8813() async throws {
        // GIVEN
        let user = try await UserHelper.default.createPersonalUser()

        // WHEN
        let accountSettingsPage = try app.loginUser(email: user.email, password: user.password)
            .acceptPopup()
            .openSettings()
            .openAccountSettings()
            .setProfilePictureFromLibrary()

        // THEN
        _ = try accountSettingsPage
            .goBackToSettingsPage()
            .switchToConversationsTab()
            .openUserProfilePage()
            .verifyProfilePictureIsSet()
    }

    /// [messenger]
    @MainActor
    func testChangeProfileColorAndConversationBackgroundColor_TC_8942_8943() async throws {
        // GIVEN
        let groupName = UserGenerator.generateRandomConversationName()
        let (teamOwner, _, _, _) = try await UserHelper.default.registerTeam(
            withMemberCount: 1,
            conversation: .group(groupName)
        )
        let profileColor = AccountSettingsPage.ProfileColor.purple

        // WHEN
        let settingsPage = try app.loginUser(email: teamOwner.email, password: teamOwner.password)
            .acceptPopup()
            .openSettings()
            .openAccountSettings()
            .selectProfileColor(profileColor)
            // THEN - profile color is updated
            .verifyProfileColor(profileColor)
            .enableConversationBackground()
            .goBackToSettingsPage()

        let activeConversationPage = try settingsPage
            .switchToConversationsTab()
            .openConversation()

        // THEN - conversation background matches profile color
        try await activeConversationPage.verifyConversationBackgroundColor(profileColor)
    }

    /// [messenger]
    @MainActor
    func testCreateLinkPreviewsOption_TC_8951() async throws {
        let (stagingTeam, _, _, _) = try await UserHelper.default.registerTeam(
            withMemberCount: 2,
            conversation: .group("Test")
        )

        let conversationPage = try app.loginUser(email: stagingTeam.email, password: stagingTeam.password)
            .acceptPopup()
            .openSettings()
            .openOptionsMenu()
            .disableCreateLinkPreviews()
            .backToSettings()
            .switchToConversationsTab()
            .openConversation()
            .sendMessage("First link: https://github.com/wireapp/wire-ios")

        // Verify first message is sent without link preview
        let conversationsPage = try conversationPage
            .verifyMessageSent("First link: https://github.com/wireapp/wire-ios")
            .verifyLinkPreviewCell(shouldExist: false)
            .goBackToConversationPage()

        let conversationPageWithPreview = try conversationsPage
            .openSettings()
            .openOptionsMenu()
            .enableCreateLinkPreviews()
            .backToSettings()
            .switchToConversationsTab()
            .openConversation()
            .sendMessage("Second link: https://github.com/wireapp/wire-android")

        // Verify second message has link preview
        _ = conversationPageWithPreview
            .verifyMessageSent("Second link:")
            .verifyLinkPreviewCell()
    }

    /// [messenger]
    @MainActor
    func testSetDefaultBrowserToOpenWeblinks_TC_8948() async throws {
        // GIVEN
        let (stagingTeam, _, _, _) = try await UserHelper.default.registerTeam(
            withMemberCount: 1,
            conversation: .group("Test")
        )
        let link = "https://github.com/wireapp/wire-ios"
        let linkMessage = "Link: \(link)"

        // WHEN - a link is opened with the default browser Safari
        let conversationPage = try app.loginUser(email: stagingTeam.email, password: stagingTeam.password)
            .acceptPopup()
            .openConversation()
            .sendMessage(linkMessage)
        conversationPage.tapLinkPreview()

        // THEN
        conversationPage.verifyLinkOpenedInSafari()

        // WHEN - Chrome is selected as default browser and the link is opened again
        let reopenedConversationPage = try conversationPage
            .goBackToConversationPage()
            .openSettings()
            .openOptionsMenu()
            .selectChromeAsDefaultBrowser()
            .backToSettings()
            .switchToConversationsTab()
            .openConversation()
        reopenedConversationPage.tapLinkPreview()

        // THEN - an alert says the link opens in Chrome (googlechromes://).
        // There is no real Chrome on the simulator, so the app shows this alert in place of launching it.
        let chromeURL = link.replacingOccurrences(of: "https://", with: "googlechromes://")
        reopenedConversationPage.verifyLinkOpensInChromeAlert(urlPrefix: chromeURL)
    }

    /// [messenger]
    @MainActor
    func testSetDefaultMapsAppToOpenCoordinates_TC_8949() async throws {
        // GIVEN
        let (owner, members, _, conversationID) = try await UserHelper.default.registerTeam(
            withMemberCount: 1,
            conversation: .group("Test")
        )

        // WHEN - Google Maps is selected as default maps app and a received location is opened
        let conversationPage = try app.loginUser(email: owner.email, password: owner.password)
            .acceptPopup()
            .openSettings()
            .openOptionsMenu()
            .selectGoogleMapsAsDefaultMaps()
            .backToSettings()
            .switchToConversationsTab()
            .openConversation()
        try await testServicesClient.sendLocation(
            user: members[0],
            conversationId: try XCTUnwrap(conversationID, "conversationId is nil"),
            domain: UserHelper.default.backend.domainInfo,
            latitude: 52.52419,
            longitude: 13.40221,
            locationName: "Berlin"
        )

        conversationPage.tapLocation(named: "Berlin")

        // THEN
        let mapsURL = "comgooglemaps://?q=\(Double(Float(52.52419))),\(Double(Float(13.40221)))"
        conversationPage.verifyLocationOpensInGoogleMapsAlert(urlPrefix: mapsURL)
    }

    /// [messenger]
    @MainActor
    func testUpdateReadReceiptSettingOnGroupConversation_TC_8947() async throws {

        // GIVEN - a group conversation (read receipts are on by default)
        let groupName = UserGenerator.generateRandomConversationName()
        let (team, _, _, _) = try await UserHelper.default.registerTeam(
            withMemberCount: 1,
            conversation: .group(groupName)
        )

        let activeConversationPage = try app.loginUser(email: team.email, password: team.password)
            .acceptPopup()
            .openConversation()

        // WHEN - read receipts are turned off
        _ = try activeConversationPage
            .openConversationDetails()
            .toggleGroupReadReceipts()
            .closeConversationDetails()
            // THEN - a system message confirms read receipts are off
            .verifyReadReceiptsSystemMessage(enabled: false)

        // WHEN - read receipts are turned back on
        _ = try activeConversationPage
            .openConversationDetails()
            .toggleGroupReadReceipts()
            .closeConversationDetails()
            // THEN - a system message confirms read receipts are on
            .verifyReadReceiptsSystemMessage(enabled: true)
    }
}
