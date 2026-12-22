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
import GenericMessageProtocol

public extension ZMConversation {

    internal func sortedUsers(_ users: Set<ZMUser>) -> [ZMUser] {
        let nameDescriptor = NSSortDescriptor(key: "normalizedName", ascending: true)
        let sortedUser = (users as NSSet?)?.sortedArray(using: [nameDescriptor]) as? [ZMUser]

        return sortedUser ?? []
    }

    @objc var sortedActiveParticipants: [ZMUser] {
        sortedUsers(localParticipants)
    }

    /// Whether the roles defined for this conversation should be re-downloaded
    @NSManaged var needsToDownloadRoles: Bool

    @objc var isSelfAnActiveMember: Bool {
        participantRoles.contains(where: { role -> Bool in
            role.user?.isSelfUser == true
        })
    }

    // MARK: - keyPathsForValuesAffecting

    internal static var participantRolesKeys: [String] {
        [#keyPath(ZMConversation.participantRoles)]
    }

    @objc
    class func keyPathsForValuesAffectingActiveParticipants() -> Set<String> {
        Set(participantRolesKeys)
    }

    @objc
    class func keyPathsForValuesAffectingLocalParticipants() -> Set<String> {
        Set(participantRolesKeys)
    }

    @objc
    class func keyPathsForValuesAffectingLocalParticipantRoles() -> Set<String> {
        Set(participantRolesKeys + [#keyPath(ZMConversation.participantRoles.role)])
    }

    @objc
    class func keyPathsForValuesAffectingDisplayName() -> Set<String> {
        .init([
            ZMConversationConversationTypeKey,
            "participantRoles.user.name",
            #keyPath(ZMConversation.oneOnOneUser.name),
            #keyPath(ZMConversation.oneOnOneUser.availability),
            ZMConversationUserDefinedNameKey
        ] + ZMConversation.participantRolesKeys)
    }

    @objc
    class func keyPathsForValuesAffectingLocalParticipantsExcludingSelf() -> Set<String> {
        Set(ZMConversation.participantRolesKeys)
    }

    // MARK: - Participants methods

    /// Participants that are in the conversation, according to the local state,
    /// even if that state is not yet synchronized with the backend
    @objc var localParticipantRoles: Set<ParticipantRole> {
        participantRoles
    }

    /// Participants that are in the conversation, according to the local state
    /// even if that state is not yet synchronized with the backend
    @objc var localParticipants: Set<ZMUser> {
        Set(localParticipantRoles.compactMap(\.user))
    }

    /// Participants that are in the conversation, according to the local state
    /// even if that state is not yet synchronized with the backend

    @objc var localParticipantsExcludingSelf: Set<ZMUser> {
        localParticipants.filter { !$0.isSelfUser }
    }

    // MARK: - Participant operations

    /// Add participants to the conversation. The method will decide on its own whether
    /// this operation need to be synchronized to the backend or not based on the current context.
    /// If the operation is executed from the UI context, then the operation will be synchronized.
    /// If the operation is executed from the sync context, then the operation will not be synchronized.
    ///
    /// The method will handle the case when the participant is already there, so it's safe to call
    /// it multiple time for the same user. It will update the role if the user is already there with
    /// a different role.
    ///
    /// The method will also check if the addition of the users will change the verification status, the archive
    /// status, etc.
    @objc
    func addParticipantAndUpdateConversationState(user: ZMUser, role: Role? = nil) {
        addParticipantsAndUpdateConversationState(usersAndRoles: [(user, role)])
    }

    /// Add participants to the conversation. The method will decide on its own whether
    /// this operation need to be synchronized to the backend or not based on the current context.
    /// If the operation is executed from the UI context, then the operation will be synchronized.
    /// If the operation is executed from the sync context, then the operation will not be synchronized.
    ///
    /// The method will handle the case when the participant is already there, so it's safe to call
    /// it multiple time for the same user. It will update the role if the user is already there with
    /// a different role.
    ///
    /// The method will also check if the addition of the users will change the verification status, the archive
    /// status, etc.
    @objc
    func addParticipantsAndUpdateConversationState(users: Set<ZMUser>, role: Role? = nil) {
        addParticipantsAndUpdateConversationState(usersAndRoles: users.map { ($0, role) })
    }

<<<<<<< HEAD
    func applyMemberJoin(usersAndRoles: [(user: ZMUser, role: Role?)]) {
        addParticipantsAndUpdateConversationState(usersAndRoles: usersAndRoles)

        guard supportsRejoinRecovery, usersAndRoles.contains(where: \.user.isSelfUser) else { return }
        selfJoinRevision &+= 1
        if isDeletedRemotely {
            needsToBeUpdatedFromBackend = true
        }
=======
    /// Adds the participants of a member join. A group that was removed locally is shown again if the self user joins.
    func applyMemberJoin(usersAndRoles: [(user: ZMUser, role: Role?)]) {
        addParticipantsAndUpdateConversationState(usersAndRoles: usersAndRoles)

        guard
            isDeletedRemotely,
            conversationType == .group,
            !isMeeting,
            usersAndRoles.contains(where: \.user.isSelfUser)
        else { return }

        // The refresh hides the conversation again in case it no longer exists on the backend.
        isDeletedRemotely = false
        needsToBeUpdatedFromBackend = true
>>>>>>> 2bc4d5edf5 (fix: allow removing groups that no longer exist on the backend - WPB-30035 (#5710))
    }

    /// Add participants to the conversation. The method will decide on its own whether
    /// this operation need to be synchronized to the backend or not based on the current context.
    /// If the operation is executed from the UI context, then the operation will be synchronized.
    /// If the operation is executed from the sync context, then the operation will not be synchronized.
    ///
    /// The method will handle the case when the participant is already there, so it's safe to call
    /// it multiple time for the same user. It will update the role if the user is already there with
    /// a different role.
    ///
    /// The method will also check if the addition of the users will change the verification status, the archive
    /// status, etc.
    func addParticipantsAndUpdateConversationState(usersAndRoles: [(ZMUser, Role?)]) {

        // Is this a new conversation, or an existing one that is being updated?
        let doesExistsOnBackend = remoteIdentifier != nil

        let addedRoles = usersAndRoles.compactMap { user, role -> ParticipantRole? in
            guard !user.isAccountDeleted else { return nil }

            // make sure the role is the right team/conversation role
            require(
                role == nil || (role!.team == self.team || role!.conversation == self),
                "Tried to add a role that does not belong to the conversation"
            )

            guard let (result, pr) = updateExistingOrCreateParticipantRole(for: user, with: role) else { return nil }
            return (result == .created) ? pr : nil
        }

        let addedSelfUser = doesExistsOnBackend && addedRoles.contains(where: { $0.user?.isSelfUser == true })
        if addedSelfUser {
            markToDownloadRolesIfNeeded()
            needsToBeUpdatedFromBackend = true
        }

        if !addedRoles.isEmpty {
            checkIfArchivedStatusChanged(addedSelfUser: addedSelfUser)
            checkIfVerificationLevelChanged(
                addedUsers: Set(addedRoles.compactMap(\.user)),
                addedSelfUser: addedSelfUser
            )
        }

    }

    private enum FetchOrCreation {
        case fetched
        case created
    }

    // Fetch an existing role or create a new one if needed
    // Returns whether it was created or found
    private func updateExistingOrCreateParticipantRole(
        for user: ZMUser,
        with role: Role?
    ) -> (FetchOrCreation, ParticipantRole)? {

        guard let moc = managedObjectContext else { return nil }

        // If the user is already there, just change the role
        if let current = participantRoles.first(where: { $0.user == user }) {
            if let role {
                current.role = role
            }

            return (.fetched, current)

        } else {
            // A new participant role
            let participantRole = ParticipantRole.insertNewObject(in: moc)
            participantRole.conversation = self
            participantRole.user = user
            participantRole.role = role

            return (.created, participantRole)
        }
    }

    private func checkIfArchivedStatusChanged(addedSelfUser: Bool) {
        if addedSelfUser,
           mutedStatus == MutedMessageOptionValue.none.rawValue,
           isArchived {
            isArchived = false
        }
    }

    private func checkIfVerificationLevelChanged(addedUsers: Set<ZMUser>, addedSelfUser: Bool) {
        let clients = Set(addedUsers.flatMap(\.clients))
        decreaseSecurityLevelIfNeededAfterDiscovering(clients: clients, causedBy: addedUsers)

        if addedSelfUser {
            increaseSecurityLevelIfNeededAfterTrusting(clients: clients)
        }
    }

    /// Remove participants from the conversation. It will NOT be synchronized to the backend .
    ///
    /// The method will handle the case when the participant is not there, so it's safe to call
    /// it even if the user is not there.
    func removeParticipantsLocally(_ users: Set<ZMUser>) {
        guard let context = managedObjectContext else {
            return
        }

        users
            .compactMap { $0.participantRole(in: self) }
            .forEach(context.delete)
    }

    /// Remove participants to the conversation. The method will decide on its own whether
    /// this operation need to be synchronized to the backend or not based on the current context.
    /// If the operation is executed from the UI context, then the operation will be synchronized.
    /// If the operation is executed from the sync context, then the operation will not be synchronized.
    ///
    /// The method will handle the case when the participant is not there, so it's safe to call
    /// it even if the user is not there.
    ///
    /// The method will also check if the addition of the users will change the verification status, the archive
    /// status, etc.
    @objc
    func removeParticipantsAndUpdateConversationState(users: Set<ZMUser>, initiatingUser: ZMUser? = nil) {

        guard let moc = managedObjectContext else { return }
        // Removing self can change how an unnamed team 1:1 is classified.
        let shouldCancelRefresh = users.contains(where: \.isSelfUser) &&
            (isRegularGroup || (isDeletedRemotely && isChannel))
        let existingUsers = Set(participantRoles.map(\.user))

        let removedUsers = Set(users.compactMap { user -> ZMUser? in

            guard
                existingUsers.contains(user),
                let existingRole = participantRoles.first(where: { $0.user == user })
            else { return nil }

            participantRoles.remove(existingRole)
            moc.delete(existingRole)
            return user
        })

        if shouldCancelRefresh {
            needsToBeUpdatedFromBackend = false
        }

        if !removedUsers.isEmpty {
            checkIfVerificationLevelChanged(removedUsers: removedUsers)
        }
    }

    /// Remove participants to the conversation. The method will decide on its own whether
    /// this operation need to be synchronized to the backend or not based on the current context.
    /// If the operation is executed from the UI context, then the operation will be synchronized.
    /// If the operation is executed from the sync context, then the operation will not be synchronized.
    ///
    /// The method will handle the case when the participant is not there, so it's safe to call
    /// it even if the user is not there.
    ///
    /// The method will also check if the addition of the users will change the verification status, the archive
    /// status, etc.
    @objc
    func removeParticipantAndUpdateConversationState(user: ZMUser, initiatingUser: ZMUser? = nil) {
        removeParticipantsAndUpdateConversationState(users: [user], initiatingUser: initiatingUser)
    }

    private func checkIfArchivedStatusChanged(removedSelfUser: Bool, initiatingUser: ZMUser?) {
        if removedSelfUser, let initiatingUser {
            isArchived = initiatingUser.isSelfUser
        }
    }

    private func checkIfVerificationLevelChanged(removedUsers: Set<ZMUser>) {
        increaseSecurityLevelIfNeededAfterRemoving(users: removedUsers)
    }

    // MARK: - Conversation roles

    /// List of roles for the conversation whether it's linked with a team or not
    @objc
    func getRoles() -> Set<Role> {
        if let team {
            return team.roles
        }
        return nonTeamRoles
    }

    /// Check if roles are missing, and mark them to download if needed
    @objc
    func markToDownloadRolesIfNeeded() {
        guard
            conversationType == .group,
            !isTeamConversation
        else { return }

        // if there are no roles with actions
        if nonTeamRoles.isEmpty || !nonTeamRoles.contains(where: { !$0.actions.isEmpty }) {
            needsToDownloadRoles = true
        }
    }

    // MARK: - Utils

    internal func has(participantWithId userId: Proteus_UserId?) -> Bool {
        guard let userId else { return false }
        return localParticipants.contains { $0.userId == userId }
    }
}

public extension Collection<ZMUser> {

    func belongingTo(domains: Set<String>) -> Set<ZMUser> {
        let result = filter { user in
            guard let domain = user.domain else { return false }
            return domain.isOne(of: domains)
        }

        return Set(result)
    }

}
