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
import UIKit
import WireFoundation
import WireFoundationSupport

@testable import WireCallingDomain
@testable import WireCallingDomainSupport
@testable import WireCallingUI

@MainActor
@Suite("MeetingsViewModel Tests")
struct MeetingsViewModelTests {

    private let mockDateProvider: CurrentDateProvidingMock
    private let formatter: MeetingsFormatter
    private let upcomingMeetingsUseCase: FetchUpcomingMeetingsUseCaseProtocolMock
    private let observeMeetingChangesUseCase: ObserveMeetingChangesUseCaseProtocolMock
    private let deleteMeetingUseCase: DeleteMeetingUseCaseProtocolMock
    private let observeAttendedMeetingsUseCase: ObserveAttendedMeetingsUseCaseProtocolMock
    private let viewModel: MeetingsViewModel

    init() throws {
        self.mockDateProvider = CurrentDateProvidingMock()
        mockDateProvider.now = try Date.ISO8601FormatStyle().parse("2025-10-27T13:59:59Z")
        self.formatter = MeetingsFormatter()
        self.upcomingMeetingsUseCase = FetchUpcomingMeetingsUseCaseProtocolMock()
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReturnValue = PaginatedMeetings(
            meetings: [],
            hasMore: false,
            nextOffset: 0
        )
        self.observeMeetingChangesUseCase = ObserveMeetingChangesUseCaseProtocolMock()
        self.deleteMeetingUseCase = DeleteMeetingUseCaseProtocolMock()
        self.observeAttendedMeetingsUseCase = ObserveAttendedMeetingsUseCaseProtocolMock()
        self.viewModel = MeetingsViewModel(
            currentDateProvider: mockDateProvider,
            formatter: formatter,
            upcomingMeetingsUseCase: upcomingMeetingsUseCase,
            observeMeetingChangesUseCase: observeMeetingChangesUseCase,
            deleteMeetingUseCase: deleteMeetingUseCase,
            selfUserID: Scaffolding.selfUserID,
            observeAttendedMeetingsUseCase: observeAttendedMeetingsUseCase,
            isApplicationActiveProvider: { true }
        )
    }

    // MARK: - Initial State

    @Test("initial state is empty")
    func initialState() {
        #expect(viewModel.loadedOccurrences.isEmpty)
        #expect(viewModel.loadedMeetings.isEmpty)
        #expect(viewModel.hasMore == false)
        #expect(viewModel.groupedUpcomingMeetings.isEmpty)
        #expect(viewModel.attendingConversationIDs.isEmpty)
    }

    @Test
    func revokedLinkPermissionBlocksOrganizerLinkAndScheduledConfirmation() throws {
        let meeting = Meeting.fixture(title: "Planning", start: mockDateProvider.now, timeZoneIdentifier: nil)
        let link = try #require(URL(string: "https://wire.example/link"))
        var isMeetingsPremiumEnabled = true
        var completeForm: ((Meeting, URL?, Bool) -> Void)?
        let model = AllMeetingsViewModel(
            currentDateProvider: mockDateProvider,
            upcomingMeetingsUseCase: upcomingMeetingsUseCase,
            observeMeetingChangesUseCase: observeMeetingChangesUseCase,
            deleteMeetingUseCase: deleteMeetingUseCase,
            selfUserID: Scaffolding.selfUserID,
            joinMeetingCallUseCase: JoinMeetingCallUseCase(repository: MeetingCallRepositoryProtocolMock()),
            fetchMeetingLink: { _ in MeetingLink(url: link, hasPassword: false) },
            isMeetingsPremiumEnabled: { isMeetingsPremiumEnabled },
            makeFormViewModel: { mode, onSuccess in
                completeForm = onSuccess
                return MeetingFormViewModel(
                    mode: mode,
                    searchMembersUseCase: SearchMembersUseCaseProtocolMock(),
                    createMeetingUseCase: CreateMeetingUseCaseProtocolMock(),
                    updateMeetingUseCase: UpdateMeetingUseCaseProtocolMock(),
                    currentDateProvider: mockDateProvider,
                    supportsMeetingLinks: true,
                    isMeetingsPremiumEnabled: { isMeetingsPremiumEnabled },
                    onSuccess: onSuccess
                )
            }
        )
        model.meetingLinkTapped(meeting)
        #expect(model.presentedLink != nil)
        model.presentedLink = nil
        model.scheduleMeetingTapped()
        #expect(model.presentedFormMode == .scheduled)
        _ = model.makeMeetingFormViewModel(mode: .scheduled)

        isMeetingsPremiumEnabled = false
        model.meetingLinkTapped(meeting)
        let onSuccess = try #require(completeForm)
        onSuccess(meeting, link, true)

        #expect(model.presentedLink == nil)
        #expect(model.presentedFormMode == nil)
        #expect(model.createdMeetingLink == nil)
        #expect(!model.createdMeetingHasEmailInvitees)
    }

    // MARK: - loadInitialData

    @Test("loadInitialData loads the first page using the initial page size and a zero offset")
    func loadInitialData_loadsFirstPage() async {
        // Given
        let meeting = Meeting.fixture(
            title: "Upcoming 1",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [meeting], hasMore: true, nextOffset: 10)
        }

        // When
        await viewModel.loadInitialData()

        // Then
        #expect(viewModel.loadedMeetings.count == 1)
        #expect(viewModel.loadedMeetings.first?.title == "Upcoming 1")
        #expect(viewModel.hasMore == true)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 1)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations.first?
            .pageSize == 20)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations.first?
            .offset == 0)
    }

    @Test("loadInitialData replaces previously loaded meetings and resets the offset")
    func loadInitialData_resetsState() async {
        // Given
        let first = Meeting.fixture(
            title: "First load",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let second = Meeting.fixture(
            title: "Second load",
            start: mockDateProvider.now.addingTimeInterval(7200),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [first], hasMore: true, nextOffset: 10)
        }
        await viewModel.loadInitialData()

        upcomingMeetingsUseCase
            .invokePageSizeIntOffsetIntPaginatedMeetingsThrowableError = URLError(.notConnectedToInternet)
        await viewModel.loadInitialData()
        #expect(viewModel.hasLoadError)
        #expect(viewModel.loadedMeetings == [first])
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsThrowableError = nil

        // When — a second initial load returns a different page
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [second], hasMore: false, nextOffset: 10)
        }
        await viewModel.loadInitialData()

        // Then — meetings are replaced (not appended) and the offset is back to 0
        #expect(viewModel.loadedMeetings.count == 1)
        #expect(viewModel.loadedMeetings.first?.title == "Second load")
        #expect(viewModel.hasMore == false)
        #expect(!viewModel.hasLoadError)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations.last?
            .offset == 0)
    }

    // MARK: - loadMoreIfNeeded

    @Test("loadMoreIfNeeded appends the next page using the page size and the returned offset")
    func loadMoreIfNeeded_appendsNextPage() async {
        // Given — page 1 at offset 0, page 2 at offset 10
        let page1 = Meeting.fixture(
            title: "Page 1",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let page2 = Meeting.fixture(
            title: "Page 2",
            start: mockDateProvider.now.addingTimeInterval(2 * 86_400),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, offset in
            if offset == 0 {
                PaginatedMeetings(meetings: [page1], hasMore: true, nextOffset: 10)
            } else {
                PaginatedMeetings(meetings: [page2], hasMore: false, nextOffset: 15)
            }
        }

        // When
        await viewModel.loadInitialData()
        await viewModel.loadMoreIfNeeded()

        // Then
        #expect(viewModel.loadedMeetings.count == 2)
        #expect(viewModel.loadedMeetings.contains { $0.title == "Page 1" })
        #expect(viewModel.loadedMeetings.contains { $0.title == "Page 2" })
        #expect(viewModel.hasMore == false)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 2)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations.last?
            .pageSize == 20)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations.last?
            .offset == 10)
    }

    @Test("loadMoreIfNeeded does nothing when there are no more meetings")
    func loadMoreIfNeeded_doesNothingWhenNoMore() async {
        // Given
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [], hasMore: false, nextOffset: 0)
        }
        await viewModel.loadInitialData()
        #expect(viewModel.hasMore == false)

        // When
        await viewModel.loadMoreIfNeeded()

        // Then — no extra fetch happened
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 1)
    }

    // MARK: - observeMeetingChanges

    @Test("a meeting change event reloads the loaded meetings from offset zero")
    func meetingChangeEvent_reloadsLoadedMeetings() async {
        // Given — an initial load with one meeting
        let initial = Meeting.fixture(
            title: "Initial",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let updated = Meeting.fixture(
            title: "Updated",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [initial], hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()

        let (changes, changeContinuation) = AsyncStream<Void>.makeStream()
        observeMeetingChangesUseCase.invokeAsyncStreamVoidReturnValue = changes

        // When — a change event arrives while the next fetch returns different meetings
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [updated], hasMore: false, nextOffset: 1)
        }
        changeContinuation.yield(())
        changeContinuation.finish()
        await viewModel.observeMeetingChanges()

        // Then — the loaded meetings were replaced by a fetch from offset 0
        #expect(viewModel.loadedMeetings.map(\.title) == ["Updated"])
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations.last?
            .offset == 0)
    }

    @Test("a meeting change event re-fetches the entire loaded range in one page")
    func meetingChangeEvent_refetchesLoadedRange() async {
        // Given — 25 loaded meetings (initial page of 20 plus a page of 5)
        var meetings = (0 ..< 25).map { index in
            Meeting.fixture(
                title: "Meeting \(index)",
                start: mockDateProvider.now.addingTimeInterval(Double(index + 1) * 3600),
                timeZoneIdentifier: nil
            )
        }
        let repository = MeetingRepositoryProtocolMock()
        repository.fetchMeetingsInRangeRangeDateOffsetIntLimitIntMeetingReturnValue = meetings
        let fetchMeetings = FetchUpcomingMeetingsUseCase(
            repository: repository,
            currentDateProvider: mockDateProvider
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { pageSize, offset in
            try await fetchMeetings.invoke(pageSize: pageSize, offset: offset)
        }
        await viewModel.loadInitialData()
        await viewModel.loadMoreIfNeeded()
        #expect(viewModel.loadedMeetings.count == 25)

        let (changes, changeContinuation) = AsyncStream<Void>.makeStream()
        observeMeetingChangesUseCase.invokeAsyncStreamVoidReturnValue = changes

        // When
        meetings[0] = Meeting.fixture(
            id: meetings[0].id,
            title: "Edited",
            start: meetings[0].start,
            timeZoneIdentifier: nil
        )
        repository.fetchMeetingsInRangeRangeDateOffsetIntLimitIntMeetingReturnValue = meetings
        changeContinuation.yield(())
        changeContinuation.finish()
        await viewModel.observeMeetingChanges()

        // Then — a single fetch covering all 25 loaded meetings
        let lastInvocation = upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations
            .last
        #expect(lastInvocation?.pageSize == 25)
        #expect(lastInvocation?.offset == 0)
        #expect(viewModel.loadedMeetings == meetings)
    }

    @Test("a meeting change event queues a reload after an in-flight silent refresh")
    func meetingChangeEvent_queuesReloadAfterInFlightSilentRefresh() async {
        let initial = Meeting.fixture(
            title: "Initial",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let stale = Meeting.fixture(
            title: "Stale",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let updated = Meeting.fixture(
            title: "Updated",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [initial], hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()

        let (fetchStarted, fetchStartedContinuation) = AsyncStream<Int>.makeStream()
        var fetchStartedIterator = fetchStarted.makeAsyncIterator()
        var fetchContinuations: [CheckedContinuation<PaginatedMeetings, Never>] = []
        var fetchCount = 0
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            fetchCount += 1
            let currentFetchCount = fetchCount
            return await withCheckedContinuation { continuation in
                fetchContinuations.append(continuation)
                fetchStartedContinuation.yield(currentFetchCount)
            }
        }

        let (systemChanges, systemContinuation) = AsyncStream<Void>.makeStream()
        let systemTask = Task {
            await viewModel.observeSystemDateTimeChanges(systemChanges)
        }
        systemContinuation.yield(())
        systemContinuation.finish()
        #expect(await fetchStartedIterator.next() == 1)

        let (meetingChanges, meetingContinuation) = AsyncStream<Void>.makeStream()
        observeMeetingChangesUseCase.invokeAsyncStreamVoidReturnValue = meetingChanges
        let meetingTask = Task {
            await viewModel.observeMeetingChanges()
        }
        meetingContinuation.yield(())
        meetingContinuation.finish()
        await meetingTask.value

        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 2)

        fetchContinuations[0].resume(
            returning: PaginatedMeetings(meetings: [stale], hasMore: false, nextOffset: 1)
        )
        #expect(await fetchStartedIterator.next() == 2)
        #expect(viewModel.isLoading == true)

        fetchContinuations[1].resume(
            returning: PaginatedMeetings(meetings: [updated], hasMore: false, nextOffset: 1)
        )
        await systemTask.value

        #expect(viewModel.loadedMeetings.map(\.title) == ["Updated"])
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 3)
    }

    // MARK: - observeAttendedMeetings

    @Test("the initially emitted set populates attendingConversationIDs and isAttending")
    func observeAttendedMeetings_appliesInitialValue() async {
        // Given
        let attended = Meeting.fixture(
            title: "Attended",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let other = Meeting.fixture(
            title: "Other",
            start: mockDateProvider.now.addingTimeInterval(7200),
            timeZoneIdentifier: nil
        )

        let (stream, continuation) = AsyncStream<Set<QualifiedID>>.makeStream()
        observeAttendedMeetingsUseCase.invokeAsyncStreamSetWireFoundationQualifiedIDReturnValue = stream

        // When
        continuation.yield([attended.conversationID])
        continuation.finish()
        await viewModel.observeAttendedMeetings()

        // Then
        #expect(viewModel.attendingConversationIDs == [attended.conversationID])
        #expect(viewModel.isAttending(attended) == true)
        #expect(viewModel.isAttending(other) == false)
    }

    @Test("isAttending is true only for the currently happening occurrence")
    func isAttendingOccurrence_requiresCurrentOccurrence() async {
        // Given
        let meeting = Meeting.fixture(
            title: "Daily",
            start: mockDateProvider.now.addingTimeInterval(-60),
            duration: 120,
            recurrence: MeetingRecurrence(frequency: .daily, interval: 1),
            timeZoneIdentifier: nil
        )
        let currentOccurrence = MeetingOccurrence(meeting: meeting)
        let pastOccurrence = MeetingOccurrence(
            meeting: meeting,
            start: mockDateProvider.now.addingTimeInterval(-86_400),
            end: mockDateProvider.now.addingTimeInterval(-86_400 + 120)
        )
        let futureOccurrence = MeetingOccurrence(
            meeting: meeting,
            start: mockDateProvider.now.addingTimeInterval(86_400),
            end: mockDateProvider.now.addingTimeInterval(86_400 + 120)
        )

        let (stream, continuation) = AsyncStream<Set<QualifiedID>>.makeStream()
        observeAttendedMeetingsUseCase.invokeAsyncStreamSetWireFoundationQualifiedIDReturnValue = stream

        // When
        continuation.yield([meeting.conversationID])
        continuation.finish()
        await viewModel.observeAttendedMeetings()

        // Then
        #expect(viewModel.isAttending(currentOccurrence) == true)
        #expect(viewModel.isAttending(pastOccurrence) == false)
        #expect(viewModel.isAttending(futureOccurrence) == false)
    }

    @Test("a subsequent emission replaces the attending set")
    func observeAttendedMeetings_appliesSubsequentUpdates() async {
        // Given
        let meeting = Meeting.fixture(
            title: "Meeting",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )

        let (stream, continuation) = AsyncStream<Set<QualifiedID>>.makeStream()
        observeAttendedMeetingsUseCase.invokeAsyncStreamSetWireFoundationQualifiedIDReturnValue = stream

        // When — the self user joins the call and later leaves it
        continuation.yield([meeting.conversationID])
        continuation.yield([])
        continuation.finish()
        await viewModel.observeAttendedMeetings()

        // Then — the latest emitted set wins
        #expect(viewModel.attendingConversationIDs.isEmpty)
        #expect(viewModel.isAttending(meeting) == false)
    }

    @Test("observeAttendedMeetings returns immediately when no use case is provided")
    func observeAttendedMeetings_withoutUseCase() async {
        // Given — a view model created without the optional use case
        let viewModel = MeetingsViewModel(
            currentDateProvider: mockDateProvider,
            formatter: formatter,
            upcomingMeetingsUseCase: upcomingMeetingsUseCase,
            observeMeetingChangesUseCase: observeMeetingChangesUseCase,
            deleteMeetingUseCase: deleteMeetingUseCase,
            selfUserID: Scaffolding.selfUserID,
            isApplicationActiveProvider: { true }
        )

        // When
        await viewModel.observeAttendedMeetings()

        // Then
        #expect(viewModel.attendingConversationIDs.isEmpty)
        #expect(observeAttendedMeetingsUseCase.invokeAsyncStreamSetWireFoundationQualifiedIDCallsCount == 0)
    }

    // MARK: - Grouping

    @Test("groupedUpcomingMeetings groups by day ascending and sorts within a day by start then title")
    func groupedUpcomingMeetings_groupsAndSorts() async {
        // Given — same-day meetings (one tie on start time, broken by title) plus a later day,
        // delivered out of order to prove the grouper sorts both days and time slots.
        let earlyZebra = Meeting.fixture(
            title: "Zebra sync",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let earlyApple = Meeting.fixture(
            title: "Apple sync",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let later = Meeting.fixture(
            title: "Late",
            start: mockDateProvider.now.addingTimeInterval(7200),
            timeZoneIdentifier: nil
        )
        let otherDay = Meeting.fixture(
            title: "Next day",
            start: mockDateProvider.now.addingTimeInterval(2 * 86_400),
            timeZoneIdentifier: nil
        )

        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [later, otherDay, earlyZebra, earlyApple], hasMore: false, nextOffset: 10)
        }

        // When
        await viewModel.loadInitialData()

        // Then
        let groups = viewModel.groupedUpcomingMeetings
        #expect(groups.count == 2)

        // Days are sorted ascending
        #expect(groups[0].day < groups[1].day)

        // First day: sorted by start, ties broken by title
        #expect(groups[0].meetings.map(\.title) == ["Apple sync", "Zebra sync", "Late"])

        // Second day
        #expect(groups[1].meetings.map(\.title) == ["Next day"])
    }

    @Test("clock refresh hides an expired overnight meeting and keeps today's completed meetings")
    func groupedUpcomingMeetings_hidesExpiredOvernightMeeting() async {
        let midnight = Calendar.current.startOfDay(for: mockDateProvider.now)
        let overnight = Meeting.fixture(
            title: "Overnight",
            start: midnight.addingTimeInterval(-30 * 60),
            timeZoneIdentifier: nil
        )
        let today = Meeting.fixture(title: "Today", start: midnight, duration: 10 * 60, timeZoneIdentifier: nil)
        mockDateProvider.now = midnight.addingTimeInterval(60)
        viewModel.refreshCurrentDate()
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReturnValue = PaginatedMeetings(
            meetings: [overnight, today],
            hasMore: true,
            nextOffset: 2
        )

        await viewModel.loadInitialData()
        #expect(viewModel.groupedUpcomingMeetings.flatMap(\.meetings).map(\.title) == ["Overnight", "Today"])

        mockDateProvider.now = overnight.end
        viewModel.refreshCurrentDate()
        #expect(viewModel.groupedUpcomingMeetings.flatMap(\.meetings).map(\.title) == ["Today"])
        #expect(viewModel.loadedMeetings.count == 2)
        #expect(viewModel.hasMore)
    }

    @Test("day grouping refresh uses the latest calendar provider value")
    func dayGroupingRefresh_usesLatestCalendarProviderValue() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let grouper = MeetingsGrouper(calendarProvider: { calendar })
        let beforeMidnight = try Date.ISO8601FormatStyle().parse("2026-03-29T23:30:00Z")
        let afterMidnight = try Date.ISO8601FormatStyle().parse("2026-03-30T00:30:00Z")
        let occurrences = [
            MeetingOccurrence(
                meeting: Meeting.fixture(title: "Before midnight", start: beforeMidnight, timeZoneIdentifier: nil)
            ),
            MeetingOccurrence(
                meeting: Meeting.fixture(title: "After midnight", start: afterMidnight, timeZoneIdentifier: nil)
            )
        ]

        #expect(grouper.group(occurrences).count == 2)

        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 7200))
        #expect(grouper.group(occurrences).count == 2)

        grouper.refresh()
        #expect(grouper.group(occurrences).count == 1)
    }

    // MARK: - deleteMeeting

    @Test("deleteMeeting calls the use case with the correct ID and removes the meeting")
    func deleteMeeting_callsUseCaseAndRemovesMeeting() async throws {
        // Given
        let meeting = Meeting.fixture(
            title: "To delete",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [meeting], hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()
        #expect(viewModel.loadedMeetings.count == 1)

        // When
        await viewModel.deleteMeeting(meeting)

        // Then
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidCallsCount == 1)
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidReceivedMeeting == meeting)
        #expect(viewModel.loadedMeetings.isEmpty)
    }

    @Test("deleteMeeting removes every loaded occurrence for the meeting series")
    func deleteMeeting_removesEveryOccurrenceForSeries() async {
        // Given
        let meeting = Meeting.fixture(
            title: "Daily",
            start: mockDateProvider.now,
            recurrence: MeetingRecurrence(frequency: .daily, interval: 1),
            timeZoneIdentifier: nil
        )
        let tomorrow = mockDateProvider.now.addingTimeInterval(86_400)
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(
                occurrences: [
                    MeetingOccurrence(meeting: meeting),
                    MeetingOccurrence(
                        meeting: meeting,
                        start: tomorrow,
                        end: tomorrow.addingTimeInterval(3600)
                    )
                ],
                hasMore: false,
                nextOffset: 2
            )
        }
        await viewModel.loadInitialData()
        #expect(viewModel.loadedOccurrences.count == 2)

        // When
        await viewModel.deleteMeeting(meeting)

        // Then
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidReceivedMeeting == meeting)
        #expect(viewModel.loadedOccurrences.isEmpty)
    }

    @Test("deleteMeeting flags an error and keeps the meeting when the use case fails")
    func deleteMeeting_flagsErrorOnFailure() async {
        // Given
        let meeting = Meeting.fixture(
            title: "To delete",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [meeting], hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()

        struct DeleteError: Error {}
        deleteMeetingUseCase.invokeMeetingMeetingVoidThrowableError = DeleteError()

        // When
        await viewModel.deleteMeeting(meeting)

        // Then — the error is surfaced and the meeting is not removed
        #expect(viewModel.hasDeleteError == true)
        #expect(viewModel.loadedMeetings.count == 1)

        viewModel.hasDeleteError = false
        deleteMeetingUseCase.invokeMeetingMeetingVoidThrowableError = nil
        await viewModel.retryDelete()

        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidCallsCount == 2)
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidReceivedMeeting == meeting)
        #expect(viewModel.loadedMeetings.isEmpty)
    }

    // MARK: - Delete Confirmation

    @Test("setting meetingToDelete presents the confirmation without deleting anything")
    func meetingToDelete_presentsConfirmation() {
        // Given
        let meeting = Meeting.fixture(
            title: "To delete",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )

        // When
        viewModel.meetingToDelete = meeting

        // Then
        #expect(viewModel.isDeleteConfirmationPresented == true)
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidCallsCount == 0)
    }

    @Test("a participant confirmation uses the exact self-only copy")
    func meetingToDelete_participantUsesSelfOnlyCopy() {
        // Given
        let meeting = Meeting.fixture(
            title: "To delete",
            start: mockDateProvider.now,
            timeZoneIdentifier: nil,
            isOrganizer: false
        )

        // When
        viewModel.meetingToDelete = meeting

        // Then
        #expect(viewModel.deleteConfirmationTitle == "Delete meeting for me")
        #expect(
            viewModel.deleteConfirmationMessage
                == "The meeting will be deleted from your calendar. This will not affect other participants."
        )
    }

    @Test("confirmDelete deletes the pending meeting and dismisses the confirmation")
    func confirmDelete_deletesPendingMeeting() async {
        // Given
        let meeting = Meeting.fixture(
            title: "To delete",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        viewModel.meetingToDelete = meeting

        // When — confirmDelete deletes in a fire-and-forget task, so wait for the use case call
        await withCheckedContinuation { continuation in
            deleteMeetingUseCase.invokeMeetingMeetingVoidClosure = { _ in continuation.resume() }
            viewModel.confirmDelete()
        }

        // Then
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidCallsCount == 1)
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidReceivedMeeting == meeting)
        #expect(viewModel.meetingToDelete == nil)
        #expect(viewModel.isDeleteConfirmationPresented == false)
    }

    @Test("confirmDelete does nothing when no meeting is pending")
    func confirmDelete_withoutPendingMeeting() {
        // When
        viewModel.confirmDelete()

        // Then
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidCallsCount == 0)
    }

    @Test("dismissing the confirmation clears the pending meeting without deleting it")
    func dismissConfirmation_cancelsDelete() {
        // Given
        let meeting = Meeting.fixture(
            title: "To delete",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        viewModel.meetingToDelete = meeting

        // When — the cancel button dismisses the alert, which resets the binding
        viewModel.isDeleteConfirmationPresented = false

        // Then
        #expect(viewModel.meetingToDelete == nil)
        #expect(deleteMeetingUseCase.invokeMeetingMeetingVoidCallsCount == 0)
    }

    // MARK: - Meeting State

    @Test("isHappeningNow is true only while the meeting is in progress")
    func isHappeningNow() {
        let startingNow = Meeting.fixture(title: "Starting now", start: mockDateProvider.now, timeZoneIdentifier: nil)
        let ongoing = Meeting.fixture(
            title: "Ongoing",
            start: mockDateProvider.now.addingTimeInterval(-60),
            timeZoneIdentifier: nil
        )
        let future = Meeting.fixture(
            title: "Future",
            start: mockDateProvider.now.addingTimeInterval(60),
            timeZoneIdentifier: nil
        )
        let ended = Meeting.fixture(
            title: "Ended",
            start: mockDateProvider.now.addingTimeInterval(-3600),
            duration: 3600,
            timeZoneIdentifier: nil
        )

        #expect(viewModel.isHappeningNow(startingNow) == true)
        #expect(viewModel.isHappeningNow(ongoing) == true)
        #expect(viewModel.isHappeningNow(future) == false)
        #expect(viewModel.isHappeningNow(ended) == false)
    }

    @Test("refreshCurrentDate updates time-based meeting state")
    func refreshCurrentDate_updatesTimeBasedMeetingState() {
        let start = mockDateProvider.now.addingTimeInterval(60)
        let meeting = Meeting.fixture(title: "Soon", start: start, duration: 60, timeZoneIdentifier: nil)
        let occurrence = MeetingOccurrence(meeting: meeting)

        #expect(viewModel.isHappeningNow(meeting) == false)
        #expect(viewModel.hasEnded(occurrence) == false)

        mockDateProvider.now = start
        viewModel.refreshCurrentDate()
        #expect(viewModel.isHappeningNow(meeting) == true)
        #expect(viewModel.hasEnded(occurrence) == false)

        mockDateProvider.now = start.addingTimeInterval(60)
        viewModel.refreshCurrentDate()
        #expect(viewModel.isHappeningNow(meeting) == false)
        #expect(viewModel.hasEnded(occurrence) == true)

        let nextOccurrence = MeetingOccurrence(
            meeting: meeting,
            start: start.addingTimeInterval(86_400),
            end: meeting.end.addingTimeInterval(86_400)
        )
        #expect(viewModel.hasEnded(nextOccurrence) == false)
    }

    @Test("system date and time changes refresh currentDate")
    func systemDateTimeChanges_refreshCurrentDate() async {
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            await viewModel.observeSystemDateTimeChanges(changes)
        }
        let updatedDate = mockDateProvider.now.addingTimeInterval(3600)

        mockDateProvider.now = updatedDate
        continuation.yield(())
        continuation.finish()

        await task.value
        #expect(viewModel.currentDate == updatedDate)
    }

    @Test("system date and time changes reload loaded meetings")
    func systemDateTimeChanges_reloadLoadedMeetings() async {
        let initial = Meeting.fixture(
            title: "Initial",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let updated = Meeting.fixture(
            title: "Updated",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [initial], hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()

        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [updated], hasMore: false, nextOffset: 1)
        }
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            await viewModel.observeSystemDateTimeChanges(changes)
        }
        continuation.yield(())
        continuation.finish()

        await task.value

        #expect(viewModel.loadedMeetings.map(\.title) == ["Updated"])
        let lastInvocation = upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsReceivedInvocations.last
        #expect(lastInvocation?.pageSize == 20)
        #expect(lastInvocation?.offset == 0)
    }

    @Test("system date and time changes reload loaded meetings without showing loading state")
    func systemDateTimeChanges_reloadLoadedMeetingsSilently() async {
        let initial = Meeting.fixture(
            title: "Initial",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let updated = Meeting.fixture(
            title: "Updated",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [initial], hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()

        let (fetchStarted, fetchStartedContinuation) = AsyncStream<Void>.makeStream()
        var fetchStartedIterator = fetchStarted.makeAsyncIterator()
        var fetchContinuation: CheckedContinuation<PaginatedMeetings, Never>?
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            await withCheckedContinuation { continuation in
                fetchContinuation = continuation
                fetchStartedContinuation.yield(())
            }
        }
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            await viewModel.observeSystemDateTimeChanges(changes)
        }

        continuation.yield(())
        _ = await fetchStartedIterator.next()

        #expect(viewModel.isLoading == false)

        fetchContinuation?.resume(
            returning: PaginatedMeetings(meetings: [updated], hasMore: false, nextOffset: 1)
        )
        continuation.finish()

        await task.value

        #expect(viewModel.loadedMeetings.map(\.title) == ["Updated"])
    }

    @Test("scene activation reloads meetings even if application state is not active yet")
    func sceneActivation_reloadLoadedMeetingsWhenApplicationStateLags() async {
        let viewModel = MeetingsViewModel(
            currentDateProvider: mockDateProvider,
            formatter: formatter,
            upcomingMeetingsUseCase: upcomingMeetingsUseCase,
            observeMeetingChangesUseCase: observeMeetingChangesUseCase,
            deleteMeetingUseCase: deleteMeetingUseCase,
            selfUserID: Scaffolding.selfUserID,
            observeAttendedMeetingsUseCase: observeAttendedMeetingsUseCase,
            isApplicationActiveProvider: { false }
        )
        let initial = Meeting.fixture(
            title: "Initial",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let updated = Meeting.fixture(
            title: "Updated",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [initial], hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()

        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            PaginatedMeetings(meetings: [updated], hasMore: false, nextOffset: 1)
        }
        await viewModel.refreshSystemDateTimeState()

        #expect(viewModel.loadedMeetings.map(\.title) == ["Initial"])
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 1)

        await viewModel.refreshSystemDateTimeStateAfterSceneBecameActive()

        #expect(viewModel.loadedMeetings.map(\.title) == ["Updated"])
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 2)
    }

    @Test("system date and time changes schedule a silent reload after an in-flight fetch")
    func systemDateTimeChanges_reloadAfterInFlightFetch() async {
        let initial = Meeting.fixture(
            title: "Initial",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let updated = Meeting.fixture(
            title: "Updated",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let (fetchStarted, fetchStartedContinuation) = AsyncStream<Int>.makeStream()
        var fetchStartedIterator = fetchStarted.makeAsyncIterator()
        var fetchContinuations: [CheckedContinuation<PaginatedMeetings, Never>] = []
        var fetchCount = 0
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            fetchCount += 1
            let currentFetchCount = fetchCount
            return await withCheckedContinuation { continuation in
                fetchContinuations.append(continuation)
                fetchStartedContinuation.yield(currentFetchCount)
            }
        }

        let loadTask = Task {
            await viewModel.loadInitialData()
        }
        #expect(await fetchStartedIterator.next() == 1)

        let (changes, continuation) = AsyncStream<Void>.makeStream()
        let observeTask = Task {
            await viewModel.observeSystemDateTimeChanges(changes)
        }
        let updatedDate = mockDateProvider.now.addingTimeInterval(3600)
        mockDateProvider.now = updatedDate
        continuation.yield(())
        _ = await waitUntil { viewModel.currentDate == updatedDate }

        #expect(viewModel.currentDate == updatedDate)
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 1)

        fetchContinuations[0].resume(
            returning: PaginatedMeetings(meetings: [initial], hasMore: false, nextOffset: 1)
        )
        #expect(await fetchStartedIterator.next() == 2)

        fetchContinuations[1].resume(
            returning: PaginatedMeetings(meetings: [updated], hasMore: false, nextOffset: 1)
        )
        continuation.finish()

        await loadTask.value
        await observeTask.value

        #expect(viewModel.loadedMeetings.map(\.title) == ["Updated"])
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 2)
    }

    @Test("system date and time changes debounce consecutive refreshes")
    func systemDateTimeChanges_debouncesConsecutiveRefreshes() async {
        let notificationCenter = NotificationCenter()
        let changes = MeetingsViewModel.systemDateTimeChanges(notificationCenter: notificationCenter)
        let initial = Meeting.fixture(
            title: "Initial",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        let updated = Meeting.fixture(
            title: "Updated",
            start: mockDateProvider.now.addingTimeInterval(3600),
            timeZoneIdentifier: nil
        )
        var fetchCount = 0
        upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsClosure = { _, _ in
            fetchCount += 1
            let meetings = fetchCount == 1 ? [initial] : [updated]
            return PaginatedMeetings(meetings: meetings, hasMore: false, nextOffset: 1)
        }
        await viewModel.loadInitialData()

        let task = Task {
            await viewModel.observeSystemDateTimeChanges(changes)
        }
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        try? await Task.sleep(for: .milliseconds(350))
        task.cancel()

        await task.value

        #expect(viewModel.loadedMeetings.map(\.title) == ["Updated"])
        #expect(upcomingMeetingsUseCase.invokePageSizeIntOffsetIntPaginatedMeetingsCallsCount == 2)
    }

    @Test("system date and time notifications are observed")
    func systemDateTimeChanges_observesNotifications() async {
        let notificationCenter = NotificationCenter()
        let changes = MeetingsViewModel.systemDateTimeChanges(notificationCenter: notificationCenter)
        var iterator = changes.makeAsyncIterator()
        let expectedNotificationNames: Set<Notification.Name> = [
            .NSCalendarDayChanged,
            .NSSystemClockDidChange,
            .NSSystemTimeZoneDidChange,
            NSLocale.currentLocaleDidChangeNotification,
            UIApplication.significantTimeChangeNotification
        ]

        #expect(Set(MeetingsViewModel.systemDateTimeChangeNotificationNames) == expectedNotificationNames)

        for name in expectedNotificationNames {
            notificationCenter.post(name: name, object: nil)
        }

        let change: Void? = await iterator.next()
        #expect(change != nil)
    }

    @Test("system date and time changes refresh cached formatting")
    func systemDateTimeChanges_refreshCachedFormatting() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var locale = Locale(identifier: "en_US@hours=h12")
        let formatter = MeetingsFormatter(
            calendarProvider: { calendar },
            localeProvider: { locale }
        )
        let viewModel = MeetingsViewModel(
            currentDateProvider: mockDateProvider,
            formatter: formatter,
            upcomingMeetingsUseCase: upcomingMeetingsUseCase,
            observeMeetingChangesUseCase: observeMeetingChangesUseCase,
            deleteMeetingUseCase: deleteMeetingUseCase,
            selfUserID: Scaffolding.selfUserID,
            observeAttendedMeetingsUseCase: observeAttendedMeetingsUseCase,
            isApplicationActiveProvider: { true }
        )
        let start = try Date.ISO8601FormatStyle().parse("2026-09-08T14:00:00Z")
        let meeting = Meeting.fixture(title: "Meeting", start: start, timeZoneIdentifier: nil)

        #expect(viewModel.formatTimeRange(for: meeting).contains("PM"))

        locale = Locale(identifier: "en_GB")
        #expect(viewModel.formatTimeRange(for: meeting).contains("PM"))

        let (changes, continuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            await viewModel.observeSystemDateTimeChanges(changes)
        }
        continuation.yield(())
        continuation.finish()

        await task.value
        #expect(viewModel.formatTimeRange(for: meeting) == "14:00 - 15:00")
    }

    // MARK: - Formatting

    @Test("Join uses the same UTC window after a device time zone change")
    func joinWindowAcrossTimeZones() async throws {
        let start = try Date.ISO8601FormatStyle().parse("2026-10-25T10:00:00Z")
        let meeting = Meeting.fixture(
            title: "Berlin meeting", start: start, timeZoneIdentifier: "Europe/Berlin", isOrganizer: false
        )
        let occurrence = MeetingOccurrence(meeting: meeting)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let formatter = MeetingsFormatter(
            calendarProvider: { calendar },
            localeProvider: { Locale(identifier: "en_GB") }
        )
        let model = MeetingsViewModel(
            currentDateProvider: mockDateProvider,
            formatter: formatter,
            upcomingMeetingsUseCase: upcomingMeetingsUseCase,
            observeMeetingChangesUseCase: observeMeetingChangesUseCase,
            deleteMeetingUseCase: deleteMeetingUseCase,
            selfUserID: Scaffolding.selfUserID,
            isApplicationActiveProvider: { true }
        )

        // Check the exact start and end boundaries before and after the zone changes.
        for (instant, canJoin) in [
            (start.addingTimeInterval(-1), false),
            (start, true),
            (meeting.end.addingTimeInterval(-1), true),
            (meeting.end, false)
        ] {
            mockDateProvider.now = instant
            for (zone, display) in [("Europe/Berlin", "11:00 - 12:00"), ("America/New_York", "06:00 - 07:00")] {
                calendar.timeZone = try #require(TimeZone(identifier: zone))
                await model.refreshSystemDateTimeState()
                #expect(model.isHappeningNow(occurrence) == canJoin)
                #expect(model.formatTime(for: occurrence) == display)
            }
        }
    }

    @Test("Meeting dates and times use the device calendar across a local date boundary")
    func localMeetingDisplay() throws {
        // Display a Berlin meeting in New York, where it is still the previous day.
        let start = try Date.ISO8601FormatStyle().parse("2026-10-26T00:30:00Z")
        let meeting = Meeting.fixture(
            title: "Berlin meeting", start: start, timeZoneIdentifier: "Europe/Berlin"
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let formatter = MeetingsFormatter(calendar: calendar, locale: Locale(identifier: "en_GB"))
        #expect(formatter.date(meeting.start) == "25/10/2026")
        #expect(formatter.timeRange(from: meeting.start, to: meeting.end) == "20:30 - 21:30")

        // Opening Edit keeps the canonical dates in the form model.
        let form = MeetingFormViewModel(
            mode: .edit(meeting),
            searchMembersUseCase: SearchMembersUseCaseProtocolMock(),
            createMeetingUseCase: CreateMeetingUseCaseProtocolMock(),
            updateMeetingUseCase: UpdateMeetingUseCaseProtocolMock(),
            currentDateProvider: mockDateProvider,
            isMeetingsPremiumEnabled: { false }
        )
        #expect(form.startDate == meeting.start)
        #expect(form.endDate == meeting.end)
    }

    @Test("formatTimeRange delegates to the formatter")
    func formatTimeRange() {
        let meeting = Meeting.fixture(title: "Meeting", start: mockDateProvider.now, timeZoneIdentifier: nil)
        #expect(viewModel.formatTimeRange(for: meeting) == formatter.timeRange(from: meeting.start, to: meeting.end))
    }

    @Test("formatTime returns the full range for an ongoing occurrence")
    func formatTime_ongoingOccurrence() {
        let meeting = Meeting.fixture(
            title: "Ongoing",
            start: mockDateProvider.now.addingTimeInterval(-60),
            duration: 3600,
            timeZoneIdentifier: nil
        )
        let occurrence = MeetingOccurrence(meeting: meeting)

        #expect(viewModel.isHappeningNow(occurrence))
        #expect(
            viewModel.formatTime(for: occurrence) == formatter.timeRange(from: occurrence.start, to: occurrence.end)
        )
    }

    @Test("formatDay delegates to the formatter")
    func formatDay() {
        let day = mockDateProvider.now
        #expect(viewModel.formatDay(day) == formatter.dayHeader(for: day, now: mockDateProvider.now))
    }

    // MARK: - Async Helpers

    private func waitUntil(
        timeout: Duration = .seconds(1),
        _ condition: () -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        while !condition(), clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }

        return condition()
    }

}

private extension Meeting {

    static func fixture(
        id: QualifiedID = QualifiedID(id: UUID(), domain: ""),
        title: String,
        start: Date,
        duration: TimeInterval = 3600,
        recurrence: MeetingRecurrence? = nil,
        timeZoneIdentifier: String?,
        isOrganizer: Bool = true
    ) -> Meeting {
        Meeting(
            id: id,
            title: title,
            start: start,
            end: start.addingTimeInterval(duration),
            recurrence: recurrence,
            timeZoneIdentifier: timeZoneIdentifier,
            conversationID: QualifiedID(id: UUID(), domain: ""),
            creatorID: QualifiedID(
                id: isOrganizer ? Scaffolding.selfUserID : UUID(),
                domain: ""
            )
        )
    }

}

private enum Scaffolding {
    static let selfUserID = UUID()
}
