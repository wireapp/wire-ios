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
import UIKit
import WireCallingDomain
import WireCallingDomainSupport
import WireDesign
import WireFoundation
import WireLocators

struct MeetingFormView: View {
    private typealias Strings = L10n.Localizable.WireMeetings.Schedule
    private static let timePickerMinuteInterval = 15
    @State private var formatter = MeetingsFormatter()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.wireAccentColor) private var wireAccentColor
    @State private(set) var viewModel: MeetingFormViewModel
    @State private var expandedField: ExpandedField?
    @State private var isPresentingMemberSelection = false
    @FocusState private var isTitleFieldFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                titleSection
                if viewModel.mode != .instant {
                    scheduleSection
                }
                participantsSection
                if viewModel.canSetPassword {
                    passwordSection
                }
                if viewModel.canChangeMeetingLink {
                    Section {
                        Button(L10n.Localizable.WireMeetings.Link.title, action: viewModel.meetingLinkTapped)
                            .accessibilityIdentifier(Locators.WireMeetings.MeetingRow.meetingLink)
                            .disabled(viewModel.isLoading)
                    }
                }
            }
            .listSectionSpacing(.compact)
            .onAppear {
                // When editing, the title is already filled in, so there is
                // no need to bring up the keyboard right away.
                if !viewModel.mode.isEdit {
                    isTitleFieldFocused = true
                }
            }
            .task { await viewModel.loadInvitedEmails() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                formatter = MeetingsFormatter()
            }
            .scrollContentBackground(.hidden)
            .background(ColorTheme.Backgrounds.background.color)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(Strings.Cancel.button) {
                        dismiss()
                    }
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.cancel)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if viewModel.isLoading {
                        ProgressView()
                            .accessibilityLabel(actionButtonLabel)
                            .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.loading)
                    } else {
                        Button(actionButtonLabel) {
                            Task { await viewModel.submit() }
                        }
                        .disabled(!viewModel.isNextButtonEnabled)
                        .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.save)
                    }
                }
            }
            .toolbarBackground(ColorTheme.Backgrounds.background.color, for: .navigationBar)
            .sheet(isPresented: $isPresentingMemberSelection) {
                MemberSelectionView(viewModel: viewModel.makeMemberSelectionViewModel())
            }
            .sheet(item: $viewModel.presentedLink) { model in
                MeetingLinkView(viewModel: model)
            }
            .onChange(of: viewModel.canManageMeetingLinks) { _, isEnabled in
                if !isEnabled {
                    viewModel.clearMeetingLinkState()
                }
            }
            .alert(viewModel.errorTitle, isPresented: $viewModel.hasError) {
                Button(Strings.Error.Alert.ok) {
                    viewModel.acknowledgeError { dismiss() }
                }
                .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.errorDismiss)
            } message: {
                Text(MeetingParticipantErrorFormatter.attributed(viewModel.errorMessage))
            }
            .alert(
                viewModel.mode.isEdit ? Strings.ParticipantsNotAdded.title : Strings.ParticipantsNotAdded.createdTitle,
                isPresented: $viewModel.hasParticipantsNotAddedAlert
            ) {
                Button(Strings.Error.Alert.ok, action: viewModel.acknowledgeParticipantsNotAdded)
            } message: {
                Text(MeetingParticipantErrorFormatter.attributed(viewModel.participantsNotAddedMessage))
            }
            .alert(
                Strings.Error.ExpiredStartDate.title,
                isPresented: $viewModel.hasExpiredStartDateError
            ) {
                Button(Strings.Error.Alert.ok) {
                    expandedField = .startDate
                }
            } message: {
                Text(Strings.Error.ExpiredStartDate.message)
            }
            .alert(
                Strings.Error.ConversationName.title,
                isPresented: $viewModel.hasConversationNameUpdateError
            ) {
                Button(Strings.Error.ConversationName.retry) {
                    Task { await viewModel.retryConversationNameUpdate() }
                }
                Button(Strings.Error.Alert.ok, role: .cancel) { dismiss() }
            } message: {
                Text(MeetingParticipantErrorFormatter.attributed(viewModel.conversationNameErrorMessage))
            }
        }
    }

    private var navigationTitle: String {
        switch viewModel.mode {
        case .instant:
            Strings.Now.title
        case .scheduled:
            Strings.Future.title
        case .edit:
            Strings.Edit.title
        }
    }

    private var actionButtonLabel: String {
        switch viewModel.mode {
        case .instant:
            Strings.Start.button
        case .scheduled:
            Strings.Schedule.button
        case .edit:
            Strings.Save.button
        }
    }

    private var titleSection: some View {
        Section {
            HStack {
                TextField(Strings.SetupTitle.placeholder, text: $viewModel.meetingTitle)
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.title)
                    .focused($isTitleFieldFocused)
                    .onChange(of: viewModel.meetingTitle) { oldValue, newValue in
                        if newValue.count > MeetingFormViewModel.maximumConversationNameLength,
                           newValue.count > oldValue.count {
                            viewModel.meetingTitle = oldValue
                        }
                    }
                if !viewModel.meetingTitle.isEmpty {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(.lightGray))
                        .onTapGesture {
                            viewModel.clearTitle()
                        }
                        .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.clearTitle)
                }
            }
        } header: {
            Text(Strings.SetupTitle.header)
        } footer: {
            if viewModel.isMeetingTitleTooLong {
                Text(Strings.SetupTitle.Error.tooLong)
                    .foregroundStyle(ColorTheme.Base.error.color)
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.titleError)
            }
        }
        .textCase(nil)
    }

    private var scheduleSection: some View {
        Section {
            dateTimeRow(
                label: Strings.Time.starts,
                date: $viewModel.startDate,
                pickerDate: $viewModel.startDatePickerSelection,
                range: viewModel.startDateRange,
                maximumDate: nil,
                dateField: .startDate,
                timeField: .startTime
            )
            dateTimeRow(
                label: Strings.Time.ends,
                date: $viewModel.endDate,
                range: viewModel.endDateRange.lowerBound...,
                maximumDate: viewModel.endDateRange.upperBound,
                dateField: .endDate,
                timeField: .endTime
            )
            Picker(Strings.Time.repeats, selection: $viewModel.repeatOption) {
                ForEach(viewModel.availableRepeatOptions, id: \.self) { option in
                    Text(option.title)
                        .tag(option)
                        .accessibilityIdentifier(option.locator.rawValue)
                }
            }
            .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.repeatOption)
        }
    }

    private var passwordSection: some View {
        MeetingPasswordSection(
            password: $viewModel.password,
            confirmPassword: $viewModel.confirmPassword,
            isPasswordValid: viewModel.isPasswordValid,
            passwordsMatch: viewModel.passwordsMatch,
            isDisabled: viewModel.isLoading,
            generatePassword: viewModel.generatePassword,
            copyPassword: { viewModel.copyPassword() }
        )
    }

    private var participantsSection: some View {
        Section {
            Button {
                isPresentingMemberSelection = true
            } label: {
                HStack {
                    if viewModel.selectedParticipantCount == 0 {
                        Text(Strings.SetupParticipants.placeholder)
                            .foregroundStyle(Color(.placeholderText))
                        Spacer()
                    } else {
                        Text(viewModel.selectedMembersSummary)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        Text("\(viewModel.selectedParticipantCount)")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.participants)
            .accessibilityValue(String(viewModel.selectedParticipantCount))
            .disabled(viewModel.isLoading || viewModel.needsInvitedEmails)
        } header: {
            Text(Strings.SetupParticipants.header)
        } footer: {
            if viewModel.isLoadingInvitedEmails {
                ProgressView()
                    .accessibilityLabel(Strings.SetupParticipants.header)
            } else if viewModel.hasEmailLoadError {
                VStack(alignment: .leading) {
                    Text(Strings.Email.loadFailed)
                        .foregroundStyle(ColorTheme.Base.error.color)
                    Button(Strings.Members.Retry.button) {
                        Task { await viewModel.loadInvitedEmails() }
                    }
                    .accessibilityIdentifier("meetingEmailsRetry")
                }
            }
        }
        .textCase(nil)
    }

    // MARK: - Date/time row helpers

    @ViewBuilder
    private func dateTimeRow(
        label: String,
        date: Binding<Date>,
        pickerDate: Binding<Date>? = nil,
        range: PartialRangeFrom<Date>,
        maximumDate: Date?,
        dateField: ExpandedField,
        timeField: ExpandedField
    ) -> some View {
        let isDateFieldEnabled = dateField != .endDate

        HStack {
            Text(label)
            Spacer()
            pill(
                text: formatter.date(date.wrappedValue),
                isSelected: expandedField == dateField,
                identifier: dateField.accessibilityIdentifier
            ) {
                toggleExpansion(dateField)
            }
            // Acceptance: the end date is visible but not editable, and VoiceOver ignores this disabled control.
            .disabled(!isDateFieldEnabled)
            .accessibilityHidden(!isDateFieldEnabled)
            pill(
                text: formatter.time(date.wrappedValue),
                isSelected: expandedField == timeField,
                identifier: timeField.accessibilityIdentifier,
                value: formatter.date(date.wrappedValue)
            ) {
                toggleExpansion(timeField)
            }
        }

        if expandedField == dateField {
            DatePicker("", selection: pickerDate ?? date, in: range, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.datePicker)
        }
        if expandedField == timeField {
            timePicker(date: pickerDate ?? date, range: range, maximumDate: maximumDate)
        }
    }

    @ViewBuilder
    private func timePicker(date: Binding<Date>, range: PartialRangeFrom<Date>, maximumDate: Date?) -> some View {
        MinuteIntervalTimePicker(
            selection: date,
            range: range,
            maximumDate: maximumDate,
            minuteInterval: Self.timePickerMinuteInterval
        )
        .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.timePicker)
        .id(Calendar.current.isDate(date.wrappedValue, equalTo: range.lowerBound, toGranularity: .hour))
    }

    private func pill(
        text: String,
        isSelected: Bool,
        identifier: String,
        value: String = "",
        action: @escaping () -> Void
    ) -> some View {
        let accentColor = ColorTheme.Base.primary(wireAccentColor).color

        return Button(action: action) {
            Text(text)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? accentColor.opacity(0.15) : Color.secondary.opacity(0.15))
                )
                .foregroundStyle(isSelected ? accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(value)
    }

    private func toggleExpansion(_ field: ExpandedField) {
        withAnimation { expandedField = expandedField == field ? nil : field }
    }

    private enum ExpandedField: Hashable {
        case startDate
        case startTime
        case endDate
        case endTime

        var accessibilityIdentifier: String {
            switch self {
            case .startDate: Locators.WireMeetings.MeetingForm.startDate.rawValue
            case .startTime: Locators.WireMeetings.MeetingForm.startTime.rawValue
            case .endDate: Locators.WireMeetings.MeetingForm.endDate.rawValue
            case .endTime: Locators.WireMeetings.MeetingForm.endTime.rawValue
            }
        }
    }
}

private struct MinuteIntervalTimePicker: UIViewRepresentable {

    @Binding var selection: Date
    let range: PartialRangeFrom<Date>
    let maximumDate: Date?
    let minuteInterval: Int

    func makeUIView(context: Context) -> UIDatePicker {
        let datePicker = UIDatePicker()
        datePicker.datePickerMode = .time
        datePicker.preferredDatePickerStyle = .wheels
        // Keep 24-hour wheels even when the device uses a 12-hour clock.
        datePicker.locale = Locale(identifier: "en_US_POSIX@hours=h23")
        datePicker.minuteInterval = minuteInterval
        datePicker.minimumDate = range.lowerBound
        datePicker.maximumDate = maximumDate
        datePicker.date = selection
        datePicker.addTarget(
            context.coordinator,
            action: #selector(Coordinator.valueChanged(_:)),
            for: .valueChanged
        )
        return datePicker
    }

    func updateUIView(_ datePicker: UIDatePicker, context: Context) {
        datePicker.minuteInterval = minuteInterval
        datePicker.minimumDate = range.lowerBound
        datePicker.maximumDate = maximumDate

        if abs(datePicker.date.timeIntervalSince(selection)) > 0.5 {
            datePicker.date = selection
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    final class Coordinator: NSObject {

        private let selection: Binding<Date>

        init(selection: Binding<Date>) {
            self.selection = selection
        }

        @MainActor
        @objc
        func valueChanged(_ datePicker: UIDatePicker) {
            selection.wrappedValue = datePicker.date
        }
    }
}

private extension MeetingRepeatOption {

    var locator: Locators.WireMeetings.MeetingForm.RepeatOption {
        switch self {
        case .never: .never
        case .daily: .daily
        case .weekly: .weekly
        case .everyTwoWeeks: .everyTwoWeeks
        case .everyFourWeeks: .everyFourWeeks
        case .monthly: .monthly
        case .yearly: .yearly
        }
    }

    typealias Strings = L10n.Localizable.WireMeetings.Schedule.Time

    var title: String {
        switch self {
        case .never:
            Strings.never
        case .daily:
            Strings.daily
        case .weekly:
            Strings.weekly
        case .everyTwoWeeks:
            Strings.everyTwoWeeks
        case .everyFourWeeks:
            Strings.everyFourWeeks
        case .monthly:
            Strings.monthly
        case .yearly:
            Strings.yearly
        }
    }
}

// MARK: - Preview

#Preview("Now mode") {
    MeetingFormView(
        viewModel: MeetingFormViewModel(
            mode: .instant,
            searchMembersUseCase: MockSearchMembersUseCase(),
            createMeetingUseCase: CreateMeetingUseCaseProtocolMock(),
            updateMeetingUseCase: UpdateMeetingUseCaseProtocolMock(),
            currentDateProvider: .system,
            isMeetingsPremiumEnabled: { false }
        )
    )
}

#Preview("Scheduled mode") {
    MeetingFormView(
        viewModel: MeetingFormViewModel(
            mode: .scheduled,
            searchMembersUseCase: MockSearchMembersUseCase(),
            createMeetingUseCase: CreateMeetingUseCaseProtocolMock(),
            updateMeetingUseCase: UpdateMeetingUseCaseProtocolMock(),
            currentDateProvider: .system,
            isMeetingsPremiumEnabled: { false }
        )
    )
}

#Preview("Scheduled mode with selected members") {
    let viewModel = MeetingFormViewModel(
        mode: .scheduled,
        searchMembersUseCase: MockSearchMembersUseCase(),
        createMeetingUseCase: CreateMeetingUseCaseProtocolMock(),
        updateMeetingUseCase: UpdateMeetingUseCaseProtocolMock(),
        currentDateProvider: .system,
        isMeetingsPremiumEnabled: { false }
    )
    viewModel.selectedMembers = Array([MeetingMember].mock.shuffled().prefix(3))
    return MeetingFormView(viewModel: viewModel)
}

#Preview("Edit mode") {
    MeetingFormView(
        viewModel: MeetingFormViewModel(
            mode: .edit(
                Meeting(
                    id: QualifiedID(id: UUID(), domain: ""),
                    title: "Design review",
                    start: Date().addingTimeInterval(.oneHour),
                    end: Date().addingTimeInterval(2 * TimeInterval.oneHour),
                    recurrence: MeetingRecurrence(frequency: .weekly, interval: 1),
                    conversation: MeetingConversation(
                        participants: Set([MeetingMember].mock.prefix(3))
                    ),
                    conversationID: QualifiedID(id: UUID(), domain: ""),
                    creatorID: QualifiedID(id: UUID(), domain: "")
                )
            ),
            searchMembersUseCase: MockSearchMembersUseCase(),
            createMeetingUseCase: CreateMeetingUseCaseProtocolMock(),
            updateMeetingUseCase: UpdateMeetingUseCaseProtocolMock(),
            currentDateProvider: .system,
            isMeetingsPremiumEnabled: { false }
        )
    )
}

// MARK: - Mock

private struct MockSearchMembersUseCase: SearchMembersUseCaseProtocol {

    let members: [MeetingMember] = .mock

    func invoke(query: String) async throws -> [MeetingMember] {
        guard !query.isEmpty else { return members }
        return members.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    func searchGroups(query: String) async throws -> [MeetingGroup] { [] }

    func members(in groupID: QualifiedID) async throws -> [MeetingMember] { [] }
}

private extension [MeetingMember] {
    static var mock: Self {
        [
            .init(name: "Martin Koch-Johansen", handle: "username"),
            .init(name: "Olga Heaney", handle: "username"),
            .init(name: "Margarete Springer", handle: "username"),
            .init(name: "Lorenzo Schmeler", handle: ""),
            .init(name: "Jaqueline Olaho", handle: ""),
            .init(name: "Katie Armstrong", handle: "username"),
            .init(name: "Zachary Ratke", handle: "username"),
            .init(name: "Marco Weissnat", handle: "username"),
            .init(name: "Deborah Schoen", handle: "username")
        ]
    }
}

private extension MeetingMember {

    init(
        name: String,
        handle: String
    ) {
        self.init(
            qualifiedID: QualifiedID(id: UUID(), domain: ""),
            name: name,
            handle: handle,
            isSelfUser: false,
            initials: "",
            accentColor: .default,
            avatarImageData: nil
        )
    }
}

struct MeetingPasswordSection: View {
    private typealias Strings = L10n.Localizable.WireMeetings.Schedule

    @Environment(\.isClipboardEnabled) private var isClipboardEnabled
    @Binding var password: String
    @Binding var confirmPassword: String
    let isPasswordValid: Bool
    let passwordsMatch: Bool
    let isDisabled: Bool
    let generatePassword: () -> Void
    let copyPassword: () -> Void

    @State private var isPasswordVisible = false
    @State private var isPasswordCopied = false
    @ScaledMetric private var passwordFieldHeight: CGFloat = 44

    var body: some View {
        Section {
            passwordField(
                $password,
                placeholder: Strings.Password.placeholder,
                isValid: isPasswordValid,
                locator: .password
            )
            passwordField(
                $confirmPassword,
                placeholder: Strings.Password.confirm,
                isValid: confirmPassword.isEmpty || passwordsMatch,
                locator: .confirmPassword
            )
            Button(Strings.Password.generate, action: generatePassword)
                .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.generatePassword)
            Button(isPasswordCopied ? Strings.Password.copied : Strings.Password.copy) {
                copyPassword()
                isPasswordCopied = true
            }
            .disabled(password.isEmpty || !isClipboardEnabled || !isPasswordValid)
            .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.copyPassword)
            .task(id: isPasswordCopied) {
                guard isPasswordCopied else { return }
                do {
                    try await Task.sleep(for: .seconds(3))
                    isPasswordCopied = false
                } catch {}
            }
            .onChange(of: Array(password.unicodeScalars)) {
                isPasswordCopied = false
            }
        } header: {
            VStack(alignment: .leading) {
                Text(Strings.Password.title)
                Text(Strings.Password.reminder)
                    .fontWeight(.semibold)
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.passwordReminder)
            }
        } footer: {
            VStack(alignment: .leading) {
                if !confirmPassword.isEmpty, !passwordsMatch {
                    Text(Strings.Password.mismatch)
                        .foregroundStyle(ColorTheme.Base.error.color)
                }
                Text(Strings.Password.requirements(MeetingFormViewModel.minimumPasswordLength))
                    .foregroundStyle(isPasswordValid ? ColorTheme.Base.secondaryText.color : ColorTheme.Base
                        .error.color)
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingForm.passwordRequirements)
            }
        }
        .disabled(isDisabled)
        .textCase(nil)
    }

    private func passwordField(
        _ text: Binding<String>,
        placeholder: String,
        isValid: Bool,
        locator: Locators.WireMeetings.MeetingForm
    ) -> some View {
        HStack {
            ContextMenuControllableTextField(
                text: text,
                placeholder: placeholder,
                isSecureTextEntry: !isPasswordVisible,
                isContextMenuAllowed: isClipboardEnabled,
                textContentType: .newPassword,
                textColor: UIColor(isValid ? ColorTheme.Backgrounds.onSurface.color : ColorTheme.Base.error.color)
            )
            .id(isPasswordVisible)
            .frame(height: passwordFieldHeight)
            .accessibilityLabel(locator == .password ? Strings.Password.title : placeholder)
            .accessibilityHint(locator == .password ?
                Strings.Password.requirements(MeetingFormViewModel.minimumPasswordLength) : "")
            .accessibilityIdentifier(locator)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(ColorTheme.Base.secondaryText.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(locator == .password ? Strings.Password.clear : Strings.Password.clearConfirmation)
                .accessibilityIdentifier(locator == .password ? Locators.WireMeetings.MeetingForm.clearPassword :
                    Locators.WireMeetings.MeetingForm.clearConfirmPassword)
            }
            Button {
                isPasswordVisible.toggle()
            } label: {
                Label(
                    isPasswordVisible ? Strings.Password.hide : Strings.Password.show,
                    systemImage: isPasswordVisible ? "eye.slash" : "eye"
                )
                .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier(locator == .password ? Locators.WireMeetings.MeetingForm.passwordVisibility :
                Locators.WireMeetings.MeetingForm.confirmPasswordVisibility)
        }
    }

}
