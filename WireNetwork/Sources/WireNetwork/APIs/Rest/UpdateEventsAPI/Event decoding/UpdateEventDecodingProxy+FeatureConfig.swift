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
import WireLogging

extension UpdateEventDecodingProxy {

    init(
        eventType: FeatureConfigEventType,
        from decoder: any Decoder
    ) throws {
        let container = try decoder.container(keyedBy: FeatureConfigEventCodingKeys.self)

        switch eventType {
        case .update:
            let featureName = try container.decode(
                String.self,
                forKey: .name
            )

            switch featureName {
            case "appLock":
                let config = try AppLockFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .appLock(config))
                updateEvent = .featureConfig(.update(event))

            case "apps":
                let config = try AppsFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .apps(config))
                updateEvent = .featureConfig(.update(event))

            case "classifiedDomains":
                let config = try ClassifiedDomainsFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .classifiedDomains(config))
                updateEvent = .featureConfig(.update(event))

            case "conferenceCalling":
                let config = try ConferenceCallingFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .conferenceCalling(config))
                updateEvent = .featureConfig(.update(event))

            case "conversationGuestLinks":
                let config = try ConversationGuestLinksFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .conversationGuestLinks(config))
                updateEvent = .featureConfig(.update(event))

            case "digitalSignature":
                let config = try DigitalSignatureFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .digitalSignature(config))
                updateEvent = .featureConfig(.update(event))

            case "mlsE2EId":
                let config = try EndToEndIdentityFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .endToEndIdentity(config))
                updateEvent = .featureConfig(.update(event))

            case "fileSharing":
                let config = try FileSharingFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .fileSharing(config))
                updateEvent = .featureConfig(.update(event))

            case "mls":
                let config = try MLSFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .mls(config))
                updateEvent = .featureConfig(.update(event))

            case "mlsMigration":
                let config = try MLSMigrationFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .mlsMigration(config))
                updateEvent = .featureConfig(.update(event))

            case "meetings":
                let config = try MeetingsFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .meetings(config))
                updateEvent = .featureConfig(.update(event))

            case "meetingsPremium":
                let config = try MeetingsFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .meetingsPremium(config))
                updateEvent = .featureConfig(.update(event))

            case "selfDeletingMessages":
                let config = try SelfDeletingMessagesFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .selfDeletingMessages(config))
                updateEvent = .featureConfig(.update(event))

            case "assetAuditLog":
                let config = try AssetAuditLogFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .assetAuditLog(config))
                updateEvent = .featureConfig(.update(event))

            case "preventAdminlessGroups":
                let config = try PreventAdminlessGroupsFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .preventAdminlessGroups(config))
                updateEvent = .featureConfig(.update(event))

            case "simplifiedUserConnectionRequestQRCode":
                let config = try SimplifiedUserConnectionRequestQRCodeFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .simplifiedUserConnectionRequestQRCode(config))
                updateEvent = .featureConfig(.update(event))

            case "cells":
                let config = try CellsFeatureConfigDecoder().decode(from: container)
                let event = FeatureConfigUpdateEvent(featureConfig: .cells(config))
                updateEvent = .featureConfig(.update(event))

            default:
                WireLogger.updateEvent.warn("encountered unknown feature config: \(featureName)")
                let event = FeatureConfigUpdateEvent(featureConfig: .unknown(featureName: featureName))
                updateEvent = .featureConfig(.update(event))
            }
        }
    }

}
