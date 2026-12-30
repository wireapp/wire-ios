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

#import <WireTesting/WireTesting.h>
#import <WireSystem/WireSystem-Swift.h>

@interface WireTestingTests : ZMTBaseTest

@end

@implementation WireTestingTests

- (void)testDiagnosticLogsDoNotFailTest {
    // Diagnostic output is not a test assertion. Check failures must also remain nonfatal.
    [WireLoggerObjC logWarningPublic:@"Expected warning from logging test." tag:@"test"];
    [WireLoggerObjC logErrorPublic:@"Expected error from logging test." tag:@"test"];
    Check(NO);
}

- (void)testWaitForAllGroupsToBeEmpty {
    XCTAssertTrue([self waitForAllGroupsToBeEmptyWithTimeout:100]);
}

- (void)testWaitForAllGroupsToBeEmptyFail {
    [self.dispatchGroup enter];
    XCTAssertFalse([self waitForAllGroupsToBeEmptyWithTimeout:0.01]);
    [self.dispatchGroup leave];
}

@end
