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

package import SwiftUI

import WireCallingDomain
import WireDesign
import WireLocators

package extension EnvironmentValues {
    @Entry var canManageMeetings: Bool = true
}

package struct AllMeetingsView: View {
    private typealias Strings = L10n.Localizable.WireMeetings.List.Actions

    @State private var viewModel: AllMeetingsViewModel
    @Environment(\.canManageMeetings) private var canManageMeetings

    package init(viewModel: AllMeetingsViewModel) {
        self.viewModel = viewModel
    }

    package var body: some View {
        let onMeetingLink: ((Meeting) -> Void)? = canManageMeetings && viewModel.canManageMeetingLinks
            ? { viewModel.meetingLinkTapped($0) } : nil

        MeetingsView(
            viewModel: viewModel.meetingsViewModel,
            onEditMeeting: { viewModel.editMeetingTapped($0) },
            onJoinMeeting: { occurrence in
                Task { await viewModel.joinMeetingTapped(occurrence) }
            },
            onMeetingLink: onMeetingLink
        )
        .navigationTitle(L10n.Localizable.WireMeetings.List.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canManageMeetings {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            viewModel.createInstantMeetingTapped()
                        } label: {
                            Label(Strings.meetNow, systemImage: "chevron.forward")
                        }

                        Button {
                            viewModel.scheduleMeetingTapped()
                        } label: {
                            Label(Strings.scheduleMeeting, systemImage: "chevron.forward")
                        }
                    } label: {
                        Image(.videoCall)
                            .renderingMode(.template)
                    }
                    .disabled(viewModel.createdMeetingLink != nil)
                    .accessibilityIdentifier(Locators.WireMeetings.MeetingsPage.scheduleButton)
                    .accessibilityLabel(Text(L10n.Accessibility.WireMeetings.VideoButton.description))
                }
            }
        }
        .toolbarBackground(ColorTheme.Backgrounds.surface.color, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(item: $viewModel.presentedFormMode) { mode in
            MeetingFormView(viewModel: viewModel.makeMeetingFormViewModel(mode: mode))
        }
        .sheet(isPresented: Binding(
            get: { canManageMeetings && viewModel.canManageMeetingLinks && viewModel.createdMeetingLink != nil },
            set: { if !$0 { viewModel.createdMeetingLink = nil } }
        )) {
            if let link = viewModel.createdMeetingLink {
                MeetingCreationConfirmationView(
                    link: link,
                    hasEmailInvitees: viewModel.createdMeetingHasEmailInvitees,
                    canManageMeetingLinks: { viewModel.canManageMeetingLinks },
                    onClose: { viewModel.createdMeetingLink = nil }
                )
            }
        }
        .sheet(item: $viewModel.presentedLink) { linkViewModel in
            MeetingLinkView(viewModel: linkViewModel)
        }
        .onChange(of: viewModel.canManageMeetingLinks) { _, isEnabled in
            guard !isEnabled else { return }
            viewModel.presentedLink = nil
            viewModel.createdMeetingLink = nil
        }
        .onChange(of: canManageMeetings) {
            viewModel.presentedFormMode = nil
            viewModel.presentedLink = nil
            viewModel.createdMeetingLink = nil
        }
        .alert(
            L10n.Localizable.WireMeetings.List.Join.Error.Alert.title,
            isPresented: $viewModel.hasJoinError
        ) {
            Button(L10n.Localizable.WireMeetings.List.Join.Error.Alert.ok, role: .cancel) {}
        }
    }
}
