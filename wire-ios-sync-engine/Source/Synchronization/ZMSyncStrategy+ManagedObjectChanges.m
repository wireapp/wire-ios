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

#import "ZMSyncStrategy+Internal.h"
#import "ZMSyncStrategy+ManagedObjectChanges.h"
#import <WireSyncEngine/WireSyncEngine-Swift.h>

@implementation ZMSyncStrategy (ManagedObjectChanges)

- (void)managedObjectContextDidSave:(NSNotification *)note;
{
    if(self.tornDown || self.contextMergingDisabled) {
        return;
    }
    
    NSManagedObjectContext *mocThatSaved = note.object;
    NSManagedObjectContext *strongUiMoc = self.uiMOC;
    NSDictionary *userInfo = [mocThatSaved.userInfo copy];
    
    if (mocThatSaved.zm_isUserInterfaceContext && strongUiMoc != nil) {
        if(mocThatSaved != strongUiMoc) {
            RequireString(mocThatSaved == strongUiMoc, "Not the right MOC!");
        }
        
        NSSet *insertedObjectsIDs = [self objectIDsetFromObject:note.userInfo[NSInsertedObjectsKey]];
        NSSet *updatedObjectsIDs = [self objectIDsetFromObject:note.userInfo[NSUpdatedObjectsKey]];
        
        ZM_WEAK(self);
        [self.syncMOC performGroupedBlock:^{
            ZM_STRONG(self);
            if(self == nil || self.tornDown) {
                return;
            }
                        
            [self.syncMOC mergeUserInfoFromUserInfo:userInfo];
            [self.syncMOC mergeChangesFromContextDidSaveNotification:note];
            [self.syncMOC processPendingChanges]; // We need this because merging sometimes leaves the MOC in a 'dirty' state
            
            NSSet *syncInsertedObjects = [self objectSetFromObjectIDs:insertedObjectsIDs inContext:self.syncMOC];
            NSSet *syncUpdatedObjects = [self objectSetFromObjectIDs:updatedObjectsIDs inContext:self.syncMOC];
            [self processSaveWithInsertedObjects:syncInsertedObjects updateObjects:syncUpdatedObjects];
        }];
    } else if (mocThatSaved.zm_isSyncContext) {
        RequireString(mocThatSaved == self.syncMOC, "Not the right MOC!");
        
        NSSet<NSManagedObjectID*>* changedObjectsIDs = [self extractManagedObjectIDsFrom:note];
        
        NSSet *insertedObjects = note.userInfo[NSInsertedObjectsKey];
        NSSet *updatedObjects = note.userInfo[NSUpdatedObjectsKey];
        [self processSaveWithInsertedObjects:insertedObjects updateObjects:updatedObjects];
        
        ZM_WEAK(self);
        [strongUiMoc performGroupedBlock:^{
            ZM_STRONG(self);
            if(self == nil || self.tornDown) {
                return;
            }
            
            [strongUiMoc mergeUserInfoFromUserInfo:userInfo];
            [strongUiMoc mergeChangesFromContextDidSaveNotification:note];
            [strongUiMoc processPendingChanges]; // We need this because merging sometimes leaves the MOC in a 'dirty' state
            [self.notificationDispatcher didMergeChanges:changedObjectsIDs];
        }];
    }
    
    [ZMRequestAvailableNotification notifyNewRequestsAvailable:self];
}

- (NSSet<NSManagedObjectID*>*)extractManagedObjectIDsFrom:(NSNotification *)note
{
    NSSet<NSManagedObjectID*>* changedObjectsIDs;
    if (note.userInfo[NSUpdatedObjectsKey] != nil) {
        NSSet<NSManagedObject *>* changedObjects = note.userInfo[NSUpdatedObjectsKey];
        changedObjectsIDs = [changedObjects mapWithBlock:^id(NSManagedObject* obj) {
            return obj.objectID;
        }];
    } else {
        changedObjectsIDs = [NSSet set];
    }
    return changedObjectsIDs;
}

- (BOOL)processSaveWithInsertedObjects:(NSSet *)insertedObjects updateObjects:(NSSet *)updatedObjects
{
    if (insertedObjects.count == 0 && updatedObjects.count == 0) {
        return NO;
    }
    
    NSMutableSet *allObjects = [[NSMutableSet alloc] init];
    
    if (insertedObjects != nil) {
        [allObjects unionSet:insertedObjects];
    }

    if (updatedObjects != nil) {
        [allObjects unionSet:updatedObjects];
    }

    for (id<ZMContextChangeTracker> tracker in self.strategyDirectory.contextChangeTrackers) {
        [tracker objectsDidChange:allObjects];
    }
    
    return YES;
}

- (NSSet *)objectSetFromObjectIDs:(NSSet *)objectIDs inContext:(NSManagedObjectContext *)moc
{
    NSMutableSet *objects = [NSMutableSet set];
    for(NSManagedObjectID *objId in objectIDs) {
        NSManagedObject *obj = [moc objectWithID:objId];
        if(obj) {
            [objects addObject:obj];
        }
    }
    return objects;
}

- (NSSet *)objectIDsetFromObject:(NSSet *)objects
{
    NSMutableSet *objectIds = [NSMutableSet set];
    for(NSManagedObject* obj in objects) {
        [objectIds addObject:obj.objectID];
    }
    return objectIds;
}

@end
