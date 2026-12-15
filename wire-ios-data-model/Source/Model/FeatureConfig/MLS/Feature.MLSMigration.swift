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

public extension Feature {

    struct MLSMigration: Codable {

        // MARK: - Properties

        /// Whether MLS Migration is enabled.

        public let status: Status

        /// The configuration used to control how the MLS Migration behaves.

        public let config: Config

        // MARK: - Life cycle

        public init(status: Feature.Status = .disabled, config: Config = .init()) {
            self.status = status
            self.config = config
        }

        // MARK: - Types

        // WARNING: This config is encoded and stored in the database, so any changes
        // to it will require some migration code.

        public struct Config: Codable, Equatable {

            /// The starting time of the migration

            public let startTime: Date?

            /// The date until the migration has to finalise

            public let finaliseRegardlessAfter: Date?

            /// Whether the user can manually trigger the migration.

            public let allowManualMigration: Bool?

            public init(
                startTime: Date? = nil,
                finaliseRegardlessAfter: Date? = nil,
                allowManualMigration: Bool? = nil
            ) {
                self.startTime = startTime
                self.finaliseRegardlessAfter = finaliseRegardlessAfter
                self.allowManualMigration = allowManualMigration
            }
        }
    }

}

public extension Feature.MLSMigration {

    /// Whether the migration is enabled and hasn't reached its end date yet.
    ///
    /// The start time is ignored on purpose, so that clients can get ready
    /// (e.g. by uploading more key packages) before conversations migrate.

    func isUpcomingOrOngoing(now: Date = .now) -> Bool {
        guard status == .enabled else { return false }
        guard let endDate = config.finaliseRegardlessAfter else { return true }
        return endDate >= now
    }

}
