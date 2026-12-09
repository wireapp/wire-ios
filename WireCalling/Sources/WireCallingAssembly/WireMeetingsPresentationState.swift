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

public import Observation
public import WireFoundation

@Observable
public final class WireMeetingsPresentationState {

    public var wireAccentColor: WireAccentColor
<<<<<<< HEAD:WireCalling/Sources/WireCallingAssembly/WireMeetingsPresentationState.swift
    public var canManageMeetings: Bool

    public init(wireAccentColor: WireAccentColor, canManageMeetings: Bool = true) {
        self.wireAccentColor = wireAccentColor
        self.canManageMeetings = canManageMeetings
=======
    public var canManageMeetingLinks: Bool

    public init(wireAccentColor: WireAccentColor, canManageMeetingLinks: Bool = false) {
        self.wireAccentColor = wireAccentColor
        self.canManageMeetingLinks = canManageMeetingLinks
>>>>>>> 1c4020822e (fix: gate meeting links and promote API v19 - WPB-30738 (#5678)):WireCalling/Sources/WireCallingAssembly/WireMeetingsAccentColorState.swift
    }

}
