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
import Testing
import WireFoundation
import WireNetwork
import WireNetworkSupport

@testable import WireCallingData
@testable import WireCallingDomain
@testable import WireCallingDomainSupport

@Suite("MeetingRepository Tests")
struct MeetingRepositoryTests {

    private let meetingsAPI = MockMeetingsAPI()
    private let localStore = MeetingLocalStoreProtocolMock()
    private let sut: MeetingRepository

    init() {
        self.sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore
        )
    }

    // MARK: - pullMeeting

    @Test
    func pullMeetingStoresMeetingContainedInBackendResponse() async throws {
        // Mock

        meetingsAPI.getMeetingId_MockValue = Scaffolding.meetingResponse

        // When

        let meeting = try await sut.pullMeeting(id: Scaffolding.meetingID)

        // Then

        #expect(meeting?.id == Scaffolding.meetingID)
        #expect(meeting?.timeZoneIdentifier == Scaffolding.meetingResponse.timeZoneIdentifier)
        #expect(meetingsAPI.getMeetingId_Invocations == [Scaffolding.meetingID])
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.count == 1)
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.first?.id == Scaffolding.meetingID)
        #expect(
            localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.first?.title
                == Scaffolding.meetingResponse.title
        )
        #expect(
            localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.first?.creatorID
                == Scaffolding.meetingResponse.creatorID
        )
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations.isEmpty)
    }

    @Test
    func pullMeetingDeletesMeetingMissingFromBackendResponse() async throws {
        // Mock

        meetingsAPI.getMeetingId_MockError = MeetingsAPIError.meetingNotFound

        // When

        let meeting = try await sut.pullMeeting(id: Scaffolding.meetingID)

        // Then

        #expect(meeting == nil)
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.isEmpty)
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations == [Scaffolding.meetingID])
    }

    @Test
    func pullMeetingThrowsWhenFetchingMeetingFails() async {
        // Mock

        meetingsAPI.getMeetingId_MockError = MeetingsAPIError.accessDenied

        // When / Then

        await #expect(throws: MeetingsAPIError.accessDenied) {
            try await sut.pullMeeting(id: Scaffolding.meetingID)
        }
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.isEmpty)
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations.isEmpty)
    }

    // MARK: - fetchMeetingLink

    @Test
    func fetchMeetingLinkRequiresURLAndPasswordStateWithoutChangingStore() async throws {
        let response = Scaffolding.meetingResponse
        let url = try #require(response.link)
        let cases: [(URL?, Bool?, MeetingLink?)] = [
            (url, true, MeetingLink(url: url, hasPassword: true)),
            (url, false, MeetingLink(url: url, hasPassword: false)),
            (url, nil, nil),
            (nil, true, nil)
        ]
        for (link, hasPassword, expected) in cases {
            meetingsAPI.getMeetingId_MockValue = MeetingResponse(
                id: response.id,
                title: response.title,
                creatorID: response.creatorID,
                startTime: response.startTime,
                endTime: response.endTime,
                conversationID: response.conversationID,
                invitedEmails: response.invitedEmails,
                isTrial: response.isTrial,
                createdAt: response.createdAt,
                updatedAt: response.updatedAt,
                link: link,
                hasPassword: hasPassword
            )

            #expect(try await sut.fetchMeetingLink(id: Scaffolding.meetingID) == expected)
        }
        #expect(meetingsAPI.getMeetingId_Invocations == Array(repeating: Scaffolding.meetingID, count: cases.count))
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.isEmpty)
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations.isEmpty)
    }

    @Test
    func refreshMeetingLinkMapsResponseWithoutChangingStore() async throws {
        let source = Scaffolding.meetingResponse
        let response = MeetingResponse(
            id: source.id,
            title: source.title,
            creatorID: source.creatorID,
            startTime: source.startTime,
            endTime: source.endTime,
            conversationID: source.conversationID,
            invitedEmails: source.invitedEmails,
            isTrial: source.isTrial,
            createdAt: source.createdAt,
            updatedAt: source.updatedAt,
            timeZoneIdentifier: source.timeZoneIdentifier,
            link: source.link,
            hasPassword: true
        )
        let url = try #require(response.link)
        meetingsAPI.refreshMeetingLinkIdPassword_MockValue = response

        let link = try await sut.refreshMeetingLink(id: Scaffolding.meetingID, password: "new-password")

        #expect(link == MeetingLink(url: url, hasPassword: true))
        #expect(meetingsAPI.refreshMeetingLinkIdPassword_Invocations.count == 1)
        #expect(meetingsAPI.refreshMeetingLinkIdPassword_Invocations.first?.id == Scaffolding.meetingID)
        #expect(meetingsAPI.refreshMeetingLinkIdPassword_Invocations.first?.password == "new-password")
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.isEmpty)
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations.isEmpty)
    }

    @Test
    func refreshMeetingLinkReturnsNilWhenResponseHasNoLink() async throws {
        let response = Scaffolding.meetingResponse
        meetingsAPI.refreshMeetingLinkIdPassword_MockValue = MeetingResponse(
            id: response.id,
            title: response.title,
            creatorID: response.creatorID,
            startTime: response.startTime,
            endTime: response.endTime,
            conversationID: response.conversationID,
            invitedEmails: response.invitedEmails,
            isTrial: response.isTrial,
            createdAt: response.createdAt,
            updatedAt: response.updatedAt,
            link: nil,
            hasPassword: nil
        )

        let link = try await sut.refreshMeetingLink(id: Scaffolding.meetingID, password: nil)

        #expect(link == nil)
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.isEmpty)
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations.isEmpty)
    }

    // MARK: - pullMeetings

    @Test
    func pullMeetingsReplacesStoredMeetingsWithBackendResponse() async throws {
        // Mock

        meetingsAPI.listMeetings_MockValue = [Scaffolding.meetingResponse]

        // When

        try await sut.pullMeetings()

        // Then

        #expect(localStore.replaceAllMeetingsWithMeetingsMeetingVoidReceivedInvocations.count == 1)
        #expect(
            localStore.replaceAllMeetingsWithMeetingsMeetingVoidReceivedInvocations.first?.first?.invitedEmails
                == Scaffolding.meetingResponse.invitedEmails
        )
        #expect(
            localStore.replaceAllMeetingsWithMeetingsMeetingVoidReceivedInvocations.first?.map(\.id)
                == [Scaffolding.meetingID]
        )
    }

    @Test
    func pullMeetingsDoesNothingWhenEndpointIsUnsupported() async throws {
        // Mock

        meetingsAPI.listMeetings_MockError = MeetingsAPIError.unsupportedEndpointForAPIVersion

        // When

        try await sut.pullMeetings()

        // Then

        #expect(localStore.replaceAllMeetingsWithMeetingsMeetingVoidReceivedInvocations.isEmpty)
    }

    @Test
    func pullMeetingsThrowsWhenListingMeetingsFails() async {
        // Mock

        meetingsAPI.listMeetings_MockError = MeetingsAPIError.meetingNotFound

        // When / Then

        await #expect(throws: (any Error).self) {
            try await sut.pullMeetings()
        }
        #expect(localStore.replaceAllMeetingsWithMeetingsMeetingVoidReceivedInvocations.isEmpty)
    }

    @Test
    func pullMeetingsBroadcastsMeetingChange() async throws {
        // Mock

        meetingsAPI.listMeetings_MockValue = [Scaffolding.meetingResponse]
        var changes = sut.observeMeetingChanges().makeAsyncIterator()

        // When

        try await sut.pullMeetings()

        // Then — the yielded event is buffered by the stream

        #expect(await changes.next() != nil)
    }

    @Test("successful full-list refreshes reconcile the authoritative meeting IDs")
    func fullListRefreshesReconcileReminders() async throws {
        let snapshots = MeetingSnapshots()
        let sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore,
            onMeetingsRefreshed: { [snapshots] meetings in
                await snapshots.record(meetings)
            }
        )
        meetingsAPI.listMeetings_MockValue = [Scaffolding.meetingResponse]

        try await sut.pullMeetings()
        meetingsAPI.listMeetings_MockValue = []
        localStore.storedMeetingsMeetingReturnValue = []
        _ = try await sut.fetchMeetings(in: Date.distantPast ..< Date.distantFuture, offset: 0, limit: 10)

        #expect(await snapshots.meetingIDs == [[Scaffolding.meetingID], []])
    }

    @Test("failed or unsupported list requests do not reconcile reminders")
    func unsuccessfulFullListRefreshDoesNotReconcileReminders() async throws {
        let snapshots = MeetingSnapshots()
        let sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore,
            onMeetingsRefreshed: { [snapshots] meetings in
                await snapshots.record(meetings)
            }
        )
        meetingsAPI.listMeetings_MockError = MeetingsAPIError.unsupportedEndpointForAPIVersion
        try await sut.pullMeetings()

        meetingsAPI.listMeetings_MockError = MeetingsAPIError.accessDenied
        localStore.storedMeetingsMeetingReturnValue = [Scaffolding.storedMeeting]
        _ = try await sut.fetchMeetings(in: Date.distantPast ..< Date.distantFuture, offset: 0, limit: 10)

        #expect(await snapshots.meetingIDs.isEmpty)
    }

    // MARK: - deleteLocalMeeting

    @Test
    func deleteLocalMeetingDeletesMeetingFromLocalStore() async throws {
        // When

        try await sut.deleteLocalMeeting(id: Scaffolding.meetingID)

        // Then

        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations == [Scaffolding.meetingID])
    }

    // MARK: - deleteMeeting

    @Test
    func deleteMeetingDeletesMeetingViaAPIAndFromLocalStore() async throws {
        // Mock

        meetingsAPI.deleteMeetingId_MockMethod = { _ in }

        // When

        try await sut.deleteMeeting(id: Scaffolding.meetingID)

        // Then

        #expect(meetingsAPI.deleteMeetingId_Invocations == [Scaffolding.meetingID])
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations == [Scaffolding.meetingID])
    }

    @Test
    func deleteMeetingKeepsLocalCopyWhenBackendReturnsNotFound() async {
        // Mock

        meetingsAPI.deleteMeetingId_MockError = MeetingsAPIError.meetingNotFound

        // When

        await #expect(throws: DeleteMeetingUseCaseError.notAllowed) {
            try await sut.deleteMeeting(id: Scaffolding.meetingID)
        }

        // Then

        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations.isEmpty)
    }

    @Test
    func deleteMeetingThrowsAndKeepsLocalCopyWhenDeletingFails() async {
        // Mock

        meetingsAPI.deleteMeetingId_MockError = MeetingsAPIError.accessDenied

        // When / Then

        await #expect(throws: (any Error).self) {
            try await sut.deleteMeeting(id: Scaffolding.meetingID)
        }
        #expect(localStore.deleteMeetingIdQualifiedIDVoidReceivedInvocations.isEmpty)
    }

    // MARK: - observeMeetingChanges

    @Test
    func pullMeetingBroadcastsMeetingChange() async throws {
        // Mock

        meetingsAPI.getMeetingId_MockValue = Scaffolding.meetingResponse
        var changes = sut.observeMeetingChanges().makeAsyncIterator()

        // When

        try await sut.pullMeeting(id: Scaffolding.meetingID)

        // Then — the yielded event is buffered by the stream

        #expect(await changes.next() != nil)
    }

    @Test
    func deleteLocalMeetingBroadcastsMeetingChange() async throws {
        // Mock

        var changes = sut.observeMeetingChanges().makeAsyncIterator()

        // When

        try await sut.deleteLocalMeeting(id: Scaffolding.meetingID)

        // Then

        #expect(await changes.next() != nil)
    }

    @Test
    func deleteMeetingBroadcastsMeetingChange() async throws {
        // Mock

        meetingsAPI.deleteMeetingId_MockMethod = { _ in }
        var changes = sut.observeMeetingChanges().makeAsyncIterator()

        // When

        try await sut.deleteMeeting(id: Scaffolding.meetingID)

        // Then

        #expect(await changes.next() != nil)
    }

    @Test
    func createMeetingBroadcastsMeetingChange() async throws {
        // Mock

        meetingsAPI.createMeetingParameters_MockValue = Scaffolding.meetingResponse
        var changes = sut.observeMeetingChanges().makeAsyncIterator()

        // When

        _ = try await sut.createMeeting(
            title: Scaffolding.meetingResponse.title,
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime,
            recurrence: nil,
            type: .scheduled,
            password: nil
        )

        // Then

        #expect(await changes.next() != nil)
    }

    // MARK: - fetchMeetings(in:)

    @Test
    func fetchMeetingsRefreshesStoreAndReturnsSortedMeetingsInRange() async throws {
        // Mock

        meetingsAPI.listMeetings_MockValue = [Scaffolding.meetingResponse]
        localStore.storedMeetingsMeetingReturnValue = [
            Scaffolding.meeting(title: "B", start: Scaffolding.referenceDate.addingTimeInterval(3600)),
            Scaffolding.meeting(title: "A", start: Scaffolding.referenceDate.addingTimeInterval(3600)),
            Scaffolding.meeting(title: "Started", start: Scaffolding.referenceDate.addingTimeInterval(-3600)),
            Scaffolding.meeting(title: "Before range", start: Scaffolding.referenceDate.addingTimeInterval(-7200)),
            Scaffolding.meeting(title: "After range", start: Scaffolding.referenceDate.addingTimeInterval(7200))
        ]

        // When

        let meetings = try await sut.fetchMeetings(
            in: Scaffolding.referenceDate.addingTimeInterval(-3600)
                ..< Scaffolding.referenceDate.addingTimeInterval(7200),
            offset: 0,
            limit: 10
        )

        // Then
        // The range's lower bound is inclusive, so "Started" is returned;
        // the upper bound is exclusive, so "After range" is not.

        #expect(localStore.replaceAllMeetingsWithMeetingsMeetingVoidReceivedInvocations.count == 1)
        #expect(meetings.map(\.title) == ["Started", "A", "B"])
    }

    @Test
    func fetchMeetingsServesStoredMeetingsWhenBackendIsUnreachable() async throws {
        // Mock

        meetingsAPI.listMeetings_MockError = MeetingsAPIError.meetingNotFound
        localStore.storedMeetingsMeetingReturnValue = [
            Scaffolding.meeting(title: "Stored", start: Scaffolding.referenceDate.addingTimeInterval(3600))
        ]

        // When

        let meetings = try await sut.fetchMeetings(
            in: Scaffolding.referenceDate ..< Date.distantFuture,
            offset: 0,
            limit: 10
        )

        // Then

        #expect(meetings.map(\.title) == ["Stored"])
    }

    @Test
    func fetchMeetingsThrowsWhenBackendIsUnreachableAndStoreIsEmpty() async {
        // Mock

        meetingsAPI.listMeetings_MockError = MeetingsAPIError.meetingNotFound
        localStore.storedMeetingsMeetingReturnValue = []

        // When / Then

        await #expect(throws: (any Error).self) {
            _ = try await sut.fetchMeetings(
                in: Scaffolding.referenceDate ..< Date.distantFuture,
                offset: 0,
                limit: 10
            )
        }
    }

    @Test
    func fetchMeetingsReturnsEmptyListWhenTheAPIDoesNotSupportMeetings() async throws {
        meetingsAPI.listMeetings_MockError = MeetingsAPIError.unsupportedEndpointForAPIVersion
        localStore.storedMeetingsMeetingReturnValue = []

        let meetings = try await sut.fetchMeetings(
            in: Scaffolding.referenceDate ..< Date.distantFuture,
            offset: 0,
            limit: 10
        )

        #expect(meetings.isEmpty)
        #expect(localStore.replaceAllMeetingsWithMeetingsMeetingVoidReceivedInvocations.isEmpty)
    }

    @Test
    func fetchMeetingsRetriesMissingConversationUntilResolved() async throws {
        let pulls = ConversationPulls()
        let sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore,
            pullConversation: { [localStore] id in
                if await pulls.record(id) == 1 {
                    throw URLError(.networkConnectionLost)
                }
                localStore.storedMeetingIdQualifiedIDMeetingReturnValue = Scaffolding.storedMeeting
                localStore.storedMeetingsMeetingReturnValue = [Scaffolding.storedMeeting]
            }
        )
        meetingsAPI.listMeetings_MockValue = [Scaffolding.meetingResponse]
        localStore.storedMeetingsMeetingReturnValue = [Meeting(
            id: Scaffolding.meetingID,
            title: Scaffolding.meetingResponse.title,
            start: Scaffolding.meetingResponse.startTime,
            end: Scaffolding.meetingResponse.endTime,
            recurrence: nil,
            conversationID: Scaffolding.meetingResponse.conversationID,
            creatorID: Scaffolding.meetingResponse.creatorID
        )]

        let unresolved = try await sut.fetchMeetings(in: Date.distantPast ..< Date.distantFuture, offset: 0, limit: 10)
        #expect(unresolved.map(\.id) == [Scaffolding.meetingID])
        #expect(unresolved.first?.conversation == nil)

        let resolved = try await sut.fetchMeetings(in: Date.distantPast ..< Date.distantFuture, offset: 0, limit: 10)
        #expect(resolved.first?.conversation?.participants == [Scaffolding.member])
        _ = try await sut.fetchMeetings(in: Date.distantPast ..< Date.distantFuture, offset: 0, limit: 10)
        #expect(await pulls.ids == Array(repeating: Scaffolding.meetingResponse.conversationID, count: 2))
    }

    // MARK: - hasUpcomingMeetings

    @Test
    func hasUpcomingMeetingsReturnsTrueWhenAStoredMeetingIsUpcoming() async throws {
        // Mock

        meetingsAPI.listMeetings_MockValue = []
        localStore.storedMeetingsMeetingReturnValue = [
            Scaffolding.meeting(title: "Upcoming", start: Scaffolding.referenceDate.addingTimeInterval(3600))
        ]

        // When / Then

        let hasUpcoming = try await sut.hasUpcomingMeetings(after: Scaffolding.referenceDate)
        #expect(hasUpcoming)
    }

    // MARK: - updateMeeting

    @Test
    func updateMeetingTitleOnlySendsCurrentTimeZone() async throws {
        // Submit the existing dates and recurrence with a new title.
        meetingsAPI.updateMeetingIdParameters_MockValue = Scaffolding.meetingResponse
        _ = try await sut.updateMeeting(
            id: Scaffolding.meetingID,
            title: "Renamed meeting",
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime,
            recurrence: MeetingRecurrence(frequency: .weekly, interval: 1)
        )

        // WPB-28918 introduced sending the device zone on every update request.
        let parameters = try #require(meetingsAPI.updateMeetingIdParameters_Invocations.first?.parameters)
        let payload = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(parameters)) as? [String: Any]
        )
        #expect(parameters.title == "Renamed meeting")
        #expect(payload["tzid"] as? String == TimeZone.current.identifier)
    }

    @Test
    func updateMeetingStoresAndPullsUpdatedTimeZoneAndRecurrence() async throws {
        // Given: the server updates the series to the device zone, which differs from its old zone.
        let updatedTimeZone = TimeZone.current.identifier
        let originalTimeZone = updatedTimeZone == "Europe/Berlin" ? "America/New_York" : "Europe/Berlin"
        var updatedCalendar = Calendar(identifier: .gregorian)
        updatedCalendar.timeZone = TimeZone.current
        let start = try #require(
            updatedCalendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 10))
        )
        let end = start.addingTimeInterval(1800)
        let recurrence = WireNetwork.MeetingRecurrence(frequency: .weekly, interval: 1, until: nil)
        let original = Scaffolding.response(
            timeZoneIdentifier: originalTimeZone,
            recurrence: recurrence,
            startTime: start,
            endTime: end
        )
        let updatedResponse = Scaffolding.response(
            timeZoneIdentifier: updatedTimeZone,
            recurrence: recurrence,
            startTime: original.startTime,
            endTime: original.endTime
        )
        meetingsAPI.getMeetingId_MockValue = original
        let beforeEdit = try #require(try await sut.pullMeeting(id: Scaffolding.meetingID))
        #expect(beforeEdit.timeZoneIdentifier == originalTimeZone)
        meetingsAPI.updateMeetingIdParameters_MockValue = updatedResponse

        // When: the request and mocked server response use the current device zone.
        let updated = try await sut.updateMeeting(
            id: Scaffolding.meetingID,
            title: original.title,
            startTime: original.startTime,
            endTime: original.endTime,
            recurrence: WireCallingDomain.MeetingRecurrence(frequency: .weekly, interval: 1)
        )

        // Then: the response zone is stored, the weekly rule remains, and a pull keeps both.
        let parameters = try #require(meetingsAPI.updateMeetingIdParameters_Invocations.first?.parameters)
        #expect(parameters.timeZoneIdentifier == updatedTimeZone)
        #expect(parameters.recurrence??.frequency == .weekly)
        #expect(updated.timeZoneIdentifier == updatedTimeZone)
        #expect(updated.recurrence == WireCallingDomain.MeetingRecurrence(frequency: .weekly, interval: 1))

        meetingsAPI.getMeetingId_MockValue = updatedResponse
        let pulled = try #require(try await sut.pullMeeting(id: Scaffolding.meetingID))
        #expect(pulled.timeZoneIdentifier == updatedTimeZone)
        #expect(pulled.recurrence == WireCallingDomain.MeetingRecurrence(frequency: .weekly, interval: 1))
        let stored = localStore.storeMeetingMeetingMeetingVoidReceivedInvocations
        #expect(stored.map(\.timeZoneIdentifier) == [originalTimeZone, updatedTimeZone, updatedTimeZone])
        #expect(stored.allSatisfy { $0.recurrence == updated.recurrence })

        let occurrences = MeetingOccurrencePaginator().occurrences(
            for: [pulled],
            startingAt: start,
            offset: 0,
            limit: 2
        )
        let expectedNextStart = try #require(
            updatedCalendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 10))
        )
        #expect(occurrences.map(\.start) == [start, expectedNextStart])
        #expect(occurrences.map { updatedCalendar.component(.hour, from: $0.start) } == [10, 10])
    }

    // MARK: - Email invitations

    @Test
    func updateInvitedEmailsRetriesOnlyPendingChangesAfterRemovalFails() async throws {
        let current = ["Already@example.com", "Remove@Example.com", "other-device@example.com"]
        meetingsAPI.getMeetingId_MockValue = Scaffolding.response(invitedEmails: current)
        meetingsAPI.addMeetingInvitationsIdEmails_MockMethod = { _, _ in }
        meetingsAPI.removeMeetingInvitationsIdEmails_MockMethod = { _, _ in }
        meetingsAPI.removeMeetingInvitationsIdEmails_MockError = MeetingsAPIError.accessDenied

        await #expect(throws: MeetingsAPIError.accessDenied) {
            try await sut.updateInvitedEmails(
                id: Scaffolding.meetingID,
                adding: ["already@EXAMPLE.COM", "New@example.com"],
                removing: ["remove@example.com", "gone@example.com"]
            )
        }

        meetingsAPI.getMeetingId_MockValue = Scaffolding.response(invitedEmails: current + ["New@example.com"])
        meetingsAPI.removeMeetingInvitationsIdEmails_MockError = nil
        try await sut.updateInvitedEmails(
            id: Scaffolding.meetingID,
            adding: ["already@EXAMPLE.COM", "New@example.com"],
            removing: ["remove@example.com", "gone@example.com"]
        )

        #expect(meetingsAPI.getMeetingId_Invocations == [Scaffolding.meetingID, Scaffolding.meetingID])
        #expect(
            localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.map(\.invitedEmails)
                == [current, current + ["New@example.com"]]
        )
        let additions = meetingsAPI.addMeetingInvitationsIdEmails_Invocations
        #expect(additions.map(\.id) == [Scaffolding.meetingID])
        #expect(additions.map(\.emails) == [["New@example.com"]])
        let removals = meetingsAPI.removeMeetingInvitationsIdEmails_Invocations
        #expect(removals.map(\.id) == [Scaffolding.meetingID, Scaffolding.meetingID])
        #expect(removals.map(\.emails) == [["Remove@Example.com"], ["Remove@Example.com"]])
    }

    // MARK: - createMeeting

    @Test(
        "createMeeting sends the current time zone",
        arguments: [WireCallingDomain.MeetingType.scheduled, .immediate]
    )
    func createMeetingSendsCurrentTimeZone(type: WireCallingDomain.MeetingType) async throws {
        // Mock

        let expectedTimeZone = TimeZone.current.identifier
        let response = Scaffolding.response(
            timeZoneIdentifier: expectedTimeZone,
            recurrence: nil,
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime
        )
        meetingsAPI.createMeetingParameters_MockValue = response

        // When

        let result = try await sut.createMeeting(
            title: response.title,
            startTime: response.startTime,
            endTime: response.endTime,
            recurrence: nil,
            type: type,
            password: type == .immediate ? " exact password " : nil
        )

        // Then

        let parameters = try #require(meetingsAPI.createMeetingParameters_Invocations.first)
        let payload = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(parameters)) as? [String: Any]
        )
        #expect(parameters.timeZoneIdentifier == expectedTimeZone)
        #expect(payload["tzid"] as? String == expectedTimeZone)
        #expect(parameters.type == (type == .immediate ? .immediate : .scheduled))
        #expect(parameters.password == (type == .immediate ? " exact password " : nil))
        #expect(result.link == response.link)
        #expect(result.meeting.id == Scaffolding.meetingID)
        #expect(result.meeting.timeZoneIdentifier == expectedTimeZone)
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.count == 1)
        #expect(localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.first?.id == Scaffolding.meetingID)
        #expect(
            localStore.storeMeetingMeetingMeetingVoidReceivedInvocations.first?.timeZoneIdentifier
                == expectedTimeZone
        )
    }

    @Test("createMeeting returns the stored copy, which has its participants populated")
    func createMeetingReturnsStoredCopy() async throws {
        // Mock

        meetingsAPI.createMeetingParameters_MockValue = Scaffolding.meetingResponse
        localStore.storedMeetingIdQualifiedIDMeetingReturnValue = Scaffolding.storedMeeting

        // When

        let result = try await sut.createMeeting(
            title: Scaffolding.meetingResponse.title,
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime,
            recurrence: nil,
            type: .scheduled,
            password: nil,
            invitedEmails: ["Guest@example.com", "member@wire.com"]
        )

        // Then

        #expect(localStore.storedMeetingIdQualifiedIDMeetingReceivedId == Scaffolding.meetingID)
        #expect(meetingsAPI.createMeetingParameters_Invocations.first?.invitedEmails == [
            "Guest@example.com", "member@wire.com"
        ])
        #expect(result.meeting == Scaffolding.storedMeeting)
        #expect(result.link == Scaffolding.meetingResponse.link)
        #expect(result.meeting.conversation?.participants == [Scaffolding.member])
    }

    @Test("createMeeting falls back to the mapped meeting when the store can't provide it")
    func createMeetingFallsBackToMappedMeeting() async throws {
        // Mock — storedMeeting(id:) is not stubbed and returns nil, like right
        // after creation, when the meeting's conversation is not pulled yet.

        meetingsAPI.createMeetingParameters_MockValue = Scaffolding.meetingResponse

        // When

        let result = try await sut.createMeeting(
            title: Scaffolding.meetingResponse.title,
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime,
            recurrence: nil,
            type: .scheduled,
            password: nil
        )

        // Then

        #expect(result.meeting.id == Scaffolding.meetingID)
        #expect(result.meeting.conversation == nil)
    }

    @Test("createMeeting reconciles reminders after storing the meeting", arguments: [false, true])
    func createMeetingReconcilesReminder(recurring: Bool) async throws {
        let response = Scaffolding.meetingResponse
        meetingsAPI.createMeetingParameters_MockValue = MeetingResponse(
            id: response.id,
            title: response.title,
            creatorID: response.creatorID,
            startTime: response.startTime,
            endTime: response.endTime,
            conversationID: response.conversationID,
            invitedEmails: response.invitedEmails,
            isTrial: response.isTrial,
            createdAt: response.createdAt,
            updatedAt: response.updatedAt,
            recurrence: recurring ? WireNetwork.MeetingRecurrence(frequency: .daily, interval: 1, until: nil) : nil
        )
        let createdMeetings = CreatedMeetings()
        let sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore,
            onMeetingCreated: { [createdMeetings] meeting in
                await createdMeetings.record(meeting)
            }
        )

        _ = try await sut.createMeeting(
            title: Scaffolding.meetingResponse.title,
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime,
            recurrence: recurring ? WireCallingDomain.MeetingRecurrence(frequency: .daily, interval: 1) : nil,
            type: .scheduled,
            password: nil
        )

        let recordedIDs = await createdMeetings.ids
        #expect(recordedIDs == [Scaffolding.meetingID])
        #expect(localStore.storeMeetingMeetingMeetingVoidCallsCount == 1)
    }

    @Test("createMeeting succeeds when reminder reconciliation fails")
    func createMeetingDoesNotFailForReminderError() async throws {
        meetingsAPI.createMeetingParameters_MockValue = Scaffolding.meetingResponse
        let sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore,
            onMeetingCreated: { _ in throw ReminderError.schedulingFailed }
        )

        let result = try await sut.createMeeting(
            title: Scaffolding.meetingResponse.title,
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime,
            recurrence: nil,
            type: .scheduled,
            password: nil
        )

        #expect(result.meeting.id == Scaffolding.meetingID)
    }

    // MARK: - updateMeeting

    @Test("updateMeeting reconciles the server's new start and recurrence", arguments: [false, true])
    func updateMeetingReconcilesReminder(recurring: Bool) async throws {
        let updatedStart = Scaffolding.meetingResponse.startTime.addingTimeInterval(3600)
        let recurrence = recurring
            ? WireNetwork.MeetingRecurrence(frequency: .daily, interval: 1, until: nil)
            : nil
        meetingsAPI.updateMeetingIdParameters_MockValue = MeetingResponse(
            id: Scaffolding.meetingID,
            title: Scaffolding.meetingResponse.title,
            creatorID: Scaffolding.meetingResponse.creatorID,
            startTime: updatedStart,
            endTime: updatedStart.addingTimeInterval(3600),
            conversationID: Scaffolding.meetingResponse.conversationID,
            invitedEmails: [],
            isTrial: false,
            createdAt: Scaffolding.meetingResponse.createdAt,
            updatedAt: Scaffolding.meetingResponse.updatedAt,
            recurrence: recurrence
        )
        let updatedMeetings = UpdatedMeetings()
        let sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore,
            onMeetingUpdated: { [updatedMeetings] meeting in
                await updatedMeetings.record(meeting)
            }
        )

        _ = try await sut.updateMeeting(
            id: Scaffolding.meetingID,
            title: Scaffolding.meetingResponse.title,
            startTime: updatedStart,
            endTime: updatedStart.addingTimeInterval(3600),
            recurrence: recurring ? WireCallingDomain.MeetingRecurrence(frequency: .daily, interval: 1) : nil
        )

        let recorded = await updatedMeetings.meetings
        let parameters = try #require(meetingsAPI.updateMeetingIdParameters_Invocations.first?.parameters)
        let payload = try #require(JSONSerialization
            .jsonObject(with: JSONEncoder().encode(parameters)) as? [String: Any])
        if recurring {
            #expect((payload["recurrence"] as? [String: Any])?["frequency"] as? String == "daily")
        } else {
            #expect(payload["recurrence"] is NSNull)
        }
        #expect(recorded.map(\.start) == [updatedStart])
        #expect((recorded.first?.recurrence != nil) == recurring)
        #expect(localStore.storeMeetingMeetingMeetingVoidCallsCount == 1)
    }

    @Test("updateMeeting succeeds when reminder reconciliation fails")
    func updateMeetingDoesNotFailForReminderError() async throws {
        meetingsAPI.updateMeetingIdParameters_MockValue = Scaffolding.meetingResponse
        let sut = MeetingRepository(
            meetingsAPI: meetingsAPI,
            localStore: localStore,
            onMeetingUpdated: { _ in throw ReminderError.schedulingFailed }
        )

        let meeting = try await sut.updateMeeting(
            id: Scaffolding.meetingID,
            title: Scaffolding.meetingResponse.title,
            startTime: Scaffolding.meetingResponse.startTime,
            endTime: Scaffolding.meetingResponse.endTime,
            recurrence: nil
        )

        #expect(meeting.id == Scaffolding.meetingID)
    }

    @Test("pullMeeting returns the stored copy, which has its participants populated")
    func pullMeetingReturnsStoredCopy() async throws {
        // Mock

        meetingsAPI.getMeetingId_MockValue = Scaffolding.meetingResponse
        localStore.storedMeetingIdQualifiedIDMeetingReturnValue = Scaffolding.storedMeeting

        // When

        let meeting = try await sut.pullMeeting(id: Scaffolding.meetingID)

        // Then

        #expect(localStore.storedMeetingIdQualifiedIDMeetingReceivedId == Scaffolding.meetingID)
        #expect(meeting == Scaffolding.storedMeeting)
        #expect(meeting?.conversation?.participants == [Scaffolding.member])
    }

    private actor ConversationPulls {
        var ids: [WireNetwork.QualifiedID] = []

        func record(_ id: WireNetwork.QualifiedID) -> Int {
            ids.append(id)
            return ids.count
        }
    }

    private actor CreatedMeetings {
        private(set) var ids: [WireNetwork.QualifiedID] = []

        func record(_ meeting: Meeting) {
            ids.append(meeting.id)
        }
    }

    private actor UpdatedMeetings {
        private(set) var meetings: [Meeting] = []

        func record(_ meeting: Meeting) {
            meetings.append(meeting)
        }
    }

    private actor MeetingSnapshots {
        private(set) var meetingIDs: [[WireNetwork.QualifiedID]] = []

        func record(_ meetings: [Meeting]) {
            meetingIDs.append(meetings.map(\.id))
        }
    }

    private enum ReminderError: Error {
        case schedulingFailed
    }

    private enum Scaffolding {

        static let referenceDate = Date(timeIntervalSince1970: 500_000)

        static let meetingID = WireNetwork.QualifiedID(
            id: UUID(uuidString: "99db9768-04e3-4b5d-9268-831b6a25c4ab")!,
            domain: "example.com"
        )

        static let meetingResponse = MeetingResponse(
            id: meetingID,
            title: "Weekly Sync",
            creatorID: WireNetwork.QualifiedID(id: UUID(), domain: "example.com"),
            startTime: Date(timeIntervalSince1970: 1_000_000),
            endTime: Date(timeIntervalSince1970: 1_003_600),
            conversationID: WireNetwork.QualifiedID(id: UUID(), domain: "example.com"),
            invitedEmails: ["guest@example.com", "member@wire.com"],
            isTrial: false,
            createdAt: Date(timeIntervalSince1970: 900_000),
            updatedAt: Date(timeIntervalSince1970: 900_000),
            timeZoneIdentifier: "Asia/Tokyo",
            link: URL(string: "https://wire.example/meeting-join/?key=server&code=link")
        )

        static func response(
            timeZoneIdentifier: String?,
            recurrence: WireNetwork.MeetingRecurrence?,
            startTime: Date,
            endTime: Date
        ) -> MeetingResponse {
            let source = meetingResponse
            return MeetingResponse(
                id: source.id,
                title: source.title,
                creatorID: source.creatorID,
                startTime: startTime,
                endTime: endTime,
                conversationID: source.conversationID,
                invitedEmails: source.invitedEmails,
                isTrial: source.isTrial,
                createdAt: source.createdAt,
                updatedAt: source.updatedAt,
                recurrence: recurrence,
                timeZoneIdentifier: timeZoneIdentifier,
                link: source.link
            )
        }

        static let member = MeetingMember(
            qualifiedID: WireNetwork.QualifiedID(id: UUID(), domain: "example.com"),
            name: "Katie Armstrong",
            handle: "katie",
            isSelfUser: false,
            initials: "",
            accentColor: .default,
            avatarImageData: nil
        )

        static func response(invitedEmails: [String]) -> MeetingResponse {
            MeetingResponse(
                id: meetingResponse.id,
                title: meetingResponse.title,
                creatorID: meetingResponse.creatorID,
                startTime: meetingResponse.startTime,
                endTime: meetingResponse.endTime,
                conversationID: meetingResponse.conversationID,
                invitedEmails: invitedEmails,
                isTrial: meetingResponse.isTrial,
                createdAt: meetingResponse.createdAt,
                updatedAt: meetingResponse.updatedAt
            )
        }

        /// The meeting as the local store provides it,
        /// with its participants populated from the conversation.
        static let storedMeeting = Meeting(
            id: meetingID,
            title: meetingResponse.title,
            start: meetingResponse.startTime,
            end: meetingResponse.endTime,
            recurrence: nil,
            timeZoneIdentifier: meetingResponse.timeZoneIdentifier,
            invitedEmails: meetingResponse.invitedEmails,
            conversation: MeetingConversation(participants: [member]),
            conversationID: meetingResponse.conversationID,
            creatorID: meetingResponse.creatorID
        )

        static func meeting(title: String, start: Date) -> Meeting {
            Meeting(
                id: WireNetwork.QualifiedID(id: UUID(), domain: "example.com"),
                title: title,
                start: start,
                end: start.addingTimeInterval(3600),
                recurrence: nil,
                conversationID: WireNetwork.QualifiedID(id: UUID(), domain: "example.com"),
                creatorID: WireNetwork.QualifiedID(id: UUID(), domain: "example.com")
            )
        }

    }

}
