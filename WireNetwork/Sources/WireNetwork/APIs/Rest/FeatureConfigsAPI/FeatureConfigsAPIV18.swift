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

class FeatureConfigsAPIV18: FeatureConfigsAPIV17 {

    override var apiVersion: APIVersion {
        .v18
    }

    override func getFeatureConfigs() async throws -> [FeatureConfig] {
        try await getFeatureConfigs(responseType: FeatureConfigsResponseAPIV18.self)
    }

    func getFeatureConfigs<Response: Decodable & ToAPIModelConvertible>(
        responseType: Response.Type
    ) async throws -> [FeatureConfig] where Response.APIModel == [FeatureConfig] {
        let request = try URLRequestBuilder(path: resourcePath)
            .withMethod(.get)
            .build()

        let (data, response) = try await apiService.executeRequest(
            request,
            requiringAccessToken: true
        )

        return try ResponseParser()
            .success(code: .ok, type: responseType)
            .failure(code: .forbidden, label: "operation-denied", error: FeatureConfigsAPIError.insufficientPermissions)
            .failure(code: .forbidden, label: "no-team-member", error: FeatureConfigsAPIError.userIsNotTeamMember)
            .failure(code: .notFound, label: "no-team", error: FeatureConfigsAPIError.teamNotFound)
            .parse(code: response.statusCode, data: data)
    }

}

struct FeatureConfigsResponseAPIV18: Decodable, ToAPIModelConvertible {

    let appLock: FeatureWithConfig<FeatureConfigResponse.AppLockV0>
    let apps: FeatureWithoutConfig
    let classifiedDomains: FeatureWithConfig<FeatureConfigResponse.ClassifiedDomainsV0>
    let conferenceCalling: FeatureWithConfig<FeatureConfigResponse.ConferenceCallingV6>
    let conversationGuestLinks: FeatureWithoutConfig
    let digitalSignatures: FeatureWithoutConfig
    let fileSharing: FeatureWithoutConfig
    let selfDeletingMessages: FeatureWithConfig<FeatureConfigResponse.SelfDeletingMessagesV0>
    let mls: FeatureWithConfig<FeatureConfigResponse.MLSV4>
    let mlsMigration: FeatureWithConfig<FeatureConfigResponse.MLSMigrationV14>
    let mlsE2EId: FeatureWithConfig<FeatureConfigResponse.EndToEndIdentityV6>
    let meetings: FeatureWithoutConfig
    let channels: FeatureWithConfig<FeatureConfigResponse.ChannelsV8>
    let cells: FeatureWithoutConfig
    let allowedGlobalOperations: FeatureWithConfig<FeatureConfigResponse.AllowedGlobalOperationsV10>
    let consumableNotifications: FeatureWithoutConfig
    let assetAuditLog: FeatureWithoutConfig
    let simplifiedUserConnectionRequestQRCode: FeatureWithoutConfig
    let cellsInternal: FeatureWithConfig<FeatureConfigResponse.CellsInternalV14>
    // added in v18
    let preventAdminlessGroups: FeatureWithConfig<FeatureConfigResponse.PreventAdminlessGroupsV18>

    func toAPIModel() -> [FeatureConfig] {
        var featureConfigs: [FeatureConfig] = []

        let appLockConfig = appLock.toAPIModel()
        featureConfigs.append(.appLock(appLockConfig))

        let appsFeatureConfig = AppsFeatureConfig(status: apps.status.toAPIModel())
        featureConfigs.append(.apps(appsFeatureConfig))

        let classifiedDomainsConfig = classifiedDomains.toAPIModel()
        featureConfigs.append(.classifiedDomains(classifiedDomainsConfig))

        let conferenceCallingConfig = ConferenceCallingFeatureConfig(
            status: conferenceCalling.status.toAPIModel(),
            useSFTForOneToOneCalls: conferenceCalling.config.useSFTForOneToOneCalls
        )

        featureConfigs.append(.conferenceCalling(conferenceCallingConfig))

        let conversationGuestLinksConfig = ConversationGuestLinksFeatureConfig(
            status: conversationGuestLinks.status
                .toAPIModel()
        )
        featureConfigs.append(.conversationGuestLinks(conversationGuestLinksConfig))

        let digitalSignaturesConfig = DigitalSignatureFeatureConfig(status: digitalSignatures.status.toAPIModel())
        featureConfigs.append(.digitalSignature(digitalSignaturesConfig))

        let fileSharingConfig = FileSharingFeatureConfig(status: fileSharing.status.toAPIModel())
        featureConfigs.append(.fileSharing(fileSharingConfig))

        let selfDeletingMessagesConfig = selfDeletingMessages.toAPIModel()
        featureConfigs.append(.selfDeletingMessages(selfDeletingMessagesConfig))

        let mlsConfig = MLSFeatureConfig(
            status: mls.status.toAPIModel(),
            protocolToggleUsers: mls.config.protocolToggleUsers,
            defaultProtocol: mls.config.defaultProtocol.toAPIModel(),
            allowedCipherSuites: mls.config.allowedCipherSuites.map { $0.toAPIModel() },
            defaultCipherSuite: mls.config.defaultCipherSuite.toAPIModel(),
            supportedProtocols: Set(mls.config.supportedProtocols.map { $0.toAPIModel() })
        )

        featureConfigs.append(.mls(mlsConfig))

        let mlsMigrationConfig = MLSMigrationFeatureConfig(
            status: mlsMigration.status.toAPIModel(),
            startTime: mlsMigration.config.startTime?.date,
            finaliseRegardlessAfter: mlsMigration.config.finaliseRegardlessAfter?.date,
            allowManualMigration: mlsMigration.config.allowManualMigration
        )

        featureConfigs.append(.mlsMigration(mlsMigrationConfig))

        let meetingsFeatureConfig = MeetingsFeatureConfig(status: meetings.status.toAPIModel())
        featureConfigs.append(.meetings(meetingsFeatureConfig))

        let mlsE2EIdConfig = EndToEndIdentityFeatureConfig(
            status: mlsE2EId.status.toAPIModel(),
            acmeDiscoveryURL: mlsE2EId.config.acmeDiscoveryUrl,
            verificationExpiration: mlsE2EId.config.verificationExpiration,
            crlProxy: mlsE2EId.config.crlProxy,
            useProxyOnMobile: mlsE2EId.config.useProxyOnMobile
        )

        featureConfigs.append(.endToEndIdentity(mlsE2EIdConfig))

        let channelsConfig = ChannelsFeatureConfig(
            status: channels.status.toAPIModel(),
            allowedToCreateChannels: channels.config.allowedToCreateChannels.toAPIModel(),
            allowedToOpenChannels: channels.config.allowedToOpenChannels.toAPIModel()
        )
        featureConfigs.append(.channels(channelsConfig))

        let allowedGlobalOperations = AllowedGlobalOperationsFeatureConfig(
            status: allowedGlobalOperations.status.toAPIModel(),
            resetMLSConversations: allowedGlobalOperations.config.mlsConversationReset
        )
        featureConfigs.append(.allowedGlobalOperations(allowedGlobalOperations))

        let consumableNotifications = ConsumableNotificationsFeatureConfig(
            status: consumableNotifications.status
                .toAPIModel()
        )
        featureConfigs.append(.consumableNotifications(consumableNotifications))

        let simplifiedUserConnectionRequestQRCode = SimplifiedUserConnectionRequestQRCodeConfig(
            status: simplifiedUserConnectionRequestQRCode.status
                .toAPIModel()
        )
        featureConfigs.append(.simplifiedUserConnectionRequestQRCode(simplifiedUserConnectionRequestQRCode))

        featureConfigs.append(.assetAuditLog(AssetAuditLogFeatureConfig(
            status: assetAuditLog.status.toAPIModel()
        )))

        let cellsFeatureConfig = CellsFeatureConfig(status: cells.status.toAPIModel())
        featureConfigs.append(.cells(cellsFeatureConfig))

        let cellsInternalConfig = CellsInternalFeatureConfig(
            status: cellsInternal.status.toAPIModel(),
            backendURL: cellsInternal.config.backend.url
        )
        featureConfigs.append(.cellsInternal(cellsInternalConfig))

        // added in v18
        let preventAdminlessGroupsConfig = PreventAdminlessGroupsFeatureConfig(
            status: preventAdminlessGroups.status.toAPIModel(),
            promotionStrategy: preventAdminlessGroups.config.promotionStrategy,
            deletionTimeout: preventAdminlessGroups.config.deletionTimeout,
            reminderTimeouts: preventAdminlessGroups.config.reminderTimeouts
        )
        featureConfigs.append(.preventAdminlessGroups(preventAdminlessGroupsConfig))

        return featureConfigs
    }

}

extension FeatureConfigResponse {

    struct PreventAdminlessGroupsV18: Decodable {
        let deletionTimeout: Int
        let deletionTimeoutDuration: String
        let promotionStrategy: String
        let reminderTimeoutDurations: [String]
        let reminderTimeouts: [Int]
    }

}
