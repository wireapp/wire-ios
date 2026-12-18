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

public enum WireClientHeaders {

    public static let current = make(info: Bundle.main.infoDictionary ?? [:])

    static func make(info: [String: Any]) -> [String: String] {
        var headers = ["Wire-Client": "iOS"]
        if let version = info["CFBundleShortVersionString"] as? String,
           let build = info["CFBundleVersion"] as? String,
           !version.isEmpty, !build.isEmpty {
            headers["Wire-Client-Version"] = "\(version)+\(build)"
        }
        return headers
    }
}
