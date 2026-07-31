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
    func testCompletingTaskRemovesItFromQueue() {
        let app = launchApp()
        defer { app.terminate() }
        let firstTask = app.groups["taskhud.task.1"]
        XCTAssertTrue(firstTask.waitForExistence(timeout: 3))

        app.buttons["taskhud.complete.1"].click()

        let removed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: firstTask
        )
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 3), .completed)

        let nextTask = app.buttons["taskhud.complete.4"]
        let visible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: nextTask
        )
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 3), .completed)
    }

    @MainActor
    func testQuickEntryCreatesTaskInConfiguredProject() {
        let app = launchApp()
        defer { app.terminate() }
        app.buttons["taskhud.add"].click()

        let title = app.dialogs.firstMatch.textFields.firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.click()
        title.typeText("Ship TaskHUD")

        let submit = app.buttons["taskhud.quickEntry.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 3))
        submit.click()

        XCTAssertTrue(
            app.groups["taskhud.task.5"].waitForExistence(timeout: 3),
            "The created task should be inserted into the queue"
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
