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

public extension ZMConversation {
    @objc
    func deleteOlderMessages() {

        guard let managedObjectContext,
              let clearedTimeStamp,
              managedObjectContext.zm_isSyncContext else {
            return
        }

        let fetchRequest = NSFetchRequest<NSFetchRequestResult>(entityName: ZMMessage.entityName())
        fetchRequest.predicate = NSPredicate(
            format: "(%K == %@ OR %K == %@) AND %K <= %@",
            ZMMessageConversationKey,
            self,
            ZMMessageHiddenInConversationKey,
            self,
            #keyPath(ZMMessage.serverTimestamp),
            clearedTimeStamp as CVarArg
        )

        let result = try! managedObjectContext.fetch(fetchRequest) as! [ZMMessage]

        // Keep "delete for everyone" tombstones, so that restoring a backup doesn't bring those messages back.
        for element in result where !element.isDeletedForEveryoneTombstone {
            managedObjectContext.delete(element)
        }

    }
}

private extension ZMMessage {

    /// A message deleted for everyone is kept as a hidden message without content.
    var isDeletedForEveryoneTombstone: Bool {
        guard
            visibleInConversation == nil,
            hiddenInConversation != nil,
            let message = self as? ZMOTRMessage
        else { return false }

        return message.dataSet.array.isEmpty
    }
}
