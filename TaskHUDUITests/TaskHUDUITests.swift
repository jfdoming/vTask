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
        app.buttons["Add"].click()

        let title = app.dialogs.firstMatch.textFields.firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.click()
        title.typeText("Ship TaskHUD")

        let addButtons = app.dialogs.firstMatch.buttons.matching(
            NSPredicate(format: "label == %@", "Add")
        )
        let submit = addButtons.element(boundBy: 1)
        XCTAssertTrue(submit.waitForExistence(timeout: 3))
        submit.click()

        XCTAssertTrue(
            app.groups["taskhud.task.5"].waitForExistence(timeout: 3),
            "The created task should be inserted into the queue"
        )
    }
}
