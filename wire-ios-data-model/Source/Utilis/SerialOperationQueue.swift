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

/// Runs operations one at a time, in the order they were submitted.
actor SerialOperationQueue {

    private var lastOperation: Task<Void, Never>?

    /// Runs the operation once all previously submitted operations have finished,
    /// and returns when it has finished.
    func run(_ operation: @escaping () async -> Void) async {
        let previousOperation = lastOperation
        let currentOperation = Task {
            await previousOperation?.value
            await operation()
        }
        lastOperation = currentOperation
        await currentOperation.value
    }
}
