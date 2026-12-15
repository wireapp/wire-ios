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
import WireCallingDomain
import WireDesign
import WireFoundation
import WireLocators
import WireReusableUIComponents

struct MeetingsView: View {

    private typealias Strings = L10n.Localizable.WireMeetings.List

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.canManageMeetings) private var canManageMeetings
    @State private var viewModel: MeetingsViewModel

    /// Called when the user chooses "Edit meeting" in a meeting's menu.
    /// Presenting the edit UI is up to the owner of this view.
    private let onEditMeeting: (Meeting) -> Void
    private let onJoinMeeting: (MeetingOccurrence) -> Void
    private let onMeetingLink: ((Meeting) -> Void)?

    init(
        viewModel: MeetingsViewModel,
        onEditMeeting: @escaping (Meeting) -> Void = { _ in },
        onJoinMeeting: @escaping (MeetingOccurrence) -> Void = { _ in },
        onMeetingLink: ((Meeting) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onEditMeeting = onEditMeeting
        self.onJoinMeeting = onJoinMeeting
        self.onMeetingLink = onMeetingLink
    }

    var body: some View {
        VStack {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(ColorTheme.Backgrounds.surface.color)
        .overlay {
            if viewModel.isDeleting {
                ProgressView()
                    .controlSize(.large)
                    .accessibilityLabel(Strings.Delete.Alert.Delete.button)
                    .accessibilityIdentifier("meetingDeleteProgress")
            }
        }
        .alert(
            viewModel.deleteErrorTitle,
            isPresented: Binding(
                get: { canManageMeetings && viewModel.hasDeleteError },
                set: { viewModel.hasDeleteError = $0 }
            )
        ) {
            if viewModel.canRetryDelete {
                Button(L10n.Localizable.WireMeetings.retry) {
                    Task {
                        guard canManageMeetings else { return }
                        await viewModel.retryDelete()
                    }
                }
                .accessibilityIdentifier("meetingDeleteRetryButton")
            }
            Button(
                viewModel.canRetryDelete
                    ? Strings.Delete.Alert.Cancel.button : L10n.Localizable.WireMeetings.Schedule.Error.Alert.ok,
                role: .cancel
            ) {}
        } message: {
            Text(viewModel.deleteErrorMessage)
        }
        .onChange(of: canManageMeetings) {
            viewModel.meetingToDelete = nil
            viewModel.hasDeleteError = false
        }
        .task {
            await viewModel.loadInitialData()
        }
        .task {
            // Never returns on its own; the task is cancelled by SwiftUI when the view disappears.
            await viewModel.observeMeetingChanges()
        }
        .task {
            await viewModel.observeAttendedMeetings()
        }
        .task {
            await viewModel.observeCurrentDate()
        }
        .task {
            await viewModel.observeSystemDateTimeChanges()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }

            Task { await viewModel.refreshSystemDateTimeStateAfterSceneBecameActive() }
        }
    }

    @ViewBuilder private var content: some View {
        let groups = viewModel.groupedUpcomingMeetings
        if groups.isEmpty, !viewModel.hasMore {
            if viewModel.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(Strings.title)
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingsPage.loadProgress)
            } else if viewModel.hasLoadError {
                loadError
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MeetingsEmptyStateView(
                    title: canManageMeetings
                        ? Strings.EmptyState.Next.title : Strings.EmptyState.JoinOnly.title,
                    subtitle: canManageMeetings
                        ? Strings.EmptyState.Next.subtitle : Strings.EmptyState.JoinOnly.subtitle
                )
            }
        } else {
            meetingsList(groups: groups)
        }
    }

    private var loadError: some View {
        VStack(spacing: 12) {
            Text(L10n.Localizable.Meetings.List.loadError)
                .font(for: .body1)
                .foregroundStyle(ColorTheme.Backgrounds.onSurface.color)
                .multilineTextAlignment(.center)
            Button(L10n.Localizable.WireMeetings.retry) {
                Task { await viewModel.loadInitialData() }
            }
            .wireButtonStyle(.tertiary)
            .accessibilityIdentifier(Locators.WireMeetings.MeetingsPage.loadRetryButton)
        }
        .padding()
    }

    private func meetingsList(groups: GroupedMeetings) -> some View {
        List {
            if viewModel.hasLoadError {
                loadError
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if viewModel.isLoading, !viewModel.hasMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .accessibilityLabel(Strings.title)
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingsPage.loadProgress)
            }

            GroupedSections(
                groups: groups,
                currentDate: viewModel.currentDate,
                formatDay: viewModel.formatDay(_:),
                formatTime: viewModel.formatTime(for:),
                isAttending: viewModel.isAttending(_:),
                isHappeningNow: viewModel.isHappeningNow(_:),
                hasEnded: viewModel.hasEnded(_:),
                isOrganizer: viewModel.isOrganizer(_:),
                onEdit: {
                    guard canManageMeetings else { return }
                    viewModel.refreshCurrentDate()
                    guard !viewModel.hasEnded($0) else { return }
                    onEditMeeting($0.meeting)
                },
                onDelete: {
                    guard canManageMeetings else { return }
                    viewModel.meetingToDelete = $0
                },
                onJoin: {
                    viewModel.refreshCurrentDate()
                    guard viewModel.isWithinListWindow($0) else { return }
                    onJoinMeeting($0)
                },
                onMeetingLink: onMeetingLink
            )

            if viewModel.hasMore {
                HStack {
                    Spacer()
                    ProgressView()
                        .accessibilityIdentifier(Locators.WireMeetings.MeetingsPage.paginationProgress)
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .task(id: groups.isEmpty ? viewModel.loadedOccurrences.count : nil) {
                    await viewModel.loadMoreIfNeeded()
                }
            }
        }
        .listStyle(.grouped)
        .accessibilityIdentifier(Locators.WireMeetings.MeetingsPage.list)
        .scrollContentBackground(.hidden)
        .background(ColorTheme.Backgrounds.surface.color)
        .refreshable {
            // Let SwiftUI present the refresh control before a fast reload completes.
            await Task.yield()
            await viewModel.loadInitialData()
        }
        .alert(
            viewModel.deleteConfirmationTitle,
            isPresented: $viewModel.isDeleteConfirmationPresented
        ) {
            Button(Strings.Delete.Alert.Delete.button, role: .destructive) {
                guard canManageMeetings else { return }
                viewModel.confirmDelete()
            }
            .disabled(viewModel.isDeleting)
            Button(Strings.Delete.Alert.Cancel.button, role: .cancel) {}
        } message: {
            Text(viewModel.deleteConfirmationMessage)
        }
    }

}

@ViewBuilder
@MainActor
private func SectionTitle(_ text: String) -> some View {
    Text(text)
        .font(for: .body2)
        .foregroundStyle(ColorTheme.Backgrounds.onSurface.color)
        .textCase(nil)
}

private struct GroupedSections: View {
    let groups: [(day: Date, meetings: [MeetingOccurrence])]
    let currentDate: Date
    let formatDay: (Date) -> String
    let formatTime: (MeetingOccurrence) -> String
    let isAttending: (MeetingOccurrence) -> Bool
    let isHappeningNow: (MeetingOccurrence) -> Bool
    let hasEnded: (MeetingOccurrence) -> Bool
    let isOrganizer: (Meeting) -> Bool
    let onEdit: (MeetingOccurrence) -> Void
    let onDelete: (Meeting) -> Void
    let onJoin: (MeetingOccurrence) -> Void
    let onMeetingLink: ((Meeting) -> Void)?

    @Environment(\.wireAccentColor) private var wireAccentColor

    var body: some View {
        ForEach(groups, id: \.day) { dayGroup in
            Section {
                ForEach(dayGroup.meetings, id: \.id) { occurrence in
                    let isLive = isHappeningNow(occurrence)

                    MeetingRow(
                        occurrence: occurrence,
                        formatTime: formatTime,
                        isOrganizer: isOrganizer(occurrence.meeting),
                        isAttending: isAttending(occurrence),
                        isLive: isLive,
                        hasEnded: hasEnded(occurrence),
                        isToday: Calendar.autoupdatingCurrent.isDate(occurrence.start, inSameDayAs: currentDate),
                        onEdit: { onEdit(occurrence) },
                        onDelete: { onDelete(occurrence.meeting) },
                        onJoin: { onJoin(occurrence) },
                        onMeetingLink: onMeetingLink.map { action in { action(occurrence.meeting) } }
                    )
                    .listRowBackground(
                        isLive ? Color(wireAccentColor.secondaryUIColor) : Color.clear
                    )
                }
            } header: {
                SectionTitle(formatDay(dayGroup.day))
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingsPage.dayHeader)
            }
        }
    }
}

#Preview("empty") {
    MeetingsView(
        viewModel: MeetingsViewModel(
            currentDateProvider: .system,
            formatter: MeetingsFormatter(),
            upcomingMeetingsUseCase: PreviewFetchUpcomingMeetingsUseCase(),
            observeMeetingChangesUseCase: PreviewObserveMeetingChangesUseCase(),
            deleteMeetingUseCase: PreviewDeleteMeetingUseCase(),
            selfUserID: previewSelfUserID
        )
    )
}

#Preview("non-empty") {
    MeetingsView(
        viewModel: MeetingsViewModel(
            currentDateProvider: .system,
            formatter: MeetingsFormatter(),
            upcomingMeetingsUseCase: PreviewFetchUpcomingMeetingsUseCase(meetings: previewMeetings()),
            observeMeetingChangesUseCase: PreviewObserveMeetingChangesUseCase(),
            deleteMeetingUseCase: PreviewDeleteMeetingUseCase(),
            selfUserID: previewSelfUserID
        )
    )
}

private struct PreviewFetchUpcomingMeetingsUseCase: FetchUpcomingMeetingsUseCaseProtocol {

    var meetings = [Meeting]()

    func invoke(pageSize: Int, offset: Int) async throws -> PaginatedMeetings {
        .init(meetings: meetings, hasMore: false, nextOffset: 0)
    }

}

private struct PreviewObserveMeetingChangesUseCase: ObserveMeetingChangesUseCaseProtocol {

    func invoke() -> AsyncStream<Void> {
        AsyncStream { $0.finish() }
    }

}

private struct PreviewDeleteMeetingUseCase: DeleteMeetingUseCaseProtocol {

    func invoke(meeting: Meeting) async throws {}

}

private let previewSelfUserID = UUID()

private func previewMeetings() -> [Meeting] {
    let calendar = Calendar.current
    let now = Date()

    func day(_ offset: Int, hour: Int, minute: Int = 0) -> Date {
        calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        )!
    }

    func member(_ name: String) -> MeetingMember {
        let initials = name
            .split(separator: " ")
            .compactMap(\.first)
            .prefix(2)
            .map(String.init)
            .joined()
        let colors = WireAccentColor.allCases
        let accentColor = colors[abs(name.hashValue) % colors.count]
        return MeetingMember(
            qualifiedID: QualifiedID(id: UUID(), domain: ""),
            name: name,
            handle: name.lowercased().replacingOccurrences(of: " ", with: ""),
            isSelfUser: false,
            initials: initials.uppercased(),
            accentColor: accentColor,
            avatarImageData: nil
        )
    }

    func meeting(_ title: String, start: Date, end: Date, members: [MeetingMember] = []) -> Meeting {
        Meeting(
            id: QualifiedID(id: UUID(), domain: ""),
            title: title,
            start: start,
            end: end,
            recurrence: nil,
            conversation: MeetingConversation(participants: Set(members)),
            conversationID: QualifiedID(id: UUID(), domain: ""),
            creatorID: QualifiedID(id: previewSelfUserID, domain: "")
        )
    }

    return [
        // TODAY — two meetings at the same time to exercise time grouping
        meeting(
            "Standup",
            start: day(0, hour: 7),
            end: day(0, hour: 7, minute: 30)
        ),
        meeting(
            "iOS team update",
            start: day(0, hour: 7),
            end: day(0, hour: 7, minute: 20),
            members: [member("Alice Smith")]
        ),
        meeting(
            "Candidate interview",
            start: day(0, hour: 16),
            end: day(0, hour: 16, minute: 45),
            members: [member("Bob Jones")]
        ),
        meeting(
            "Design review",
            start: day(0, hour: 17),
            end: day(0, hour: 18),
            members: [member("Carla Diaz")]
        ),

        // TOMORROW
        meeting(
            "Sprint planning",
            start: day(1, hour: 7),
            end: day(1, hour: 8),
            members: [member("Dan Ford")]
        ),
        meeting(
            "Daily sync",
            start: day(1, hour: 7),
            end: day(1, hour: 7, minute: 20),
            members: [member("Eve North"), member("Finn Ray")]
        ),
        meeting(
            "Architecture Forum",
            start: day(1, hour: 13),
            end: day(1, hour: 14),
            members: [member("Grace Kim"), member("Hugo Vela"), member("Ivan Cole")]
        ),

        // NEXT WEEK — many members to exercise the "+N" overflow
        meeting(
            "Sprint Review (all teams)",
            start: day(7, hour: 16),
            end: day(7, hour: 16, minute: 30),
            members: [
                member("Alice Smith"), member("Bob Jones"), member("Carla Diaz"),
                member("Dan Ford"), member("Eve North"), member("Finn Ray"),
                member("Grace Kim")
            ]
        )
    ]
}
