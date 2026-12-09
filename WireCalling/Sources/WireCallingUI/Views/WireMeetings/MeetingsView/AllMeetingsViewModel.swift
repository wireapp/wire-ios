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

package import Foundation
import SwiftUI
package import WireCallingDomain
import WireCallingDomainSupport
package import WireFoundation
import WireLogging

/// ViewModel responsible for the AllMeetingsView screen.
/// Owns the MeetingsViewModel for data logic and handles navigation actions.
@Observable
@MainActor
package final class AllMeetingsViewModel {

    private let makeFormViewModel: @MainActor (
        _ mode: MeetingFormViewModel.Mode,
        _ onSuccess: @escaping (Meeting, URL?, Bool) -> Void
    ) -> MeetingFormViewModel

    package let meetingsViewModel: MeetingsViewModel

    var presentedFormMode: MeetingFormViewModel.Mode?
    var hasJoinError = false
    var presentedLink: MeetingLinkViewModel?
    var createdMeetingLink: URL?
    private(set) var createdMeetingHasEmailInvitees = false

    private let joinMeetingCallUseCase: any JoinMeetingCallUseCaseProtocol
    private let fetchMeetingLink: (@Sendable (QualifiedID) async throws -> MeetingLink?)?
    private let refreshMeetingLink: (@Sendable (QualifiedID, String?) async throws -> MeetingLink?)?
    private let isMeetingsPremiumEnabled: @MainActor () -> Bool

    var canManageMeetingLinks: Bool { fetchMeetingLink != nil && isMeetingsPremiumEnabled() }

    package init(
        currentDateProvider: any CurrentDateProviding,
        formatter: MeetingsFormatter = MeetingsFormatter(),
        upcomingMeetingsUseCase: any FetchUpcomingMeetingsUseCaseProtocol,
        observeMeetingChangesUseCase: any ObserveMeetingChangesUseCaseProtocol,
        deleteMeetingUseCase: any DeleteMeetingUseCaseProtocol,
        selfUserID: UUID,
        observeAttendedMeetingsUseCase: (any ObserveAttendedMeetingsUseCaseProtocol)? = nil,
        joinMeetingCallUseCase: any JoinMeetingCallUseCaseProtocol,
        fetchMeetingLink: (@Sendable (QualifiedID) async throws -> MeetingLink?)? = nil,
        refreshMeetingLink: (@Sendable (QualifiedID, String?) async throws -> MeetingLink?)? = nil,
        isMeetingsPremiumEnabled: @escaping @MainActor () -> Bool,
        makeFormViewModel: @escaping @MainActor (
            _ mode: MeetingFormViewModel.Mode,
            _ onSuccess: @escaping (Meeting, URL?, Bool) -> Void
        ) -> MeetingFormViewModel
    ) {
        self.meetingsViewModel = MeetingsViewModel(
            currentDateProvider: currentDateProvider,
            formatter: formatter,
            upcomingMeetingsUseCase: upcomingMeetingsUseCase,
            observeMeetingChangesUseCase: observeMeetingChangesUseCase,
            deleteMeetingUseCase: deleteMeetingUseCase,
            selfUserID: selfUserID,
            observeAttendedMeetingsUseCase: observeAttendedMeetingsUseCase
        )
        self.joinMeetingCallUseCase = joinMeetingCallUseCase
        self.fetchMeetingLink = fetchMeetingLink
        self.refreshMeetingLink = refreshMeetingLink
        self.isMeetingsPremiumEnabled = isMeetingsPremiumEnabled
        self.makeFormViewModel = makeFormViewModel
    }

    // MARK: - Public Interface

    func createInstantMeetingTapped() {
        presentedFormMode = .instant
    }

    func scheduleMeetingTapped() {
        presentedFormMode = .scheduled
    }

    func editMeetingTapped(_ meeting: Meeting) {
        presentedFormMode = .edit(meeting)
    }

    func meetingLinkTapped(_ meeting: Meeting) {
<<<<<<< HEAD
        guard let fetchMeetingLink, meetingsViewModel.isOrganizer(meeting) else { return }
        let refreshLink: (@Sendable (String?) async throws -> MeetingLink?)? = if let refreshMeetingLink {
            { try await refreshMeetingLink(meeting.id, $0) }
=======
        guard isMeetingsPremiumEnabled(), let fetchMeetingLink, meetingsViewModel.isOrganizer(meeting) else { return }
        let refreshLink: (@Sendable (String?) async throws -> MeetingLink?)?
        if let refreshMeetingLink {
            refreshLink = { try await refreshMeetingLink(meeting.id, $0) }
>>>>>>> 1c4020822e (fix: gate meeting links and promote API v19 - WPB-30738 (#5678))
        } else {
            nil
        }
        presentedLink = MeetingLinkViewModel(
            isEnabled: isMeetingsPremiumEnabled,
            fetchLink: { try await fetchMeetingLink(meeting.id) },
            refreshLink: refreshLink
        )
    }

    func joinMeetingTapped(_ occurrence: MeetingOccurrence) async {
        await joinCall(conversationID: occurrence.conversationID)
    }

    func makeMeetingFormViewModel(mode: MeetingFormViewModel.Mode) -> MeetingFormViewModel {
        makeFormViewModel(mode) { [weak self] meeting, link, hasEmailInvitees in
            guard let self else { return }
            presentedFormMode = nil
            if case .instant = mode {
                Task { await self.joinCall(conversationID: meeting.conversationID) }
            } else if case .scheduled = mode, canManageMeetingLinks {
                createdMeetingHasEmailInvitees = hasEmailInvitees
                createdMeetingLink = link
            }
        }
    }

    // MARK: - Private Helpers

    private func joinCall(conversationID: QualifiedID) async {
        do {
            try await joinMeetingCallUseCase.invoke(conversationID: conversationID)
        } catch {
            hasJoinError = true
            WireLogger.meetings.error("failed to join meeting call: \(String(reflecting: error))")
        }
    }

}
