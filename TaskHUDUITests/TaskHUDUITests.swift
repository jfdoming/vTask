import XCTest

@MainActor
final class TaskHUDUITests: XCTestCase {
    @MainActor
    private func launchApp() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.activate()
        XCTAssertTrue(
            app.dialogs.firstMatch.waitForExistence(timeout: 8),
            "The HUD panel should appear in UI-test mode"
        )
        return app
    }

    @MainActor
    func testRecentCompletionCanBeUnmarked() {
        let app = launchApp()
        defer { app.terminate() }
        let firstTask = app.groups["taskhud.task.1"]
        XCTAssertTrue(firstTask.waitForExistence(timeout: 3))

        app.buttons["taskhud.complete.1"].click()

        let nextTask = app.buttons["taskhud.complete.4"]
        let visible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: nextTask
        )
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 3), .completed)

        app.scrollViews["taskhud.queue"].swipeUp()
        XCTAssertTrue(firstTask.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["taskhud.completed.1"].waitForExistence(timeout: 3))

        let unmarkButton = app.buttons["taskhud.complete.1"]
        XCTAssertTrue(unmarkButton.waitForExistence(timeout: 3))
        XCTAssertEqual(unmarkButton.label, "Unmark complete")
        unmarkButton.click()

        let reopenedButton = app.buttons["taskhud.complete.1"]
        XCTAssertTrue(reopenedButton.waitForExistence(timeout: 3))
        XCTAssertEqual(reopenedButton.label, "Mark complete")
        XCTAssertFalse(app.staticTexts["taskhud.completed.1"].exists)
    }

    @MainActor
    func testQuickEntryCreatesTaskInConfiguredProject() {
        let app = launchApp()
        defer { app.terminate() }
        let addButton = app.buttons["taskhud.add"]
        let addButtonFrame = addButton.frame
        addButton.click()

        let title = app.textFields["taskhud.quickEntry.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.placeholderValue, "Add task…")
        XCTAssertEqual(title.frame.minX, addButtonFrame.minX + 48, accuracy: 1)
        XCTAssertEqual(title.frame.midY, addButtonFrame.midY, accuracy: 1)
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasKeyboardFocus == true"),
            object: title
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [focused], timeout: 3),
            .completed,
            "Quick Entry should focus its title field after the first Add task click"
        )
        title.typeText("Ship TaskHUD")
        title.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(
            app.groups["taskhud.task.5"].waitForExistence(timeout: 3),
            "The created task should be inserted into the queue"
        )
    }

    @MainActor
    func testQuickEntryFocusesTitleAfterEveryPresentation() {
        let app = launchApp()
        defer { app.terminate() }

        for attempt in 1...3 {
            let addButton = app.buttons["taskhud.add"]
            XCTAssertTrue(addButton.waitForExistence(timeout: 3))
            addButton.click()

            let title = app.textFields["taskhud.quickEntry.title"]
            XCTAssertTrue(title.waitForExistence(timeout: 3))
            let focused = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hasKeyboardFocus == true"),
                object: title
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [focused], timeout: 3),
                .completed,
                "Quick Entry presentation \(attempt) should focus the title field"
            )

            title.typeKey(.escape, modifierFlags: [])
            let dismissed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: title
            )
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 3), .completed)
        }
    }

    @MainActor
    func testQuickEntrySetsDeadlineFromInlinePopover() {
        let app = launchApp()
        defer { app.terminate() }
        app.buttons["taskhud.add"].click()

        let deadlineButton = app.buttons["taskhud.quickEntry.deadlineButton"]
        XCTAssertTrue(deadlineButton.waitForExistence(timeout: 3))
        XCTAssertEqual(deadlineButton.label, "Due date")
        deadlineButton.click()

        let tomorrow = app.buttons["taskhud.quickEntry.deadlinePreset.tomorrow"]
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 3))
        tomorrow.click()
        app.buttons["taskhud.quickEntry.deadlineDone"].click()

        XCTAssertNotEqual(deadlineButton.label, "Due date")
        let title = app.textFields["taskhud.quickEntry.title"]
        title.typeText("Plan tomorrow")
        title.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.groups["taskhud.task.5"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testQuickEntryProjectButtonOpensPicker() {
        let app = launchApp()
        defer { app.terminate() }
        app.buttons["taskhud.add"].click()

        let projectButton = app.buttons["taskhud.quickEntry.projectButton"]
        XCTAssertTrue(projectButton.waitForExistence(timeout: 3))
        XCTAssertEqual(projectButton.label, "TaskHUD")
        projectButton.click()

        XCTAssertTrue(
            app.buttons["taskhud.quickEntry.project.1"].waitForExistence(timeout: 3)
        )
    }

    @MainActor
    func testCollapsedHUDShowsOnlyPinnedTasksAndHidesAddRow() {
        let app = launchApp()
        defer { app.terminate() }
        XCTAssertTrue(app.groups["taskhud.task.2"].waitForExistence(timeout: 3))
        let hud = app.dialogs.firstMatch
        let expandedFrame = hud.frame
        let collapseButton = app.buttons["taskhud.collapse"]
        let expandedHeaderY = collapseButton.frame.midY

        collapseButton.click()

        XCTAssertTrue(app.groups["taskhud.compactTask.1"].waitForExistence(timeout: 3))
        let narrowerHUD = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                guard let element = object as? XCUIElement else { return false }
                return element.frame.width < expandedFrame.width
            },
            object: hud
        )
        XCTAssertEqual(XCTWaiter.wait(for: [narrowerHUD], timeout: 3), .completed)
        XCTAssertFalse(app.groups["taskhud.compactTask.2"].exists)
        XCTAssertFalse(app.buttons["taskhud.add"].exists)
        XCTAssertEqual(hud.frame.midX, expandedFrame.midX, accuracy: 1)
        XCTAssertEqual(collapseButton.frame.midY, expandedHeaderY, accuracy: 1)

        collapseButton.click()

        XCTAssertTrue(app.buttons["taskhud.add"].waitForExistence(timeout: 3))
        XCTAssertEqual(hud.frame.width, expandedFrame.width, accuracy: 1)
        XCTAssertEqual(hud.frame.midX, expandedFrame.midX, accuracy: 1)
        XCTAssertEqual(collapseButton.frame.midY, expandedHeaderY, accuracy: 1)
    }
}
