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
@testable import WireLogging

class RequestLogTests: XCTestCase {

    func testRedactsAccountUUIDInRequestAndResponsePaths() throws {
        let accountID = "BD1DAF67-A953-4C6C-A00D-3D87B739DE99"
        for id in [accountID, accountID.lowercased()] {
            let url =
                try XCTUnwrap(
                    URL(
                        string: "https://example.com/v18/conversations/anta.wire.link/\(id)/proteus/messages?persist=true"
                    )
                )
            let expected = "https://example.com/v18/conversations/anta.wire.link/***/proteus/messages?persist=true"
            XCTAssertEqual(RequestLog(NSURLRequest(url: url))?.endpoint, expected)
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url,
                statusCode: 201,
                httpVersion: nil,
                headerFields: nil
            ))
            XCTAssertEqual(ResponseLog(response, body: nil)?.endpoint, expected)
            XCTAssertTrue(url.absoluteString.contains(id))
        }
    }

    func testParsingEndpoint() throws {
        let request = NSURLRequest(url: URL(string: "https://prod-nginz-https.wire.com/v2/access")!)
        guard let sut: RequestLog = .init(request) else {
            XCTFail("could not create RequestLog")
            return
        }
        XCTAssertEqual(sut.endpoint, "https://prod-nginz-https.wire.com/v2/access")
        XCTAssertEqual(sut.method, "GET")
    }

    func testParsingEndpointWithQueryParams() throws {
        let request =
            NSURLRequest(
                url: URL(
                    string: "https://prod-nginz-https.wire.com/v2/notifications?size=500&since=05b4637f-7c5a-11ed-8001-aafb9b836561&client=e00079bf207cf4e6"
                )!
            )
        guard let sut: RequestLog = .init(request) else {
            XCTFail("could not create RequestLog")
            return
        }

        XCTAssertEqual(
            sut.endpoint,
            "https://prod-nginz-https.wire.com/v2/notifications?size=500&since=05b4637f-7c5a-11ed-8001-aafb9b836561&client=e00079bf207cf4e6"
        )
    }

    func testParsingEndpointWithSearchContactsRedactedQueryParams() throws {
        let request =
            NSURLRequest(
                url: URL(
                    string: "https://prod-nginz-https.wire.com/v13/search/contacts?q=test&size=10"
                )!
            )
        guard let sut: RequestLog = .init(request) else {
            XCTFail("could not create RequestLog")
            return
        }

        XCTAssertEqual(
            sut.endpoint,
            "https://prod-nginz-https.wire.com/v13/search/contacts?q=***&size=10"
        )
    }

    func testParsingEndpointWithAssetKeyPairIdRedacted() throws {
        let request =
            NSURLRequest(
                url: URL(
                    string: "https://staging-assets.zinfra.io/v3/eternal/d26947ea-3e8f-493e-b743-0f1c005beb20?Expires=1790583928&Signature=abc-DEF~_123&Key-Pair-Id=APKAJ6VBEVQEGDVLLJJA"
                )!
            )
        guard let sut: RequestLog = .init(request) else {
            XCTFail("could not create RequestLog")
            return
        }

        XCTAssertEqual(
            sut.endpoint,
            "https://staging-assets.zinfra.io/v3/eternal/***?Expires=1790583928&Signature=abc-DEF~_123&Key-Pair-Id=***"
        )
    }

    func testAuthorizationHeaderValueIsRedacted() throws {
        let request = NSMutableURLRequest(url: URL(string: "https://prod-nginz-https.wire.com/push/tokens")!)
        request.addValue("Bearer wertrtetetr42343242432456789p", forHTTPHeaderField: "Authorization")
        guard let sut: RequestLog = .init(request) else {
            XCTFail("could not create RequestLog")
            return
        }
        XCTAssertEqual(sut.headers["Authorization"], "*******")
    }

}
