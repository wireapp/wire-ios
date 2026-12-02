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

public import Foundation
public import WireCallingDomain
public import WireFoundation
public import WireNetwork

import WireLogging

/// The single implementation of `WireCallingDomain.MeetingRepositoryProtocol`.
///
/// The repository bridges between the backend API (`MeetingResponse`) and the
/// meeting domain model (`Meeting`), persisting meetings via the local store.
public final class MeetingRepository: MeetingRepositoryProtocol {

    // MARK: - Properties

    private let meetingsAPI: any MeetingsAPI
    private let localStore: any MeetingLocalStoreProtocol
    private let onMeetingCreated: (@Sendable (Meeting) async throws -> Void)?
    private let onMeetingUpdated: (@Sendable (Meeting) async throws -> Void)?
    private let onMeetingsRefreshed: (@Sendable ([Meeting]) async -> Void)?
    private let pullConversation: (@Sendable (QualifiedID) async throws -> Void)?
    private let changeBroadcaster = AsyncMulticaster<Void>()

    // MARK: - Object lifecycle

    public init(
        meetingsAPI: any MeetingsAPI,
        localStore: any MeetingLocalStoreProtocol,
        onMeetingCreated: (@Sendable (Meeting) async throws -> Void)? = nil,
        onMeetingUpdated: (@Sendable (Meeting) async throws -> Void)? = nil,
        onMeetingsRefreshed: (@Sendable ([Meeting]) async -> Void)? = nil,
        pullConversation: (@Sendable (QualifiedID) async throws -> Void)? = nil
    ) {
        self.meetingsAPI = meetingsAPI
        self.localStore = localStore
        self.onMeetingCreated = onMeetingCreated
        self.onMeetingUpdated = onMeetingUpdated
        self.onMeetingsRefreshed = onMeetingsRefreshed
        self.pullConversation = pullConversation
    }

    // MARK: - Public

    public func observeMeetingChanges() -> AsyncStream<Void> {
        // The stream is only a change signal, so a burst of broadcasts
        // can coalesce into a single element for a slow consumer.
        changeBroadcaster.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    public func storeMeeting(_ response: MeetingResponse) async {
        await storeMeeting(response.toDomainMeeting())
    }

    public func createMeeting(
        title: String,
        startTime: Date,
        endTime: Date,
        recurrence: WireCallingDomain.MeetingRecurrence?,
        type: WireCallingDomain.MeetingType,
        password: String?,
        invitedEmails: [String] = []
    ) async throws -> MeetingCreationResult {
        let response = try await meetingsAPI.createMeeting(
            parameters: CreateMeetingParameters(
                title: title,
                startTime: startTime,
                endTime: endTime,
                timeZoneIdentifier: TimeZone.current.identifier,
                type: type == .immediate ? .immediate : .scheduled,
                password: password,
                invitedEmails: invitedEmails.isEmpty ? nil : invitedEmails,
                recurrence: recurrence?.toNetworkRecurrence()
            )
        )
        let meeting = response.toDomainMeeting()
        await storeMeeting(meeting)
        // The stored copy has its members populated from the conversation.
        // Until the conversation is pulled, its metadata remains unavailable.
        let storedMeeting = await localStore.storedMeeting(id: meeting.id) ?? meeting
        do {
            try await onMeetingCreated?(storedMeeting)
        } catch {
            WireLogger.meetings.error("Failed to schedule created meeting reminder: \(error)")
        }
        return MeetingCreationResult(meeting: storedMeeting, link: response.link)
    }

    public func fetchInvitedEmails(id: QualifiedID) async throws -> [String] {
        let meeting = try await meetingsAPI.getMeeting(id: id).toDomainMeeting()
        await storeMeeting(meeting)
        return meeting.invitedEmails
    }

    public func updateInvitedEmails(id: QualifiedID, adding: [String], removing: [String]) async throws {
        guard !adding.isEmpty || !removing.isEmpty else { return }
        let current = try await fetchInvitedEmails(id: id)
        let currentKeys = Set(current.map { $0.lowercased() })
        let removedKeys = Set(removing.map { $0.lowercased() })
        let additions = adding.filter { !currentKeys.contains($0.lowercased()) }
        let removals = current.filter { removedKeys.contains($0.lowercased()) }
        if !additions.isEmpty {
            try await meetingsAPI.addMeetingInvitations(id: id, emails: additions)
        }
        if !removals.isEmpty {
            try await meetingsAPI.removeMeetingInvitations(id: id, emails: removals)
        }
    }

    public func updateMeeting(
        id: QualifiedID,
        title: String,
        startTime: Date,
        endTime: Date,
        recurrence: WireCallingDomain.MeetingRecurrence?
    ) async throws -> Meeting {
        let response = try await meetingsAPI.updateMeeting(
            id: id,
            parameters: UpdateMeetingParameters(
                title: title,
                startTime: startTime,
                endTime: endTime,
                // The form supplies the desired recurrence: .some(nil) sends null to clear it.
                // Outer nil would omit the field and leave the saved rule unchanged.
                recurrence: .some(recurrence?.toNetworkRecurrence()),
                timeZoneIdentifier: TimeZone.current.identifier
            )
        )
        let meeting = response.toDomainMeeting()
        await storeMeeting(meeting)
        // The stored copy has its members populated from the conversation.
        let storedMeeting = await localStore.storedMeeting(id: meeting.id) ?? meeting
        do {
            // This replaces pending occurrences when the meeting's recurrence changes.
            try await onMeetingUpdated?(storedMeeting)
        } catch {
            WireLogger.meetings.error("Failed to reconcile updated meeting reminder: \(error)")
        }
        return storedMeeting
    }

    public func storeMeeting(_ meeting: Meeting) async {
        await localStore.storeMeeting(meeting)
        changeBroadcaster.broadcast()
    }

    @discardableResult
    public func pullMeeting(id: QualifiedID) async throws -> Meeting? {
        do {
            let meeting = try await meetingsAPI.getMeeting(id: id).toDomainMeeting()
            await storeMeeting(meeting)
            return await localStore.storedMeeting(id: meeting.id) ?? meeting
        } catch MeetingsAPIError.meetingNotFound {
            try await deleteLocalMeeting(id: id)
            return nil
        }
    }

    public func fetchMeetingLink(id: QualifiedID) async throws -> MeetingLink? {
        let response = try await meetingsAPI.getMeeting(id: id)
        guard let url = response.link, let hasPassword = response.hasPassword else { return nil }
        return MeetingLink(url: url, hasPassword: hasPassword)
    }

    public func refreshMeetingLink(id: QualifiedID, password: String?) async throws -> MeetingLink? {
        let response = try await meetingsAPI.refreshMeetingLink(id: id, password: password)
        guard let url = response.link, let hasPassword = response.hasPassword else { return nil }
        return MeetingLink(url: url, hasPassword: hasPassword)
    }

    public func pullMeetings() async throws {
        let responses: [MeetingResponse]
        do {
            responses = try await meetingsAPI.listMeetings()
        } catch MeetingsAPIError.unsupportedEndpointForAPIVersion {
            // Meetings only exist on backends with a recent enough api version,
            // so there is nothing to pull from older backends.
            return
        }
        let meetings = responses.map { $0.toDomainMeeting() }
        await localStore.replaceAllMeetings(with: meetings)
        await resolveConversations(for: meetings)
        // Only a successful full list can invalidate reminders for meetings missing from the response.
        await onMeetingsRefreshed?(meetings)
        changeBroadcaster.broadcast()
    }

    public func deleteLocalMeeting(id: QualifiedID) async throws {
        defer { changeBroadcaster.broadcast() }
        do {
            try await localStore.deleteMeeting(id: id)
        } catch {
            WireLogger.meetings.error(
                "failed to clean up meeting: \(String(describing: type(of: error)))",
                attributes: .safePublic
            )
            throw DeleteMeetingUseCaseError.cleanupFailed
        }
    }

    public func deleteMeeting(id: QualifiedID) async throws {
        do {
            try await meetingsAPI.deleteMeeting(id: id)
        } catch MeetingsAPIError.meetingNotFound, MeetingsAPIError.accessDenied, MeetingsAPIError.invalidOperation {
            // A 404 can also mean the meeting expired or the caller is not its creator.
            throw DeleteMeetingUseCaseError.notAllowed
        }
        try await deleteLocalMeeting(id: id)
    }

    public func fetchMeetings(in range: Range<Date>, offset: Int, limit: Int) async throws -> [Meeting] {
        try await refreshStoredMeetings()

        let storedMeetings = await localStore.storedMeetings()
        let matching = storedMeetings
            .filter { range.contains($0.start) }
            .sorted {
                if $0.start != $1.start {
                    $0.start < $1.start
                } else {
                    $0.title < $1.title
                }
            }
        let start = min(offset, matching.count)
        let end = min(offset + limit, matching.count)
        return Array(matching[start ..< end])
    }

    public func hasUpcomingMeetings(after date: Date) async throws -> Bool {
        try await refreshStoredMeetings()

        return await localStore.storedMeetings().contains { $0.start > date }
    }

    // MARK: - Private

    /// Refreshes the local store with the latest snapshot of meetings from the backend.
    /// Older API versions have no Meetings endpoint. For other errors, use stored meetings
    /// if available.
    private func refreshStoredMeetings() async throws {
        do {
            let meetings = try await meetingsAPI.listMeetings().map { $0.toDomainMeeting() }
            await localStore.replaceAllMeetings(with: meetings)
            await resolveConversations(for: meetings)
            await onMeetingsRefreshed?(meetings)
        } catch MeetingsAPIError.unsupportedEndpointForAPIVersion {
            return
        } catch {
            guard await !localStore.storedMeetings().isEmpty else { throw error }
        }
    }

    private func resolveConversations(for meetings: [Meeting]) async {
        guard let pullConversation else { return }
        var conversationIDs = Set<QualifiedID>()
        for meeting in meetings {
            guard !Task.isCancelled else { return }
            guard conversationIDs.insert(meeting.conversationID).inserted,
                  await localStore.storedMeeting(id: meeting.id)?.conversation == nil else { continue }
            do {
                try await pullConversation(meeting.conversationID)
            } catch {
                guard !Task.isCancelled else { return }
                // Keep the meeting snapshot and retry its missing metadata on the next refresh.
                WireLogger.meetings
                    .warn("failed to resolve meeting conversation: \(String(describing: type(of: error)))")
            }
        }
    }

}

// MARK: - Mapping

private extension MeetingResponse {

    /// The backend's meeting responses carry no conversation members, so
    /// `conversation` stays `nil` here. The local store resolves it from the
    /// linked conversation, the source of truth, whenever a meeting is read.
    func toDomainMeeting() -> Meeting {
        Meeting(
            id: id,
            title: title,
            start: startTime,
            end: endTime,
            recurrence: recurrence?.toDomainRecurrence(),
            timeZoneIdentifier: timeZoneIdentifier,
            invitedEmails: invitedEmails,
            conversationID: conversationID,
            creatorID: creatorID
        )
    }

}

private extension WireNetwork.MeetingRecurrence {

    func toDomainRecurrence() -> WireCallingDomain.MeetingRecurrence {
        let domainFrequency: WireCallingDomain.MeetingRecurrence.Frequency = switch frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
        return WireCallingDomain.MeetingRecurrence(
            frequency: domainFrequency,
            interval: interval ?? 1,
            until: until
        )
    }

}

private extension WireCallingDomain.MeetingRecurrence {

    func toNetworkRecurrence() -> WireNetwork.MeetingRecurrence {
        let networkFrequency: MeetingFrequency = switch frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
        return WireNetwork.MeetingRecurrence(
            frequency: networkFrequency,
            interval: interval,
            until: until
        )
    }

}
