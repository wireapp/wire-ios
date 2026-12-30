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

import Foundation

// NOTE:
// Several identifiers in this file use explicit string values (e.g., UI labels or titles)
// because the current UI tests depend on these exact values.
// We are keeping them as-is for now to avoid breaking existing tests.
//
// TODO: [WPB-21952] Replace these explicit string values with properly camelCased,
// non-UI-text-based identifiers (e.g., accessibility identifiers) to have this
// unform format and reduce test fragility.

public enum Locators {

    public enum WelcomePage: AutoPrefixedEnum {

        case emailTextField
        case nextButton
        case onPremInfoButton
    }

    public enum LoginPage: AutoPrefixedEnum {

        case emailTextField
        case passwordSecureTextField
        case invalidCredentialsError
        case nextButton
        case createAccountLink
    }

    public enum LogOutPage: String {

        case ok = "OK"
    }

    public enum FirstTimePage: String {

        case okButton
        case savePasswordSheet = "Save Password?"
        case notNowOption = "Not Now"
    }

    public enum ConversationsPage: String {

        case bottomBarRecentListButton
        case bottomBarSettingsButton
        case bottomBarDriveButton
        case bottomBarMeetingsButton
        case createGroupOrSearchButton
        case conversationSearchBar
        case conversationSearchClearButton = "Clear text"
        case conversationCell
        case unblockOptionOnContextMenu
        case joinCallButton = "Join"
        case blockOptionOnContextMenu = "Block…"
        case clearOptionOnContextMenu = "Clear Content…"
        case clearButtonOnBottomSheet
        case leaveButtonOnBottomSheet
        case leaveAndClearButtonOnBottomSheet
        case blockButtonOnBottomSheet
        case bottomBarArchivedButton
        case accountProfileImageView
        case status
        case loadBar
        case addToFavourite = "Add to Favorites"
        case removeFromFavourite = "Remove from Favorites"
        case moveToFolderOptionOnContextMenu = "Move to…"
        case filterConversations = "Filter conversations"
        case filterByFavourites
        case filterByGroups
        case filterByChannels
        case filterByOneOnOneConversation
        case filterByFolders
        case textFilteredByFavourites
        case textFilteredByGroups
        case textFilteredByChannels
        case textFilteredByOneOnOne
        case userRemovedSystemMessage
        case connectionRequestsCell
        case unreadMessageCount
        case useLeftSystemMessage
    }

    public enum SettingsPage: AutoPrefixedEnum {

        case accountCell
        case optionsCell
        case shareDebugBanner
    }

    public enum ShareDebugReportPage: String {

        case actionSheet = "Having trouble?"
        case shareViaWireButton = "ShareDebugReportPage.shareViaWireButton"
        case sendEmailButton = "ShareDebugReportPage.sendEmailButton"
        case shareButton = "ShareDebugReportPage.shareButton"
        case cancelButton = "ShareDebugReportPage.cancelButton"
    }

    public enum ShareViaWirePage: AutoPrefixedEnum {

        case sendButton
        case closeButton
    }

    public enum ActivitySheetPage: String {

        case sheet = "ActivityListView"
        case saveToFiles = "Save to Files"
    }

    public enum LiveActivity: String {

        case accountName = "UploadsLiveActivityAccount"
        case statusCheck = "UploadsLiveActivityStatusCheck"
        case progress = "UploadsLiveActivityProgress"
    }

    public enum AccountSettingsPage: String {

        // TODO: [WPB-21952] Improve these identifiers later.
        // We are keeping the current title+field identifiers for now to avoid
        // changing existing references across the app.
        case accountHeader = "Account"
        case pictureCell
        case profilePictureImagePreview
        case colorCell
        case conversationBackgroundSwitch = "ConversationBackgroundSwitch"
        case nameField = "NameField"
        case nameFieldDisabled = "NameFieldDisabled"
        case usernameField = "UsernameField"
        case usernameFieldDisabled = "UsernameFieldDisabled"
        case emailField = "EmailField"
        case emailFieldDisabled = "EmailFieldDisabled"
        case domainFieldDisabled = "DomainFieldDisabled"
        case backuporRestoreField = "Back up or RestoreField"
        case resetPasswordField = "Reset Password"
        case deleteAccountField = "Delete AccountField"
        case logOut = "Log Out"
        case ok = "OK"

    }

    public enum ThemeSettingsPage: AutoPrefixedEnum {

        case lightOption
        case darkOption
        case systemOption
    }

    public enum DeviceDetailsPage: String {

        case removeDeviceButton
        case verifiedSwitch
        case ok = "OK"
    }

    public enum DevicesPage: String {

        case deviceNameLabel = "device name"
        case title = "Devices"
    }

    public enum ActiveConversationPage: String {

        case videoCallBarButton
        case inputField
        case sendButton
        case authorName
        case conversationTitleLabel
        case conversationTitleButton
        case conversationDetailsButton
        case sharedDriveButton
        case ephemeralTimeSelectionButton
        case message
        case linkPreviewCell
        case imageCell
        case videoCell
        case videoPlayButton
        case imagePreview
        case videoPreview
        case mentionButton
        case userCellName
        case labelSharedDriveON = "Shared Drive is on"
        case labelSelfDeletingMessagesOFF = "Self-deleting messages are off"
        case selfDeletedMessage
        case ephemeralCountdown
        case scheduledForDeletionSystemMessage
        case sharedFileLabel = "FileTransferTopLabel"
        case sharedFileDetailsLabel = "FileTransferBottomLabel"
        case fileTypeIcon = "FileTransferFileTypeIcon"
        case sketchButton
        case canvas
        case canvasSendButton
        case canvasConfirmButton
        case attachmentImagePreview
        case attachmentVideoPreview
        case classifiedBanner = "ClassificationBannerClassified"
        case photoButton
        case cameraRollButton
        case takePictureButton
        case uploadFileButton
        case locationButton
        case add = "Add"
        case browse = "Browse"
        case open = "Open"
        case allowFullAccess = "Allow Full Access"
        case sendLocation
        case selectedAddress
        case locationCell
        case locationMap
        case ok = "OK"
        case audioButton
        case startRecording
        case stopRecording
        case helium = "Helium"
        case sendAudio
        case playAudioFile
        case recordingTime
        case showOtherRowButton
        case pingButton
        case guestsArePresent = "Guests are present"
        case conversationBackground
        case openOngoingCallButton
        case readReceiptsDisabledSystemMessage
        case readReceiptsEnabledSystemMessage
        case replyOptionOnMessage = "Reply"
        case replyPreviewView = "replyView"
        case cancelReplyButton = "cancelReply"
        case originalSender = "original.sender"

        public static func reactionOnMessageIdentifier(emoji: String) -> String {
            switch emoji {
            case "❤️":
                "emojiHeart"
            default:
                "emoji\(emoji.unicodeScalars.map { String(format: "%04X", $0.value) }.joined())"
            }
        }

    }

    public enum BackupOrRestorePage: String {

        case backUpNow
        case restoreFromBackupButton
        case browse = "Browse"
        case historyRestoredAlert = "Your history is restored."
    }

    public enum CreatingBackupPage: AutoPrefixedEnum {

        case creatingBackupPageLabel
        case progressView
        case backupCreatedLabel
        case exportBackupButton
    }

    public enum ConnectionRequestsPage: AutoPrefixedEnum {

        case connectRequestButton
        case ignoreRequestButton
        case username
    }

    public enum ConversationDetailsPage: AutoPrefixedEnum {
        case title
        case addParticipantsButton
        case moreOptionsButton
        case notificationOptionsCell
        case userCellName
        case adminCell
        case memberCell
        case close
        case readReceiptsSwitch
        case guestOptionsCell
    }

    public enum GuestOptionsPage: String {
        case createLinkButton
        case linkHeader
        case secureLinkHeader
        case linkText
        case createLinkWithPasswordAction
        case createLinkWithoutPasswordAction
        case revokeLinkButton = "Revoke Link…"
    }

    public enum CreateSecureGuestLinkPage: AutoPrefixedEnum {
        case generatePasswordButton
        case passwordTextField
        case confirmPasswordTextField
        case createLinkButton
    }

    public enum ConversationNotificationOptionsPage: AutoPrefixedEnum {
        case everythingOption
        case mentionsAndRepliesOption
        case nothingOption
    }

    public enum ConversationTimeoutOptionsPage: AutoPrefixedEnum {
        case timeOutOptionsCloseButton
    }

    public enum ConversationDetailsActions: AutoPrefixedEnum {
        case archive
        case clearContent
        case leaveConversation
        case migrateToMLS
        case moveToFolder
    }

    public enum LastAdminLeaveAlert: AutoPrefixedEnum {
        case promoteNewAdmin
        case deleteGroup
    }

    public enum ConversationUnavailableAlert: AutoPrefixedEnum {
        case removeFromList
    }

    public enum AdminSelectionPage: AutoPrefixedEnum {
        case promoteButton
        case userCell
    }

    public enum UserProfilePage: AutoPrefixedEnum {

        case name
        case qrCodeButton
        case teamName
        case username
        case createWireTeamButton
        case manageTeamButton
        case addAccountOrTeamButton
        case userProfilePicture
        case close
        case status
    }

    public enum UserProfileQRCodePage: AutoPrefixedEnum {
        case qrCodeImage
        case shareProfileLinkButton
        case shareQRCodeButton
    }

    public enum UserProfileStatusPicker: String {
        case none
        case available
        case busy
        case away
        case okButton = "OK"
    }

    public enum CreateGroupPage: AutoPrefixedEnum {

        case groupNameField
        case newGroupNextButton
        case sharedDriveSwitch
    }

    public enum CreateChannelPage: String {

        case channelNameField
        case newChannelNextButton
        case sharedDriveSwitch
    }

    public enum CreatePersonalAccountFormPage: String {

        case enterNameField
        case enterPasswordField
        case enterConfirmPasswordField
        case continueButton
        case acceptTermsOfUse = "Accept"
    }

    public enum EmailUpdatePage: AutoPrefixedEnum {

        case emailField
        case newGroupNextButton
        case save
    }

    public enum UsernameUpdatePage: String {

        case usernameField
        case save = "Save"
        case username = "Username"
        case handleTextField
    }

    public enum NewConversationPage: String {

        case createNewGroupButton
        case searchByNameOrUsername = "Search by name or username"
        case cancelUserSearch = "Cancel"
        case cancel
        case usernameCell
        case createNewChannelButton
        case userCellInContactList
    }

    public enum OnMyiPhonePage: String {

        case onMyiPhoneLabel = "On My iPhone"
        case onMyiPhoneActionsMenu = "On My iPhone, Actions Menu"
        case onMyiPhoneLocation = "DOC.sidebar.item.On My iPhone"
        case save = "Save"
        case search = "Search"

    }

    public enum FilesAppPage: String {

        case browse = "Browse"
        case done = "Done"
        case onMyIPhone = "On My iPhone"
        case search = "Search"
        case share = "Share"
        case nameContains = "Name Contains"
        case moreOptions = "OverflowBarButtonItem"
        case select = "Select"
    }

    public enum OptionsOnSettingsPage: String {

        case theme = "Theme"
        case themeCell
        case lockWithPasscode = "Lock With Passcode"
        case createLinkPreviews = "Create Link Previews"
        case browserCell
        case chromeBrowserOption
        case mockedChromeAlert
        case mockedChromeAlertTitle = "Opening in Chrome"
        case mapsCell
        case googleMapsOption
        case mockedGoogleMapsAlert
        case mockedGoogleMapsAlertTitle = "Opening in Google Maps"
    }

    public enum SaveBackupFileBottomSheetPage: String {

        case saveToFiles = "Save to Files"
    }

    public enum SelectParticipantsPage: AutoPrefixedEnum {

        case done
        case skip
        case searchByNameOrUsername
    }

    public enum SetCustomBackendPage: String {

        case proceedButton = "Proceed"
    }

    public enum SetPasscodePage: AutoPrefixedEnum {

        case passcodeField
        case createPasscodeButton

    }

    public enum SetPasswordPage: String {

        case passwordInputField
        case backUpNowButton
        case historyRestoredAlert = "Your history is restored."
        case continueButton = "Continue"
        case ok = "OK"

    }

    public enum SetUsernamePage: AutoPrefixedEnum {

        case usernameTextField
        case confirmUsernameButton
    }

    public enum ManageDevicesPage: String {

        case manageDevices
        case removeDevice = "minus.circle.fill"
        case deleteDevice = "Delete"
        case ok = "OK"
    }

    public enum TeamSetupStepsPage: AutoPrefixedEnum {

        case checkbox
        case confirmUsernameButton
        case teamNameTextField
        case continueButton
        case backToWireButton
    }

    public enum UserDetailsPage: String {

        case connectLeftButton
        case moreOptionRightButton
        case removeUserFromConversationConfirmation
        case removeFromConversation = "Remove From Conversation…"
        case close
    }

    public enum VerificationCodePage: AutoPrefixedEnum {

        case verificationCodeTextField
        case confirmButton
    }

    public enum VerifyEmailPage: String {

        case verifyEmailPageLabel = "Verify email"
    }

    public enum WebViewPage: String {

        case resetPassword = "Reset password"
    }

    public enum ShareExtensionPage: String {

        case shareSucceeded
        case sendButtonOnShareExtension
        case messageField
        case wire = "Wire"
        case chooseConversations = "Choose"
    }

    public enum PhotosAppPage: String {

        case select = "Select"
        case imageTile = "PXGGridLayout-Info"
        case shareButton = "Share"
        case continueButton = "Continue"

    }

    public enum IncomingCallPage: String {

        case acceptCall = "Accept"
        case declineCall
        case turnOffMicrophone = "Microphone"
    }

    public enum FileVersioningPage: AutoPrefixedEnum {

        case closeButton
    }

    public enum OngoingCallPage: String {

        case cameraButton = "CallVideoButton"
        case endOngoingCallButton = "EndCallButton"
        case microphoneButton = "CallMuteButton"
        case speakerButton = "CallSpeakerButton"
        case connectingSecurityStatusButton
        case securityStatusButton
        case securityExplainerLink
        case minimizeCall
        case sharesScreenDescription = "Shares screen"

        public static func participantIdentifier(_ name: String) -> String {
            "audioView.\(name).minimized.inactive"
        }
    }

    public enum SecurityLevelView: String {

        case classificationBanner = "ClassificationBanner"

    }

    public enum WireDrive {

        public enum FilesFilterPage: String {
            case saveButton
            case cancelButton
            case removeFilterButton

            public static func typeItem(_ type: String) -> String {
                "typeItem.\(type)"
            }
        }

        public enum FilesFilteringPage: String {
            case removeAllFiltersButton

            public static func filter(_ filter: String) -> String {
                "filter.\(filter)"
            }
        }

        public enum ShareLinkPasswordPage: String {
            case togglePassword
            case sharePassword
            case resetPassword
            case savePassword
        }

        public enum ShareLinkPage: String {
            case sharePassword
            case shareLink
        }

        public enum FilesContentPage: String {
            case confirm
            case search

            public static func fileItem(_ index: Int) -> String {
                "fileItem\(index)"
            }
        }

        public enum FileMenu: String {
            case deleteToRecycleBin
            case deletePermanently
            case restore
            case makeAvailableOffline

            public var identifier: String {
                "fileMenu.\(rawValue)"
            }
        }

        public enum MoveToFolderPage: String {
            case moveHere
            case cancel
        }

        public enum FilesPage: String {
            case close
            case createFolder
            case selectItems
            case createFile
            case upload
            case recycleBin
            case sharedDrivePageHeader = "Shared Drive"
            case deleteOnBottomSheet = "Delete"
            case moreOptions = "More"
            case moreOptionRecycleBin
            case recycleBinPageheader = "Recycle Bin"
            case moveToFolder
            case moveToFolderFloatingButton
            case deleteFloatingButton
            case restoreFloatingButton
            case makeAvailableOfflineFloatingButton
            case removeAvailableOfflineFloatingButton
            case folderOfflineWarning
            case done
            case deleteAll
            case selectAll
            case deselectAll

            public static func createFileTemplate(_ kind: String) -> String {
                "createFileTemplate.\(kind)"
            }
        }

        public enum FilesInfoPage: String {
            case preparingFilesTitle
            case preparingFilesMessage
            case noFilesSearchTitle
            case noFilesSearchMessage
            case noFilesTitle
            case noFilesAllConversationsMessage
            case noFilesMessage
            case errorTitle
            case errorMessage
            case retryButton
            case loadMore
        }

        public enum EditFilePage: String {
            case closeEditFilePage
        }

        /// UI elements for both file or folder creation.
        public enum CreateFilePage: String {
            case createFolderPageHeader = "Create folder"
            case cancelButton
            case createButton
        }

        public enum FileRenamePage: String {
            case cancel
            case save
        }

        public enum FileVersioningPage: AutoPrefixedEnum {

            case closeButton
            case restoreButton
        }

        /// The Shared Drive direct uploads tracker: the collapsed pill and the expanded sheet.
        public enum UploadsPage: AutoPrefixedEnum {

            case uploadFile
            case uploadMedia

            case pill
            case expand
            case collapse
            case cancelAll
            case retryAll

            public static func item(_ fileName: String) -> String {
                "UploadsPage.item.\(fileName)"
            }

            public static func cancel(_ fileName: String) -> String {
                "UploadsPage.cancel.\(fileName)"
            }

            public static func retry(_ fileName: String) -> String {
                "UploadsPage.retry.\(fileName)"
            }
        }

        public enum TagsEditPage: String {

            case closeButton
            case saveButton
            case textInputField

            public static func currentTag(_ tag: String) -> String {
                "currentTag.\(tag)"
            }

            public static func suggestedTag(_ tag: String) -> String {
                "suggestedTag.\(tag)"
            }
        }

        public enum FilesSortingPage: String {
            case menuButton

            public static func sortOrder(_ order: String) -> String {
                "sortOrder.\(order)"
            }

            public static func sortKey(_ key: String) -> String {
                "sortKey.\(key)"
            }
        }

        public enum FilesItemPage: String {
            case confirmDeleteButton
            case confirmRestoreButton
        }

        public enum RecycleBinPage: String {
            case deletePermanently = "Delete Permanently"
        }

        public enum ConversationDetailsSharedDriveOptionsPage: AutoPrefixedEnum {
            case toggleSectionTitle
            case toggle
            case toggleSectionFooter
            case participantsSectionHeader
            case participantsSectionFooterTitle
            case participantsSectionFooterSubtitle
            case participantName
            case participantHandle
            case participantRole
        }
    }

    public enum BlockerPage: String {

        case mainContent
        case clientObsoleteAlertTitle = "Update required"

    }

    public enum SSOWebLoginPage: String {
        case username = "Username"
        case signInButton = "Sign In"

    }

    public enum AlertActions: AutoPrefixedEnum {
        case confirm
    }

    public enum WireMeetings {

        public enum MeetingForm: String {
            case save = "meetingFormSave"
            case title = "meetingFormTitle"
            case password = "meetingFormPassword"
            case confirmPassword = "meetingFormConfirmPassword"
            case clearPassword = "meetingFormClearPassword"
            case clearConfirmPassword = "meetingFormClearConfirmPassword"
            case passwordVisibility = "meetingFormPasswordVisibility"
            case confirmPasswordVisibility = "meetingFormConfirmPasswordVisibility"
            case copyPassword = "meetingFormCopyPassword"
            case generatePassword = "meetingFormGeneratePassword"
            case passwordRequirements = "meetingFormPasswordRequirements"
            case passwordReminder = "meetingFormPasswordReminder"
            case clearTitle = "meetingFormClearTitle"
            case participants = "meetingFormParticipants"
            case membersSelect = "meetingMembersSelect"
            case membersSelected = "meetingMembersSelected"
            case membersEmptySearch = "meetingMembersEmptySearch"
            case errorDismiss = "meetingFormErrorDismiss"
            case cancel = "meetingFormCancel"
            case startDate = "meetingFormStartDate"
            case startTime = "meetingFormStartTime"
            case endDate = "meetingFormEndDate"
            case endTime = "meetingFormEndTime"
            case repeatOption = "meetingFormRepeat"
            case titleError = "meetingFormTitleError"
            case loading = "meetingFormLoading"
            case datePicker = "meetingFormDatePicker"
            case timePicker = "meetingFormTimePicker"
            case selectedMembersSection = "Selected ("

            public enum RepeatOption: String {
                case never = "meetingFormRepeat.never"
                case daily = "meetingFormRepeat.daily"
                case weekly = "meetingFormRepeat.weekly"
                case everyTwoWeeks = "meetingFormRepeat.everyTwoWeeks"
                case everyFourWeeks = "meetingFormRepeat.everyFourWeeks"
                case monthly = "meetingFormRepeat.monthly"
                case yearly = "meetingFormRepeat.yearly"
            }

            public static func selectedMembersIdentifier(isExpanded: Bool) -> String {
                "\(membersSelected.rawValue).\(isExpanded ? "expanded" : "collapsed")"
            }

            public static func memberIdentifier(_ id: String) -> String {
                "meetingMember.\(id.uppercased())"
            }
        }

        public enum MeetingsPage: String {
            case loadProgress = "meetingsLoadProgress"
            case loadRetryButton = "meetingsLoadRetryButton"
            case paginationProgress = "meetingsPaginationProgress"
            case list = "meetingsList"
            case dayHeader = "meetingsDayHeader"
            case scheduleButton = "scheduleMeetingBarButton"
            case meetNow = "Meet Now"
            case scheduleMeeting = "Schedule a Meeting"
            case noUpcomingMeetings = "No upcoming meetings yet"
        }

        public enum MeetingDetails: String {
            case attendingLabel = "Attending Label"
        }

        public enum MeetingLink: String {
            case generate = "meetingLinkGenerate"
            case create = "meetingLinkCreate"
            case close = "meetingLinkClose"
            case confirmationClose = "meetingCreationConfirmationClose"
            case consequence = "meetingLinkConsequence"
            case url = "meetingLinkURL"
            case passwordState = "meetingLinkPasswordState"
            case copy = "meetingLinkCopy"
            case copied = "meetingLinkCopied"
            case cancel = "meetingLinkCancel"
            case loading = "meetingLinkLoading"
            case error = "meetingLinkError"
            case retry = "meetingLinkRetry"
        }

        public enum MeetingRow: String {
            case title = "meetingTitle"
            case menu = "meetingMenu"
            case time = "meetingTime"
            case recurrence = "meetingRecurrence"
            case participantOverflow = "meetingParticipantOverflow"
            case rowPrefix = "meetingRow."
            case deleteForMeButton = "Delete Meeting for Me Button"
            case joinButton = "Join Button"
            case meetingLink = "meetingRowLink"

            public static func rowIdentifier(domain: String, id: UUID, start: Date) -> String {
                "meetingRow.\(domain).\(id.uuidString).\(Int(start.timeIntervalSince1970))"
            }

            public static func avatarIdentifier(_ id: String) -> String {
                "meetingAvatar.\(id.uppercased())"
            }
        }
    }

    public enum SessionExpiredPage: String {

        case alertTitle = "Your session expired"
        case okButton = "OK"
    }
}
