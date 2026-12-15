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

import WireLocators
import XCTest

class MeetingFormPage: PageModel {
    typealias RepeatOption = Locators.WireMeetings.MeetingForm.RepeatOption

    override var pageMainElement: XCUIElement {
        titleField
    }

    var titleField: XCUIElement {
        app.textFields[Locators.WireMeetings.MeetingForm.title.rawValue]
    }

    var participantsButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.participants.rawValue]
    }

    var saveButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.save.rawValue]
    }

    var memberSearchField: XCUIElement {
        // SwiftUI creates the native search field. Use the visible field in the presented sheet.
        app.searchFields.allElementsBoundByIndex.first(where: \.isHittable) ?? app.searchFields.firstMatch
    }

    var noMemberSearchResults: XCUIElement {
        app.staticTexts[Locators.WireMeetings.MeetingForm.membersEmptySearch.rawValue]
    }

    var schedulingErrorAlert: XCUIElement {
        app.alerts.containing(.button, identifier: Locators.WireMeetings.MeetingForm.errorDismiss.rawValue).firstMatch
    }

    var selectMembersButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.membersSelect.rawValue]
    }

    var cancelButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.cancel.rawValue]
    }

    var startDateButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.startDate.rawValue]
    }

    var startTimeButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.startTime.rawValue]
    }

    var endTimeButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.endTime.rawValue]
    }

    var repeatButton: XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.repeatOption.rawValue]
    }

    var selectedMembersButton: XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@",
            Locators.WireMeetings.MeetingForm.membersSelected.rawValue + "."
        )).firstMatch
    }

    var titleError: XCUIElement {
        app.staticTexts[Locators.WireMeetings.MeetingForm.titleError.rawValue]
    }

    var loadingIndicator: XCUIElement {
        app.activityIndicators[Locators.WireMeetings.MeetingForm.loading.rawValue]
    }

    func member(_ user: UserInfo) -> XCUIElement {
        app.buttons[Locators.WireMeetings.MeetingForm.memberIdentifier(user.id)]
    }

    @discardableResult
    func cancel() throws -> MeetingsPage {
        XCTAssertTrue(cancelButton.waitAndTap())
        XCTAssertTrue(titleField.waitToDisappear(timeout: 5))
        return try MeetingsPage()
    }

    func assertDateTimes(start: Date, end: Date, locale: String = "en_GB", timeZone: TimeZone) {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: locale)
        dateFormatter.timeZone = timeZone
        dateFormatter.dateStyle = .short
        XCTAssertEqual(startDateButton.label, dateFormatter.string(from: start))
        // The End date is disabled and hidden from VoiceOver. The End time value includes its date.
        XCTAssertEqual(endTimeButton.value as? String, dateFormatter.string(from: end))
        dateFormatter.dateStyle = .none
        dateFormatter.timeStyle = .short
        XCTAssertEqual(startTimeButton.label, dateFormatter.string(from: start))
        XCTAssertEqual(endTimeButton.label, dateFormatter.string(from: end))
    }

    func dateTimes(locale: String = "en_GB") throws -> (start: Date, end: Date) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)

        func dateTime(dateLabel: String, timeLabel: String) throws -> Date {
            formatter.dateStyle = .short
            formatter.timeStyle = .none
            let day = try XCTUnwrap(formatter.date(from: dateLabel), "Invalid meeting date: '\(dateLabel)'")
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            let time = try XCTUnwrap(formatter.date(from: timeLabel), "Invalid meeting time: '\(timeLabel)'")
            let components = formatter.calendar.dateComponents([.hour, .minute], from: time)
            return try XCTUnwrap(formatter.calendar.date(
                bySettingHour: try XCTUnwrap(components.hour),
                minute: try XCTUnwrap(components.minute),
                second: 0,
                of: day
            ))
        }

        return try (
            dateTime(dateLabel: startDateButton.label, timeLabel: startTimeButton.label),
            dateTime(dateLabel: XCTUnwrap(endTimeButton.value as? String), timeLabel: endTimeButton.label)
        )
    }

    func repeatChoice(_ option: RepeatOption) -> XCUIElement {
        app.buttons[option.rawValue]
    }

    func selectRepeat(_ option: RepeatOption) throws {
        guard repeatButton.waitAndTap(), repeatChoice(option).waitAndTap() else {
            throw RuntimeError("Repeat option '\(option)' did not appear")
        }
    }

    func assertRepeat(_ option: RepeatOption) throws {
        guard repeatButton.waitAndTap() else { throw RuntimeError("Repeat picker did not appear") }
        let choice = repeatChoice(option)
        guard choice.waitForExistence(timeout: 5), choice.isSelected else {
            throw RuntimeError("Repeat option '\(option)' was not selected")
        }
        guard choice.waitAndTap() else { throw RuntimeError("Repeat picker did not close") }
    }

    func selectStartDate(_ date: Date) throws {
        if app.keyboards.firstMatch.exists {
            titleField.typeText("\n")
            guard app.keyboards.firstMatch.waitForNonExistence(timeout: 5) else {
                throw RuntimeError("Keyboard did not close before selecting a date")
            }
        }
        guard startDateButton.waitAndTap() else {
            throw RuntimeError("Start date button was not available")
        }
        let picker = app.descendants(matching: .any)[Locators.WireMeetings.MeetingForm.datePicker.rawValue].firstMatch
        guard picker.waitForExistence(timeout: 5) else {
            throw RuntimeError("Calendar did not appear")
        }
        // Use the full calendar date. A bare day number can select an adjacent month.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "MMMM yyyy"
        let targetMonth = formatter.string(from: date)
        let month = picker.buttons["Month"]
        guard month.waitForExistence(timeout: 5), let visibleMonth = month.value as? String else {
            throw RuntimeError("Calendar month was not available")
        }
        if visibleMonth != targetMonth {
            guard picker.buttons["DatePicker.NextMonth"].waitAndTap() else {
                throw RuntimeError("The next calendar month was not available")
            }
        }
        let expectedMonth = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", targetMonth), object: month
        )
        guard XCTWaiter().wait(for: [expectedMonth], timeout: 5) == .completed else {
            throw RuntimeError("Calendar month '\(targetMonth)' did not appear")
        }
        formatter.dateFormat = "EEEE d MMMM"
        let day = picker.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", formatter.string(from: date)))
            .firstMatch
        guard day.waitAndTap() else {
            throw RuntimeError("Calendar date '\(formatter.string(from: date))' did not appear")
        }
        guard startDateButton.waitAndTap() else {
            throw RuntimeError("Calendar did not close")
        }
    }

    func selectTime(start: Bool, hour: Int, minute: Int, allowClamping: Bool = false) throws {
        let button = start ? startTimeButton : endTimeButton
        guard button.waitAndTap() else { throw RuntimeError("Time button was not available") }
        let expectedTime = String(format: "%02d:%02d", hour, minute)
        for _ in 0 ..< (allowClamping ? 1 : 3) {
            let wheels = app.pickerWheels
            guard wheels.firstMatch.waitForExistence(timeout: 5), wheels.count == 2 else {
                throw RuntimeError("The time picker must have 24-hour and minute wheels")
            }
            // The minimum-hour boundary can replace the native picker during adjustment.
            wheels.element(boundBy: 0).adjust(toPickerWheelValue: String(format: "%02d", hour))
            app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: String(format: "%02d", minute))
            let selectedTime = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expectedTime), object: button
            )
            if allowClamping || XCTWaiter().wait(for: [selectedTime], timeout: 2) == .completed {
                guard button.waitAndTap() else { throw RuntimeError("Time picker did not close") }
                return
            }
        }
        throw RuntimeError("Time picker selected '\(button.label)' instead of '\(expectedTime)'")
    }

    func openParticipants() throws {
        guard participantsButton.waitAndTap(), memberSearchField.waitForExistence(timeout: 5),
              app.searchFields.allElementsBoundByIndex.filter(\.isHittable).count == 1 else {
            throw RuntimeError("Participant picker did not appear")
        }
    }

    func searchMember(_ name: String) {
        memberSearchField.tap()
        let clearButton = memberSearchField.buttons.firstMatch
        if clearButton.exists { clearButton.tap() }
        memberSearchField.typeText(name)
    }

    func clearMemberSearch() throws {
        let clearButton = memberSearchField.buttons.firstMatch
        if clearButton.isHittable {
            clearButton.tap()
        } else if !clearButton.waitAndTap() {
            throw RuntimeError("Participant search could not be cleared")
        }
    }

    func selectMember(_ user: UserInfo) throws {
        searchMember(user.name)
        let selectedMembers = selectedMembersButton
        guard selectedMembers.exists || selectedMembers.waitForExistence(timeout: 5) else {
            throw RuntimeError("Selected members section did not appear")
        }
        guard let selectedCount = Int(selectedMembers.value as? String ?? "") else {
            throw RuntimeError("Selected member count was not available")
        }
        if selectedCount > 0,
           selectedMembers.identifier == Locators.WireMeetings.MeetingForm.selectedMembersIdentifier(
               isExpanded: true
           ) {
            guard selectedMembers.waitAndTap() else {
                throw RuntimeError("Selected members section was not tappable")
            }
        }
        guard member(user).waitAndTap(timeout: 10) else {
            throw RuntimeError("Meeting member '\(user.name)' was not tappable")
        }
        let selected = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND value == %@",
            Locators.WireMeetings.MeetingForm.membersSelected.rawValue + ".",
            String(selectedCount + 1)
        )).firstMatch
        guard selected.exists || selected.waitForExistence(timeout: 5) else {
            XCTContext.runActivity(named: "Meeting member selection failed") { activity in
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.lifetime = .keepAlways
                activity.add(hierarchy)
            }
            throw RuntimeError("Meeting member '\(user.name)' was not selected")
        }
    }

    func confirmParticipants() throws {
        if !selectMembersButton.isHittable {
            // During native search, the navigation bar has one direct action: close search.
            let searchActions = app.navigationBars.children(matching: .button)
                .allElementsBoundByIndex.filter(\.isHittable)
            guard searchActions.count == 1 else {
                throw RuntimeError("Search close action was not available or was ambiguous")
            }
            searchActions[0].tap()
        }
        guard selectMembersButton.waitAndTap(), participantsButton.waitForExistence(timeout: 5) else {
            throw RuntimeError("Participant selection was not confirmed")
        }
    }

    @discardableResult
    func replaceTitle(with title: String) -> MeetingFormPage {
        let clearButton = app.descendants(matching: .any)[Locators.WireMeetings.MeetingForm.clearTitle.rawValue]
            .firstMatch
        if clearButton.exists {
            clearButton.tap()
        }
        titleField.tap()
        titleField.typeText(title)
        return self
    }

    @discardableResult
    func addParticipants(_ users: [UserInfo]) throws -> MeetingFormPage {
        try openParticipants()

        for user in users {
            try selectMember(user)
            try clearMemberSearch()
        }

        try confirmParticipants()
        return self
    }

    @discardableResult
    func save(timeout: TimeInterval = 30) throws -> MeetingsPage {
        guard saveButton.waitAndTap(timeout: 10) else {
            throw RuntimeError("Meeting form save button was not available")
        }
        guard titleField.waitToDisappear(timeout: timeout) else {
            XCTContext.runActivity(named: "Meeting form save failed") { activity in
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.lifetime = .keepAlways
                activity.add(screenshot)
            }
            throw RuntimeError("Meeting form did not close after save")
        }

        let confirmationClose = app.buttons[Locators.WireMeetings.MeetingLink.confirmationClose.rawValue]
        let scheduleButton = app.buttons[Locators.WireMeetings.MeetingsPage.scheduleButton.rawValue]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            if confirmationClose.exists { return confirmationClose.isHittable }
            // The Schedule button is disabled while a confirmation is pending.
            return scheduleButton.exists && scheduleButton.isEnabled && scheduleButton.isHittable
        }, object: nil)
        guard XCTWaiter.wait(for: [ready], timeout: 5) == .completed else {
            throw RuntimeError("Meeting confirmation and calendar were unavailable after save")
        }
        if confirmationClose.exists {
            guard confirmationClose.waitAndTap() else {
                throw RuntimeError("Meeting link confirmation close button was not tappable")
            }
            guard confirmationClose.waitToDisappear(andThenWaitFor: scheduleButton) else {
                throw RuntimeError("Meetings list was not interactive after save")
            }
        }
        return try MeetingsPage()
    }
}
