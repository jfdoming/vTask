import XCTest

@MainActor
final class VTaskUITests: XCTestCase {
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

    private func waitForForeground(
        _ app: XCUIApplication,
        timeout: TimeInterval = 3
    ) -> XCTWaiter.Result {
        let foreground = XCTNSPredicateExpectation(
            predicate: NSPredicate(
                format: "state == %d",
                XCUIApplication.State.runningForeground.rawValue
            ),
            object: app
        )
        return XCTWaiter.wait(for: [foreground], timeout: timeout)
    }

    @MainActor
    func testSettingsFromMenuBarBecomeForeground() {
        let app = launchApp()
        defer { app.terminate() }

        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        XCTAssertEqual(waitForForeground(finder), .completed)

        let statusItem = app.statusItems.firstMatch
        XCTAssertTrue(statusItem.waitForExistence(timeout: 3))
        statusItem.click()

        let settingsItem = app.menuItems["Settings…"]
        XCTAssertTrue(settingsItem.waitForExistence(timeout: 3))
        settingsItem.click()

        XCTAssertEqual(waitForForeground(app), .completed)
        XCTAssertTrue(app.windows["Connection"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testRecentCompletionCanBeUnmarked() {
        let app = launchApp()
        defer { app.terminate() }
        let firstTask = app.groups["vtask.task.1"]
        XCTAssertTrue(firstTask.waitForExistence(timeout: 3))

        app.buttons["vtask.complete.1"].click()

        let nextTask = app.buttons["vtask.complete.4"]
        let visible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: nextTask
        )
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 3), .completed)

        app.scrollViews["vtask.queue"].swipeUp()
        XCTAssertTrue(firstTask.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["vtask.completed.1"].waitForExistence(timeout: 3))

        let unmarkButton = app.buttons["vtask.complete.1"]
        XCTAssertTrue(unmarkButton.waitForExistence(timeout: 3))
        XCTAssertEqual(unmarkButton.label, "Unmark complete")
        unmarkButton.click()

        let reopenedButton = app.buttons["vtask.complete.1"]
        XCTAssertTrue(reopenedButton.waitForExistence(timeout: 3))
        XCTAssertEqual(reopenedButton.label, "Mark complete")
        XCTAssertFalse(app.staticTexts["vtask.completed.1"].exists)
    }

    @MainActor
    func testQuickEntryCreatesTaskInConfiguredProject() {
        let app = launchApp()
        defer { app.terminate() }
        let addButton = app.buttons["vtask.add"]
        let addButtonFrame = addButton.frame
        addButton.click()

        let title = app.textFields["vtask.quickEntry.title"]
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
        title.typeText("Ship vTask")
        title.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(
            app.groups["vtask.task.5"].waitForExistence(timeout: 3),
            "The created task should be inserted into the queue"
        )
    }

    @MainActor
    func testQuickEntryFocusesTitleAfterEveryPresentation() {
        let app = launchApp()
        defer { app.terminate() }

        for attempt in 1...3 {
            let addButton = app.buttons["vtask.add"]
            XCTAssertTrue(addButton.waitForExistence(timeout: 3))
            addButton.click()

            let title = app.textFields["vtask.quickEntry.title"]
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
        app.buttons["vtask.add"].click()

        let deadlineButton = app.buttons["vtask.quickEntry.deadlineButton"]
        XCTAssertTrue(deadlineButton.waitForExistence(timeout: 3))
        XCTAssertEqual(deadlineButton.label, "Due date")
        deadlineButton.click()

        let tomorrow = app.buttons["vtask.quickEntry.deadlinePreset.tomorrow"]
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 3))
        tomorrow.click()
        app.buttons["vtask.quickEntry.deadlineDone"].click()

        XCTAssertNotEqual(deadlineButton.label, "Due date")
        let title = app.textFields["vtask.quickEntry.title"]
        title.typeText("Plan tomorrow")
        title.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.groups["vtask.task.5"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testQuickEntryProjectButtonOpensPicker() {
        let app = launchApp()
        defer { app.terminate() }
        app.buttons["vtask.add"].click()

        let projectButton = app.buttons["vtask.quickEntry.projectButton"]
        XCTAssertTrue(projectButton.waitForExistence(timeout: 3))
        XCTAssertEqual(projectButton.label, "vTask")
        projectButton.click()

        XCTAssertTrue(
            app.buttons["vtask.quickEntry.project.1"].waitForExistence(timeout: 3)
        )
    }

    @MainActor
    func testTaskFieldsEditInPlaceIndependently() {
        let app = launchApp()
        defer { app.terminate() }

        let titleButton = app.buttons["vtask.task.2.title"]
        let projectButton = app.buttons["vtask.task.2.project"]
        let deadlineButton = app.buttons["vtask.task.2.deadline"]
        XCTAssertTrue(titleButton.waitForExistence(timeout: 3))
        XCTAssertTrue(projectButton.exists)
        XCTAssertTrue(deadlineButton.exists)
        XCTAssertGreaterThanOrEqual(titleButton.frame.height, 30)
        XCTAssertGreaterThanOrEqual(projectButton.frame.height, 30)
        XCTAssertGreaterThanOrEqual(deadlineButton.frame.height, 30)
        let projectFrame = projectButton.frame
        let deadlineFrame = deadlineButton.frame
        titleButton.click()

        let title = app.textFields["vtask.task.2.titleEditor"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Wire the Vikunja client")
        XCTAssertEqual(projectButton.frame.origin.x, projectFrame.origin.x, accuracy: 1)
        XCTAssertEqual(projectButton.frame.origin.y, projectFrame.origin.y, accuracy: 1)
        XCTAssertEqual(deadlineButton.frame.origin.x, deadlineFrame.origin.x, accuracy: 1)
        XCTAssertEqual(deadlineButton.frame.origin.y, deadlineFrame.origin.y, accuracy: 1)

        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasKeyboardFocus == true"),
            object: title
        )
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 3), .completed)
        title.typeKey("a", modifierFlags: .command)
        title.typeText("Blurred in vTask")
        app.dialogs.firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
            .click()
        XCTAssertTrue(app.staticTexts["Blurred in vTask"].waitForExistence(timeout: 5))
        XCTAssertFalse(title.exists)

        app.buttons["vtask.task.2.title"].click()
        let reopenedTitle = app.textFields["vtask.task.2.titleEditor"]
        XCTAssertTrue(reopenedTitle.waitForExistence(timeout: 3))
        reopenedTitle.typeKey("a", modifierFlags: .command)
        reopenedTitle.typeText("Edited in vTask")
        // Clicking another field commits and blurs the title before carrying
        // out the requested interaction; Escape is not required.
        projectButton.click()
        let currentProject = app.buttons["vtask.task.2.project.1"]
        XCTAssertTrue(currentProject.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Edited in vTask"].exists)
        XCTAssertFalse(reopenedTitle.exists)
        currentProject.click()

        deadlineButton.click()
        XCTAssertTrue(
            app.buttons["vtask.task.2.deadlineRemove"].waitForExistence(timeout: 3)
        )
    }

    @MainActor
    func testCollapsedHUDShowsOnlyPinnedTasksAndHidesAddRow() {
        let app = launchApp()
        defer { app.terminate() }
        XCTAssertTrue(app.groups["vtask.task.2"].waitForExistence(timeout: 3))
        let hud = app.dialogs.firstMatch
        let expandedFrame = hud.frame
        let collapseButton = app.buttons["vtask.collapse"]
        let expandedHeaderY = collapseButton.frame.midY

        collapseButton.click()

        XCTAssertTrue(app.groups["vtask.compactTask.1"].waitForExistence(timeout: 3))
        let narrowerHUD = XCTNSPredicateExpectation(
            predicate: NSPredicate { object, _ in
                guard let element = object as? XCUIElement else { return false }
                return element.frame.width < expandedFrame.width
            },
            object: hud
        )
        XCTAssertEqual(XCTWaiter.wait(for: [narrowerHUD], timeout: 3), .completed)
        XCTAssertFalse(app.groups["vtask.compactTask.2"].exists)
        XCTAssertFalse(app.buttons["vtask.add"].exists)
        XCTAssertEqual(hud.frame.midX, expandedFrame.midX, accuracy: 1)
        XCTAssertEqual(collapseButton.frame.midY, expandedHeaderY, accuracy: 1)

        collapseButton.click()

        XCTAssertTrue(app.buttons["vtask.add"].waitForExistence(timeout: 3))
        XCTAssertEqual(hud.frame.width, expandedFrame.width, accuracy: 1)
        XCTAssertEqual(hud.frame.midX, expandedFrame.midX, accuracy: 1)
        XCTAssertEqual(collapseButton.frame.midY, expandedHeaderY, accuracy: 1)
    }
}
