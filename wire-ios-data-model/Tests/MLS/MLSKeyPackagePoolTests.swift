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
import Testing
import WireFoundation
@testable import WireDataModel

@Suite
struct MLSKeyPackagePoolTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var oneHourFromNow: Date { now.addingTimeInterval(.oneHour) }
    private var twoHoursFromNow: Date { now.addingTimeInterval(2 * .oneHour) }
    private var oneSecondAgo: Date { now.addingTimeInterval(-.oneSecond) }

    // MARK: - Feature.MLSMigration.isUpcomingOrOngoing

    @Test
    func `migration is not upcoming or ongoing when disabled`() {
        let migration = Feature.MLSMigration(
            status: .disabled,
            config: .init(finaliseRegardlessAfter: oneHourFromNow)
        )

        #expect(!migration.isUpcomingOrOngoing(now: now))
    }

    @Test
    func `migration is upcoming or ongoing when enabled without an end date`() {
        let migration = Feature.MLSMigration(status: .enabled, config: .init())

        #expect(migration.isUpcomingOrOngoing(now: now))
    }

    @Test
    func `migration is upcoming or ongoing when enabled and the end date is in the future`() {
        let migration = Feature.MLSMigration(
            status: .enabled,
            config: .init(finaliseRegardlessAfter: oneHourFromNow)
        )

        #expect(migration.isUpcomingOrOngoing(now: now))
    }

    @Test
    func `migration is upcoming before its start time`() {
        let migration = Feature.MLSMigration(
            status: .enabled,
            config: .init(
                startTime: oneHourFromNow,
                finaliseRegardlessAfter: twoHoursFromNow
            )
        )

        #expect(migration.isUpcomingOrOngoing(now: now))
    }

    @Test
    func `migration is not upcoming or ongoing once the end date has passed`() {
        let migration = Feature.MLSMigration(
            status: .enabled,
            config: .init(finaliseRegardlessAfter: oneSecondAgo)
        )

        #expect(!migration.isUpcomingOrOngoing(now: now))
    }

    // MARK: - Refill threshold

    @Test(arguments: [
        (target: 1000, threshold: 500),
        (target: 100, threshold: 50),
        (target: 1, threshold: 0)
    ])
    func `refill threshold is half the target`(target: Int, threshold: Int) {
        #expect(MLSService.keyPackageRefillThreshold(forTarget: target) == threshold)
    }

}
