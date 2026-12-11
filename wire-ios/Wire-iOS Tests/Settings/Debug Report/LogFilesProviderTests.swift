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
import XCTest

@testable import Wire

final class LogFilesProviderTests: XCTestCase {

    var provider: LogFilesProvider!

    override func setUp() {
        super.setUp()
        provider = LogFilesProvider()
    }

    func test_removeLegacyCacheLogs_removesHistoricalFilesAndPreservesUnrelatedFiles() throws {
        let fileManager = FileManager.default
        let cache = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: cache) }

        let legacyNames = ["current.log", "previous.log"] + (0 ..< 5).map { "previous_\($0).log.zip" }
        let unrelatedNames = ["image.png", "previous_notes.log.zip", "current.log.backup"]
        for name in legacyNames + unrelatedNames {
            try Data("test".utf8).write(to: cache.appendingPathComponent(name))
        }

        try provider.removeLegacyCacheLogs(in: cache, fileManager: fileManager)

        for name in legacyNames {
            XCTAssertFalse(fileManager.fileExists(atPath: cache.appendingPathComponent(name).path), name)
        }
        for name in unrelatedNames {
            XCTAssertTrue(fileManager.fileExists(atPath: cache.appendingPathComponent(name).path), name)
        }
        // Repeated cleanup and absent legacy files must be harmless.
        try provider.removeLegacyCacheLogs(in: cache, fileManager: fileManager)
    }

    func test_removeLegacyCacheLogs_withoutCachesDirectoryDoesNothing() throws {
        try provider.removeLegacyCacheLogs(in: nil, fileManager: .default)
    }

    func test_removeLegacyLogArchives_removesArchiveDirectories() throws {
        // GIVEN
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let fileManager = FileManager.default

        // Create simulated log archive directory: /tmp/<UUID>/logs/
        let testArchiveParent = tempDir.appendingPathComponent(UUID().uuidString)
        let logsDirectory = testArchiveParent.appendingPathComponent("logs")
        try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)

        let dummyLog = logsDirectory.appendingPathComponent("logs.zip")
        try "test".write(to: dummyLog, atomically: true, encoding: .utf8)

        XCTAssertTrue(fileManager.fileExists(atPath: dummyLog.path))

        // WHEN
        try provider.removeLegacyLogArchives()

        // THEN
        XCTAssertFalse(fileManager.fileExists(atPath: testArchiveParent.path))
    }

    func test_removeLegacyLogArchives_doesNotDeleteUnrelatedDirectories() throws {
        // GIVEN
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let unrelatedDir = tempDir.appendingPathComponent("UnrelatedTempFolder")
        try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)

        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedDir.path))

        // WHEN
        try provider.removeLegacyLogArchives()

        // THEN
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedDir.path))
        try? FileManager.default.removeItem(at: unrelatedDir)
    }
}
