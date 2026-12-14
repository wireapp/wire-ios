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

final class FeatureConfigsAPIV19: FeatureConfigsAPIV18 {

    override var apiVersion: APIVersion {
        .v19
    }

    override func getFeatureConfigs() async throws -> [FeatureConfig] {
        try await getFeatureConfigs(responseType: FeatureConfigsResponseAPIV19.self)
    }

}

private struct FeatureConfigsResponseAPIV19: Decodable, ToAPIModelConvertible {

    private enum CodingKeys: String, CodingKey {
        case meetingsPremium
    }

    private let previousResponse: FeatureConfigsResponseAPIV18
    private let meetingsPremium: FeatureWithoutConfig?

    init(from decoder: any Decoder) throws {
        self.previousResponse = try FeatureConfigsResponseAPIV18(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.meetingsPremium = try container.decodeIfPresent(FeatureWithoutConfig.self, forKey: .meetingsPremium)
    }

    func toAPIModel() -> [FeatureConfig] {
        let status = meetingsPremium?.status.toAPIModel() ?? .disabled
        return previousResponse.toAPIModel() + [.meetingsPremium(MeetingsFeatureConfig(status: status))]
    }

}
